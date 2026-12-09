// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Observation
import WavestationProtocol

/// A part of the Wavestation SR's memory the librarian can back up. The card is left out.
public enum WavestationLibraryPart: String, CaseIterable, Identifiable, Codable, Sendable {
    case everything, ram1, ram2, ram3, multisets, global, scales, performanceMap

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .everything: "Everything"
        case .ram1: "RAM1"
        case .ram2: "RAM2"
        case .ram3: "RAM3"
        case .multisets: "Multisets"
        case .global: "Global"
        case .scales: "Scales"
        case .performanceMap: "Performance Map"
        }
    }

    /// The parts that `.everything` stands for.
    static let singles: [WavestationLibraryPart] = [.ram1, .ram2, .ram3, .multisets, .global, .scales, .performanceMap]

    /// The stored bank number of a RAM part (RAM1, RAM2 and RAM3 are 0, 1 and 4).
    var bank: Int? {
        switch self {
        case .ram1: 0
        case .ram2: 1
        case .ram3: 4
        default: nil
        }
    }

    /// What reads this part. All Data holds RAM3's banks but not RAM1's or RAM2's (captured 2026-11-08), so "Everything" is
    /// All Data plus those two.
    func requests(channel: Int) -> [WavestationBackup.Request] {
        func banks(_ bank: Int) -> [WavestationBackup.Request] {
            [.init(bytes: WavestationRequest.performances(bank: bank, channel: channel), expected: [0x4D]),
             .init(bytes: WavestationRequest.patches(bank: bank, channel: channel), expected: [0x4C]),
             .init(bytes: WavestationRequest.waveSequences(bank: bank, channel: channel), expected: [0x54])]
        }
        switch self {
        case .everything:
            return [.init(bytes: WavestationRequest.allData(channel: channel), expected: WavestationBackup.allDataReply)] + banks(0) + banks(1)
        case .ram1, .ram2, .ram3: return banks(bank!)
        case .multisets: return [.init(bytes: WavestationRequest.multiModeSetup(channel: channel), expected: [0x55, 0x5E, 0x62])]
        case .global: return [.init(bytes: WavestationRequest.systemSetup(channel: channel), expected: [0x51, 0x5C, 0x61])]
        case .scales: return [.init(bytes: WavestationRequest.scales(channel: channel), expected: [0x5A])]
        case .performanceMap: return [.init(bytes: WavestationRequest.performanceMap(channel: channel), expected: [0x5D, 0x5F, 0x60])]
        }
    }
}

/// A Wavestation backup file in the library.
public struct WavestationLibraryBackup: Identifiable, Equatable, Sendable {
    public var id: URL { url }
    public let url: URL
    public let date: Date
    /// What was ticked when it was made (from the JSON beside the file); empty if that file is missing.
    public let parts: [WavestationLibraryPart]
    public let size: Int

    public var contents: String { parts.isEmpty ? "Unknown contents" : parts.map(\.title).joined(separator: ", ") }
}

/// One bank of performance names found in a backup, for the read-only View.
public struct WavestationBackupBank: Equatable, Sendable {
    public let bank: Int
    public let names: [String]
    public var label: String { WavestationBanks.label(bank) }
}

/// Backs up and restores what the Wavestation SR stores, as files under `Library/WavestationSR` in the app's folder.
/// Back up reads the chosen parts and saves one timestamped `.syx` (with a small `.json` beside it listing what is in it).
/// Restore backs up the same parts automatically first, then sends the file and reads it back to check. There is no
/// slot editing: the file goes back whole.
@MainActor
@Observable
public final class WavestationLibrarian {
    public private(set) var isBusy = false
    public private(set) var step = ""
    public let folder: URL

    @ObservationIgnored private let engine: WavestationEngine
    @ObservationIgnored private let channel: @MainActor () -> Int?
    @ObservationIgnored private let unavailable: @MainActor () -> String?
    /// How long a read or an acknowledgement may be silent before it is given up on.
    @ObservationIgnored private let idle: Duration

    init(engine: WavestationEngine, folder: URL, idle: Duration = .seconds(5), channel: @escaping @MainActor () -> Int?, unavailable: @escaping @MainActor () -> String?) {
        self.engine = engine
        self.folder = folder
        self.idle = idle
        self.channel = channel
        self.unavailable = unavailable
    }

    /// Why nothing can start now, or nil.
    public var unavailableReason: String? {
        if isBusy { return "The library is busy." }
        return unavailable()
    }

    /// Gives up waiting for the reply now arriving. The SR keeps sending, but the app is no longer held up.
    public func stopWaiting() async { await engine.abandonExchange() }

    // MARK: Backups

    /// The saved backups, newest first.
    public func backups() -> [WavestationLibraryBackup] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return files.compactMap { url -> WavestationLibraryBackup? in
            guard url.pathExtension == "syx", let date = Self.date(fromFileName: url.lastPathComponent) else { return nil }
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            let sidecar = (try? Data(contentsOf: url.deletingPathExtension().appendingPathExtension("json")))
                .flatMap { try? JSONDecoder().decode(Sidecar.self, from: $0) }
            return WavestationLibraryBackup(url: url, date: date, parts: sidecar?.parts ?? [], size: size)
        }
        .sorted { $0.date > $1.date }
    }

    /// Reads the chosen parts from the SR and saves them as one timestamped file.
    public func backUp(_ chosen: [WavestationLibraryPart]) async -> LibraryResult {
        if let reason = unavailableReason { return LibraryResult(succeeded: false, text: reason) }
        guard let channel = channel() else { return LibraryResult(succeeded: false, text: "Connect to the Wavestation SR first.") }
        let parts = Self.normalised(chosen)
        guard !parts.isEmpty else { return LibraryResult(succeeded: false, text: "Choose something to back up.") }
        isBusy = true
        defer { isBusy = false; step = "" }

        let requests = Self.requests(for: parts, channel: channel)
        switch await engine.fetchBackup(requests, channel: channel, idle: idle, progress: progressHandler) {
        case let .fetched(backup):
            guard let url = Self.save(backup, parts: parts, folder: folder) else {
                return LibraryResult(succeeded: false, text: "Could not save the backup to \(folder.path).")
            }
            let names = parts.map(\.title).joined(separator: ", ")
            return LibraryResult(succeeded: true, text: "Backed up \(names): \(backup.messages.count) messages, \(Self.sizeText(backup.encoded().count)).", files: [url])
        case let .failed(why):
            return LibraryResult(succeeded: false, text: why)
        case .notConnected:
            return LibraryResult(succeeded: false, text: "Connect to the Wavestation SR first.")
        }
    }

    // MARK: Restore

    /// Sends a saved backup back to the SR. The file is checked first (a damaged one is refused before anything is sent),
    /// what the SR holds for the same parts is backed up automatically, and afterwards the SR is read back and compared
    /// byte for byte with the file. Replaces everything in those parts.
    public func restore(_ backup: WavestationLibraryBackup) async -> LibraryResult {
        if let reason = unavailableReason { return LibraryResult(succeeded: false, text: reason) }
        guard let channel = channel() else { return LibraryResult(succeeded: false, text: "Connect to the Wavestation SR first.") }
        guard let bytes = (try? Data(contentsOf: backup.url)).map([UInt8].init) else {
            return LibraryResult(succeeded: false, text: "Could not read \(backup.url.lastPathComponent).")
        }
        let file: WavestationBackup
        do { file = try WavestationBackup(parsing: bytes) } catch {
            return LibraryResult(succeeded: false, text: "\(backup.url.lastPathComponent) is damaged or is not a Wavestation backup (\(error)), so nothing was sent.")
        }
        isBusy = true
        defer { isBusy = false; step = "" }

        let safety = SafetyBox()
        let folder = folder, parts = backup.parts
        let outcome = await engine.restoreBackup(file, channel: channel, saveSafety: { current in
            safety.url = Self.save(current, parts: parts, folder: folder)
            return safety.url != nil
        }, idle: idle, progress: progressHandler)
        let files = safety.url.map { [$0] } ?? []
        let saved = safety.url.map { " What it held before is saved as \($0.lastPathComponent)." } ?? ""
        switch outcome {
        case .restored:
            return LibraryResult(succeeded: true, text: "Restored \(backup.contents), and read it back: identical.\(saved)", files: files)
        case let .restoredUnchecked(why):
            return LibraryResult(succeeded: false, text: "\(why)\(saved)", files: files)
        case let .refused(why):
            return LibraryResult(succeeded: false, text: why, files: files)
        case let .rejected(index):
            return LibraryResult(succeeded: false, text: "The SR refused message \(index + 1) of \(file.messages.count) (a load error). Memory Protect is probably on: turn it off on the SR (GLOBAL page, Protect Int), then try again.\(saved)", files: files)
        case let .noAcknowledgement(index):
            return LibraryResult(succeeded: false, text: "The SR did not confirm message \(index + 1) of \(file.messages.count). Check what it holds with a fresh backup before trusting it.\(saved)", files: files)
        case .notConnected:
            return LibraryResult(succeeded: false, text: "Connect to the Wavestation SR first.")
        }
    }

    // MARK: View

    /// The performance names in each bank a backup holds, so a backup can be checked without the SR. A bank held twice
    /// (RAM3 is in All Data and may also be asked for on its own) is listed once.
    public func performanceBanks(in backup: WavestationLibraryBackup) -> [WavestationBackupBank] {
        guard let bytes = (try? Data(contentsOf: backup.url)).map([UInt8].init), let file = try? WavestationBackup(parsing: bytes) else { return [] }
        var seen = Set<UInt8>()
        return file.messages.compactMap { message in
            guard message.function == WavestationMessage.allPerformances, let bank = message.bank, seen.insert(bank).inserted,
                  let parsed = try? PerformanceBank(parsing: message.bytes) else { return nil }
            return WavestationBackupBank(bank: Int(bank), names: (0 ..< PerformanceBank.performanceCount).map { (try? parsed.name($0)) ?? "" })
        }
    }

    // MARK: Helpers

    private final class SafetyBox: @unchecked Sendable { var url: URL? }

    private struct Sidecar: Codable { var parts: [WavestationLibraryPart] }

    private var progressHandler: @Sendable (String) -> Void {
        { [weak self] text in Task { @MainActor in self?.step = text } }
    }

    /// `.everything` already holds every other part, so it stands alone; otherwise the parts in their usual order.
    static func normalised(_ chosen: [WavestationLibraryPart]) -> [WavestationLibraryPart] {
        if chosen.contains(.everything) { return [.everything] }
        return WavestationLibraryPart.singles.filter(chosen.contains)
    }

    /// The requests for several parts, without asking twice for the same thing.
    static func requests(for parts: [WavestationLibraryPart], channel: Int) -> [WavestationBackup.Request] {
        var out: [WavestationBackup.Request] = []
        for request in parts.flatMap({ $0.requests(channel: channel) }) where !out.contains(where: { $0.bytes == request.bytes }) { out.append(request) }
        return out
    }

    public nonisolated static func sizeText(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    private nonisolated static func date(fromFileName name: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.date(from: String(name.prefix(15)))
    }

    /// Writes `backup` and its JSON sidecar; never overwrites an earlier file. Returns the `.syx` URL, or nil if it could not be saved.
    nonisolated static func save(_ backup: WavestationBackup, parts: [WavestationLibraryPart], folder: URL) -> URL? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let stem = (parts.isEmpty ? ["backup"] : parts.map(\.rawValue)).joined(separator: "-")
        let stamp = formatter.string(from: Date())
        var url = folder.appendingPathComponent("\(stamp)-\(stem).syx")
        var attempt = 1
        while FileManager.default.fileExists(atPath: url.path) {
            attempt += 1
            url = folder.appendingPathComponent("\(stamp)-\(stem)-\(attempt).syx")
        }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(backup.encoded()).write(to: url, options: .atomic)
            if !parts.isEmpty {
                try JSONEncoder().encode(Sidecar(parts: parts)).write(to: url.deletingPathExtension().appendingPathExtension("json"), options: .atomic)
            }
            return url
        } catch {
            return nil
        }
    }
}
