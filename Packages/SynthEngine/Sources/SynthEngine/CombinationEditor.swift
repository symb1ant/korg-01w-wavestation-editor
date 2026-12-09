// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Korg01WProtocol
import MIDITransport
import Observation

/// The Combination page's working copy of one combination, edited live in the synth's Combination mode.
///
/// Opening switches the synth to Combination mode, selects the slot (bank select and Combination Change on the Global channel) and reads
/// the edit buffer (`19` → `49`). Every edit sends the whole combination as a `49` dump (about 150 bytes, about 50 ms on a DIN cable), the
/// latest one only, so the sound follows the control. Write stores the edit buffer into a slot (`1A`) after saving what the slot
/// held. Closing leaves the synth in its mode (the window switches it to Sequencer for the song pages). **Unverified on the hardware:** that a `49` into Combination mode changes the
/// sound at once, and that a panel edit transmits anything.
@MainActor
@Observable
public final class CombinationEditor {
    public enum Phase: Equatable, Sendable {
        case closed
        case opening
        case open
    }

    public private(set) var phase = Phase.closed
    /// The slot (0–99 bank A, 100–199 bank B) being edited, or nil when the synth's combination was changed on its panel and the number is not known.
    public private(set) var slot: Int?
    /// The combination as edited, 128 bytes (empty until opened).
    public private(set) var combination: [UInt8] = []
    public private(set) var message = ""

    @ObservationIgnored private var loaded: [UInt8] = []
    @ObservationIgnored private var origin: SynthMode = .sequencer
    @ObservationIgnored private var sendTask: Task<Void, Never>?
    @ObservationIgnored private var sentOnce = false
    @ObservationIgnored private let model: SynthModel
    @ObservationIgnored private let engine: SynthEngine
    @ObservationIgnored private let folder: URL

    init(model: SynthModel, engine: SynthEngine, folder: URL) {
        self.model = model
        self.engine = engine
        self.folder = folder
    }

    /// A slot another page asked for (the Library's "Edit"): the next `open()` without a slot opens it instead of the one the synth is on.
    @ObservationIgnored private var requestedSlot: Int?
    public func requestOpen(slot: Int) { requestedSlot = slot }

    public var isOpen: Bool { phase == .open }
    /// Whether the working copy differs from the combination as it was read or last written.
    public var isDirty: Bool { isOpen && combination != loaded }

    /// The combination's name (the first 10 bytes), as typed, trailing spaces removed.
    public var name: String { combination.count == CombinationParameterCatalog.size ? KorgText.publicName(combination) : "" }

    public var unavailableReason: String? {
        if phase == .opening { return "The combination is being opened." }
        if !model.canReadProgramData { return "Connect to the synth first, and wait for other transfers to finish." }
        if model.librarian.isBusy { return "The library is busy." }
        return nil
    }

    // MARK: Opening and closing

    /// Switches the synth to Combination mode, selects `slot` (or keeps the combination it is on if nil) and reads it.
    public func open(slot explicit: Int? = nil) async {
        if let reason = unavailableReason, phase != .open { message = reason; return }
        let requested = explicit ?? requestedSlot
        requestedSlot = nil
        let wasOpen = isOpen
        phase = .opening
        // Coming from the other editor's page: let it put the synth back first, so this one remembers the right mode.
        if model.programEditor.isOpen { await model.programEditor.close() }
        await model.pendingEditorClose?.value
        message = "Reading the combination from the synth."
        if !wasOpen {
            origin = await engine.currentMode() ?? model.mode ?? .sequencer
            guard await engine.switchMode(to: .combination) else {
                phase = .closed
                message = "The synth did not accept the switch to Combination mode."
                return
            }
            try? await Task.sleep(for: .milliseconds(300))
        }
        if let requested {
            let channel = Int(await engine.requestChannel)
            engine.submit(.program(channel: channel), ProgramSelect(dumpProgram: requested).messages(channel: channel),
                          startedAt: uptimeNanoseconds(), priority: .live)
            try? await Task.sleep(for: .milliseconds(250))
        }
        let request = KorgSysEx.combinationParameterDumpRequest(globalChannel: await engine.requestChannel)
        switch await engine.captureSysEx(request: request, replyFunction: 0x49) {
        case let .captured(bytes):
            guard let dump = try? CombinationDump(parsing: bytes) else {
                fail(wasOpen, "The synth sent a combination of an unexpected size.")
                return
            }
            combination = dump.data
            loaded = dump.data
            slot = requested ?? identify(dump.data)
            phase = .open
            message = "Editing changes the sound at once. Write stores it."
            loadBankInBackground()
        case .noReply:
            fail(wasOpen, "The synth did not answer. Its sequencer must not be playing or recording.")
        case .synthError:
            fail(wasOpen, "The synth refused the request.")
        case .notConnected:
            fail(wasOpen, "Not connected to a 01/W FD.")
        }
    }

    // MARK: The bank, read in the background

    @ObservationIgnored private var bankTask: Task<Void, Never>?
    /// True while all 200 combinations are being read in the background.
    public private(set) var isReadingBank = false

    /// Why Write To… is not available now, or nil. A write saves the old slot first, which needs the combinations to have been read.
    public var writeUnavailableReason: String? {
        if isReadingBank { return "Reading all the combinations from the synth. Write To… is available when that finishes." }
        if model.librarian.isBusy { return "The library is busy." }
        return nil
    }

    /// Reads all 200 combinations while the editor is already open: for the names in the lists and for the copy of a slot that is kept before
    /// it is replaced. The synth answers one thing at a time, so edits made meanwhile are sent when the read has finished.
    private func loadBankInBackground() {
        guard bankTask == nil, !model.librarian.combinations.isEditable else {
            if slot == nil { slot = identify(combination) }
            return
        }
        message = "Editing changes the sound at once. Reading the names of all the combinations in the background; edits are heard when it finishes."
        isReadingBank = true
        bankTask = Task { [weak self] in
            guard let self else { return }
            await model.librarian.combinations.loadFromSynth()
            bankTask = nil
            isReadingBank = false
            guard isOpen else { return }
            if slot == nil { slot = identify(combination) }
            if message.hasPrefix("Editing changes the sound at once. Reading") { message = "Editing changes the sound at once. Write stores it." }
        }
    }

    /// Waits for the background read, or reads the combinations now if there was none: the old slot must be known to be saved before a write.
    private func ensureBankLoaded(for target: Int) async {
        if let bankTask { await bankTask.value }
        if !model.librarian.combinations.isEditable {
            message = "Saving a copy of what \(Librarian.slotName(target)) holds first: reading the combinations from the synth."
            await model.librarian.combinations.loadFromSynth()
        }
    }

    private func fail(_ wasOpen: Bool, _ text: String) {
        phase = wasOpen ? .open : .closed
        message = text
        if !wasOpen { Task { _ = await engine.switchMode(to: origin) } }
    }

    /// Stops editing: unwritten edits are dropped (the page asks first) and the synth's edit buffer is put back. The synth's mode is not
    /// changed here.
    public func close() async {
        guard phase != .closed else { return }
        sendTask?.cancel()
        sendTask = nil
        // The edits were sent live, so the synth's edit buffer holds them. Discarded or not written, they must not stay there:
        // put the combination back as it was read (or last written) before the synth leaves this mode.
        if phase == .open, combination != loaded, !loaded.isEmpty {
            let bytes = CombinationDump(globalChannel: await engine.requestChannel, header: [], data: loaded).encoded()
            _ = await engine.sendDump(bytes, loadTime: .seconds(3))
        }
        phase = .closed
        combination = []
        loaded = []
        slot = nil
        // The synth is left in whatever mode it is in: the window decides (the song pages switch it to Sequencer; the others leave it).
        message = ""
    }

    // MARK: Editing

    public func value(of parameter: ProgramParameter) -> Int { parameter.value(in: combination) }

    /// Changes one field and sends the combination to the synth.
    public func set(_ parameter: ProgramParameter, to value: Int) {
        guard isOpen, combination.count == CombinationParameterCatalog.size else { return }
        let before = combination
        parameter.encode(value, into: &combination)
        if combination != before { scheduleSend() }
    }

    /// Renames the combination to at most 10 printable ASCII characters (the rest is dropped) and sends it.
    @discardableResult
    public func rename(to text: String) -> String {
        guard isOpen else { return name }
        let cleaned = String(text.unicodeScalars.filter { (0x20 ... 0x7E).contains($0.value) }.prefix(10).map(Character.init))
        let padded = Array(cleaned.utf8) + Array(repeating: UInt8(0x20), count: 10 - cleaned.utf8.count)
        guard Array(combination[0 ..< 10]) != padded else { return cleaned }
        combination.replaceSubrange(0 ..< 10, with: padded)
        scheduleSend()
        return cleaned
    }

    /// Sends the newest combination, one at a time: edits that arrive while a send is waiting for its acknowledgement are folded
    /// into the next one, so a fast knob never builds a queue.
    fileprivate func scheduleSend() {
        guard sendTask == nil else { return }
        sendTask = Task { [weak self] in
            var lastSent: [UInt8] = []
            while let self, !Task.isCancelled {
                let snapshot = combination
                if snapshot == lastSent { break }
                lastSent = snapshot
                let bytes = CombinationDump(globalChannel: await engine.requestChannel, header: [], data: snapshot).encoded()
                let outcome = await engine.sendDump(bytes, loadTime: .seconds(3))
                if outcome != .loaded {
                    message = outcome == .rejected ? "The synth refused the edit (memory protect, or not in Combination mode)." : "The synth did not confirm the edit."
                } else if message.hasPrefix("The synth") {
                    message = ""
                }
            }
            self?.sendTask = nil
            if let self, !Task.isCancelled, combination != lastSent { scheduleSend() }
        }
    }

    /// The value `parameter` goes back to when reset.
    public func defaultValue(of parameter: ProgramParameter) -> Int { CombinationParameterCatalog.defaultValue(of: parameter) }

    /// Sets one field to its default and sends the combination.
    public func reset(_ parameter: ProgramParameter) { set(parameter, to: defaultValue(of: parameter)) }

    /// Sets every field to its default (the name and anything not modelled stay as they are; the effects go off) and sends the combination. Revert undoes it.
    public func initialize() {
        guard isOpen else { return }
        var bytes = CombinationParameterCatalog.initialized(combination)
        if let off = try? EffectSettings.factoryDefault.encoded() { bytes.replaceSubrange(CombinationParameterCatalog.effectRange, with: off) }
        guard bytes != combination else { return }
        combination = bytes
        message = "Initialized. Revert puts it back as it was."
        scheduleSend()
    }

    /// Puts the combination back as it was read (or last written), and sends it.
    public func revert() {
        guard isOpen, combination != loaded else { return }
        combination = loaded
        message = "Reverted."
        scheduleSend()
    }

    // MARK: Writing

    /// Stores the edit buffer in `target` (0–199). What the slot holds now is saved to the library first (`<date>-combination-A07-before.syx`,
    /// a single combination that can be imported back), and the write is acknowledged (`21`) or refused (`22`).
    public func write(to target: Int) async -> LibraryResult {
        guard isOpen, (0 ..< 200).contains(target) else { return LibraryResult(succeeded: false, text: "Nothing to write.") }
        sendTask?.cancel()
        sendTask = nil
        let channel = await engine.requestChannel
        // The old slot is saved first, so the bank must be what the synth holds: read it now if it was not (or is only a backup file).
        await ensureBankLoaded(for: target)
        let before = model.librarian.combinations.isEditable ? model.librarian.combinations.slots[safe: target] : nil
        var savedNote = ""
        if let before {
            let file = CombinationDump(globalChannel: channel, header: [], data: before).encoded()
            let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "")
            let url = folder.appendingPathComponent("\(stamp)-combination-\(Librarian.slotName(target))-before.syx")
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if (try? Data(file).write(to: url, options: .atomic)) != nil { savedNote = " The old \(Librarian.slotName(target)) is saved as \(url.lastPathComponent)." }
            else { return LibraryResult(succeeded: false, text: "Nothing was written, because the old \(Librarian.slotName(target)) could not be saved first.") }
        } else {
            return LibraryResult(succeeded: false, text: "Nothing was written, because what \(Librarian.slotName(target)) holds could not be read from the synth to save it first. \(model.librarian.combinations.message)")
        }
        let bytes = CombinationDump(globalChannel: channel, header: [], data: combination).encoded()
        guard let request = try? KorgSysEx.combinationWriteRequest(globalChannel: channel, index: target) else {
            return LibraryResult(succeeded: false, text: "Slot \(target) cannot be addressed.")
        }
        let outcome = await engine.writeSlot(dump: bytes, writeRequest: request)
        guard outcome == .written else {
            let text: String
            switch outcome {
            case .dumpRejected, .writeError: text = "The synth refused the write. Memory protect is probably on (Global page, Protect). Nothing was changed.\(savedNote)"
            case .formatError: text = "The synth could not understand the write."
            default: text = "The synth did not confirm the write. Check the slot before trusting it.\(savedNote)"
            }
            message = text
            return LibraryResult(succeeded: false, text: text)
        }
        loaded = combination
        slot = target
        if model.librarian.combinations.isEditable { model.librarian.combinations.noteWritten(target, combination) }
        message = "Written to \(Librarian.slotName(target)).\(savedNote)"
        return LibraryResult(succeeded: true, text: message)
    }

    /// Which slot holds exactly these bytes, if the combinations have been read (Library ▸ Sounds); failing that, the one slot with this name
    /// in the combination names read. The edit buffer itself carries no number.
    func identify(_ data: [UInt8]) -> Int? {
        let bank: SoundBank = model.librarian.combinations
        if bank.isLoaded, let exact = bank.slots.firstIndex(of: data) { return exact }
        guard bank.isLoaded else { return nil }
        let matches = (0 ..< 200).filter { bank.name($0) == KorgText.publicName(data) }
        return matches.count == 1 ? matches[0] : nil
    }

    // MARK: Panel echo

    /// A combination the synth sent by itself (the combination was changed on its panel): show it.
    func panelChanged(_ bytes: [UInt8]) {
        guard isOpen, let dump = try? CombinationDump(parsing: bytes) else { return }
        combination = dump.data
        loaded = dump.data
        slot = identify(dump.data)
        message = "The combination was changed on the synth."
    }
}

// MARK: Effects

/// The combination's own effect settings, bytes 11–39 (the song's 29-byte layout, **unverified** against the synth; every real
/// combination in a capture of the developer's synth decodes and re-encodes to the same bytes).
extension CombinationEditor: EffectsEditing {
    public var effects: EffectSettings {
        combination.count == CombinationParameterCatalog.size
            ? EffectSettings(decoding: Array(combination[CombinationParameterCatalog.effectRange])) : .factoryDefault
    }

    public var storedEffects: EffectSettings? {
        loaded.count == CombinationParameterCatalog.size
            ? EffectSettings(decoding: Array(loaded[CombinationParameterCatalog.effectRange])) : nil
    }

    public var fxSendOffNote: String { "" }

    public func editEffects(_ name: String, coalescing key: String?, _ change: (inout EffectSettings) -> Void) {
        guard isOpen else { return }
        var settings = effects
        change(&settings)
        guard let bytes = try? settings.encoded(), Array(combination[CombinationParameterCatalog.effectRange]) != bytes else { return }
        combination.replaceSubrange(CombinationParameterCatalog.effectRange, with: bytes)
        scheduleSend()
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

#if DEBUG
extension CombinationEditor {
    /// Opens the editor on `bytes` without touching MIDI, for screenshots and previews.
    public func installPreview(_ bytes: [UInt8], slot: Int?) {
        combination = bytes
        loaded = bytes
        self.slot = slot
        phase = .open
        message = "Editing changes the sound at once. Write stores it."
    }
}
#endif
