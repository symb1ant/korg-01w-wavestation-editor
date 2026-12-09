// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Korg01WProtocol
import MIDITransport
import MIDITransportTestSupport
import Testing
@testable import SynthEngine

/// The fixture with a few values patched in, as if set up on the synth. Synthetic.
private func customDump() throws -> [UInt8] {
    var dump = try SequenceDump(parsing: loadFixtureBytes("song-dump.syx"))
    var track = try #require(dump.song(0)).tracks[2]
    track.channel = 5
    track.level = 60
    try dump.setTrack(track, track: 2, song: 0)
    return dump.encoded()
}

@MainActor
private struct Rig {
    let model: SynthModel
    let fake: FakeMIDIDevice
    let synth: StoringSynth
    let library: SetupLibrary
    let folder: URL
    let defaults: UserDefaults

    func cleanUp() { try? FileManager.default.removeItem(at: folder) }
}

/// A model connected to a storing fake synth. `stored` is what the synth holds at the start.
@MainActor
private func makeRig(stored: [UInt8]? = nil, beforeAttach: (SetupLibrary, UserDefaults) throws -> Void = { _, _ in }) async throws -> Rig {
    let synth = StoringSynth(stored: try stored ?? customDump())
    let fake = FakeMIDIDevice(name: "Setup \(UUID().uuidString.prefix(6))") { synth.respond($0) }
    let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("Korg01W-\(UUID().uuidString)", isDirectory: true)
    let library = SetupLibrary(folder: folder)
    let defaults = UserDefaults(suiteName: "Setup-\(UUID().uuidString)")!
    try beforeAttach(library, defaults)

    let engine = SynthEngine(inquiryTimeout: .milliseconds(150), dumpIdleTimeout: .seconds(3),
                             healthInterval: .seconds(30), sysExGap: .milliseconds(5), sysExBytesPerSecond: 400_000)
    let model = SynthModel(engine: engine, defaults: defaults, library: library)
    await model.attach()
    let (destination, source) = try await fake.ports()
    await model.selectOutput(PortChoice(uniqueID: destination.uniqueID, name: destination.name))
    await model.selectInput(PortChoice(uniqueID: source.uniqueID, name: source.name))
    return Rig(model: model, fake: fake, synth: synth, library: library, folder: folder, defaults: defaults)
}

@MainActor
struct SetupModelTests {
    @Test func editsGoIntoTheWorkingSetupAndShowAsNotYetWritten() async throws {
        let rig = try await makeRig()
        defer { rig.cleanUp(); withExtendedLifetime(rig.fake) {} }
        let model = rig.model
        #expect(model.refreshStatus == .done && !model.hasUnsentChanges)
        #expect(model.tracks[2].channel == 5 && model.tracks[2].volume == 60) // adopted from the synth

        model.setStatus(1, forTrack: 4)
        model.setMuted(true, forTrack: 4)
        model.setPanPosition(2, forTrack: 4)
        model.setTranspose(-12, forTrack: 4)
        model.setDetune(7, forTrack: 4)
        model.setLabel("Bass", forTrack: 4)
        let t = model.tracks[3]
        #expect(t.statusName == "INT" && t.muted && t.panPositionLabel == "L3" && t.transpose == -12 && t.detune == 7)
        for field in [TrackField.status, .muted, .panPosition, .transpose, .detune] {
            #expect(t.state(of: field) == .live, "\(field)")
        }
        #expect(t.state(of: .volume) == .synced)
        #expect(model.hasUnsentChanges)
        #expect(rig.synth.writes == 0) // setup-only edits send nothing

        model.discardChanges()
        #expect(!model.hasUnsentChanges && model.tracks[3].statusName == "BOTH" && !model.tracks[3].muted)
        #expect(model.tracks[3].label == "Bass") // labels live only in the library, so they are kept
    }

    @Test func sendSetupWritesVerifiesAndBacksUp() async throws {
        let original = try customDump()
        let rig = try await makeRig(stored: original)
        defer { rig.cleanUp(); withExtendedLifetime(rig.fake) {} }
        let model = rig.model

        model.setVolume(100, forTrack: 4)
        model.setProgram(142, forTrack: 4)
        model.setStatus(2, forTrack: 4)
        model.setChannel(11, forTrack: 4)
        model.setPanPosition(0, forTrack: 4)
        model.setEffectType(slot: 1, 1)
        model.setEffectBalance(index: 0, 90)
        #expect(model.hasUnsentChanges && model.canSendSetup)

        await model.sendSetup()
        guard case .verified = model.writeStatus else {
            Issue.record("expected verified, got \(model.writeStatus)")
            return
        }
        let song = try #require(try SequenceDump(parsing: rig.synth.stored).song(0))
        #expect(song.tracks[3].level == 100 && song.tracks[3].program == 142 && song.tracks[3].status == .ext)
        #expect(song.tracks[3].channel == 11 && song.tracks[3].blockChannel == 11 && song.tracks[3].pan.rawValue == 0)
        #expect(song.effects.type1 == 1 && song.effects.balance[0] == 90)
        #expect(song.tracks[2].level == 60 && song.tracks[2].channel == 5) // other tracks untouched

        #expect(!model.hasUnsentChanges)
        try await Task.sleep(for: .milliseconds(250)) // the live send's "sent" event arrives a moment after the write
        #expect(model.tracks[3].state(of: .volume) == .synced && model.tracks[3].state(of: .channel) == .synced)
        #expect(model.tracks[3].addressChannel == 11) // live messages now follow the track's new channel
        #expect(model.effectsState == .synced)

        let backup = try #require(model.lastBackupURL)
        #expect(try Data(contentsOf: backup) == Data(original), "the backup is what the synth held before the write")
        #expect(rig.library.backups().map(\.lastPathComponent) == [backup.lastPathComponent]) // exactly one backup
    }

    @Test func aWriteWithoutChangesLeavesTheSynthIdentical() async throws {
        let original = try customDump()
        let rig = try await makeRig(stored: original)
        defer { rig.cleanUp(); withExtendedLifetime(rig.fake) {} }
        await rig.model.testWriteWithoutChanges()
        guard case .verified = rig.model.writeStatus else {
            Issue.record("expected verified, got \(rig.model.writeStatus)")
            return
        }
        #expect(rig.synth.stored == original && rig.synth.writes == 1)
    }

    @Test func aFailedWriteSaysSoAndKeepsTheEdits() async throws {
        let rig = try await makeRig()
        defer { rig.cleanUp(); withExtendedLifetime(rig.fake) {} }
        rig.synth.rejectWrites = true
        rig.model.setStatus(0, forTrack: 1)
        await rig.model.sendSetup()
        guard case let .failed(message) = rig.model.writeStatus else {
            Issue.record("expected failed, got \(rig.model.writeStatus)")
            return
        }
        #expect(message.contains("refused"))
        #expect(rig.model.tracks[0].statusName == "OFF" && rig.model.hasUnsentChanges) // the edit is still there to retry
    }

    @Test func aSynthThatAltersTheWriteIsReportedWithWhatDiffers() async throws {
        let rig = try await makeRig()
        defer { rig.cleanUp(); withExtendedLifetime(rig.fake) {} }
        rig.synth.tamper = { $0.data[2920] ^= 1 }
        await rig.model.sendSetup()
        #expect(rig.model.writeStatus == .mismatch(["track data address"]))
    }

    @Test func liveMessagesKeepUsingTheTracksRealChannelUntilTheSetupIsSent() async throws {
        let rig = try await makeRig() // track 3 is really on channel 5 (wire 4)
        defer { rig.cleanUp(); withExtendedLifetime(rig.fake) {} }
        rig.model.setChannel(9, forTrack: 3)
        rig.model.setVolume(33, forTrack: 3)
        try await Task.sleep(for: .milliseconds(200))
        #expect(rig.fake.received.contains([0xB4, 0x07, 33]))
        #expect(!rig.fake.received.contains([0xB8, 0x07, 33]))
    }
}

@MainActor
struct UndoTests {
    private func makeUndoManager() -> UndoManager {
        let manager = UndoManager()
        manager.groupsByEvent = false // there is no run loop in a test, so groups are opened by hand
        return manager
    }

    private func edit(_ manager: UndoManager, _ change: () -> Void) {
        manager.beginUndoGrouping()
        change()
        manager.endUndoGrouping()
    }

    @Test func undoAndRedoRestoreTheWorkingSetup() async throws {
        let rig = try await makeRig()
        defer { rig.cleanUp(); withExtendedLifetime(rig.fake) {} }
        let model = rig.model
        let manager = makeUndoManager()
        model.undoManager = manager

        edit(manager) { model.setMuted(true, forTrack: 2) }
        edit(manager) { model.setEffectType(slot: 2, 19) }
        #expect(model.tracks[1].muted && model.effects.type2 == 19)

        manager.undo()
        #expect(model.effects.type2 == 0 && model.tracks[1].muted)
        manager.undo()
        #expect(!model.tracks[1].muted)
        #expect(!manager.canUndo && manager.canRedo)

        manager.redo()
        #expect(model.tracks[1].muted)
        manager.redo()
        #expect(model.effects.type2 == 19)
    }

    @Test func undoingAVolumeChangeSendsTheOldValueToTheSynth() async throws {
        let rig = try await makeRig()
        defer { rig.cleanUp(); withExtendedLifetime(rig.fake) {} }
        let model = rig.model
        let manager = makeUndoManager()
        model.undoManager = manager

        edit(manager) { model.setVolume(20, forTrack: 4) }
        try await Task.sleep(for: .milliseconds(150))
        manager.undo()
        try await Task.sleep(for: .milliseconds(150))
        #expect(model.tracks[3].volume == 127)
        #expect(rig.fake.received.contains([0xB3, 0x07, 20]) && rig.fake.received.contains([0xB3, 0x07, 127]))
    }

    @Test func aFaderDragIsOneUndoStep() async throws {
        let rig = try await makeRig()
        defer { rig.cleanUp(); withExtendedLifetime(rig.fake) {} }
        let model = rig.model
        let manager = makeUndoManager()
        model.undoManager = manager

        manager.beginUndoGrouping()
        for value in stride(from: 120, through: 20, by: -10) { model.setVolume(value, forTrack: 5) }
        manager.endUndoGrouping()
        #expect(model.tracks[4].volume == 20)
        manager.undo()
        #expect(model.tracks[4].volume == 127, "the whole drag should undo in one step")
        #expect(!manager.canUndo)
    }

    @Test func nothingBreaksWithoutAnUndoManager() async throws {
        let rig = try await makeRig()
        defer { rig.cleanUp(); withExtendedLifetime(rig.fake) {} }
        rig.model.setVolume(10, forTrack: 1) // no manager set: just no undo
        #expect(rig.model.tracks[0].volume == 10)
    }
}

@MainActor
struct LibraryModelTests {
    @Test func savingNeedsAReadSynthFirst() throws {
        let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("Korg01W-\(UUID().uuidString)")
        let model = SynthModel(engine: SynthEngine(), defaults: UserDefaults(suiteName: "Lib-\(UUID().uuidString)")!,
                               library: SetupLibrary(folder: folder))
        #expect(throws: SetupError.needsRefresh) { try model.saveAsNewSetup(name: "Nope") }
    }

    @Test func saveLoadModifyAndSaveAgain() async throws {
        let rig = try await makeRig()
        defer { rig.cleanUp(); withExtendedLifetime(rig.fake) {} }
        let model = rig.model
        #expect(model.currentSetupID == nil && !model.setupIsModified)

        let saved = try model.saveAsNewSetup(name: "Studio")
        #expect(model.currentSetupID == saved.id && model.savedSetups.map(\.name) == ["Studio"] && !model.setupIsModified)

        model.setVolume(10, forTrack: 7)
        model.setLabel("Pad", forTrack: 7)
        #expect(model.setupIsModified)
        try model.saveChanges()
        #expect(!model.setupIsModified)
        #expect(try rig.library.load(id: saved.id).tracks[6].settings.level == 10)
        #expect(model.savedSetups.count == 1, "saving changes must not create a second setup")

        model.setVolume(99, forTrack: 7)
        model.loadSetup(try rig.library.load(id: saved.id))
        #expect(model.tracks[6].volume == 10 && model.tracks[6].label == "Pad" && !model.setupIsModified)
        #expect(rig.synth.writes == 0, "loading a setup must not write to the synth")
    }

    @Test func aLoadedSetupShowsWhereItDiffersFromTheSynthAndIsNotSent() async throws {
        let rig = try await makeRig()
        defer { rig.cleanUp(); withExtendedLifetime(rig.fake) {} }
        let model = rig.model
        var other = try #require(Setup(name: "Other", song: 0, dump: try SequenceDump(parsing: loadFixtureBytes("empty-song.syx"))))
        other.tracks[0].settings.level = 33
        try rig.library.save(other)
        model.refreshLibrary()

        model.loadSetup(other)
        #expect(model.tracks[0].volume == 33 && model.tracks[0].state(of: .volume) == .live)
        #expect(model.hasUnsentChanges)
        #expect(rig.synth.writes == 0)
        let received = rig.fake.received
        #expect(!received.contains { $0.count == 3 && $0[0] == 0xB0 && $0[1] == 7 }, "no live volume was sent on load")
    }

    @Test func deleteRenameDuplicateAndExport() async throws {
        let rig = try await makeRig()
        defer { rig.cleanUp(); withExtendedLifetime(rig.fake) {} }
        let model = rig.model
        let saved = try model.saveAsNewSetup(name: "One")
        try model.renameSetup(saved.id, to: "Renamed")
        #expect(model.currentSetupName == "Renamed" && model.savedSetups.first?.name == "Renamed")

        let copy = try model.duplicateSetup(saved)
        #expect(model.savedSetups.count == 2 && copy.id != saved.id)

        let syx = try model.exportSyx(of: saved)
        let imported = try model.importSyx(syx, name: "Imported")
        #expect(imported.tracks.map(\.settings) == saved.tracks.map(\.settings) && imported.effects == saved.effects)
        #expect([UInt8](syx) == (try customDump()), "exporting a setup built from the synth's dump gives back that dump")

        try model.deleteSetup(saved.id)
        #expect(model.currentSetupID == nil && model.savedSetups.count == 2)
    }
}

@MainActor
struct RestoreOfferTests {
    /// A setup that differs from the factory-default fixture.
    private func savedSetup() throws -> Setup {
        var setup = try #require(Setup(name: "Gig", song: 0, dump: try SequenceDump(parsing: loadFixtureBytes("song-dump.syx"))))
        setup.tracks[0].settings.program = 142
        setup.tracks[2].settings.level = 60
        setup.tracks[5].settings.channel = 12
        return setup
    }

    private func rigWithSavedSetup(stored: [UInt8]) async throws -> (Rig, Setup) {
        let setup = try savedSetup()
        let rig = try await makeRig(stored: stored) { library, defaults in
            try library.save(setup)
            defaults.set(setup.id.uuidString, forKey: SynthModel.lastSetupKey)
        }
        return (rig, setup)
    }

    @Test func aFreshlyBootedSynthIsOfferedTheLastSetupAndNothingIsWrittenUntilAccepted() async throws {
        let (rig, setup) = try await rigWithSavedSetup(stored: loadFixtureBytes("song-dump.syx"))
        defer { rig.cleanUp(); withExtendedLifetime(rig.fake) {} }
        let model = rig.model
        #expect(model.restoreOffer?.id == setup.id)
        #expect(rig.synth.writes == 0)

        await model.restoreOffered()
        guard case .verified = model.writeStatus else {
            Issue.record("expected verified, got \(model.writeStatus)")
            return
        }
        let song = try #require(try SequenceDump(parsing: rig.synth.stored).song(0))
        #expect(song.tracks[0].program == 142 && song.tracks[2].level == 60 && song.tracks[5].channel == 12)
        #expect(model.restoreOffer == nil && !model.hasUnsentChanges)
        #expect(model.currentSetupID == setup.id)
    }

    @Test func aSynthWithSomethingOnItIsNotOffered() async throws {
        let (rig, _) = try await rigWithSavedSetup(stored: customDump()) // channel and level changed: not factory-default
        defer { rig.cleanUp(); withExtendedLifetime(rig.fake) {} }
        #expect(rig.model.restoreOffer == nil)
    }

    @Test func dismissingTheOfferSticks() async throws {
        let (rig, _) = try await rigWithSavedSetup(stored: loadFixtureBytes("song-dump.syx"))
        defer { rig.cleanUp(); withExtendedLifetime(rig.fake) {} }
        #expect(rig.model.restoreOffer != nil)
        rig.model.dismissRestoreOffer()
        #expect(rig.model.restoreOffer == nil)
        await rig.model.refresh()
        #expect(rig.model.restoreOffer == nil, "a refresh must not bring a dismissed offer back")
    }

    @Test func noOfferWithoutALibrarySetup() async throws {
        let rig = try await makeRig(stored: loadFixtureBytes("song-dump.syx"))
        defer { rig.cleanUp(); withExtendedLifetime(rig.fake) {} }
        #expect(rig.model.restoreOffer == nil)
    }
}

@MainActor
struct NewSetupTests {
    @Test func resetsEverythingToDefaultsAndSendsNothing() async throws {
        let rig = try await makeRig() // track 3 is on channel 5 at level 60
        defer { rig.cleanUp(); withExtendedLifetime(rig.fake) {} }
        let model = rig.model
        let saved = try model.saveAsNewSetup(name: "Studio")
        model.setLabel("Bass", forTrack: 1)
        model.setVolume(10, forTrack: 2)
        model.setPan(0, forTrack: 3)
        model.setStatus(1, forTrack: 4)
        model.setEffectType(slot: 1, 5)
        try await Task.sleep(for: .milliseconds(150))
        let sentBefore = rig.fake.received.count

        model.newSetup()

        for track in model.tracks {
            #expect(track.setup == .defaults(track: track.id), "track \(track.id)")
            #expect(track.pan == 64 && track.program == 0 && track.volume == 127 && track.channel == track.id)
        }
        #expect(model.effects == .factoryDefault && model.workingSetupIsBlank)
        #expect(model.currentSetupID == nil && model.currentSetupName == "Untitled setup" && !model.setupIsModified)
        #expect(model.savedSetups.map(\.id) == [saved.id], "the library is untouched")
        try await Task.sleep(for: .milliseconds(150))
        #expect(rig.fake.received.count == sentBefore && rig.synth.writes == 0, "nothing is sent to the synth")
    }

    @Test func showsWhereTheDefaultsDifferFromTheSynth() async throws {
        let rig = try await makeRig() // the synth holds track 3 on channel 5 at level 60
        defer { rig.cleanUp(); withExtendedLifetime(rig.fake) {} }
        rig.model.newSetup()
        #expect(rig.model.tracks[2].state(of: .channel) == .live && rig.model.tracks[2].state(of: .volume) == .live)
        #expect(rig.model.tracks[2].addressChannel == 5, "live messages still go where the synth's track really is")
        #expect(rig.model.hasUnsentChanges)

        await rig.model.sendSetup() // and sending writes the defaults
        let song = try #require(try SequenceDump(parsing: rig.synth.stored).song(0))
        #expect(song.tracks[2].channel == 3 && song.tracks[2].level == 127)
    }

    @Test func asksFirstOnlyWhenSettingsWouldBeLost() async throws {
        let rig = try await makeRig()
        defer { rig.cleanUp(); withExtendedLifetime(rig.fake) {} }
        let model = rig.model

        // The synth's own values, never edited and not in the library: not blank, but unsaved.
        #expect(model.newSetupNeedsConfirmation)
        model.newSetup()
        #expect(!model.newSetupNeedsConfirmation, "already blank: nothing to lose")

        model.setVolume(50, forTrack: 1)
        #expect(model.newSetupNeedsConfirmation, "an unsaved edit")
        try model.saveAsNewSetup(name: "Saved")
        #expect(!model.newSetupNeedsConfirmation, "saved and unchanged: safe to leave")
        model.setVolume(60, forTrack: 1)
        #expect(model.newSetupNeedsConfirmation, "a saved setup with unsaved edits")
    }

    @Test func canBeUndone() async throws {
        let rig = try await makeRig()
        defer { rig.cleanUp(); withExtendedLifetime(rig.fake) {} }
        let manager = UndoManager()
        manager.groupsByEvent = false
        rig.model.undoManager = manager

        manager.beginUndoGrouping()
        rig.model.newSetup()
        manager.endUndoGrouping()
        #expect(rig.model.workingSetupIsBlank)

        manager.undo()
        #expect(rig.model.tracks[2].channel == 5 && rig.model.tracks[2].volume == 60, "the synth's values are back")
        manager.redo()
        #expect(rig.model.workingSetupIsBlank)
    }
}

@MainActor
struct ApplyToSoundTests {
    /// The messages that went out after the song data was written, oldest first.
    private func sentAfterTheWrite(_ fake: FakeMIDIDevice) -> [[UInt8]] {
        let received = fake.received
        guard let write = received.lastIndex(where: { $0.count > 3000 && $0.starts(with: [0xF0, 0x42, 0x30, 0x2B, 0x48]) }) else { return [] }
        return Array(received[(write + 1)...])
    }

    @Test func aWriteIsFollowedByTheLiveProgramsLevelsAndPans() async throws {
        let rig = try await makeRig() // track 3 is on channel 5 at level 60
        defer { rig.cleanUp(); withExtendedLifetime(rig.fake) {} }
        let model = rig.model

        model.setProgram(142, forTrack: 1) // B42 on track 1 (channel 1)
        model.setVolume(80, forTrack: 4)
        model.setPan(0, forTrack: 6)
        try await Task.sleep(for: .milliseconds(200))
        await model.sendSetup()
        guard case .verified = model.writeStatus else {
            Issue.record("expected verified, got \(model.writeStatus)")
            return
        }
        try await Task.sleep(for: .milliseconds(700))

        let after = sentAfterTheWrite(rig.fake)
        // Track 1: bank select, then program change to 42 (bank B), on channel 1.
        #expect(after.contains([0xB0, 0x00, 0x00]) && after.contains([0xB0, 0x20, 0x01]) && after.contains([0xC0, 42]))
        // Tracks 3 and 5 are both on channel 5 (wire 4) in this rig, and a channel message reaches
        // every track on its channel, so one level goes out for it: the later track's (127).
        #expect(after.contains([0xB4, 0x07, 127]) && after.contains([0xB3, 0x07, 80]))
        #expect(after.contains([0xB5, 0x0A, 0]))
        // Fifteen channels are in use, and each gets a program change, a level and a pan.
        #expect(after.filter { $0.first.map { $0 & 0xF0 == 0xC0 } ?? false }.count >= 15, "a program change per channel")
        #expect(after.filter { $0.count == 3 && $0[0] & 0xF0 == 0xB0 && $0[1] == 0x07 }.count == 15, "a level per channel")
        #expect(after.filter { $0.count == 3 && $0[0] & 0xF0 == 0xB0 && $0[1] == 0x0A }.count == 15, "a pan per channel")
    }

    @Test func allProgramsGoBeforeAnyLevelOrPan() async throws {
        let rig = try await makeRig()
        defer { rig.cleanUp(); withExtendedLifetime(rig.fake) {} }
        await rig.model.sendSetup()
        try await Task.sleep(for: .milliseconds(700))
        let after = sentAfterTheWrite(rig.fake)

        func lastIndex(where test: ([UInt8]) -> Bool) -> Int? { after.lastIndex(where: test) }
        func firstIndex(where test: ([UInt8]) -> Bool) -> Int? { after.firstIndex(where: test) }
        let lastProgram = try #require(lastIndex { $0.first.map { $0 & 0xF0 == 0xC0 } ?? false })
        let firstLevel = try #require(firstIndex { $0.count == 3 && $0[0] & 0xF0 == 0xB0 && $0[1] == 0x07 })
        let lastLevel = try #require(lastIndex { $0.count == 3 && $0[0] & 0xF0 == 0xB0 && $0[1] == 0x07 })
        let firstPan = try #require(firstIndex { $0.count == 3 && $0[0] & 0xF0 == 0xB0 && $0[1] == 0x0A })
        #expect(lastProgram < firstLevel, "a program change can reset a level, so it goes first")
        #expect(lastLevel < firstPan)
    }

    @Test func aFailedWriteDoesNotTouchTheSound() async throws {
        let rig = try await makeRig()
        defer { rig.cleanUp(); withExtendedLifetime(rig.fake) {} }
        rig.synth.rejectWrites = true
        let before = rig.fake.received.count
        await rig.model.sendSetup()
        try await Task.sleep(for: .milliseconds(500))
        let programChanges = rig.fake.received.dropFirst(before).filter { $0.first.map { $0 & 0xF0 == 0xC0 } ?? false }
        #expect(programChanges.isEmpty, "nothing is applied when the synth refused the write")
    }
}


@MainActor
struct UncheckedWriteTests {
    @Test func aWriteTheSynthConfirmedButCouldNotBeCheckedStillReachesTheSound() async throws {
        let rig = try await makeRig()
        defer { rig.cleanUp(); withExtendedLifetime(rig.fake) {} }
        rig.synth.skipReadsAfterWrite = 99 // every check goes unanswered
        rig.model.setProgram(142, forTrack: 1)
        try await Task.sleep(for: .milliseconds(200))
        await rig.model.sendSetup()
        guard case let .failed(message) = rig.model.writeStatus else {
            Issue.record("expected the unchecked warning, got \(rig.model.writeStatus)")
            return
        }
        #expect(message.hasPrefix("The synth confirmed the setup but didn't answer when it was checked"))
        try await Task.sleep(for: .milliseconds(700))
        let programChanges = rig.fake.received.filter { $0.first == 0xC0 }
        #expect(programChanges.last == [0xC0, 42], "the confirmed write is applied to the sound")
    }
}

@MainActor
struct ApplyLiveStateSwitchTests {
    @Test func turningItOffSendsNothingLiveAfterAWrite() async throws {
        let rig = try await makeRig()
        defer { rig.cleanUp(); withExtendedLifetime(rig.fake) {} }
        rig.model.applyLiveStateAfterSend = false
        let before = rig.fake.received.count
        await rig.model.sendSetup()
        guard case .verified = rig.model.writeStatus else {
            Issue.record("expected verified, got \(rig.model.writeStatus)")
            return
        }
        try await Task.sleep(for: .milliseconds(500))
        let channelMessages = rig.fake.received.dropFirst(before).filter { ($0.first ?? 0xF0) < 0xF0 }
        #expect(channelMessages.isEmpty, "with the switch off, a send is the song data only: \(channelMessages.count) messages")
    }

    @Test func theChoiceIsRemembered() throws {
        let suite = "Switch-\(UUID().uuidString)"
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("sw-\(UUID().uuidString)")
        let first = SynthModel(engine: SynthEngine(), defaults: UserDefaults(suiteName: suite)!, library: SetupLibrary(folder: dir))
        #expect(first.applyLiveStateAfterSend, "on by default")
        first.applyLiveStateAfterSend = false
        let second = SynthModel(engine: SynthEngine(), defaults: UserDefaults(suiteName: suite)!, library: SetupLibrary(folder: dir))
        #expect(!second.applyLiveStateAfterSend)
    }
}

