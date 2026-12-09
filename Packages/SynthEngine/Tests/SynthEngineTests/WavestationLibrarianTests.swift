// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import MIDITransport
import MIDITransportTestSupport
import Testing
import WavestationProtocol
@testable import SynthEngine

private func fixture(_ name: String, file: String = #filePath) throws -> [UInt8] {
    var url = URL(fileURLWithPath: file)
    for _ in 0 ..< 5 { url.deleteLastPathComponent() }
    return try readFixture(url.appendingPathComponent("Fixtures/wavestation/\(name)"))
}

/// A small dump with a valid checksum: `seed` makes the data differ. The real sizes (up to 134 KB) are covered by the
/// protocol tests on the captures; pushing them through CoreMIDI virtual ports makes the tests slow and unreliable.
private func dump(_ function: UInt8, bank: UInt8? = nil, seed: UInt8 = 1) -> [UInt8] {
    let nibbles = (0 ..< 40).map { UInt8(($0 &* 7 &+ Int(seed)) & 0x0F) }
    let sum = UInt8(nibbles.reduce(0) { $0 + Int($1) } & 0x7F)
    return [0xF0, 0x42, 0x30, 0x28, function] + (bank.map { [$0] } ?? []) + nibbles + [sum, 0xF7]
}

/// A pretend SR for the librarian: it holds one dump per (function, bank), answers each request from them, and takes a
/// dump the way the real one takes a Multi dump (stores it, answers `23`), or refuses it (`24`), or says nothing.
private final class BackupSR: @unchecked Sendable {
    enum Behaviour { case acknowledges, rejects, silent }
    struct Key: Hashable { var function: UInt8; var bank: UInt8? }

    private let lock = NSLock()
    private var memory: [Key: [UInt8]] = [:]
    var behaviour = Behaviour.acknowledges
    /// Function codes the SR does not answer requests for.
    private var withheld: Set<UInt8> = []
    func withhold(_ function: UInt8) { lock.withLock { _ = withheld.insert(function) } }
    private(set) var dumpsReceived: [[UInt8]] = []

    /// What each request returns, in order.
    private static let replies: [[UInt8]: [Key]] = {
        func bank(_ b: UInt8) -> [Key] { [Key(function: 0x4D, bank: b), Key(function: 0x4C, bank: b), Key(function: 0x54, bank: b)] }
        func req(_ function: UInt8, _ extra: UInt8...) -> [UInt8] { [0xF0, 0x42, 0x30, 0x28, function] + extra + [0xF7] }
        var table: [[UInt8]: [Key]] = [
            req(0x0F): [0x50, 0x5F, 0x60, 0x5E, 0x62, 0x4D, 0x4C, 0x54, 0x5C, 0x61].map { Key(function: $0, bank: [0x4D, 0x4C, 0x54].contains($0) ? 4 : nil) },
            req(0x06): [Key(function: 0x55), Key(function: 0x5E), Key(function: 0x62)],
            req(0x0E): [Key(function: 0x51), Key(function: 0x5C), Key(function: 0x61)],
            req(0x08): [Key(function: 0x5A)],
            req(0x07): [Key(function: 0x5D), Key(function: 0x5F), Key(function: 0x60)],
        ]
        for b: UInt8 in [0, 1, 4] {
            table[req(0x1D, b)] = [Key(function: 0x4D, bank: b)]
            table[req(0x1C, b)] = [Key(function: 0x4C, bank: b)]
            table[req(0x0C, b)] = [Key(function: 0x54, bank: b)]
        }
        return table
    }()

    init() throws {
        for function: UInt8 in [0x50, 0x5F, 0x60, 0x5E, 0x62, 0x5C, 0x61, 0x55, 0x51, 0x5D, 0x5A] { replace(dump(function)) }
        for bank: UInt8 in [0, 1, 4] {
            for function: UInt8 in [0x4D, 0x4C, 0x54] { replace(dump(function, bank: bank, seed: bank + 1)) }
        }
    }

    func snapshot() -> [Key: [UInt8]] { lock.withLock { memory } }
    func replace(_ bytes: [UInt8]) { lock.withLock { memory[Key(function: bytes[4], bank: [0x4D, 0x4C, 0x54].contains(bytes[4]) ? bytes[5] : nil)] = bytes } }
    var dumps: [[UInt8]] { lock.withLock { dumpsReceived } }

    func respond(_ message: [UInt8]) -> [[UInt8]] {
        lock.withLock {
            if let keys = Self.replies[message] { return keys.filter { !withheld.contains($0.function) }.compactMap { memory[$0] } }
            guard message.count > 8, WavestationBackup.functions.contains(message[4]) else { return [] }
            dumpsReceived.append(message)
            switch behaviour {
            case .acknowledges:
                memory[Key(function: message[4], bank: [0x4D, 0x4C, 0x54].contains(message[4]) ? message[5] : nil)] = message
                return [[0xF0, 0x42, 0x30, 0x28, 0x23, 0xF7]]
            case .rejects: return [[0xF0, 0x42, 0x30, 0x28, 0x24, 0xF7]]
            case .silent: return []
            }
        }
    }
}

/// Serialised: each test moves up to 134 KB through CoreMIDI virtual ports, and running several at once makes the pacing jitter.
@MainActor
@Suite(.serialized)
struct WavestationLibrarianTests {
    private func rig(_ behaviour: BackupSR.Behaviour = .acknowledges) async throws
        -> (sr: BackupSR, fake: FakeMIDIDevice, link: WavestationLink, folder: URL) {
        let sr = try BackupSR()
        sr.behaviour = behaviour
        let fake = FakeMIDIDevice(name: "Backup SR \(UUID().uuidString.prefix(6))") { sr.respond($0) }
        let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("WavestationLibrarianTests-\(UUID().uuidString)")
        let suite = "WavestationLibrarianTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let link = WavestationLink(defaults: defaults, probeTimeout: .milliseconds(600), readIdleTimeout: .milliseconds(500),
                                   sysExBytesPerSecond: 1_000_000, backupIdleTimeout: .milliseconds(1500), libraryFolder: folder)
        await link.prepare()
        let (destination, source) = try await fake.ports()
        await link.setEnabled(true)
        await link.selectOutput(PortChoice(uniqueID: destination.uniqueID, name: destination.name))
        await link.selectInput(PortChoice(uniqueID: source.uniqueID, name: source.name))
        for _ in 0 ..< 30 where link.refreshStatus != .done { try await Task.sleep(for: .milliseconds(50)) }
        try await Task.sleep(for: .milliseconds(700))
        return (sr, fake, link, folder)
    }

    @Test func backingUpEverythingSavesAllDataAndTheTwoOtherRAMBanks() async throws {
        let (_, fake, link, folder) = try await rig()
        defer { withExtendedLifetime(fake) {}; try? FileManager.default.removeItem(at: folder) }
        let result = await link.librarian.backUp([.everything])
        #expect(result.succeeded, Comment(rawValue: result.text))
        let file = try #require(result.files.first)
        let saved = try WavestationBackup(parsing: [UInt8](try Data(contentsOf: file)))
        #expect(saved.messages.map(\.function) == [0x50, 0x5F, 0x60, 0x5E, 0x62, 0x4D, 0x4C, 0x54, 0x5C, 0x61, 0x4D, 0x4C, 0x54, 0x4D, 0x4C, 0x54])
        #expect(saved.banks == [4, 0, 1])
        let listed = link.librarian.backups()
        #expect(listed.count == 1)
        #expect(listed[0].parts == [.everything])
        #expect(listed[0].contents == "Everything")
        #expect(listed[0].size == saved.encoded().count)
    }

    @Test func aPartialBackupAsksOnlyForWhatWasTicked() async throws {
        let (_, fake, link, folder) = try await rig()
        defer { withExtendedLifetime(fake) {}; try? FileManager.default.removeItem(at: folder) }
        let before = fake.received.count
        let result = await link.librarian.backUp([.multisets, .ram3, .scales])
        #expect(result.succeeded, Comment(rawValue: result.text))
        let asked = fake.received.dropFirst(before).filter { $0.count > 4 && $0[0] == 0xF0 }.map { Array($0[4...]) }
        #expect(asked == [[0x1D, 4, 0xF7], [0x1C, 4, 0xF7], [0x0C, 4, 0xF7], [0x06, 0xF7], [0x08, 0xF7]])
        let saved = try WavestationBackup(parsing: [UInt8](try Data(contentsOf: #require(result.files.first))))
        #expect(saved.messages.map(\.function) == [0x4D, 0x4C, 0x54, 0x55, 0x5E, 0x62, 0x5A])
        #expect(link.librarian.backups().first?.contents == "RAM3, Multisets, Scales")
    }

    @Test func nothingChosenOrNotConnectedStartsNothing() async throws {
        let (_, fake, link, folder) = try await rig()
        defer { withExtendedLifetime(fake) {}; try? FileManager.default.removeItem(at: folder) }
        #expect(await link.librarian.backUp([]).succeeded == false)
        let idle = WavestationLink.inert()
        #expect(await idle.librarian.backUp([.everything]).succeeded == false)
        #expect(idle.librarian.unavailableReason != nil)
    }

    @Test func restoreSavesWhatItReplacesFirstSendsInOrderAndReadsBack() async throws {
        let (sr, fake, link, folder) = try await rig()
        defer { withExtendedLifetime(fake) {}; try? FileManager.default.removeItem(at: folder) }
        let librarian = link.librarian
        let original = sr.snapshot()
        let backup = try #require(await librarian.backUp([.ram1, .ram2]).files.first)
        let listed = try #require(librarian.backups().first)

        // The SR's RAM1 patches change after the backup was made (a bad write).
        let changed = dump(0x4C, bank: 0, seed: 99)
        sr.replace(changed)
        #expect(sr.snapshot() != original)

        let sentBefore = sr.dumps.count
        let result = await librarian.restore(listed)
        #expect(result.succeeded, Comment(rawValue: result.text))
        #expect(result.text.contains("identical"))
        #expect(sr.snapshot() == original)
        #expect(sr.dumps.count - sentBefore == 6) // 4D 4C 54 for each of the two banks
        // The automatic backup holds the changed data and was saved by the time the dumps were sent.
        let safety = try #require(result.files.first)
        #expect(safety != backup)
        let safetyFile = try WavestationBackup(parsing: [UInt8](try Data(contentsOf: safety)))
        #expect(safetyFile.messages.contains { $0.bytes == changed })
        let sent = sr.dumps.suffix(6).map { Array($0[4...5]) }
        #expect(sent.map(\.first) == [0x4D, 0x4C, 0x54, 0x4D, 0x4C, 0x54])
    }

    @Test func aRestoreTheSRRefusesStopsAtTheFirstMessageAndSaysMemoryProtect() async throws {
        let (sr, fake, link, folder) = try await rig()
        defer { withExtendedLifetime(fake) {}; try? FileManager.default.removeItem(at: folder) }
        _ = await link.librarian.backUp([.ram1])
        let listed = try #require(link.librarian.backups().first)
        sr.behaviour = .rejects
        let sentBefore = sr.dumps.count
        let result = await link.librarian.restore(listed)
        #expect(!result.succeeded)
        #expect(result.text.contains("Memory Protect"))
        #expect(result.text.contains("Protect Int"))
        #expect(sr.dumps.count - sentBefore == 1)
        #expect(result.files.count == 1) // the automatic backup was still made
    }

    @Test func aRestoreTheSRNeverAnswersIsReported() async throws {
        let (sr, fake, link, folder) = try await rig()
        defer { withExtendedLifetime(fake) {}; try? FileManager.default.removeItem(at: folder) }
        _ = await link.librarian.backUp([.scales])
        let listed = try #require(link.librarian.backups().first)
        sr.behaviour = .silent
        let result = await link.librarian.restore(listed)
        #expect(!result.succeeded)
        #expect(result.text.contains("did not confirm"))
    }

    @Test func aDamagedFileIsRefusedBeforeAnythingIsSent() async throws {
        let (sr, fake, link, folder) = try await rig()
        defer { withExtendedLifetime(fake) {}; try? FileManager.default.removeItem(at: folder) }
        let url = try #require(await link.librarian.backUp([.scales]).files.first)
        var bytes = [UInt8](try Data(contentsOf: url))
        bytes[20] ^= 1
        try Data(bytes).write(to: url)
        let listed = try #require(link.librarian.backups().first)
        let result = await link.librarian.restore(listed)
        #expect(!result.succeeded)
        #expect(result.text.contains("nothing was sent"))
        #expect(sr.dumps.isEmpty)
    }

    @Test func aRestoreIsRefusedWhenTheCurrentDataCannotBeBackedUp() async throws {
        let (sr, fake, link, folder) = try await rig()
        defer { withExtendedLifetime(fake) {}; try? FileManager.default.removeItem(at: folder) }
        _ = await link.librarian.backUp([.ram2])
        let listed = try #require(link.librarian.backups().first)
        sr.withhold(0x4C) // the SR stops answering for RAM2's patches, so what it holds cannot be saved
        let result = await link.librarian.restore(listed)
        #expect(!result.succeeded)
        #expect(result.text.contains("Nothing was sent"))
        #expect(sr.dumps.isEmpty)
        #expect(link.librarian.backups().count == 1) // no automatic backup was made
    }

    @Test func theViewListsPerformanceNamesOncePerBank() async throws {
        let link = WavestationLink.inert()
        let librarian = link.librarian
        // Real captures: RAM3 as All Data holds it, then RAM1 and RAM2 asked for on their own, and RAM3 again.
        var bytes: [UInt8] = []
        for name in ["all-data-6-4D", "all-performances-bank0-1-4D", "all-performances-bank1-1-4D", "all-performances-bank4-1-4D"] {
            bytes += try fixture(name + ".syx")
        }
        try FileManager.default.createDirectory(at: librarian.folder, withIntermediateDirectories: true)
        let url = librarian.folder.appendingPathComponent("20261108-120000-everything.syx")
        defer { try? FileManager.default.removeItem(at: librarian.folder) }
        try Data(bytes).write(to: url)
        let listed = try #require(librarian.backups().first)
        let banks = librarian.performanceBanks(in: listed)
        #expect(banks.map(\.bank) == [4, 0, 1])
        #expect(banks.allSatisfy { $0.names.count == 50 })
        #expect(banks.map(\.label) == ["RAM3", "RAM1", "RAM2"])
        #expect(try banks[1].names[0] == PerformanceBank(parsing: fixture("all-performances-bank0-1-4D.syx")).name(0))
    }
}
