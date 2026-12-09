// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Korg01WProtocol
import Testing
@testable import SynthEngine

/// A track's FX send is its pan bus: on is A and B, off is bus C+D, which skips Effect 1.
@MainActor
struct FXSendTests {
    private func makeModel() -> SynthModel {
        SynthModel(defaults: UserDefaults(suiteName: "FXSendTests-\(UUID().uuidString)")!)
    }

    @Test func tracksStartWithTheSendOn() {
        let model = makeModel()
        #expect(model.tracks.allSatisfy { $0.fxSendOn && $0.wetPanPosition == nil })
    }

    @Test func offPutsTheTrackOnBusCDAndRemembersItsPan() {
        let model = makeModel()
        model.setPanPosition(8, forTrack: 3)
        model.setFXSend(false, forTrack: 3)
        let track = model.tracks[2]
        #expect(!track.fxSendOn)
        #expect(track.panPosition == 12 && track.setup.settings.pan.rawValue == 12)
        #expect(track.panPositionLabel == "Bus C+D")
        #expect(track.wetPanPosition == 8)
        #expect(model.tracks[0].fxSendOn && model.tracks[3].fxSendOn) // other tracks untouched
    }

    @Test func onRestoresThePanPositionAndSlider() {
        let model = makeModel()
        model.setPanPosition(8, forTrack: 3)
        let slider = model.tracks[2].pan
        model.setFXSend(false, forTrack: 3)
        model.setFXSend(true, forTrack: 3)
        let track = model.tracks[2]
        #expect(track.fxSendOn && track.panPosition == 8 && track.pan == slider)
        #expect(track.wetPanPosition == nil)
    }

    @Test func turningOffAndOnLeavesTheSetupUnchanged() {
        let model = makeModel()
        let before = model.tracks.map(\.setup)
        model.setFXSend(false, forTrack: 5)
        #expect(model.tracks.map(\.setup) != before)
        model.setFXSend(true, forTrack: 5)
        #expect(model.tracks.map(\.setup) == before)
    }

    @Test func choosingABusFromThePickerRemembersThePanPositionToo() {
        let model = makeModel()
        model.setPanPosition(8, forTrack: 2)
        model.setPanPosition(13, forTrack: 2) // from A…B onto bus D
        #expect(!model.tracks[1].fxSendOn && model.tracks[1].wetPanPosition == 8)
        model.setFXSend(true, forTrack: 2)
        #expect(model.tracks[1].panPosition == 8 && model.tracks[1].fxSendOn)
    }

    @Test func onWithNothingRememberedGoesToTheCentre() {
        let model = makeModel()
        model.tracks[1].setup.settings.pan = StoredPan(rawValue: 13) // as loaded from a song already on bus D
        #expect(!model.tracks[1].fxSendOn && model.tracks[1].wetPanPosition == nil)
        model.setFXSend(true, forTrack: 2)
        #expect(model.tracks[1].panPosition == 5 && model.tracks[1].fxSendOn)
    }

    @Test func allAndProgramCountAsOnAndAreRestored() {
        let model = makeModel()
        for position in [14, 15] {
            model.setPanPosition(position, forTrack: 4)
            #expect(model.tracks[3].fxSendOn, "position \(position)")
            model.setFXSend(false, forTrack: 4)
            #expect(model.tracks[3].wetPanPosition == position)
            model.setFXSend(true, forTrack: 4)
            #expect(model.tracks[3].panPosition == position)
        }
    }

    @Test func busCAndDCountAsOffAndKeepTheMemory() {
        let model = makeModel()
        model.setPanPosition(3, forTrack: 1)
        model.setFXSend(false, forTrack: 1)
        for bus in [11, 13] {
            model.setPanPosition(bus, forTrack: 1) // switching between dry buses stays off
            #expect(!model.tracks[0].fxSendOn && model.tracks[0].wetPanPosition == 3, "bus \(bus)")
        }
    }

    @Test func movingTheSliderOrPickingAB_TurnsTheSendBackOn() {
        let model = makeModel()
        model.setPanPosition(3, forTrack: 1)
        model.setFXSend(false, forTrack: 1)
        model.setPan(100, forTrack: 1)
        #expect(model.tracks[0].fxSendOn && model.tracks[0].wetPanPosition == nil)

        model.setFXSend(false, forTrack: 2)
        model.setPanPosition(2, forTrack: 2)
        #expect(model.tracks[1].fxSendOn && model.tracks[1].wetPanPosition == nil)
    }

    @Test func aChangeCanBeUndone() {
        let model = makeModel()
        let manager = UndoManager()
        manager.groupsByEvent = false
        model.undoManager = manager
        manager.beginUndoGrouping()
        model.setFXSend(false, forTrack: 1)
        manager.endUndoGrouping()
        #expect(!model.tracks[0].fxSendOn)
        manager.undo()
        #expect(model.tracks[0].fxSendOn && model.tracks[0].panPosition == 5 && model.tracks[0].wetPanPosition == nil)
    }

    @Test func theSwitchIsWrittenToTheSongAsThePanByte() throws {
        let model = makeModel()
        model.setFXSend(false, forTrack: 1)
        var dump = try SequenceDump(parsing: loadFixtureBytes("song-dump.syx"))
        try dump.setTrack(model.tracks[0].setup.settings, track: 0, song: 0) // the track index is 0-based
        #expect(try #require(dump.song(0)).tracks[0].pan.rawValue == 12)
    }

    @Test func theRememberedPanSurvivesSavingAndLoadingASetup() throws {
        var setup = TrackSetup.defaults(track: 1)
        setup.wetPanPosition = 7
        let decoded = try JSONDecoder().decode(TrackSetup.self, from: JSONEncoder().encode(setup))
        #expect(decoded.wetPanPosition == 7)
    }

    @Test func setupsSavedBeforeTheSwitchStillLoad() throws {
        let data = try JSONEncoder().encode(TrackSetup.defaults(track: 2))
        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        object.removeValue(forKey: "wetPanPosition")
        let old = try JSONSerialization.data(withJSONObject: object)
        #expect(try JSONDecoder().decode(TrackSetup.self, from: old).wetPanPosition == nil)
    }

    @Test func theNoteNamesTheEffectPlacement() {
        let model = makeModel()
        #expect(model.fxSendOffNote.contains("Effect 2"))
        let notes = Set(EffectPlacement.allCases.map(\.busCDNote))
        #expect(notes.count == 3)
        model.setEffectPlacement(.parallel1)
        #expect(model.fxSendOffNote.contains("balance to 0"))
    }
}
