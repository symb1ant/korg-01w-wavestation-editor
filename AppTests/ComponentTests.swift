// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import Testing
@testable import Korg01WEditor
@testable import SynthEngine
import Korg01WProtocol

/// The pure parts of the shared components (`App/Components/`).
@MainActor
struct ComponentTests {
    // MARK: LED

    @Test func eachSyncStateHasItsOwnShapeAndLegend() {
        let states: [FieldState] = [.synced, .live, .pending, .conflict, .unknown]
        let shapes = states.map(\.ledStyle.shape)
        #expect(shapes == [.circle, .diamond, .square, .triangle, .ring], "shape carries the state without colour")
        #expect(states.map(\.legendText) == ["Same as synth", "Not sent", "Sending", "Different", "Not read"])
        #expect(Set(states.map(\.ledStyle.color.description)).count == 5, "five distinct colours")
    }

    @Test func ledColoursAreTheSpecifiedOnes() {
        #expect(FieldState.synced.ledStyle.color == Theme.ledSynced)
        #expect(FieldState.live.ledStyle.color == Theme.ledLive)
        #expect(FieldState.pending.ledStyle.color == Theme.ledPending)
        #expect(FieldState.conflict.ledStyle.color == Theme.ledConflict)
        #expect(FieldState.unknown.ledStyle.color == Theme.ledUnknown)
    }

    @Test func onlyTheLitShapesGlow() {
        #expect(FieldState.synced.ledStyle.glows && FieldState.live.ledStyle.glows && FieldState.pending.ledStyle.glows)
        #expect(!FieldState.conflict.ledStyle.glows && !FieldState.unknown.ledStyle.glows)
    }

    @Test func everyMessageSeverityHasADistinctShapeOrColour() {
        let severities: [LineMessage.Severity] = [.error, .warning, .progress, .prompt, .success, .hint]
        let styles = severities.map(\.ledStyle)
        for i in styles.indices {
            for j in styles.indices where i < j {
                #expect(styles[i] != styles[j], "\(severities[i]) and \(severities[j]) look the same")
            }
        }
    }

    // MARK: Knob

    @Test func theKnobSweepsFromMinus135To135Degrees() {
        #expect(KnobMath.angle(forFraction: 0) == -135)
        #expect(KnobMath.angle(forFraction: 0.5) == 0)
        #expect(KnobMath.angle(forFraction: 1) == 135)
        #expect(KnobMath.angle(forFraction: -1) == -135 && KnobMath.angle(forFraction: 2) == 135, "clamped")
    }

    @Test func aKnobFractionIsClampedToItsRange() {
        #expect(KnobMath.fraction(of: 64, in: 0 ... 127) == 64.0 / 127.0)
        #expect(KnobMath.fraction(of: -5, in: 0 ... 127) == 0)
        #expect(KnobMath.fraction(of: 500, in: 0 ... 127) == 1)
        #expect(KnobMath.fraction(of: -12, in: -12 ... 12) == 0)
        #expect(KnobMath.fraction(of: 5, in: 5 ... 5) == 0, "a zero-width range does not divide by zero")
    }

    @Test func draggingUpTurnsAKnobUpAndDownTurnsItDown() {
        let range = 0.0 ... 100.0
        #expect(KnobMath.value(draggedFrom: 50, translationY: -75, in: range, travel: 150) == 100)
        #expect(KnobMath.value(draggedFrom: 50, translationY: -15, in: range, travel: 150) == 60)
        #expect(KnobMath.value(draggedFrom: 50, translationY: 15, in: range, travel: 150) == 40)
        #expect(KnobMath.value(draggedFrom: 50, translationY: 0, in: range) == 50, "a click changes nothing")
        #expect(KnobMath.value(draggedFrom: 90, translationY: -300, in: range) == 100, "clamped at the top")
        #expect(KnobMath.value(draggedFrom: 10, translationY: 300, in: range) == 0, "clamped at the bottom")
    }

    @Test func aKnobArcRunsFromTheStartOrFromTheCentre() {
        #expect(KnobMath.arc(forFraction: 0.75, fromCentre: false) == (0, 0.75))
        #expect(KnobMath.arc(forFraction: 0.75, fromCentre: true) == (0.5, 0.75))
        #expect(KnobMath.arc(forFraction: 0.25, fromCentre: true) == (0.25, 0.5))
        #expect(KnobMath.arc(forFraction: 0.5, fromCentre: true) == (0.5, 0.5), "a signed zero draws nothing")
    }

    // MARK: Fader

    @Test func theFaderCapIsAtTheTopAt127AndTheBottomAtZero() {
        #expect(FaderMath.capTop(value: 127, height: 400) == 0)
        #expect(FaderMath.capTop(value: 0, height: 400) == 400 - FaderMath.capHeight)
        #expect(FaderMath.capTop(value: 64, height: 400) > FaderMath.capTop(value: 100, height: 400))
        #expect(FaderMath.capTop(value: 0, height: 10) == 0, "a track shorter than the cap does not go negative")
    }

    @Test func thePointerPositionGivesBackTheValueUnderTheCapCentre() {
        for height in [120.0, 400, 700] {
            for value in 0 ... 127 {
                let centre = FaderMath.capTop(value: value, height: CGFloat(height)) + FaderMath.capHeight / 2
                #expect(FaderMath.value(forPointerY: centre, height: CGFloat(height)) == value, "value \(value) at height \(height)")
            }
        }
    }

    @Test func thePointerBeyondTheEndsIsClamped() {
        #expect(FaderMath.value(forPointerY: -50, height: 400) == 127)
        #expect(FaderMath.value(forPointerY: 900, height: 400) == 0)
    }

    @Test func theScaleMarksSitOnTheCapCentreTravel() {
        #expect(FaderMath.markY(index: 0, count: 9, height: 400) == FaderMath.capHeight / 2)
        #expect(FaderMath.markY(index: 8, count: 9, height: 400) == 400 - FaderMath.capHeight / 2)
        // 127 / 96 / 64 / 32 / 0 are every second mark of the nine: 96 is a quarter of the way down.
        let quarter = FaderMath.markY(index: 2, count: 9, height: 400)
        #expect(quarter == FaderMath.capHeight / 2 + (400 - FaderMath.capHeight) / 4)
    }

    // MARK: Stepper

    @Test func steppingStaysInsideTheRange() {
        #expect(Stepping.moved(5, by: 1, in: 1 ... 16) == 6)
        #expect(Stepping.moved(16, by: 1, in: 1 ... 16) == 16)
        #expect(Stepping.moved(1, by: -1, in: 1 ... 16) == 1)
        #expect(Stepping.moved(-24, by: -5, in: -24 ... 24) == -24)
        #expect(Stepping.moved(20, by: 10, in: -24 ... 24) == 24)
    }
}

/// What a channel strip works out from its track.
@MainActor
struct StripSummaryTests {
    private func preview(_ scenario: PreviewScenario = .connected) -> SynthModel { SynthModel.preview(scenario) }

    @Test func theTopLEDIsTheWorstOfProgramChannelStatusAndMute() {
        let model = preview(.stripStates)
        #expect(StripSummary.state(for: model.tracks[0]) == .synced)
        #expect(StripSummary.state(for: model.tracks[2]) == .pending, "program sending")
        #expect(StripSummary.state(for: model.tracks[3]) == .conflict, "program differs")
        #expect(StripSummary.state(for: model.tracks[4]) == .unknown, "not read")
    }

    @Test func channelStatusAndMuteMismatchesShowOnTheTopLEDToo() {
        let model = preview()
        #expect(StripSummary.state(for: model.tracks[0]) == .synced)
        model.setChannel(9, forTrack: 1)
        #expect(StripSummary.state(for: model.tracks[0]) == .live)
        model.discardChanges()
        model.setStatus(2, forTrack: 2)
        #expect(StripSummary.state(for: model.tracks[1]) == .live)
        model.discardChanges()
        model.setMuted(true, forTrack: 3)
        #expect(StripSummary.state(for: model.tracks[2]) == .live)
    }

    @Test func aConflictBeatsNotSentBeatsSending() {
        var track = preview().tracks[0]
        track.setup.settings.channel = 9           // not sent
        track.pending.insert(.program)             // sending
        #expect(StripSummary.state(for: track) == .live)
        track.conflicts.insert(.status)            // different
        #expect(StripSummary.state(for: track) == .conflict)
    }

    @Test func theTooltipSaysWhichFieldsAreInTheState() {
        let model = preview()
        #expect(StripSummary.tooltip(for: model.tracks[0]) == "Same as the synth.")
        model.setChannel(9, forTrack: 1)
        model.setMuted(true, forTrack: 1)
        #expect(StripSummary.tooltip(for: model.tracks[0]) == "Not saved on the synth yet. Choose Send Setup. (channel, mute)")
    }

    @Test func theSeverityOrderIsConflictLiveSendingUnknownSynced() {
        let order: [FieldState] = [.conflict, .live, .pending, .unknown, .synced]
        #expect(order.map(\.severityRank) == [4, 3, 2, 1, 0])
    }

    @Test func theSettingsButtonShowsTransposeAndDetuneOrDots() {
        let model = preview()
        #expect(StripSummary.settingsText(for: model.tracks[0]) == "• • •")
        #expect(StripSummary.settingsText(for: model.tracks[2]) == "+12 ST")
        #expect(StripSummary.settingsText(for: model.tracks[3]) == "-7 CT")
        model.setTranspose(-5, forTrack: 4)
        #expect(StripSummary.settingsText(for: model.tracks[3]) == "-5 ST · -7 CT")
    }

    @Test func theProgramLCDText() {
        let model = preview()
        #expect(StripSummary.numberText(for: model.tracks[2]) == "03" && StripSummary.numberText(for: model.tracks[15]) == "16")
        #expect(StripSummary.labelText(for: model.tracks[2]) == "Lead")
        #expect(StripSummary.labelText(for: model.tracks[15]) == "—", "an unnamed track shows a dash")
        #expect(model.tracks[2].programLabel == "B09")
    }
}

@MainActor
struct MixerLayoutTests {
    @Test func stripsShareTheWidthBetweenSixtySixAndOneHundredFour() {
        #expect(MixerView.stripWidth(forPageWidth: 1210) > 66 && MixerView.stripWidth(forPageWidth: 1210) < 68, "1440 pt window, 230 pt sidebar")
        #expect(MixerView.stripWidth(forPageWidth: 3000) == 104)
        #expect(MixerView.stripWidth(forPageWidth: 700) == 66, "narrower pages scroll instead")
        #expect(MixerView.stripWidth(forPageWidth: 1500) > MixerView.stripWidth(forPageWidth: 1300))
    }
}

/// The top bar's text.
@MainActor
struct ChromeBarTextTests {
    @Test func aConnectedSynthShowsItsModelInterfaceAndChannel() {
        let display = ConnectionDisplay.make(status: .connected(DeviceInfo(modelName: "01/W FD", globalChannel: 1)), interfaceName: "M-Audio AIR")
        #expect(display.title == "01/W FD")
        #expect(display.subtitle == "M-AUDIO AIR · GLOBAL CH 1")
        #expect(display.led.color == Theme.ledSynced && display.led.shape == .circle)
        #expect(display.spoken == "01/W FD · Global Channel 1")
    }

    @Test func aConnectedSynthWithoutAChannelOrInterfaceStillReads() {
        let display = ConnectionDisplay.make(status: .connected(DeviceInfo(modelName: "01/W FD", globalChannel: nil)), interfaceName: nil)
        #expect(display.subtitle == "" && display.spoken == "01/W FD")
    }

    @Test func everyOtherConnectionStatusHasItsOwnWordsAndLight() {
        let cases: [(ConnectionStatus, String, Color)] = [
            (.idle, "Choose MIDI interface", Theme.ledUnknown),
            (.connecting, "Connecting…", Theme.ledPending),
            (.noReply, "Synth not responding", Theme.ledPending),
            (.unexpectedDevice("Other Synth"), "Unexpected device", Theme.ledPending),
            (.portMissing("USB MIDI"), "MIDI port missing", Theme.ledConflict),
            (.failed("No access"), "MIDI error", Theme.ledConflict),
        ]
        for (status, title, colour) in cases {
            let display = ConnectionDisplay.make(status: status, interfaceName: "Interface")
            #expect(display.title == title, "\(status)")
            #expect(display.led.color == colour, "\(status)")
        }
        #expect(ConnectionDisplay.make(status: .portMissing("USB MIDI"), interfaceName: nil).subtitle == "USB MIDI")
        #expect(ConnectionDisplay.make(status: .unexpectedDevice("Other Synth"), interfaceName: nil).spoken == "Unexpected device: Other Synth")
        #expect(ConnectionDisplay.make(status: .idle, interfaceName: nil).led.shape == .ring, "nothing chosen is a hollow ring")
    }

    @Test func theSongDisplayIsUpperCase() {
        let text = SongDisplayText.make(songIndex: 0, songName: "Sample Song", modeName: "Sequencer", setupName: "Studio Template",
                                        isSaved: true, isModified: false)
        #expect(text == SongDisplayText(songLine: "SONG 0", nameLine: "SAMPLE SONG", modeLine: "SEQUENCER MODE", setupLine: "STUDIO TEMPLATE"))
    }

    @Test func theSetupLineSaysEditedOrNotSaved() {
        let edited = SongDisplayText.make(songIndex: 2, songName: nil, modeName: nil, setupName: "Live Rig", isSaved: true, isModified: true)
        #expect(edited.setupLine == "LIVE RIG · EDITED" && edited.nameLine == "—" && edited.modeLine == "MODE UNKNOWN" && edited.songLine == "SONG 2")
        let unsaved = SongDisplayText.make(songIndex: 0, songName: nil, modeName: "Global", setupName: "Untitled setup", isSaved: false, isModified: false)
        #expect(unsaved.setupLine == "UNTITLED SETUP · NOT SAVED" && unsaved.modeLine == "GLOBAL MODE")
        let both = SongDisplayText.make(songIndex: 0, songName: nil, modeName: nil, setupName: "X", isSaved: false, isModified: true)
        #expect(both.setupLine == "X · NOT SAVED", "an unsaved setup is not saved, edited or not")
    }
}

@MainActor
struct SidebarTextTests {
    @Test func aSetupRowSaysTheSongAndWhenItWasSavedInUpperCase() {
        let utc = TimeZone(identifier: "UTC")!
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        let date = calendar.date(from: DateComponents(year: 2026, month: 10, day: 20, hour: 18, minute: 42))!
        #expect(SetupRowText.subtitle(songIndex: 0, date: date, timeZone: utc) == "SONG 0 · 20 OCT 18:42")
        let early = calendar.date(from: DateComponents(year: 2026, month: 3, day: 5, hour: 7, minute: 5))!
        #expect(SetupRowText.subtitle(songIndex: 9, date: early, timeZone: utc) == "SONG 9 · 5 MAR 07:05")
    }

    @Test func thePreviewSetupsAreTheThreeInTheDesign() {
        let model = SynthModel.preview()
        #expect(model.savedSetups.map(\.name) == ["Studio Template", "Live Rig", "Film Cue"])
        #expect(model.savedSetups.map(\.songIndex) == [0, 1, 2])
        #expect(model.currentSetupID == model.savedSetups[0].id)
    }
}

/// Track Settings: the six pan-bus buttons.
@MainActor
struct PanBusTests {
    @Test func exactlyOneButtonIsLitForEveryStoredPosition() {
        for position in 0 ... 15 {
            let lit = PanBus.allCases.filter { $0.isSelected(forPosition: position) }
            #expect(lit.count == 1, "position \(position)")
        }
    }

    @Test func theButtonsMapToTheStoredPositions() {
        #expect(PanBus.allCases.map(\.position) == [nil, 11, 12, 13, 14, 15])
        #expect(PanBus.ab.isSelected(forPosition: 0) && PanBus.ab.isSelected(forPosition: 10) && !PanBus.ab.isSelected(forPosition: 11))
        #expect(PanBus.cd.isSelected(forPosition: 12) && PanBus.all.isSelected(forPosition: 14) && PanBus.program.isSelected(forPosition: 15))
    }

    @Test func theTitlesAreTheDesignsWords() {
        #expect(PanBus.ab.title(forPosition: 8) == "A…B · R3")
        #expect(PanBus.ab.title(forPosition: 5) == "A…B · C")
        #expect(PanBus.ab.title(forPosition: 12) == "A…B · R5", "off the A…B range the button still reads sensibly")
        #expect(PanBus.allCases.dropFirst().map { $0.title(forPosition: 5) } == ["Bus C", "Bus C+D", "Bus D", "All Buses", "Program"])
    }

    @Test func theFirstButtonReturnsToWhereTheTrackWasPanned() {
        let model = SynthModel.preview()
        model.setPanPosition(8, forTrack: 4)
        model.setPanPosition(12, forTrack: 4)
        #expect(!model.tracks[3].fxSendOn && model.tracks[3].wetPanPosition == 8)
        // What the A…B button does:
        model.setPanPosition(model.tracks[3].wetPanPosition ?? 5, forTrack: 4)
        #expect(model.tracks[3].fxSendOn && model.tracks[3].panPosition == 8 && model.tracks[3].wetPanPosition == nil)
    }
}

/// The effects page's pure parts.
@MainActor
struct EffectsPageTests {
    @Test func theUnitLightComparesOnlyThatEffectsFieldsWithWhatTheSynthHolds() {
        let model = SynthModel.preview()
        let stored = model.storedEffects
        #expect(EffectSlotSummary.state(slot: 1, effects: model.effects, stored: stored) == .synced)
        #expect(EffectSlotSummary.state(slot: 1, effects: model.effects, stored: nil) == .unknown)

        var edited = model.effects
        edited.parameters2[7] = 3 // effect 2's EQ
        #expect(EffectSlotSummary.state(slot: 2, effects: edited, stored: stored) == .live)
        #expect(EffectSlotSummary.state(slot: 1, effects: edited, stored: stored) == .synced, "effect 1 is untouched")

        edited = model.effects
        edited.balance[1] = 80 // effect 1's right balance
        #expect(EffectSlotSummary.state(slot: 1, effects: edited, stored: stored) == .live)
        #expect(EffectSlotSummary.state(slot: 2, effects: edited, stored: stored) == .synced)

        edited = model.effects
        edited.modulationAmount1 = 4
        edited.type2 = 5
        #expect(EffectSlotSummary.state(slot: 1, effects: edited, stored: stored) == .live)
        #expect(EffectSlotSummary.state(slot: 2, effects: edited, stored: stored) == .live)
    }

    @Test func theSerialDiagramIsTheOneInTheDesign() {
        let rows = RoutingDiagram.rows(placement: .serial, type1: 1, type2: 21)
        #expect(rows.count == 2)
        #expect(rows[0].map(\.text) == ["BUS A·B", "EFFECT 1 · HALL 1", "EFFECT 2 · QUADRATURE CHORUS", "OUT 1/L · 2/R"])
        #expect(rows[0].map(\.style) == [.plain, .effect, .effect, .plain])
        #expect(rows[1].map(\.text) == ["BUS C·D", "SKIPS EFFECT 1", "OUT 3 · 4"])
        #expect(rows[1][1].style == .skip)
    }

    @Test func parallelGivesEachBusItsOwnEffect() {
        let rows = RoutingDiagram.rows(placement: .parallel1, type1: 1, type2: 21)
        #expect(rows[0].map(\.text) == ["BUS A·B", "EFFECT 1 · HALL 1", "OUT 1/L · 2/R"])
        #expect(rows[1].map(\.text) == ["BUS C·D", "EFFECT 2 · QUADRATURE CHORUS", "OUT 3 · 4"])
    }

    @Test func parallelTwoFeedsEffectTwoIntoEffectOne() {
        let rows = RoutingDiagram.rows(placement: .parallel2, type1: 1, type2: 21)
        #expect(rows[0].map(\.text) == ["BUS A·B", "EFFECT 1 · HALL 1", "OUT 1/L · 2/R"])
        #expect(rows[1].map(\.text) == ["BUS C·D", "EFFECT 2 · QUADRATURE CHORUS", "INTO EFFECT 1"])
    }

    @Test func anEffectThatIsOffReadsOffAndIsNotLit() {
        for placement in EffectPlacement.allCases {
            let rows = RoutingDiagram.rows(placement: placement, type1: 0, type2: 19).flatMap { $0 }
            let one = rows.first { $0.text.hasPrefix("EFFECT 1") }
            #expect(one?.text == "EFFECT 1 · OFF" && one?.style == .effectOff, "\(placement)")
            #expect(rows.first { $0.text.hasPrefix("EFFECT 2") }?.style == .effect)
        }
    }

    @Test func everyPlacementDrawsTwoRowsEndingAtTheOutputs() {
        for placement in EffectPlacement.allCases {
            let rows = RoutingDiagram.rows(placement: placement, type1: 1, type2: 2)
            #expect(rows.count == 2 && rows.allSatisfy { $0.first?.text.hasPrefix("BUS") == true }, "\(placement)")
        }
    }
}
