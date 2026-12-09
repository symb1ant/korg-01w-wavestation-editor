// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Korg01WProtocol
import Observation

/// One dump the developer can capture from the 01/W through the Developer menu, each saved as a `.syx` file to become a
/// test fixture. The synth's screen is not usable on the developer's unit, so the app does everything, mode changes
/// included. Order matters.
public enum CaptureKind: String, CaseIterable, Identifiable, Sendable {
    /// In the order to run them: the full backup first, the ones that change the synth's mode last.
    case allData, global, drums, allCombinations, programEditBuffer, combinationEditBuffer

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .global: "Global Data (0E → 51)"
        case .drums: "Drums Data (0D → 52)"
        case .allCombinations: "All Combinations (1D → 4D)"
        case .allData: "All Data (0F → 50)"
        case .programEditBuffer: "Program in Edit Buffer (10 → 40)"
        case .combinationEditBuffer: "Combination in Edit Buffer (19 → 49)"
        }
    }

    /// Part of the file name (`<date>-<stem>.syx`).
    var stem: String {
        switch self {
        case .global: "global-51"
        case .drums: "drums-52"
        case .allCombinations: "all-combinations-4D"
        case .allData: "all-data-50"
        case .programEditBuffer: "program-edit-buffer-40"
        case .combinationEditBuffer: "combination-edit-buffer-49"
        }
    }

    var replyFunction: UInt8 {
        switch self {
        case .global: 0x51
        case .drums: 0x52
        case .allCombinations: 0x4D
        case .allData: 0x50
        case .programEditBuffer: 0x40
        case .combinationEditBuffer: 0x49
        }
    }

    /// The mode the synth must be in for it to answer, or nil if it answers in any mode (manual p. 201).
    var requiredMode: SynthMode? {
        switch self {
        case .programEditBuffer: .program
        case .combinationEditBuffer: .combination
        default: nil
        }
    }

    /// What the developer should expect, shown in the capture log.
    public var expectation: String {
        switch self {
        case .global: "about 1 s; 24 bytes of data"
        case .drums: "about 1 s; 1,680 bytes of data"
        case .allCombinations: "about 10 s; 25,600 bytes of data"
        case .allData: "25 to 95 s; the progress bar moves the whole time"
        case .programEditBuffer: "about 2 s; 172 bytes of data; the synth goes to Program mode and back"
        case .combinationEditBuffer: "about 2 s; 128 bytes of data; the synth goes to Combination mode and back"
        }
    }

    /// The unpacked size the manual gives, and how many header bytes sit between the function code and the packed data.
    /// `nil` for All Data, whose layout has a size field.
    var expectedLayout: (header: Int, size: Int)? {
        switch self {
        case .global: (1, 21)
        case .drums: (1, 1_680)
        case .allCombinations: (1, 25_600)
        case .programEditBuffer: (0, 172)
        case .combinationEditBuffer: (0, 128)
        case .allData: nil
        }
    }

    func request(globalChannel: UInt8) -> [UInt8] {
        switch self {
        case .global: KorgSysEx.globalDumpRequest(globalChannel: globalChannel)
        case .drums: KorgSysEx.drumsDumpRequest(globalChannel: globalChannel)
        case .allCombinations: KorgSysEx.allCombinationDumpRequest(globalChannel: globalChannel)
        case .allData: KorgSysEx.allDataDumpRequest(globalChannel: globalChannel)
        case .programEditBuffer: KorgSysEx.programParameterDumpRequest(globalChannel: globalChannel)
        case .combinationEditBuffer: KorgSysEx.combinationParameterDumpRequest(globalChannel: globalChannel)
        }
    }
}

/// One line of the capture log.
public struct CaptureLogEntry: Identifiable, Equatable, Sendable {
    public let id = UUID()
    public let date = Date()
    public let title: String
    public let succeeded: Bool
    public let text: String
    public let file: URL?
}

/// Runs the Developer menu's captures and keeps a log of what each produced. Captures take turns.
@MainActor
@Observable
public final class CaptureRunner {
    public private(set) var log: [CaptureLogEntry] = []
    /// What is running now (nil when idle) and how it is going.
    public private(set) var runningTitle: String?
    public private(set) var step = ""
    public private(set) var bytesReceived = 0

    @ObservationIgnored private let model: SynthModel
    @ObservationIgnored private let engine: SynthEngine
    public let folder: URL

    init(model: SynthModel, engine: SynthEngine, folder: URL) {
        self.model = model
        self.engine = engine
        self.folder = folder
    }

    public var isRunning: Bool { runningTitle != nil }

    /// Why a capture cannot start now, or nil.
    public var unavailableReason: String? {
        if isRunning { return "A capture is running." }
        if !model.canReadProgramData { return "Connect to the synth first, and wait for other transfers to finish." }
        return nil
    }

    /// Runs one capture. Safe to call only when `unavailableReason` is nil.
    public func run(_ kind: CaptureKind) async {
        guard unavailableReason == nil else { return }
        runningTitle = kind.title
        bytesReceived = 0
        let watcher = Task { [engine] in
            while !Task.isCancelled {
                let received = await engine.receiveProgress()
                await MainActor.run { self.bytesReceived = received }
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
        defer {
            watcher.cancel()
            runningTitle = nil
            step = ""
            bytesReceived = 0
        }

        guard let required = kind.requiredMode else {
            step = "Waiting for the synth to send \(kind.title)"
            let request = await kind.request(globalChannel: engine.requestChannel)
            await finish(kind, outcome: await engine.captureSysEx(request: request, replyFunction: kind.replyFunction), notes: [])
            return
        }
        await runInMode(kind, required)
    }

    /// Switches to `mode`, captures, switches back to where the synth was, and checks the song survived the trip. The
    /// song is read and saved first, so nothing is changed unless it can be put back.
    private func runInMode(_ kind: CaptureKind, _ mode: SynthMode) async {
        let origin = model.mode ?? .sequencer
        step = "Reading the song first, as a backup"
        guard case let .updated(before) = await engine.refreshFromSynth() else {
            record(kind, ok: false, text: "Stopped before changing mode: the song could not be read first. "
                + "Nothing was changed. The synth's sequencer must not be playing or recording.", file: nil)
            return
        }
        let backup = save(before.encoded(), name: "\(stamp())-song-before-\(kind.stem).syx")

        step = "Switching the synth to \(mode.name) mode"
        guard await engine.switchMode(to: mode) else {
            record(kind, ok: false, text: "The synth did not accept the switch to \(mode.name) mode, so nothing was captured. "
                + "Its mode was not changed as far as the app can tell.", file: nil)
            return
        }
        try? await Task.sleep(for: .milliseconds(300))
        step = "Waiting for the synth to send \(kind.title)"
        let request = await kind.request(globalChannel: engine.requestChannel)
        let outcome = await engine.captureSysEx(request: request, replyFunction: kind.replyFunction)

        step = "Switching the synth back to \(origin.name) mode"
        let back = await engine.switchMode(to: origin)
        var notes = back ? [] : ["The synth did NOT confirm the switch back to \(origin.name) mode."]
        step = "Reading the song again to compare"
        try? await Task.sleep(for: .milliseconds(300))
        switch await engine.refreshFromSynth() {
        case let .updated(after):
            notes.append(after == before
                ? "Song after the mode round trip: IDENTICAL to before."
                : "Song after the mode round trip: DIFFERS from before (\(after.differingOffsets(from: before).count) bytes). "
                    + "The copy from before is saved: \(backup?.lastPathComponent ?? "not saved").")
        default:
            notes.append("Song after the mode round trip: could not be read back.")
        }
        await finish(kind, outcome: outcome, notes: notes)
    }

    private func finish(_ kind: CaptureKind, outcome: RawCaptureOutcome, notes: [String]) async {
        switch outcome {
        case let .captured(bytes):
            let file = save(bytes, name: "\(stamp())-\(kind.stem).syx")
            var parts = ["\(bytes.count) bytes received, function \(String(format: "%02X", bytes.count > 4 ? bytes[4] : 0))."]
            parts.append(describeLayout(kind, bytes))
            record(kind, ok: file != nil, text: (parts + notes).joined(separator: " "), file: file)
        case .noReply:
            record(kind, ok: false, text: (["The synth did not answer. Its sequencer must not be playing or recording."] + notes)
                .joined(separator: " "), file: nil)
        case .synthError:
            record(kind, ok: false, text: (["The synth answered with an error (24 or 26), so this request is not accepted in that mode or form."]
                + notes).joined(separator: " "), file: nil)
        case .notConnected:
            record(kind, ok: false, text: "Not connected to a 01/W FD.", file: nil)
        }
    }

    /// Compares the reply's data size with the manual's, so a disagreement shows up in the log at once.
    private func describeLayout(_ kind: CaptureKind, _ bytes: [UInt8]) -> String {
        guard bytes.count >= 7 else { return "Too short to be a dump." }
        guard let layout = kind.expectedLayout else { return "Layout not checked (it starts with a size field)." }
        let start = 5 + layout.header
        guard bytes.count > start, let data = try? SevenBitPacking.unpack(Array(bytes[start ..< bytes.count - 1])) else {
            return "The data is not valid 7-bit packing, so the layout differs from the manual."
        }
        return data.count == layout.size
            ? "Data unpacks to \(data.count) bytes, as the manual says."
            : "Data unpacks to \(data.count) bytes; the manual says \(layout.size), so the layout differs from the manual."
    }

    private func record(_ kind: CaptureKind, ok: Bool, text: String, file: URL?) {
        log.insert(CaptureLogEntry(title: kind.title, succeeded: ok, text: text, file: file), at: 0)
    }

    private func stamp() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: Date())
    }

    private func save(_ bytes: [UInt8], name: String) -> URL? {
        let url = folder.appendingPathComponent(name)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(bytes).write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }
}
