// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Korg01WProtocol
import Testing
@testable import SynthEngine

/// The sample model behind the SwiftUI previews: filled with sample data, and never touching CoreMIDI.
@MainActor
struct PreviewModelTests {
    @Test func everyScenarioBuildsWithSixteenTracks() {
        for scenario in PreviewScenario.allCases {
            let model = SynthModel.preview(scenario)
            #expect(model.tracks.count == 16)
            #expect(model.tracks.map(\.id) == Array(1 ... 16))
        }
    }

    @Test func connectedScenarioIsInStepWithTheSynth() {
        let model = SynthModel.preview(.connected)
        #expect(model.isConnected && model.modeIsSequencer)
        #expect(model.tracks.allSatisfy { $0.stored != nil && $0.state(of: .volume) == .synced })
        #expect(model.effectsState == .synced)
        #expect(model.programNames?.count == 200)
        #expect(model.savedSetups.count == 3)
        #expect(!model.monitorEntries(filter: MonitorFilter()).isEmpty)
    }

    @Test func unsentChangesScenarioShowsMarkersThatDiffer() {
        let model = SynthModel.preview(.unsentChanges)
        #expect(model.hasUnsentChanges)
        #expect(model.tracks[0].state(of: .volume) == .live)
        #expect(model.effectsState == .live)
    }

    @Test func disconnectedScenarioHasNothingRead() {
        let model = SynthModel.preview(.disconnected)
        #expect(!model.isConnected && model.status == .idle)
        #expect(model.tracks.allSatisfy { $0.stored == nil })
    }

    @Test func startAndPortActionsDoNothingInAPreview() async {
        let model = SynthModel.preview(.connected)
        await model.start() // returns at once: no CoreMIDI, no endless polling loop
        await model.selectOutput(nil)
        await model.reconnect()
        model.refreshPorts()
        #expect(model.isConnected)
        #expect(model.outputs.count == 2 && model.selectedOutput?.name == "USB MIDI Interface")
    }

    @Test func eachCallGetsItsOwnModel() {
        let a = SynthModel.preview(.connected)
        let b = SynthModel.preview(.connected)
        a.setVolume(5, forTrack: 1)
        #expect(b.tracks[0].volume == 110)
    }
}

@MainActor
struct StripStatesPreviewTests {
    @Test func theSixStripsAreInTheSixStatesOfTheDesign() {
        let model = SynthModel.preview(.stripStates)
        let t = model.tracks
        #expect(t[0].state(of: .volume) == .synced && t[0].state(of: .program) == .synced && t[0].state(of: .panPosition) == .synced)
        #expect(t[1].state(of: .volume) == .live)
        #expect(t[2].state(of: .program) == .pending)
        #expect(t[3].state(of: .program) == .conflict)
        #expect(t[4].state(of: .program) == .unknown && t[4].state(of: .volume) == .unknown)
        #expect(!t[5].fxSendOn && t[5].muted && t[5].panPositionLabel == "Bus C+D")
        #expect(t[5].transpose == 12)
        #expect(t.prefix(6).allSatisfy { $0.program == 109 || $0.id == 4 })
    }
}
