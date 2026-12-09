// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Korg01WProtocol
import MIDITransport
import Observation

public enum ProgramNamesError: Error, Equatable, CustomStringConvertible {
    case unexpectedSize(Int)

    public var description: String {
        switch self {
        case .unexpectedSize: "That file isn't a complete program dump from a 01/W."
        }
    }
}

/// Progress of reading the synth's program data (Debug menu).
public enum DataReadStatus: Equatable, Sendable {
    case idle
    case reading
    case done
    case failed(String)
}

public enum RefreshStatus: Equatable, Sendable {
    case idle
    case refreshing
    case done
    case failed(String)
}

/// The outcome of the last "Send setup" (or test write), for the banner.
public enum WriteStatus: Equatable, Sendable {
    case idle
    case writing
    /// Written, acknowledged and read back identical.
    case verified(Date)
    /// Acknowledged, but the synth holds different bytes. The strings name what differs.
    case mismatch([String])
    case failed(String)
}

/// A port as shown in the picker.
public struct PortChoice: Identifiable, Hashable, Sendable {
    public var id: Int32 { uniqueID }
    public let uniqueID: Int32
    public let name: String

    public init(uniqueID: Int32, name: String) {
        self.uniqueID = uniqueID
        self.name = name
    }
}

/// What the SwiftUI views bind to. Edits change the model immediately and queue the MIDI send
/// on the engine without waiting, so the UI never blocks on MIDI.
///
/// `@Observable` makes SwiftUI re-render views that read a property when it changes (like
/// `INotifyPropertyChanged`, generated for you). `@MainActor` pins the class to the UI thread.
///
/// The model holds a *working setup* (each track's `setup` and `effects`): what "Send setup"
/// writes, what the library saves, and what undo restores. Alongside it sits what the synth was
/// last seen to hold (`Track.stored`, `storedEffects`), and the markers compare the two.
@MainActor
@Observable
public final class SynthModel {
    public internal(set) var tracks: [Track] = (1 ... 16).map(Track.initial)
    public internal(set) var effects = EffectSettings.factoryDefault
    public internal(set) var storedEffects: EffectSettings?
    public private(set) var outputs: [PortChoice] = []
    public private(set) var inputs: [PortChoice] = []
    public private(set) var selectedOutput: PortSelection?
    public private(set) var selectedInput: PortSelection?
    public private(set) var status: ConnectionStatus = .idle
    public private(set) var stats = SendStats()
    public private(set) var probeResult: ProbeResult?
    public private(set) var isProbing = false
    public private(set) var isSweeping = false
    /// The mode from the latest Mode Request, once the synth has answered one.
    public private(set) var mode: SynthMode?
    /// False when the synth has stopped answering Mode Requests.
    public private(set) var isOnline = true
    public internal(set) var refreshStatus: RefreshStatus = .idle
    /// Which song's tracks the strips show (0–9). The synth's own current song cannot be changed
    /// or read over MIDI, so this is only the app's view of the dump.
    public internal(set) var songIndex = 0
    public internal(set) var songName: String?

    public internal(set) var writeStatus: WriteStatus = .idle
    public internal(set) var programReadStatus: DataReadStatus = .idle
    /// Bytes of program data received so far while reading, and the size to expect (about 39,300).
    public internal(set) var programReadProgress = 0
    public nonisolated static let programDataSize = 39_322
    /// The 200 program names (index 0–99 bank A, 100–199 bank B), once read from the synth.
    public internal(set) var programNames: [String]?
    /// Set once the user has said "Not Now" to the offer to read the names.
    public internal(set) var programNamesOfferDismissed = false
    /// Whether a send is followed by live program, level and pan messages so the sound follows. On
    /// by default; the Debug menu can turn it off to see what the synth does on its own.
    /// The 01/W is monitored through one mono input, so only its left output is heard. With this on the pan knobs are greyed and
    /// every track's pan is held hard left (CC10 = 0, live) whenever the synth's state may have been reloaded; the pan stored
    /// in the song is never changed by it. Saved with the 01/W's profile.
    public internal(set) var isMono = false

    public var applyLiveStateAfterSend = true {
        didSet { defaults.set(applyLiveStateAfterSend, forKey: "applyLiveStateAfterSend") }
    }
    public internal(set) var lastBackupURL: URL?
    public internal(set) var savedSetups: [Setup] = []
    public internal(set) var libraryProblems: [String] = []
    /// The library setup the working setup was loaded from or last saved as, if any.
    public internal(set) var currentSetupID: UUID?
    public internal(set) var currentSetupName = "Untitled setup"
    /// A copy of that setup as saved, to tell whether the working setup has been edited since.
    public internal(set) var loadedSetup: Setup?
    /// Set when the synth looks freshly booted and a saved setup could be restored to it.
    public internal(set) var restoreOffer: Setup?

    public var modeIsSequencer: Bool { mode == .sequencer }

    /// True while the app itself is moving the synth between modes or has it in another mode on purpose: an editor page is open or
    /// opening, an editor is putting the synth back, or the library is reading or writing. The Mixer must not call that a mistake.
    public private(set) var isRestoringMode = false
    public var modeIsChangedByApp: Bool {
        programEditor.phase != .closed || combinationEditor.phase != .closed || isRestoringMode || librarian.isBusy
    }

    /// An editor has started putting the synth back in its mode: until it has finished (and the next Mode Request has told the model),
    /// the mode shown is out of date and not a problem.
    func trackRestore(_ restore: Task<Void, Never>) {
        isRestoringMode = true
        Task { [weak self] in
            await restore.value
            try? await Task.sleep(for: .milliseconds(800)) // the model learns the new mode from the next Mode Request
            self?.isRestoringMode = false
        }
    }
    public var modeName: String? { mode?.name }
    public var isConnected: Bool {
        if case .connected = status { true } else { false }
    }

    /// The Global Channel (1–16) from the Device Inquiry reply, when the synth gave one.
    public var globalChannel: Int? {
        if case let .connected(info) = status { info.globalChannel } else { nil }
    }

    /// Whether the working setup differs from what the synth holds (nothing to compare before a refresh).
    public var hasUnsentChanges: Bool {
        tracks.contains { $0.differsFromStored } || (storedEffects.map { $0 != effects } ?? false)
    }

    public var effectsState: FieldState {
        guard let storedEffects else { return .unknown }
        return storedEffects == effects ? .synced : .live
    }

    /// Why "Send Setup" can't run right now, in plain words, or nil when it can.
    public var sendSetupDisabledReason: String? {
        if !isConnected { return "Connect to the synth first." }
        if !isOnline { return "The synth isn't responding." }
        if writeStatus == .writing { return "A setup is already being sent." }
        if programReadStatus == .reading { return "The synth's program data is being read." }
        if refreshStatus == .refreshing { return "The synth is being read." }
        if lastDump == nil, !isPreview { return "Read the synth first." } // a preview model has no synth to read
        return nil
    }

    public var canSendSetup: Bool { sendSetupDisabledReason == nil }

    /// Why "Refresh" can't run right now, or nil when it can.
    public var refreshDisabledReason: String? {
        if !isConnected { return "Connect to the synth first." }
        if refreshStatus == .refreshing { return "The synth is already being read." }
        if writeStatus == .writing { return "A setup is being sent." }
        if programReadStatus == .reading { return "The synth's program data is being read." }
        return nil
    }

    /// Whether the program data can be read now (it holds the link for about 13 seconds).
    public var canReadProgramData: Bool {
        isConnected && isOnline && writeStatus != .writing && refreshStatus != .refreshing && programReadStatus != .reading
    }

    /// True when the working setup differs from the library copy it came from.
    public var setupIsModified: Bool {
        guard let loadedSetup else { return false }
        return loadedSetup.songIndex != songIndex || loadedSetup.effects != effects
            || loadedSetup.tracks != tracks.map(\.setup)
    }

    /// Ties the monitor's event clock to wall-clock time.
    @ObservationIgnored let monitorAnchor = (date: Date(), uptime: uptimeNanoseconds())

    @ObservationIgnored let engine: SynthEngine
    @ObservationIgnored let defaults: UserDefaults
    @ObservationIgnored let library: SetupLibrary
    @ObservationIgnored let programCache: ProgramNameCache
    /// The Developer menu's captures, saved under `Captures/` in the app's folder.
    @ObservationIgnored public private(set) var captures: CaptureRunner!
    /// Backups, restores and slot writes for the 01/W's stored sounds, saved under `Library/` in the app's folder.
    @ObservationIgnored public private(set) var librarian: Librarian!
    /// The Program page's working copy of one program, edited live in the synth's Program mode.
    /// The synth's return to its earlier mode after an editor was closed, so the other editor does not read the wrong mode as
    /// the one to go back to when it opens straight afterwards (Program page to Combination page).
    @ObservationIgnored var pendingEditorClose: Task<Void, Never>?
    @ObservationIgnored public private(set) var programEditor: ProgramEditor!
    @ObservationIgnored public private(set) var combinationEditor: CombinationEditor!
    @ObservationIgnored var connectGeneration = 0
    @ObservationIgnored var portsChangedTask: Task<Void, Never>?
    @ObservationIgnored var lastDump: SequenceDump?
    @ObservationIgnored var restoreDismissed = false
    @ObservationIgnored var stoppedWaiting = false
    /// True for the sample model in SwiftUI previews (`SynthModel.preview()`): nothing opens CoreMIDI.
    @ObservationIgnored var isPreview = false

    /// Set from the window (`@Environment(\.undoManager)`); edits register themselves with it.
    @ObservationIgnored public var undoManager: UndoManager?
    @ObservationIgnored var lastCoalesceKey: String?
    @ObservationIgnored var lastCoalesceTime = Date.distantPast

    public init(engine: SynthEngine = SynthEngine(), defaults: UserDefaults = .standard,
                library: SetupLibrary = SetupLibrary(folder: SetupLibrary.defaultFolder)) {
        self.engine = engine
        self.defaults = defaults
        self.library = library
        programCache = ProgramNameCache(folder: library.folder)
        programNames = programCache.load()?.names
        programNamesOfferDismissed = defaults.bool(forKey: "programNamesOfferDismissed")
        applyLiveStateAfterSend = defaults.object(forKey: "applyLiveStateAfterSend") as? Bool ?? true
        let profile = SynthProfileStore.load(from: defaults)[.korg01WFD]
        selectedOutput = profile.output
        selectedInput = profile.input
        isMono = profile.isMono
        captures = CaptureRunner(model: self, engine: engine, folder: library.folder.appendingPathComponent("Captures", isDirectory: true))
        programEditor = ProgramEditor(model: self, engine: engine, folder: library.folder.appendingPathComponent("Library", isDirectory: true))
        combinationEditor = CombinationEditor(model: self, engine: engine, folder: library.folder.appendingPathComponent("Library", isDirectory: true))
        librarian = Librarian(model: self, engine: engine, folder: library.folder.appendingPathComponent("Library", isDirectory: true))
    }

    /// Opens CoreMIDI, reconnects to the saved ports, then keeps the timing readout fresh.
    /// Run it from the window's `.task`; it ends when the window goes away.
    public func start() async {
        guard !isPreview else { return }
        refreshLibrary()
        await attach()
        await reconnect()
        while !Task.isCancelled {
            stats = await engine.stats()
            try? await Task.sleep(for: .milliseconds(500))
        }
    }

    /// Starts the engine and listens for its events.
    func attach() async {
        await engine.start()
        await engine.setEventHandler { [weak self] event in
            Task { @MainActor in self?.apply(event) }
        }
        refreshPorts()
    }

    // MARK: Ports

    public func refreshPorts() {
        guard !isPreview else { return }
        outputs = MIDIPorts.destinations().map { PortChoice(uniqueID: $0.uniqueID, name: $0.name) }
        inputs = MIDIPorts.sources().map { PortChoice(uniqueID: $0.uniqueID, name: $0.name) }
    }

    public var selectedOutputIsMissing: Bool {
        selectedOutput.map { sel in !outputs.contains { $0.uniqueID == sel.uniqueID || $0.name == sel.name } } ?? false
    }

    public var selectedInputIsMissing: Bool {
        selectedInput.map { sel in !inputs.contains { $0.uniqueID == sel.uniqueID || $0.name == sel.name } } ?? false
    }

    /// Choosing an output also chooses the input on the same device, as with a real interface.
    public func selectOutput(_ choice: PortChoice?) async {
        guard !isPreview else { return }
        guard let choice else {
            selectedOutput = nil
            selectedInput = nil
            savePorts()
            await reconnect()
            return
        }
        selectedOutput = PortSelection(uniqueID: choice.uniqueID, name: choice.name)
        if let destination = MIDIPorts.find(uniqueID: choice.uniqueID, name: choice.name, in: MIDIPorts.destinations()),
           let source = MIDIPorts.matchingSource(for: destination) {
            selectedInput = PortSelection(source)
        }
        savePorts()
        await reconnect()
    }

    public func selectInput(_ choice: PortChoice?) async {
        guard !isPreview else { return }
        selectedInput = choice.map { PortSelection(uniqueID: $0.uniqueID, name: $0.name) }
        savePorts()
        await reconnect()
    }

    public func reconnect() async {
        guard !isPreview else { return }
        connectGeneration += 1
        let generation = connectGeneration
        status = selectedOutput == nil ? .idle : .connecting
        let result = await engine.connect(output: selectedOutput, input: selectedInput)
        guard generation == connectGeneration else { return }
        status = result
        mode = nil
        restoreDismissed = false
        if case .connected = result { await refresh(keepingUnsentChanges: hasUnsentChanges) }
    }

    /// CoreMIDI sends several notifications per plug event; wait for them to settle.
    private func portsChanged() {
        portsChangedTask?.cancel()
        portsChangedTask = Task {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            refreshPorts()
            // A connect already under way opens the chosen ports itself; starting another here would
            // make it give up before it reads the song (seen on a busy machine).
            if status == .connecting { return }
            connectGeneration += 1
            let generation = connectGeneration
            if let result = await engine.reconnectIfNeeded(output: selectedOutput, input: selectedInput),
               generation == connectGeneration {
                status = result
                if case .connected = result { await refresh(keepingUnsentChanges: hasUnsentChanges) }
            }
        }
    }

    // MARK: Refresh, mode and events

    /// Reads the synth's stored song data and shows it, replacing the working setup (and so any
    /// live or unsent changes). Pending live edits not yet sent are kept.
    public func refresh() async {
        await refresh(keepingUnsentChanges: false)
    }

    /// As `refresh()`, but with `keepingUnsentChanges` the working setup is left alone and only the
    /// markers (what the synth holds) are updated. Used on connect so a loaded setup is not lost.
    public func refresh(keepingUnsentChanges: Bool) async {
        guard refreshStatus != .refreshing else { return }
        refreshStatus = .refreshing
        switch await engine.refreshFromSynth() {
        case let .updated(dump):
            lastDump = dump
            applyStored(dump, adopt: !keepingUnsentChanges)
            refreshStatus = .done
            evaluateRestoreOffer()
            panAllLeft()
        case .noReply:
            refreshStatus = .failed("The synth didn't respond. Make sure its own sequencer isn't playing or recording.")
        case .synthError:
            refreshStatus = .failed("The synth refused the request.")
        case .notConnected:
            refreshStatus = .failed("Not connected to a 01/W FD.")
        }
    }

    /// Chooses which of the dump's 10 songs the strips show, replacing the working setup with that
    /// song's stored values. It cannot change the synth's own current song.
    public func selectSong(_ index: Int) {
        songIndex = min(max(index, 0), 9)
        if let lastDump { applyStored(lastDump, adopt: true) }
    }

    /// Reads the synth's 200 programs (about 13 seconds, during which nothing else is sent). The
    /// raw bytes can then be saved with `lastProgramCapture()`. Returns whether it worked.
    @discardableResult
    public func readProgramData() async -> Bool {
        await readPrograms() != nil
    }

    /// Reads the program names from the synth, keeps them, and saves them for next time. About 13
    /// seconds. Returns whether it worked.
    @discardableResult
    public func readProgramNames() async -> Bool {
        guard let dump = await readPrograms() else { return false }
        let names = dump.names
        programNames = names
        try? programCache.save(ProgramCatalogue(names: names))
        return true
    }

    /// The name of program `index` (0–99 bank A, 100–199 bank B), or nil if the names have not been
    /// read yet or that program has no name.
    public func programName(_ index: Int) -> String? {
        guard let programNames, programNames.indices.contains(index), !programNames[index].isEmpty else { return nil }
        return programNames[index]
    }

    /// "Not Now" to the offer to read the names: it is not offered again.
    public func dismissProgramNamesOffer() {
        programNamesOfferDismissed = true
        defaults.set(true, forKey: "programNamesOfferDismissed")
    }

    /// Whether to offer reading the names: connected, none cached, and not already declined.
    public var shouldOfferProgramNames: Bool {
        isConnected && programNames == nil && !programNamesOfferDismissed && programReadStatus == .idle && canReadProgramData
    }

    /// As `importProgramNames(from:)`, but a bad file is reported in the status banner.
    public func importProgramNamesFile(_ data: Data) {
        do {
            try importProgramNames(from: data)
            programReadStatus = .idle
        } catch {
            programReadStatus = .failed("That file isn't a complete program dump from a 01/W.")
        }
    }

    private func readPrograms() async -> ProgramDump? {
        guard canReadProgramData else { return nil }
        programReadStatus = .reading
        programReadProgress = 0
        // Watch the bytes arrive, so a long read shows it is alive (and a stalled one shows it is not).
        let watcher = Task {
            while !Task.isCancelled {
                let received = await engine.receiveProgress()
                // The read may have ended while this was waiting: don't write a stale count over the reset.
                if Task.isCancelled { break }
                programReadProgress = received
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
        let outcome = await engine.readProgramData()
        watcher.cancel()
        await watcher.value // let it finish, so it can't set the progress after the reset below
        programReadProgress = 0
        switch outcome {
        case let .updated(dump):
            guard dump.hasExpectedLength else {
                programReadStatus = .failed("The synth sent program data of an unexpected size.")
                return nil
            }
            programReadStatus = .done
            return dump
        case .noReply:
            programReadStatus = .failed(stoppedWaiting
                ? "Stopped waiting for the synth."
                : "The synth didn't respond. Make sure its own sequencer isn't playing or recording.")
        case .synthError:
            programReadStatus = .failed("The synth refused the request.")
        case .notConnected:
            programReadStatus = .failed("Not connected to a 01/W FD.")
        }
        stoppedWaiting = false
        return nil
    }

    /// Gives up waiting for the program data. Nothing else is sent until the synth has finished
    /// (it cannot be told to stop), but the app is no longer held up.
    public func cancelProgramRead() async {
        guard programReadStatus == .reading else { return }
        stoppedWaiting = true
        await engine.abandonExchange()
    }

    /// Takes the program names from a `.syx` program dump you already have (for example one saved
    /// with Debug → Read Program Data), instead of reading the synth.
    public func importProgramNames(from data: Data) throws {
        let dump = try ProgramDump(parsing: [UInt8](data))
        guard dump.hasExpectedLength else { throw ProgramNamesError.unexpectedSize(dump.data.count) }
        programNames = dump.names
        try? programCache.save(ProgramCatalogue(names: dump.names))
    }

    /// The latest raw program data received, for saving as a fixture.
    public func lastProgramCapture() async -> [UInt8]? {
        await engine.lastProgramCapture()
    }

    public func dismissProgramReadStatus() {
        if programReadStatus != .reading { programReadStatus = .idle }
    }

    /// Clears a refresh error banner.
    public func dismissRefreshStatus() {
        if case .failed = refreshStatus { refreshStatus = .idle }
    }

    /// Throws away working changes and shows what the synth holds, without asking it again.
    public func discardChanges() {
        if let lastDump { applyStored(lastDump, adopt: true) }
    }

    /// Asks the synth to switch to Sequencer mode.
    public func switchToSequencer() async {
        let task = Task { [engine] in _ = await engine.switchMode(to: .sequencer) }
        trackRestore(task) // until the model has learned the new mode, the Mixer must not call the old one a problem
        await task.value
    }

    /// The newest monitor rows that pass `filter`, oldest first (at most `limit`). Cheap enough to
    /// call a few times a second while the monitor is open.
    public func monitorEntries(filter: MonitorFilter, limit: Int = 500) -> [MonitorEntry] {
        let events = engine.monitor.snapshot().suffix(limit * 4)
        let entries = events.map { MonitorEntry.make(from: $0, anchor: monitorAnchor) }.filter(filter.allows)
        return Array(entries.suffix(limit))
    }

    public func clearMonitor() {
        engine.monitor.clear()
    }

    /// The latest raw dump or Mode Data received, for saving as a fixture.
    public func lastCapture() async -> (dump: [UInt8]?, mode: [UInt8]?) {
        await engine.lastCapture()
    }

    /// Records what the synth holds. With `adopt`, the working setup is set to match; unsent live
    /// edits (volume, program) are kept either way.
    func applyStored(_ dump: SequenceDump, adopt: Bool) {
        guard let song = dump.song(songIndex) else { return }
        songName = song.name
        storedEffects = song.effects
        if adopt { effects = song.effects }
        for i in tracks.indices {
            let settings = song.tracks[i]
            tracks[i].stored = StoredTrack(settings)
            guard adopt else { continue }
            let old = tracks[i].setup.settings
            var new = settings
            if tracks[i].pending.contains(.volume) { new.level = old.level }
            if tracks[i].pending.contains(.program) { new.program = old.program }
            tracks[i].setup.settings = new
            // The pan slider follows the song's stored position, as it does after a write.
            if !tracks[i].pending.contains(.pan), let slider = Track.livePan(forPosition: Int(settings.pan.rawValue)) {
                tracks[i].pan = slider
            }
            tracks[i].conflicts = []
            tracks[i].live = tracks[i].pending
        }
    }

    func apply(_ event: SynthEngine.Event) {
        switch event {
        case .portsChanged:
            portsChanged()
        case let .mode(newMode):
            if mode != newMode { mode = newMode }
        case let .health(online):
            isOnline = online
            if online {
                restoreDismissed = false // the synth answered again, perhaps after a power cycle
                Task { await refresh(keepingUnsentChanges: hasUnsentChanges) }
            } else {
                for i in tracks.indices { tracks[i].forgetSynth() }
                storedEffects = nil
                restoreOffer = nil
                mode = nil
            }
        case let .sent(keys):
            for key in keys { markSent(key) }
        case let .external(message):
            applyExternal(message)
        case let .editBuffer(bytes):
            programEditor.panelChanged(bytes)
            combinationEditor.panelChanged(bytes)
        }
    }

    /// The key's change has gone out: it is no longer pending, and a disagreement is settled in
    /// our favour.
    private func markSent(_ key: ControlKey) {
        let (wire, field): (Int, TrackField?) = switch key {
        case let .controller(channel, number):
            (channel, number == Controller.pan ? .pan : (number == Controller.volume ? .volume : nil))
        case let .program(channel): (channel, .program)
        }
        guard let field else { return }
        for i in tracks.indices where tracks[i].addressChannel - 1 == wire {
            tracks[i].pending.remove(field)
            tracks[i].conflicts.remove(field)
        }
    }

    /// A change reported by the synth (not an echo of ours): shown as live. If we have an unsent
    /// edit of the same control, that is a conflict, and our value stays.
    private func applyExternal(_ message: ChannelMessage) {
        let wire: Int
        let field: TrackField
        switch message {
        case let .controlChange(channel, controller, _) where controller == Controller.volume || controller == Controller.pan:
            wire = Int(channel)
            field = controller == Controller.pan ? .pan : .volume
        case let .programChange(channel, _):
            wire = Int(channel)
            field = .program
        default:
            return
        }
        for i in tracks.indices where tracks[i].addressChannel - 1 == wire {
            if tracks[i].pending.contains(field) {
                tracks[i].conflicts.insert(field)
                continue
            }
            switch message {
            case let .controlChange(_, controller, value):
                if controller == Controller.pan {
                    tracks[i].pan = Int(value)
                    tracks[i].panPosition = Track.panPosition(forLivePan: Int(value))
                    tracks[i].live.insert(.panPosition)
                } else {
                    tracks[i].volume = Int(value)
                }
            case let .programChange(_, program):
                // A bare program change keeps the track's current bank (bank select is not repeated).
                tracks[i].program = (tracks[i].program >= 100 ? 100 : 0) + min(Int(program), 99)
            }
            tracks[i].live.insert(field)
        }
    }

    func index(of id: Int) -> Int? {
        tracks.firstIndex { $0.id == id }
    }

    // MARK: Debug tools for the gate test

    /// Moves all 16 volumes for 5 seconds through the normal edit path, then restores them.
    /// `intervalMillis` is the time between updates of each track: 50 gives about 320 messages/s
    /// (roughly a third of what a DIN cable carries); 16 asks for about 1,000/s, more than the
    /// engine's byte budget allows, so the scheduler has to hold some back and coalesce.
    public func runSweep(intervalMillis: Int = 50) async {
        guard !isSweeping else { return }
        isSweeping = true
        defer { isSweeping = false }
        let original = tracks.map(\.volume)
        let start = ContinuousClock.now
        while ContinuousClock.now - start < .seconds(5) {
            let elapsed = ContinuousClock.now - start
            let t = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
            for track in tracks {
                let phase = 2 * Double.pi * (t * 0.5 + Double(track.id) / 16)
                setVolume(Int(64 + 63 * sin(phase)), forTrack: track.id)
            }
            try? await Task.sleep(for: .milliseconds(intervalMillis))
        }
        for (track, volume) in zip(tracks, original) { setVolume(volume, forTrack: track.id) }
    }

    /// Round-trip timing on track 1's channel. Needs the synth's MIDI THRU cabled to the input.
    public func runLatencyProbe() async {
        guard !isProbing, let track = tracks.first else { return }
        isProbing = true
        defer { isProbing = false }
        probeResult = await engine.runLatencyProbe(channel: track.addressChannel, volume: track.volume)
    }

    // MARK: Saved ports

    private func savePorts() {
        SynthProfileStore.update(.korg01WFD, in: defaults) { profile in
            profile.output = selectedOutput
            profile.input = selectedInput
        }
    }
}

#if DEBUG
extension SynthModel {
    /// Sets the connection state of the sample model for previews. It lives here, in the file that
    /// declares them, because these properties are `private(set)`.
    func installPreviewConnection(status: ConnectionStatus, mode: SynthMode?, isOnline: Bool = true,
                                  outputs: [PortChoice] = [], inputs: [PortChoice] = [],
                                  selectedOutput: PortSelection? = nil, selectedInput: PortSelection? = nil) {
        isPreview = true
        self.status = status
        self.mode = mode
        self.isOnline = isOnline
        self.outputs = outputs
        self.inputs = inputs
        self.selectedOutput = selectedOutput
        self.selectedInput = selectedInput
    }
}
#endif
