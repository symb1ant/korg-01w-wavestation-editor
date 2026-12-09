// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Korg01WProtocol
import MIDITransport

public enum SetupError: Error, Equatable, CustomStringConvertible {
    /// The synth has not been read yet, so there is no dump to build the setup on.
    case needsRefresh
    case noCurrentSetup

    public var description: String {
        switch self {
        case .needsRefresh: "Read the synth first. Choose Refresh, then save the setup."
        case .noCurrentSetup: "There is no saved setup to update. Choose Save as New first."
        }
    }
}

/// Collects the backup location from the engine's `@Sendable` backup callback.
private final class BackupBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: URL?
    var url: URL? {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
}

/// What undo restores: every track's setup and the effects.
struct SetupSnapshot {
    var setups: [TrackSetup]
    var effects: EffectSettings
}

// MARK: - Editing the working setup

extension SynthModel {
    /// Sets a track's volume. It is the song's output level in the working setup and is sent live
    /// as CC7 so it can be heard at once.
    public func setVolume(_ value: Int, forTrack id: Int) {
        let startedAt = uptimeNanoseconds()
        guard let i = editTrack(id, "Change Volume", coalescing: "volume-\(id)", field: .volume, sendsLive: true,
                                { $0.volume = Self.clamp(value, 0, 127) }) else { return }
        sendVolume(i, startedAt: startedAt)
    }

    /// Moves the pan slider (CC10, 0–127). It is sent live to be heard, and it also sets the song's
    /// stored pan position to the nearest of the 11 (see `Track.panPosition(forLivePan:)`), so
    /// "Send setup" writes the pan you hear.
    public func setPan(_ value: Int, forTrack id: Int) {
        guard !isMono else { return } // in mono the pan is held hard left; the stored pan is changed in Track Settings only
        let startedAt = uptimeNanoseconds()
        guard let i = editTrack(id, "Change Pan", coalescing: "pan-\(id)", field: .pan, sendsLive: true, {
            $0.pan = Self.clamp(value, 0, 127)
            $0.panPosition = Track.panPosition(forLivePan: $0.pan)
            $0.wetPanPosition = nil // moving the slider puts the track back on A and B
        }) else { return }
        tracks[i].live.insert(.panPosition)
        sendPan(i, startedAt: startedAt)
    }

    /// `program` is 0–99 for bank A, 100–199 for bank B. Sent live and written on Send.
    public func setProgram(_ program: Int, forTrack id: Int) {
        let startedAt = uptimeNanoseconds()
        guard let i = editTrack(id, "Change Program", coalescing: "program-\(id)", field: .program, sendsLive: true,
                                { $0.program = Self.clamp(program, 0, 199) }) else { return }
        sendProgram(i, startedAt: startedAt)
    }

    /// The channel this track should be on. It is written when the setup is sent; until then live
    /// messages keep going to the channel the synth's track is really on.
    public func setChannel(_ channel: Int, forTrack id: Int) {
        editTrack(id, "Change Channel", coalescing: "channel-\(id)", field: .channel, sendsLive: false) {
            $0.channel = Self.clamp(channel, 1, 16)
        }
    }

    /// 0 OFF, 1 INT, 2 EXT, 3 BOTH.
    public func setStatus(_ status: Int, forTrack id: Int) {
        editTrack(id, "Change Track Status", coalescing: nil, field: .status, sendsLive: false) { $0.statusIndex = status }
    }

    public func setMuted(_ muted: Bool, forTrack id: Int) {
        editTrack(id, muted ? "Mute Track" : "Unmute Track", coalescing: nil, field: .muted, sendsLive: false) { $0.muted = muted }
    }

    /// The pan position stored in the song, 0–15 (11 positions A10:B0 … A0:B10, then C, C+D, D, ALL,
    /// PRG). Positions 0–10 also move the pan slider and are sent live to be heard; the special
    /// routings have no slider position, so the slider stays where it is.
    public func setPanPosition(_ position: Int, forTrack id: Int) {
        let startedAt = uptimeNanoseconds()
        guard let i = editTrack(id, "Change Pan Position", coalescing: nil, field: .panPosition, sendsLive: false, {
            // Moving from where the track is panned onto bus C, C+D or D remembers that position, as the
            // FX switch does, so switching the send back on restores it.
            let before = $0.panPosition
            let wasOn = $0.fxSendOn
            $0.panPosition = position
            if let slider = Track.livePan(forPosition: $0.panPosition) { $0.pan = slider }
            if $0.fxSendOn { $0.wetPanPosition = nil } else if wasOn { $0.wetPanPosition = before }
        }) else { return }
        if Track.livePan(forPosition: tracks[i].panPosition) != nil {
            tracks[i].pending.insert(.pan)
            sendPan(i, startedAt: startedAt)
        }
    }

    /// Switches a track's effect send on or off. The send is the track's pan bus (manual pp. 49–50):
    /// on means the A and B inputs as before; off puts the track on bus C+D, which skips Effect 1
    /// (`EffectPlacement.busCDNote` says what that means in each placement). Turning it off
    /// remembers the old pan position and turning it on restores it. Written to the song on Send
    /// Setup like the other stored fields; the live pan message (CC10) cannot select bus C or D, so
    /// switching off is not heard until then.
    public func setFXSend(_ on: Bool, forTrack id: Int) {
        guard let i = index(of: id), tracks[i].fxSendOn != on else { return }
        let startedAt = uptimeNanoseconds()
        editTrack(id, on ? "Turn FX Send On" : "Turn FX Send Off", coalescing: nil, field: .panPosition, sendsLive: false) {
            if on {
                $0.panPosition = $0.wetPanPosition ?? 5
                $0.wetPanPosition = nil
                if let slider = Track.livePan(forPosition: $0.panPosition) { $0.pan = slider }
            } else {
                $0.wetPanPosition = $0.panPosition
                $0.panPosition = Track.fxOffPosition
            }
        }
        if on, Track.livePan(forPosition: tracks[i].panPosition) != nil {
            tracks[i].pending.insert(.pan)
            sendPan(i, startedAt: startedAt)
        }
    }

    /// What the FX send switch does with the current effect placement.
    public var fxSendOffNote: String { effects.placement.busCDNote }

    public func setTranspose(_ value: Int, forTrack id: Int) {
        editTrack(id, "Change Transpose", coalescing: "transpose-\(id)", field: .transpose, sendsLive: false) {
            $0.transpose = Self.clamp(value, -24, 24)
        }
    }

    public func setDetune(_ value: Int, forTrack id: Int) {
        editTrack(id, "Change Detune", coalescing: "detune-\(id)", field: .detune, sendsLive: false) {
            $0.detune = Self.clamp(value, -50, 50)
        }
    }

    /// Your own name for the track. Kept in the library, not written to the synth.
    public func setLabel(_ label: String, forTrack id: Int) {
        guard let i = index(of: id), tracks[i].label != label else { return }
        recordUndo("Rename Track", coalescing: "label-\(id)")
        tracks[i].label = label
    }

    @discardableResult
    private func editTrack(_ id: Int, _ name: String, coalescing key: String?, field: TrackField, sendsLive: Bool,
                           _ change: (inout Track) -> Void) -> Int? {
        guard let i = index(of: id) else { return nil }
        recordUndo(name, coalescing: key)
        change(&tracks[i])
        tracks[i].markEdited(field, sendsLive: sendsLive)
        return i
    }

    func sendVolume(_ i: Int, startedAt: UInt64 = uptimeNanoseconds()) {
        let wire = tracks[i].addressChannel - 1
        engine.submit(.controller(channel: wire, number: Controller.volume),
                      [.volume(channel: wire, tracks[i].volume)], startedAt: startedAt)
    }

    /// Sends a track's pan live: its slider value, or hard left (0) in mono, whatever the stored pan is.
    func sendPan(_ i: Int, startedAt: UInt64 = uptimeNanoseconds()) {
        let wire = tracks[i].addressChannel - 1
        engine.submit(.controller(channel: wire, number: Controller.pan),
                      [.pan(channel: wire, isMono ? 0 : tracks[i].pan)], startedAt: startedAt)
    }

    /// Turns the mono setting on or off (saved with the 01/W's profile). Turning it on pans every track hard left at once;
    /// turning it off sends nothing, because the pans from before are not known to the synth side any more (the knobs show
    /// the stored positions again).
    public func setMono(_ on: Bool) {
        guard isMono != on else { return }
        isMono = on
        SynthProfileStore.update(.korg01WFD, in: defaults) { $0.isMono = on }
        panAllLeft()
    }

    /// Pan 0 live on every track that is on the A/B buses (a track on bus C, C+D, D or ALL is placed by its routing, which
    /// the live pan cannot change, as `applyToSound` also skips). Runs when mono is switched on, after a Refresh and after a
    /// Send Setup, because a pan sent live is not stored and a reload can undo it.
    func panAllLeft() {
        guard isMono, case .connected = status else { return }
        for i in tracks.indices where tracks[i].panPosition <= 10 { sendPan(i) }
    }

    func sendProgram(_ i: Int, startedAt: UInt64 = uptimeNanoseconds(), priority: SendPriority = .nearLive) {
        let wire = tracks[i].addressChannel - 1
        engine.submit(.program(channel: wire), ProgramSelect(dumpProgram: tracks[i].program).messages(channel: wire),
                      startedAt: startedAt, priority: priority)
    }

    static func clamp(_ value: Int, _ low: Int, _ high: Int) -> Int { min(max(value, low), high) }

    // MARK: Effects

    /// Changes the working effects. Out-of-range values are rejected when the setup is written, so
    /// callers should stay inside the ranges in `EffectSettings`.
    public func editEffects(_ name: String, coalescing key: String? = nil, _ change: (inout EffectSettings) -> Void) {
        recordUndo(name, coalescing: key)
        change(&effects)
    }

    // MARK: Undo

    var currentSnapshot: SetupSnapshot {
        SetupSnapshot(setups: tracks.map(\.setup), effects: effects)
    }

    /// Registers the current working setup with the undo manager *before* a change is made. A run
    /// of edits to the same control (a fader drag) within a second shares one undo step.
    func recordUndo(_ name: String, coalescing key: String? = nil) {
        guard let undoManager else { return }
        if !undoManager.isUndoing, !undoManager.isRedoing, let key, key == lastCoalesceKey,
           Date().timeIntervalSince(lastCoalesceTime) < 1 {
            lastCoalesceTime = Date()
            return
        }
        lastCoalesceKey = key
        lastCoalesceTime = Date()
        let snapshot = currentSnapshot
        undoManager.registerUndo(withTarget: self) { target in
            MainActor.assumeIsolated { target.restore(snapshot, name: name) }
        }
        if !undoManager.isUndoing { undoManager.setActionName(name) }
    }

    /// Puts the working setup back as it was, registering the inverse so redo works, and re-sends
    /// any volume or program that changed so the synth follows.
    func restore(_ snapshot: SetupSnapshot, name: String) {
        recordUndo(name)
        let before = tracks
        for i in tracks.indices { tracks[i].setup = snapshot.setups[i] }
        effects = snapshot.effects
        for i in tracks.indices {
            if before[i].volume != tracks[i].volume { sendVolume(i) }
            if before[i].program != tracks[i].program { sendProgram(i) }
            if before[i].panPosition != tracks[i].panPosition, let slider = Track.livePan(forPosition: tracks[i].panPosition) {
                tracks[i].pan = slider
                sendPan(i)
            }
        }
    }
}

// MARK: - Writing the setup to the synth

extension SynthModel {
    /// Writes the working setup to the synth's song and checks the result by reading it back.
    ///
    /// The engine re-reads the synth first and saves that as a backup, so nothing the synth holds
    /// is lost; then it writes, waits for the acknowledgement and reads the song back.
    public func sendSetup() async {
        await write(patch: workingSetupForWriting().apply(to:), noChange: false)
    }

    /// Gives up waiting for the synth during a send. Nothing is half-written on the synth's side: a
    /// dump is either loaded or not, and what it held before was backed up first.
    public func cancelWrite() async {
        guard writeStatus == .writing else { return }
        stoppedWaiting = true
        await engine.abandonExchange()
    }

    /// Writes back exactly what was just read, changing nothing, and checks the read-back. The
    /// safe first test of the write path on real hardware.
    public func testWriteWithoutChanges() async {
        await write(patch: { _ in }, noChange: true)
    }

    private func workingSetupForWriting() -> Setup {
        Setup(name: currentSetupName, songIndex: songIndex, tracks: tracks.map(\.setup), effects: effects, templateDump: Data())
    }

    private func write(patch: @escaping @Sendable (inout SequenceDump) throws -> Void, noChange: Bool) async {
        guard canSendSetup else { return }
        writeStatus = .writing
        let library = self.library
        let backup = BackupBox()
        let outcome: WriteOutcome
        outcome = await engine.writeSong(backup: { backup.url = try? library.saveBackup($0) }, patch: patch)
        lastBackupURL = backup.url

        switch outcome {
        case let .verified(readBack):
            lastDump = readBack
            applyStored(readBack, adopt: true)
            writeStatus = .verified(Date())
            applyToSound()
            if let id = currentSetupID { defaults.set(id.uuidString, forKey: Self.lastSetupKey) }
            evaluateRestoreOffer()
        case let .mismatch(offsets, readBack):
            lastDump = readBack
            applyStored(readBack, adopt: false)
            let names = offsets.prefix(12).map(SequenceDump.describe(offset:))
            writeStatus = .mismatch(names + (offsets.count > 12 ? ["… and \(offsets.count - 12) more bytes"] : []))
        case .rejected:
            writeStatus = .failed("The synth refused the setup. Its memory may be protected.")
        case .formatError:
            writeStatus = .failed("The synth couldn't read the setup.")
        case .noAcknowledgement:
            writeStatus = .failed(stoppedWaiting ? "Stopped waiting for the synth. The setup may not have been sent." : "The synth didn't confirm the setup. Make sure its own sequencer is stopped.")
        case .noReadBack:
            // The synth confirmed the write, so the song is loaded; only the check could not be done.
            // Apply it to the sound, and say plainly that it is unchecked.
            if !stoppedWaiting { applyToSound() }
            writeStatus = .failed(stoppedWaiting
                ? "Stopped waiting for the synth. The setup was sent but not checked."
                : "The synth confirmed the setup but didn't answer when it was checked, so it is unchecked. Choose Refresh to read it back. If other software is sending to the synth, try again with it stopped.")
        case let .couldNotReadFirst(why):
            writeStatus = .failed(why == .noReply ? (stoppedWaiting ? "Stopped waiting for the synth. Nothing was sent." : "Nothing was sent: the synth didn't respond. Make sure its own sequencer is stopped.") : "Nothing was sent: the synth refused the request.")
        case let .invalid(message):
            writeStatus = .failed("Nothing was sent: \(message)")
        case .notConnected:
            writeStatus = .failed("Not connected to a 01/W FD.")
        }
        stoppedWaiting = false
    }

    /// Makes the synth's sound follow what was just written. A dump write updates the song's stored
    /// data (which is what the read-back checks), but the 01/W keeps sounding its old live settings
    /// until a live message touches each one, as found in hardware testing: nothing changed until a
    /// program was changed by hand. So every track's program, volume and pan are sent live, on the track's
    /// channel. All programs go first, then all volumes, then all pans, in one pass, because a
    /// program change may reset a track's level and pan. About 210 bytes, roughly 70 ms on a DIN cable.
    ///
    /// Not sent: transpose, detune, mute and status, which have no live message the app uses, and
    /// the effect types, which the song holds. Whether the synth applies those on its own is
    /// **unverified**.
    func applyToSound() {
        guard applyLiveStateAfterSend else { return }
        for i in tracks.indices { sendProgram(i, priority: .live) }
        for i in tracks.indices { sendVolume(i) }
        for i in tracks.indices where tracks[i].panPosition <= 10 { sendPan(i) }
    }

    /// Clears the result banner.
    public func dismissWriteStatus() {
        if writeStatus != .writing { writeStatus = .idle }
    }

    static let lastSetupKey = "lastSetupID"
}

// MARK: - Library and restore

extension SynthModel {
    public func refreshLibrary() {
        let listing = library.list()
        savedSetups = listing.setups
        libraryProblems = listing.problems
    }

    /// The working setup as a `Setup`, built on the dump the synth last sent (or on the setup's own
    /// template when updating one).
    private func workingSetup(id: UUID = UUID(), name: String, template: Data?) throws -> Setup {
        guard let template = template ?? lastDump.map({ Data($0.encoded()) }) else { throw SetupError.needsRefresh }
        var setup = Setup(id: id, name: name, songIndex: songIndex, tracks: tracks.map(\.setup), effects: effects, templateDump: template)
        if let previous = loadedSetup, previous.id == id { setup.createdAt = previous.createdAt }
        return setup
    }

    /// Saves the working setup to the library under a new name and makes it the current setup.
    @discardableResult
    public func saveAsNewSetup(name: String) throws -> Setup {
        let setup = try workingSetup(name: name, template: nil)
        try library.save(setup)
        adopt(setup)
        refreshLibrary()
        return setup
    }

    /// Saves the working setup over the current library setup.
    public func saveChanges() throws {
        guard let id = currentSetupID else { throw SetupError.noCurrentSetup }
        let setup = try workingSetup(id: id, name: currentSetupName, template: loadedSetup?.templateDump)
        try library.save(setup)
        adopt(setup)
        refreshLibrary()
    }

    /// True when every track and the effects are at their clean defaults, so a new setup would lose
    /// nothing.
    public var workingSetupIsBlank: Bool {
        tracks.allSatisfy { $0.setup == .defaults(track: $0.id) } && effects == .factoryDefault
    }

    /// Whether starting a new setup would throw away edits that are not saved anywhere: a setup
    /// that is not in the library yet, or a library setup edited since it was saved.
    public var newSetupNeedsConfirmation: Bool {
        !workingSetupIsBlank && (currentSetupID == nil || setupIsModified)
    }

    /// Resets the working setup to clean defaults ready for a fresh song: every track on its own
    /// channel at level 127, centre pan, program A00, status BOTH, unmuted, no transpose, detune
    /// or label, and both effects off. Nothing is sent to the synth; the strips show where the
    /// defaults differ from what it holds, and "Send Setup" writes them. The song shown is kept.
    public func newSetup() {
        recordUndo("New Setup")
        for i in tracks.indices {
            tracks[i].setup = .defaults(track: tracks[i].id)
            tracks[i].pan = Track.livePan(forPosition: 5) ?? 64
            tracks[i].pending = []
            tracks[i].conflicts = []
            tracks[i].live = []
        }
        effects = .factoryDefault
        currentSetupID = nil
        currentSetupName = "Untitled setup"
        loadedSetup = nil
    }

    /// Makes a library setup the working setup. Nothing is sent: the strips show it with markers
    /// where it differs from the synth, and "Send setup" writes it.
    public func loadSetup(_ setup: Setup) {
        recordUndo("Load Setup \(setup.name)")
        songIndex = setup.songIndex
        if let lastDump { applyStored(lastDump, adopt: false) }
        for i in tracks.indices {
            tracks[i].setup = setup.tracks[i]
            tracks[i].pending = []
            tracks[i].conflicts = []
            if let slider = Track.livePan(forPosition: tracks[i].panPosition) { tracks[i].pan = slider }
        }
        effects = setup.effects
        adopt(setup)
    }

    private func adopt(_ setup: Setup) {
        currentSetupID = setup.id
        currentSetupName = setup.name
        loadedSetup = setup
        defaults.set(setup.id.uuidString, forKey: Self.lastSetupKey)
    }

    public func deleteSetup(_ id: UUID) throws {
        try library.delete(id: id)
        if currentSetupID == id {
            currentSetupID = nil
            loadedSetup = nil
        }
        refreshLibrary()
    }

    public func renameSetup(_ id: UUID, to name: String) throws {
        try library.rename(id: id, to: name)
        if currentSetupID == id {
            currentSetupName = name
            loadedSetup = try? library.load(id: id)
        }
        refreshLibrary()
    }

    @discardableResult
    public func duplicateSetup(_ setup: Setup) throws -> Setup {
        let copy = try library.duplicate(setup)
        refreshLibrary()
        return copy
    }

    /// The setup as raw `.syx` bytes (its template with the setup written into it), for export.
    public func exportSyx(of setup: Setup) throws -> Data {
        Data(try setup.exportedDump().encoded())
    }

    /// Reads a `.syx` song dump as a new library setup (song `song` of it).
    @discardableResult
    public func importSyx(_ data: Data, name: String, song: Int = 0) throws -> Setup {
        let dump = try SequenceDump(parsing: [UInt8](data))
        guard let setup = Setup(name: name, song: song, dump: dump) else { throw SysExError.badIndex }
        try library.save(setup)
        refreshLibrary()
        return setup
    }

    /// The working setup as a value, for comparing with a saved one. Its template is the dump the
    /// synth last sent (empty if it has not been read).
    public func workingSetupSnapshot() -> Setup {
        let template = lastDump.map { Data($0.encoded()) } ?? Data()
        return Setup(id: currentSetupID ?? UUID(), name: currentSetupName, songIndex: songIndex,
                     tracks: tracks.map(\.setup), effects: effects, templateDump: template)
    }

    /// Where backups of the synth's song data are saved before each write.
    public var backupsFolderURL: URL { library.folder.appendingPathComponent("Backups", isDirectory: true) }

    /// Differences between two setups, for the diff view.
    public func differences(of setup: Setup, from other: Setup) -> [String] {
        setup.differences(from: other)
    }

    // MARK: Restore after a power cycle

    /// If the synth looks freshly initialised and the last-used library setup differs from it,
    /// offer to restore that setup. Nothing is written until the user accepts.
    func evaluateRestoreOffer() {
        restoreOffer = nil
        guard isConnected, !restoreDismissed, let lastDump,
              let idString = defaults.string(forKey: Self.lastSetupKey), let id = UUID(uuidString: idString),
              let setup = try? library.load(id: id),
              let song = lastDump.song(setup.songIndex), song.looksFactoryDefault,
              let onSynth = Setup(name: "synth", song: setup.songIndex, dump: lastDump),
              !setup.differences(from: onSynth, includingLabels: false).isEmpty
        else { return }
        restoreOffer = setup
    }

    /// Loads the offered setup and writes it to the synth.
    public func restoreOffered() async {
        guard let offer = restoreOffer else { return }
        restoreOffer = nil
        loadSetup(offer)
        await sendSetup()
    }

    public func dismissRestoreOffer() {
        restoreDismissed = true
        restoreOffer = nil
    }
}

extension SynthModel: EffectsEditing {}
