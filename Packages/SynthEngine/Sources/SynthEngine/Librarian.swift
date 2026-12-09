// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Korg01WProtocol
import Observation

/// A part of the 01/W's memory the librarian can back up and restore.
public enum LibraryPart: String, CaseIterable, Identifiable, Sendable {
    case everything, programs, combinations, drums, global

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .everything: "Everything"
        case .programs: "Programs"
        case .combinations: "Combinations"
        case .drums: "Drum Kits"
        case .global: "Global"
        }
    }

    /// The function code of the dump (and so of the file).
    var functionCode: UInt8 {
        switch self {
        case .everything: 0x50
        case .programs: 0x4C
        case .combinations: 0x4D
        case .drums: 0x52
        case .global: 0x51
        }
    }

    var stem: String {
        switch self {
        case .everything: "everything-50"
        case .programs: "programs-4C"
        case .combinations: "combinations-4D"
        case .drums: "drums-52"
        case .global: "global-51"
        }
    }

    init?(functionCode: UInt8) {
        guard let part = Self.allCases.first(where: { $0.functionCode == functionCode }) else { return nil }
        self = part
    }

    func request(globalChannel: UInt8) -> [UInt8] {
        switch self {
        case .everything: KorgSysEx.allDataDumpRequest(globalChannel: globalChannel)
        case .programs: KorgSysEx.allProgramDumpRequest(globalChannel: globalChannel)
        case .combinations: KorgSysEx.allCombinationDumpRequest(globalChannel: globalChannel)
        case .drums: KorgSysEx.drumsDumpRequest(globalChannel: globalChannel)
        case .global: KorgSysEx.globalDumpRequest(globalChannel: globalChannel)
        }
    }

    /// Checks `bytes` is a whole, correctly sized dump of this part and re-addresses it to `channel`, so a backup taken
    /// when the global channel was different still reaches the synth. Throws if it is not.
    func readdressed(_ bytes: [UInt8], to channel: UInt8) throws -> [UInt8] {
        switch self {
        case .everything:
            var dump = try AllDataDump(parsing: bytes)
            dump.globalChannel = channel
            return dump.encoded()
        case .programs:
            var dump = try ProgramDump(parsing: bytes)
            guard dump.hasExpectedLength else { throw SysExError.wrongDataLength(expected: ProgramDump.expectedLength, actual: dump.data.count) }
            dump.globalChannel = channel
            return dump.encoded()
        case .combinations:
            var dump = try AllCombinationsDump(parsing: bytes)
            dump.globalChannel = channel
            return dump.encoded()
        case .drums:
            var dump = try DrumsDump(parsing: bytes)
            dump.globalChannel = channel
            return dump.encoded()
        case .global:
            var dump = try GlobalDump(parsing: bytes)
            dump.globalChannel = channel
            return dump.encoded()
        }
    }
}

/// A backup file in the library.
public struct LibraryBackup: Identifiable, Equatable, Sendable {
    public var id: URL { url }
    public let url: URL
    public let part: LibraryPart
    public let date: Date
}

/// What a librarian operation did, in words for the message line.
public struct LibraryResult: Equatable, Sendable {
    public let succeeded: Bool
    public let text: String
    public var files: [URL] = []
}

/// Which memory a slot write goes to.
public enum SlotKind: Sendable {
    case program, combination

    public var part: LibraryPart { self == .program ? .programs : .combinations }
    public var mode: SynthMode { self == .program ? .program : .combination }
    public var size: Int { self == .program ? ProgramDump.programSize : AllCombinationsDump.combinationSize }
    public var count: Int { 200 }
    public var noun: String { self == .program ? "program" : "combination" }
}

/// Backs up, restores and rewrites the 01/W's stored programs, combinations, drum kits and global settings.
///
/// Every write first reads and saves what it replaces. Nothing here is called from the UI yet; the Library page comes next.
@MainActor
@Observable
public final class Librarian {
    public private(set) var isBusy = false
    public private(set) var step = ""
    /// Bytes of the reply now arriving, for a progress display while a long dump comes in.
    public private(set) var bytesReceived = 0
    /// The 200 programs and 200 combinations as editable banks, for the Library page.
    public private(set) var programs: SoundBank!
    public private(set) var combinations: SoundBank!

    @ObservationIgnored private let model: SynthModel
    @ObservationIgnored private let engine: SynthEngine
    public let folder: URL

    init(model: SynthModel, engine: SynthEngine, folder: URL) {
        self.model = model
        self.engine = engine
        self.folder = folder
        programs = SoundBank(kind: .program, librarian: self)
        combinations = SoundBank(kind: .combination, librarian: self)
    }

    /// Gives up waiting for the reply now arriving. The synth cannot be told to stop, so it keeps sending (and nothing
    /// else goes out until it finishes), but the app is no longer held up and what arrives is ignored.
    public func stopWaiting() async {
        await engine.abandonExchange()
    }

    /// Why nothing can start now, or nil.
    public var unavailableReason: String? {
        if isBusy { return "The library is busy." }
        if !model.canReadProgramData { return "Connect to the synth first, and wait for other transfers to finish." }
        return nil
    }

    // MARK: Backups

    /// The saved backups, newest first.
    public func backups() -> [LibraryBackup] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.compactMap { url -> LibraryBackup? in
            guard url.pathExtension == "syx",
                  let bytes = try? Data(contentsOf: url, options: .mappedIfSafe).prefix(5), bytes.count == 5,
                  let part = LibraryPart(functionCode: bytes[bytes.startIndex + 4]),
                  let date = Self.date(fromFileName: url.lastPathComponent) else { return nil }
            return LibraryBackup(url: url, part: part, date: date)
        }
        .sorted { $0.date > $1.date }
    }

    /// Reads each part from the synth and saves it as a timestamped file.
    public func backUp(_ parts: [LibraryPart]) async -> LibraryResult {
        if let reason = unavailableReason { return LibraryResult(succeeded: false, text: reason) }
        isBusy = true
        defer { isBusy = false; step = "" }
        return await backUpLocked(parts)
    }

    private func backUpLocked(_ parts: [LibraryPart]) async -> LibraryResult {
        var files: [URL] = []
        for part in parts {
            step = "Reading \(part.title) from the synth"
            switch await read(part) {
            case let .success(bytes):
                guard let url = save(bytes, part: part) else {
                    return LibraryResult(succeeded: false, text: "Could not save the \(part.title) backup to \(folder.path).", files: files)
                }
                files.append(url)
            case let .failure(problem):
                return LibraryResult(succeeded: false, text: "\(part.title): \(problem.text)", files: files)
            }
        }
        return LibraryResult(succeeded: true, text: "Backed up \(parts.map(\.title).joined(separator: ", ")).", files: files)
    }

    // MARK: Restore

    /// Sends a saved backup back to the synth. The same part is backed up first (and the restore refused if that fails),
    /// and read again afterwards to check the synth holds what was sent.
    public func restore(_ backup: LibraryBackup) async -> LibraryResult {
        if let reason = unavailableReason { return LibraryResult(succeeded: false, text: reason) }
        isBusy = true
        defer { isBusy = false; step = "" }
        guard let bytes = (try? Data(contentsOf: backup.url)).map([UInt8].init) else {
            return LibraryResult(succeeded: false, text: "Could not read \(backup.url.lastPathComponent).")
        }
        let channel = await engine.requestChannel
        let outgoing: [UInt8]
        do { outgoing = try backup.part.readdressed(bytes, to: channel) } catch {
            return LibraryResult(succeeded: false, text: "\(backup.url.lastPathComponent) is not a complete \(backup.part.title) dump, so nothing was sent.")
        }
        let safety = await backUpLocked([backup.part])
        guard safety.succeeded else {
            return LibraryResult(succeeded: false, text: "Nothing was sent, because the current \(backup.part.title) could not be backed up first. \(safety.text)")
        }
        step = "Sending \(backup.part.title) to the synth"
        switch await engine.sendDump(outgoing) {
        case .loaded: break
        case .rejected:
            return LibraryResult(succeeded: false, text: Self.refusal(for: backup.part), files: safety.files)
        case .formatError:
            return LibraryResult(succeeded: false, text: "The synth could not understand the \(backup.part.title) data.", files: safety.files)
        case .noReply, .notConnected:
            return LibraryResult(succeeded: false, text: "The synth did not confirm loading \(backup.part.title). Check it with a fresh backup before trusting it.", files: safety.files)
        }
        step = "Reading \(backup.part.title) back to check it"
        switch await read(backup.part) {
        case let .success(readBack):
            let same = (try? backup.part.readdressed(readBack, to: channel)) == outgoing
            return LibraryResult(succeeded: same,
                                 text: same ? "Restored \(backup.part.title), and read it back: identical."
                                            : "Restored \(backup.part.title), but what the synth holds now differs from the file.",
                                 files: safety.files)
        case let .failure(problem):
            return LibraryResult(succeeded: false, text: "The synth accepted \(backup.part.title), but it could not be read back to check: \(problem.text)", files: safety.files)
        }
    }

    // MARK: Slot writes

    /// Stores programs or combinations into their slots (`edits`: slot 0–199 → the 172 or 128 bytes to store). All of that
    /// memory is backed up first. The synth is switched to the matching mode, each slot is written and acknowledged
    /// (stopping at the first failure), the synth goes back to its mode, and the memory is read to check that exactly
    /// the edited slots changed.
    public func writeSlots(_ kind: SlotKind, _ edits: [Int: [UInt8]]) async -> LibraryResult {
        if let reason = unavailableReason { return LibraryResult(succeeded: false, text: reason) }
        guard !edits.isEmpty else { return LibraryResult(succeeded: true, text: "Nothing to write.") }
        guard edits.allSatisfy({ (0 ..< kind.count).contains($0.key) && $0.value.count == kind.size }) else {
            return LibraryResult(succeeded: false, text: "A \(kind.noun) to write has the wrong size or slot. Nothing was written.")
        }
        isBusy = true
        defer { isBusy = false; step = "" }

        step = "Backing up all \(kind.part.title.lowercased()) first"
        let safety = await backUpLocked([kind.part])
        guard safety.succeeded, let backupURL = safety.files.first, let before = (try? Data(contentsOf: backupURL)).map([UInt8].init) else {
            return LibraryResult(succeeded: false, text: "Nothing was written, because the \(kind.part.title.lowercased()) could not be backed up first. \(safety.text)")
        }
        let channel = await engine.requestChannel
        let origin = model.mode ?? .sequencer
        step = "Switching the synth to \(kind.mode.name) mode"
        guard await engine.switchMode(to: kind.mode) else {
            return LibraryResult(succeeded: false, text: "The synth did not accept the switch to \(kind.mode.name) mode. Nothing was written.", files: safety.files)
        }
        try? await Task.sleep(for: .milliseconds(300))

        var written: [Int] = []
        var failure: String?
        for slot in edits.keys.sorted() {
            step = "Writing \(kind.noun) \(Self.slotName(slot)) (\(written.count + 1) of \(edits.count))"
            let dump: [UInt8]
            let request: [UInt8]
            do {
                switch kind {
                case .program:
                    dump = ProgramParameterDump(globalChannel: channel, header: [], data: edits[slot]!).encoded()
                    request = try KorgSysEx.programWriteRequest(globalChannel: channel, index: slot)
                case .combination:
                    dump = CombinationDump(globalChannel: channel, header: [], data: edits[slot]!).encoded()
                    request = try KorgSysEx.combinationWriteRequest(globalChannel: channel, index: slot)
                }
            } catch {
                failure = "Slot \(Self.slotName(slot)) could not be addressed."
                break
            }
            let outcome = await engine.writeSlot(dump: dump, writeRequest: request)
            if outcome != .written {
                failure = "\(kind.noun.capitalized) \(Self.slotName(slot)) was not written: " + Self.explain(outcome)
                break
            }
            written.append(slot)
        }

        step = "Switching the synth back to \(origin.name) mode"
        let back = await engine.switchMode(to: origin)
        try? await Task.sleep(for: .milliseconds(300))

        step = "Reading \(kind.part.title.lowercased()) back to check them"
        var expected = before
        // Work out what the memory should hold: the backup's data with the written slots replaced.
        if let parsed = Self.unpackedData(kind.part, before) {
            var data = parsed
            for slot in written { data.replaceSubrange(slot * kind.size ..< (slot + 1) * kind.size, with: edits[slot]!) }
            expected = Self.repacked(kind.part, bytes: before, data: data) ?? before
        }
        var verdict: String
        switch await read(kind.part) {
        case let .success(readBack):
            verdict = (try? kind.part.readdressed(readBack, to: channel)) == (try? kind.part.readdressed(expected, to: channel))
                ? "Read back: exactly the written \(kind.noun)s changed."
                : "Read back: the synth's \(kind.part.title.lowercased()) are NOT what was expected. The backup is saved."
        case let .failure(problem):
            verdict = "Could not read back to check: \(problem.text)"
        }
        if !back { verdict += " The synth did not confirm the switch back to \(origin.name) mode." }
        let ok = failure == nil && verdict.hasPrefix("Read back: exactly") && back
        let head = failure ?? "Wrote \(written.count) \(kind.noun)\(written.count == 1 ? "" : "s")."
        return LibraryResult(succeeded: ok, text: "\(head) \(verdict) Backup: \(backupURL.lastPathComponent).", files: safety.files)
    }

    // MARK: Helpers

    struct ReadProblem: Error { let text: String }

    func read(_ part: LibraryPart) async -> Result<[UInt8], ReadProblem> {
        let watcher = Task { [engine] in
            while !Task.isCancelled {
                let received = await engine.receiveProgress()
                await MainActor.run { self.bytesReceived = received }
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
        defer { watcher.cancel(); bytesReceived = 0 }
        let channel = await engine.requestChannel
        let bytes: [UInt8]
        if part == .programs {
            switch await engine.readProgramData() {
            case let .updated(dump): bytes = dump.encoded()
            case .noReply: return .failure(ReadProblem(text: "the synth did not answer. Its sequencer must not be playing or recording."))
            case .synthError: return .failure(ReadProblem(text: "the synth refused the request."))
            case .notConnected: return .failure(ReadProblem(text: "not connected."))
            }
        } else {
            switch await engine.captureSysEx(request: part.request(globalChannel: channel), replyFunction: part.functionCode) {
            case let .captured(raw): bytes = raw
            case .noReply: return .failure(ReadProblem(text: "the synth did not answer. Its sequencer must not be playing or recording."))
            case .synthError: return .failure(ReadProblem(text: "the synth refused the request."))
            case .notConnected: return .failure(ReadProblem(text: "not connected."))
            }
        }
        do { _ = try part.readdressed(bytes, to: channel) } catch {
            return .failure(ReadProblem(text: "the synth sent \(part.title.lowercased()) data of an unexpected size."))
        }
        return .success(bytes)
    }

    private static func unpackedData(_ part: LibraryPart, _ bytes: [UInt8]) -> [UInt8]? {
        switch part {
        case .programs: (try? ProgramDump(parsing: bytes))?.data
        case .combinations: (try? AllCombinationsDump(parsing: bytes))?.data
        default: nil
        }
    }

    private static func repacked(_ part: LibraryPart, bytes: [UInt8], data: [UInt8]) -> [UInt8]? {
        switch part {
        case .programs:
            guard var dump = try? ProgramDump(parsing: bytes) else { return nil }
            dump.data = data
            return dump.encoded()
        case .combinations:
            guard var dump = try? AllCombinationsDump(parsing: bytes) else { return nil }
            dump.data = data
            return dump.encoded()
        default: return nil
        }
    }

    /// "A00"–"A99", "B00"–"B99".
    public nonisolated static func slotName(_ index: Int) -> String {
        String(format: "%@%02d", index < 100 ? "A" : "B", index % 100)
    }

    private static func refusal(for part: LibraryPart) -> String {
        "The synth refused the \(part.title) data. Memory protect is probably on: turn it off on the synth's Global page (Protect), then try again."
    }

    private static func explain(_ outcome: SlotWriteOutcome) -> String {
        switch outcome {
        case .written: "written."
        case .dumpRejected: "the synth refused the data. Memory protect is probably on (Global page, Protect)."
        case .writeError: "the synth reported a write error. Memory protect is probably on (Global page, Protect)."
        case .formatError: "the synth could not understand the message."
        case .noReply: "the synth did not answer."
        case .notConnected: "not connected."
        }
    }

    private static let stampFormat: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter
    }()

    private static func date(fromFileName name: String) -> Date? {
        stampFormat.date(from: String(name.prefix(15)))
    }

    private func save(_ bytes: [UInt8], part: LibraryPart) -> URL? {
        var url = folder.appendingPathComponent("\(Self.stampFormat.string(from: Date()))-\(part.stem).syx")
        var attempt = 1
        while FileManager.default.fileExists(atPath: url.path) {
            attempt += 1
            url = folder.appendingPathComponent("\(Self.stampFormat.string(from: Date()))-\(part.stem)-\(attempt).syx")
        }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(bytes).write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }
}

extension Librarian {
    /// Runs `body` with the library marked busy (so nothing else starts), for the banks' own reads.
    func exclusively<T>(_ step: String, _ body: () async -> T) async -> T {
        isBusy = true
        self.step = step
        defer { isBusy = false; self.step = "" }
        return await body()
    }

    /// The program names just read from the synth become the Mixer's program names.
    func adoptProgramNames(_ names: [String]) {
        model.programNames = names
        try? model.programCache.save(ProgramCatalogue(names: names))
    }
}
