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

/// A pretend SR that keeps a `62` dump in memory: it answers reads with what it holds and takes a written
/// `62` the way the real one did on 2026-10-31 (one `23`, stored at the dump's own positions).
private final class WritableSR: @unchecked Sendable {
    enum Behaviour { case acknowledges, rejects, silent, acknowledgesButKeepsOldData }

    private let lock = NSLock()
    private var stored: [UInt8]
    private let five5: [UInt8], fiveE: [UInt8]
    private let system: [[UInt8]]
    private var movedTo: Int?
    private var wasWritten = false
    var behaviour = Behaviour.acknowledges
    /// How many Multi reads, straight after a write, go unanswered (the real SR did this when the written
    /// Multiset was the one it had selected).
    private var silentReads = 0
    func staySilent(forReads n: Int) { lock.withLock { silentReads = n } }

    init() throws {
        stored = try fixture("run1-3-62.syx")
        five5 = try fixture("run1-1-55.syx")
        fiveE = try fixture("run1-2-5E.syx")
        system = try ["system-setup-1-51.syx", "system-setup-2-5C.syx", "system-setup-3-61.syx"].map { try fixture($0) }
    }

    var storedDump: [UInt8] { lock.withLock { stored } }
    func moveToMultiset(_ n: Int) { lock.withLock { movedTo = n } }

    func respond(_ request: [UInt8]) -> [[UInt8]] {
        lock.withLock {
            if request == WavestationRequest.multiModeSetup(channel: 1) {
                if silentReads > 0, wasWritten { silentReads -= 1; return [] }
                return [five5, fiveE, stored]
            }
            if request == WavestationRequest.systemSetup(channel: 1) {
                guard let moved = movedTo, var message = try? WavestationMessage(parsing: system[0]) else { return system }
                var data = message.data
                data[0] = UInt8(moved)
                message = WavestationMessage(channel: 1, function: message.function, data: data)
                return [message.encoded(), system[1], system[2]]
            }
            if request.count > 4, request[4] == WavestationMessage.multiModeSetupSR {
                switch behaviour {
                case .acknowledges: stored = request; wasWritten = true; return [[0xF0, 0x42, 0x30, 0x28, 0x23, 0xF7]]
                case .acknowledgesButKeepsOldData: return [[0xF0, 0x42, 0x30, 0x28, 0x23, 0xF7]]
                case .rejects: return [[0xF0, 0x42, 0x30, 0x28, 0x24, 0xF7]]
                case .silent: return []
                }
            }
            return []
        }
    }
}

/// Choosing the output and then the input each reconnects, and each reconnect reads the SR. A read that lands
/// after a test's first edit would put the stored values back over it, so wait until the reads have finished.
@MainActor
private func settle(_ link: WavestationLink) async {
    for _ in 0 ..< 30 where link.refreshStatus != .done {
        try? await Task.sleep(for: .milliseconds(50))
    }
    try? await Task.sleep(for: .milliseconds(700))
}

@MainActor
struct WavestationWriteTests {
    private func rig(_ behaviour: WritableSR.Behaviour = .acknowledges) async throws
        -> (sr: WritableSR, fake: FakeMIDIDevice, link: WavestationLink, folder: URL) {
        let sr = try WritableSR()
        sr.behaviour = behaviour
        let fake = FakeMIDIDevice(name: "Writable SR \(UUID().uuidString.prefix(6))") { sr.respond($0) }
        let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("WavestationWriteTests-\(UUID().uuidString)")
        let suite = "WavestationWriteTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let link = WavestationLink(defaults: defaults, probeTimeout: .milliseconds(600), readIdleTimeout: .milliseconds(500), sysExBytesPerSecond: 1_000_000, libraryFolder: folder)
        await link.prepare()
        let (destination, source) = try await fake.ports()
        await link.setEnabled(true)
        await link.selectOutput(PortChoice(uniqueID: destination.uniqueID, name: destination.name))
        await link.selectInput(PortChoice(uniqueID: source.uniqueID, name: source.name))
        await settle(link)
        withExtendedLifetime(fake) {}
        return (sr, fake, link, folder)
    }

    private func backups(in folder: URL) -> [URL] { MultisetLibrary(folder: folder).backups() }

    @Test func sendingWritesOnlyTheCurrentMultisetBacksUpFirstAndChecks() async throws {
        let (sr, fake, link, folder) = try await rig()
        defer { withExtendedLifetime(fake) {}; try? FileManager.default.removeItem(at: folder) }
        let before = sr.storedDump
        #expect(link.sendSetupDisabledReason == nil)

        link.setLevel(11, channel: 3)
        link.setProgram(33, channel: 5)
        await link.sendSetup()

        #expect(link.writeStatus == .done("Setup sent and checked."))
        let after = try MultiModeDump(parsing: sr.storedDump)
        let original = try MultiModeDump(parsing: before)
        let parts = try after.multiset(2).parts
        #expect(parts[2].level == 11)
        #expect(parts[4].program == 33)
        for index in 0 ..< 32 where index != 2 { #expect(try after.multiset(index) == original.multiset(index)) }
        #expect(try after.multiset(2).effectsBlock == original.multiset(2).effectsBlock)
        #expect(try after.name(2) == original.name(2))

        // The backup is what the SR held before the write.
        let saved = backups(in: folder)
        #expect(saved.count == 1)
        #expect([UInt8](try Data(contentsOf: saved[0])) == before)
        // And the strips now match the SR.
        #expect(link.state(of: .level, channel: 3) == .synced)
        #expect(link.state(of: .program, channel: 5) == .synced)
    }

    @Test func afterAWriteTheMultisetIsSelectedAgainSoTheSRLoadsIt() async throws {
        let (_, fake, link, folder) = try await rig()
        defer { withExtendedLifetime(fake) {}; try? FileManager.default.removeItem(at: folder) }
        link.setLevel(11, channel: 3)
        await link.sendSetup()
        let sysEx = fake.received.filter { $0.first == 0xF0 }
        let dumpIndex = try #require(sysEx.firstIndex { $0.count > 4 && $0[4] == WavestationMessage.multiModeSetupSR })
        // The fixture SR is on Multiset 2: after the dump come "select 3" and "select 2", in that order.
        let selects = sysEx[(dumpIndex + 1)...].filter { $0.count == 7 && $0[4] == 0x5B }.map { $0[5] }
        #expect(selects == [3, 2])
    }

    @Test func aRefusedDumpReportsItAndKeepsTheBackup() async throws {
        let (sr, fake, link, folder) = try await rig(.rejects)
        defer { withExtendedLifetime(fake) {}; try? FileManager.default.removeItem(at: folder) }
        link.setLevel(11, channel: 3)
        await link.sendSetup()
        guard case let .failed(message) = link.writeStatus else { Issue.record("expected a failure, got \(link.writeStatus)"); return }
        #expect(message.contains("refused"))
        #expect(backups(in: folder).count == 1)
        #expect(link.state(of: .level, channel: 3) == .live) // still not on the SR
        _ = sr
    }

    @Test func aSRThatIsSlowToAnswerTheCheckIsAskedAgain() async throws {
        let (sr, fake, link, folder) = try await rig()
        defer { withExtendedLifetime(fake) {}; try? FileManager.default.removeItem(at: folder) }
        link.setLevel(11, channel: 3)
        sr.staySilent(forReads: 1) // the first re-read after the write gets no answer
        await link.sendSetup()
        #expect(link.writeStatus == .done("Setup sent and checked."))
        #expect(link.state(of: .level, channel: 3) == .synced)
    }

    @Test func noAnswerIsReported() async throws {
        let (_, fake, link, folder) = try await rig(.silent)
        defer { withExtendedLifetime(fake) {}; try? FileManager.default.removeItem(at: folder) }
        await link.sendSetup()
        guard case let .failed(message) = link.writeStatus else { Issue.record("got \(link.writeStatus)"); return }
        #expect(message.contains("didn't answer"))
    }

    @Test func aWriteTheCheckDisagreesWithIsNotCalledChecked() async throws {
        let (_, fake, link, folder) = try await rig(.acknowledgesButKeepsOldData)
        defer { withExtendedLifetime(fake) {}; try? FileManager.default.removeItem(at: folder) }
        link.setLevel(11, channel: 3)
        await link.sendSetup()
        guard case let .unchecked(message) = link.writeStatus else { Issue.record("got \(link.writeStatus)"); return }
        #expect(message.contains("differs"))
        #expect(link.state(of: .level, channel: 3) == .live) // the strips do not claim it is stored
    }

    @Test func ifTheSRMovedToAnotherMultisetNothingIsSent() async throws {
        let (sr, fake, link, folder) = try await rig()
        defer { withExtendedLifetime(fake) {}; try? FileManager.default.removeItem(at: folder) }
        sr.moveToMultiset(5) // someone used the panel after the app's Refresh
        let before = sr.storedDump
        await link.sendSetup()
        guard case let .failed(message) = link.writeStatus else { Issue.record("got \(link.writeStatus)"); return }
        #expect(message.contains("Multiset 5"))
        #expect(sr.storedDump == before)
        #expect(!fake.received.contains { $0.count > 4 && $0[0] == 0xF0 && $0[4] == WavestationMessage.multiModeSetupSR })
        #expect(backups(in: folder).isEmpty)
    }

    @Test func itIsRefusedUntilTheMultisetHasBeenReadAndInPerformanceMode() async throws {
        let preview = WavestationLink.inert(status: .connected(channel: 1), enabled: true)
        #expect(preview.sendSetupDisabledReason != nil)

        let (_, fake, link, folder) = try await rig()
        defer { withExtendedLifetime(fake) {}; try? FileManager.default.removeItem(at: folder) }
        #expect(link.sendSetupDisabledReason == nil)
        link.setModeForPreview(.performance)
        #expect(link.sendSetupDisabledReason == "Switch the SR to Multi mode first.")
        await link.sendSetup() // does nothing
        #expect(link.writeStatus == .idle)
    }
}
