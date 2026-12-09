// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Korg01WProtocol
import MIDITransport
import Observation

/// The Program page's working copy of one program, edited live in the synth's Program mode.
///
/// Opening switches the synth to Program mode, selects the slot (bank select and Program Change on the Global channel) and reads
/// the edit buffer (`10` → `40`). Every edit sends the whole program as a `40` dump (203 bytes, about 65 ms on a DIN cable), the
/// latest one only, so the sound follows the control. Write stores the edit buffer into a slot (`11`) after saving what the slot
/// held. Closing leaves the synth in its mode (the window switches it to Sequencer for the song pages). **Unverified on the hardware:** that a `40` into Program mode changes the
/// sound at once, and that a panel edit transmits anything.
@MainActor
@Observable
public final class ProgramEditor {
    public enum Phase: Equatable, Sendable {
        case closed
        case opening
        case open
    }

    public private(set) var phase = Phase.closed
    /// The slot (0–99 bank A, 100–199 bank B) being edited, or nil when the synth's program was changed on its panel and the number is not known.
    public private(set) var slot: Int?
    /// The program as edited, 172 bytes (empty until opened).
    public private(set) var program: [UInt8] = []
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
    /// Whether the working copy differs from the program as it was read or last written.
    public var isDirty: Bool { isOpen && program != loaded }

    /// The program's name (the first 10 bytes), as typed, trailing spaces removed.
    public var name: String { program.count == ProgramParameterCatalog.size ? KorgText.publicName(program) : "" }

    public var unavailableReason: String? {
        if phase == .opening { return "The program is being opened." }
        if !model.canReadProgramData { return "Connect to the synth first, and wait for other transfers to finish." }
        if model.librarian.isBusy { return "The library is busy." }
        return nil
    }

    // MARK: Opening and closing

    /// Switches the synth to Program mode, selects `slot` (or keeps the program it is on if nil) and reads it.
    public func open(slot explicit: Int? = nil) async {
        if let reason = unavailableReason, phase != .open { message = reason; return }
        let requested = explicit ?? requestedSlot
        requestedSlot = nil
        let wasOpen = isOpen
        phase = .opening
        // Coming from the other editor's page: let it put the synth back first, so this one remembers the right mode.
        if model.combinationEditor.isOpen { await model.combinationEditor.close() }
        await model.pendingEditorClose?.value
        message = "Reading the program from the synth."
        if !wasOpen {
            origin = await engine.currentMode() ?? model.mode ?? .sequencer
            guard await engine.switchMode(to: .program) else {
                phase = .closed
                message = "The synth did not accept the switch to Program mode."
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
        let request = KorgSysEx.programParameterDumpRequest(globalChannel: await engine.requestChannel)
        switch await engine.captureSysEx(request: request, replyFunction: 0x40) {
        case let .captured(bytes):
            guard let dump = try? ProgramParameterDump(parsing: bytes) else {
                fail(wasOpen, "The synth sent a program of an unexpected size.")
                return
            }
            program = dump.data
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
    /// True while all 200 programs are being read in the background.
    public private(set) var isReadingBank = false

    /// Why Write To… is not available now, or nil. A write saves the old slot first, which needs the programs to have been read.
    public var writeUnavailableReason: String? {
        if isReadingBank { return "Reading all the programs from the synth. Write To… is available when that finishes." }
        if model.librarian.isBusy { return "The library is busy." }
        return nil
    }

    /// Reads all 200 programs while the editor is already open: for the names in the lists and for the copy of a slot that is kept before
    /// it is replaced. The synth answers one thing at a time, so edits made meanwhile are sent when the read has finished.
    private func loadBankInBackground() {
        guard bankTask == nil, !model.librarian.programs.isEditable else {
            if slot == nil { slot = identify(program) }
            return
        }
        message = "Editing changes the sound at once. Reading the names of all the programs in the background; edits are heard when it finishes."
        isReadingBank = true
        bankTask = Task { [weak self] in
            guard let self else { return }
            await model.librarian.programs.loadFromSynth()
            bankTask = nil
            isReadingBank = false
            guard isOpen else { return }
            if slot == nil { slot = identify(program) }
            if message.hasPrefix("Editing changes the sound at once. Reading") { message = "Editing changes the sound at once. Write stores it." }
        }
    }

    /// Waits for the background read, or reads the programs now if there was none: the old slot must be known to be saved before a write.
    private func ensureBankLoaded(for target: Int) async {
        if let bankTask { await bankTask.value }
        if !model.librarian.programs.isEditable {
            message = "Saving a copy of what \(Librarian.slotName(target)) holds first: reading the programs from the synth."
            await model.librarian.programs.loadFromSynth()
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
        // put the program back as it was read (or last written) before the synth leaves this mode.
        if phase == .open, program != loaded, !loaded.isEmpty {
            let bytes = ProgramParameterDump(globalChannel: await engine.requestChannel, header: [], data: loaded).encoded()
            _ = await engine.sendDump(bytes, loadTime: .seconds(3))
        }
        phase = .closed
        program = []
        loaded = []
        slot = nil
        // The synth is left in whatever mode it is in: the window decides (the song pages switch it to Sequencer; the others leave it).
        message = ""
    }

    // MARK: Editing

    public func value(of parameter: ProgramParameter) -> Int { parameter.value(in: program) }

    /// Changes one field and sends the program to the synth.
    public func set(_ parameter: ProgramParameter, to value: Int) {
        guard isOpen, program.count == ProgramParameterCatalog.size else { return }
        let before = program
        parameter.encode(value, into: &program)
        if program != before { scheduleSend() }
    }

    /// Renames the program to at most 10 printable ASCII characters (the rest is dropped) and sends it.
    @discardableResult
    public func rename(to text: String) -> String {
        guard isOpen else { return name }
        let cleaned = String(text.unicodeScalars.filter { (0x20 ... 0x7E).contains($0.value) }.prefix(10).map(Character.init))
        let padded = Array(cleaned.utf8) + Array(repeating: UInt8(0x20), count: 10 - cleaned.utf8.count)
        guard Array(program[0 ..< 10]) != padded else { return cleaned }
        program.replaceSubrange(0 ..< 10, with: padded)
        scheduleSend()
        return cleaned
    }

    /// Sends the newest program, one at a time: edits that arrive while a send is waiting for its acknowledgement are folded
    /// into the next one, so a fast knob never builds a queue.
    fileprivate func scheduleSend() {
        guard sendTask == nil else { return }
        sendTask = Task { [weak self] in
            var lastSent: [UInt8] = []
            while let self, !Task.isCancelled {
                let snapshot = program
                if snapshot == lastSent { break }
                lastSent = snapshot
                let bytes = ProgramParameterDump(globalChannel: await engine.requestChannel, header: [], data: snapshot).encoded()
                let outcome = await engine.sendDump(bytes, loadTime: .seconds(3))
                if outcome != .loaded {
                    message = outcome == .rejected ? "The synth refused the edit (memory protect, or not in Program mode)." : "The synth did not confirm the edit."
                } else if message.hasPrefix("The synth") {
                    message = ""
                }
            }
            self?.sendTask = nil
            if let self, !Task.isCancelled, program != lastSent { scheduleSend() }
        }
    }

    /// The value `parameter` goes back to when reset.
    public func defaultValue(of parameter: ProgramParameter) -> Int { ProgramParameterCatalog.defaultValue(of: parameter) }

    /// Sets one field to its default and sends the program.
    public func reset(_ parameter: ProgramParameter) { set(parameter, to: defaultValue(of: parameter)) }

    /// Sets every field to its default (the name and anything not modelled stay as they are; the effects go off) and sends the program. Revert undoes it.
    public func initialize() {
        guard isOpen else { return }
        var bytes = ProgramParameterCatalog.initialized(program)
        if let off = try? EffectSettings.factoryDefault.encoded() { bytes.replaceSubrange(ProgramParameterCatalog.effectRange, with: off) }
        guard bytes != program else { return }
        program = bytes
        message = "Initialized. Revert puts it back as it was."
        scheduleSend()
    }

    /// Puts the program back as it was read (or last written), and sends it.
    public func revert() {
        guard isOpen, program != loaded else { return }
        program = loaded
        message = "Reverted."
        scheduleSend()
    }

    // MARK: Writing

    /// Stores the edit buffer in `target` (0–199). What the slot holds now is saved to the library first (`<date>-program-A07-before.syx`,
    /// a single program that can be imported back), and the write is acknowledged (`21`) or refused (`22`).
    public func write(to target: Int) async -> LibraryResult {
        guard isOpen, (0 ..< 200).contains(target) else { return LibraryResult(succeeded: false, text: "Nothing to write.") }
        sendTask?.cancel()
        sendTask = nil
        let channel = await engine.requestChannel
        // The old slot is saved first, so the bank must be what the synth holds: read it now if it was not (or is only a backup file).
        await ensureBankLoaded(for: target)
        let before = model.librarian.programs.isEditable ? model.librarian.programs.slots[safe: target] : nil
        var savedNote = ""
        if let before {
            let file = ProgramParameterDump(globalChannel: channel, header: [], data: before).encoded()
            let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "")
            let url = folder.appendingPathComponent("\(stamp)-program-\(Librarian.slotName(target))-before.syx")
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if (try? Data(file).write(to: url, options: .atomic)) != nil { savedNote = " The old \(Librarian.slotName(target)) is saved as \(url.lastPathComponent)." }
            else { return LibraryResult(succeeded: false, text: "Nothing was written, because the old \(Librarian.slotName(target)) could not be saved first.") }
        } else {
            return LibraryResult(succeeded: false, text: "Nothing was written, because what \(Librarian.slotName(target)) holds could not be read from the synth to save it first. \(model.librarian.programs.message)")
        }
        let bytes = ProgramParameterDump(globalChannel: channel, header: [], data: program).encoded()
        guard let request = try? KorgSysEx.programWriteRequest(globalChannel: channel, index: target) else {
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
        loaded = program
        slot = target
        if model.librarian.programs.isEditable { model.librarian.programs.noteWritten(target, program) }
        message = "Written to \(Librarian.slotName(target)).\(savedNote)"
        return LibraryResult(succeeded: true, text: message)
    }

    /// Which slot holds exactly these bytes, if the programs have been read (Library ▸ Sounds); failing that, the one slot with this name
    /// in the program names the Mixer knows. The edit buffer itself carries no number.
    func identify(_ data: [UInt8]) -> Int? {
        let bank: SoundBank = model.librarian.programs
        if bank.isLoaded, let exact = bank.slots.firstIndex(of: data) { return exact }
        let matches = (0 ..< 200).filter { model.programName($0) == KorgText.publicName(data) }
        return matches.count == 1 ? matches[0] : nil
    }

    // MARK: Parameter Change test (developer)

    /// Sends VDF 1 Cutoff as Parameter Change (`41`, page 2 stage 0 position 0) while a note is held: 99, 10, 60, then the value
    /// the program had, two seconds apart, each acknowledged or not. Only the synth's edit buffer changes, not this working copy.
    /// It settles whether `41` is heard at once without reloading the whole program (`40`), which cuts a held note.
    public func testCutoffSweep() async -> String {
        guard isOpen, let cutoff = ProgramParameterCatalog.parameter(offset: 50),
              let address = ProgramParameterCatalog.address(of: cutoff) else { return "Open the Program page's editor first." }
        sendTask?.cancel()
        sendTask = nil
        let channel = await engine.requestChannel
        let original = cutoff.value(in: program)
        var report: [String] = []
        for value in [99, 10, 60, original] {
            message = "Test: VDF 1 Cutoff \(value). Listen to the held note."
            let outcome = await engine.sendDump(ParameterChange(address: address, value: value).encoded(globalChannel: channel), loadTime: .seconds(2))
            report.append("\(value): \(outcome == .loaded ? "acknowledged" : "\(outcome)")")
            try? await Task.sleep(for: .seconds(2))
        }
        message = "Test done (" + report.joined(separator: ", ") + ")."
        return message
    }

    // MARK: Panel echo

    /// A program the synth sent by itself (the program was changed on its panel): show it.
    func panelChanged(_ bytes: [UInt8]) {
        guard isOpen, let dump = try? ProgramParameterDump(parsing: bytes) else { return }
        program = dump.data
        loaded = dump.data
        slot = identify(dump.data)
        message = "The program was changed on the synth."
    }
}

// MARK: Effects

/// The program's own effect settings, bytes 143–171 (the song's 29-byte layout, **unverified** against the synth; every real
/// program in `Fixtures/program-data.syx` decodes and re-encodes to the same bytes).
extension ProgramEditor: EffectsEditing {
    public var effects: EffectSettings {
        program.count == ProgramParameterCatalog.size
            ? EffectSettings(decoding: Array(program[ProgramParameterCatalog.effectRange])) : .factoryDefault
    }

    public var storedEffects: EffectSettings? {
        loaded.count == ProgramParameterCatalog.size ? EffectSettings(decoding: Array(loaded[ProgramParameterCatalog.effectRange])) : nil
    }

    public var fxSendOffNote: String { "" }

    public func editEffects(_ name: String, coalescing key: String?, _ change: (inout EffectSettings) -> Void) {
        guard isOpen else { return }
        var settings = effects
        change(&settings)
        guard let bytes = try? settings.encoded(), Array(program[ProgramParameterCatalog.effectRange]) != bytes else { return }
        program.replaceSubrange(ProgramParameterCatalog.effectRange, with: bytes)
        scheduleSend()
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

#if DEBUG
extension ProgramEditor {
    /// Opens the editor on `bytes` without touching MIDI, for screenshots and previews.
    public func installPreview(_ bytes: [UInt8], slot: Int?) {
        program = bytes
        loaded = bytes
        self.slot = slot
        phase = .open
        message = "Editing changes the sound at once. Write stores it."
    }
}
#endif
