// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import SynthEngine

/// One track as a console channel strip: the program on an
/// LCD, channel, status, the FX and mute buttons, a pan knob, a fader and the level, and a button to
/// Track Settings. A light beside the program, the pan and the level shows whether each matches the
/// synth; the program light also stands for channel, status and mute (`StripSummary`).
struct TrackStripView: View {
    let track: Track
    let model: SynthModel
    /// The strip's width, 66–104 pt. Below about 80 the STATUS word is dropped, as the design asks.
    var width: CGFloat = 104
    @State private var showDetail = false

    private var compact: Bool { width < 80 }

    var body: some View {
        VStack(spacing: 8) {
            programDisplay
            channelRow
            statusRow
            HStack(spacing: 4) {
                LitButton(title: "FX", isOn: track.fxSendOn, toggles: true, accessibilityName: "Track \(track.id) effect send") {
                    model.setFXSend(!track.fxSendOn, forTrack: track.id)
                }
                .help("Effect send. Off puts the track on bus C+D, so it skips Effect 1. Applies when you choose Send Setup. \(model.fxSendOffNote)")
                LitButton(title: "M", isOn: track.muted, tint: Theme.mute, toggles: true, accessibilityName: "Track \(track.id) mute") {
                    model.setMuted(!track.muted, forTrack: track.id)
                }
                .help(track.muted ? "Unmute the track. Applies when you choose Send Setup." : "Mute the track. Applies when you choose Send Setup.")
            }
            panControl
            Fader(value: track.volume, label: "Track \(track.id) volume") { model.setVolume($0, forTrack: track.id) }
                .help("Volume. Double-click to reset.")
            levelReadout
            settingsButton
        }
        .padding(.top, 8)
        .padding(.horizontal, 6)
        .padding(.bottom, 10)
        .frame(width: width)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: Theme.Radius.panel))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.panel)
                .stroke(LinearGradient(colors: [Theme.panelEdgeTop, Theme.panelEdge], startPoint: .top, endPoint: .bottom), lineWidth: 1)
        )
        .opacity(track.statusIndex == 0 ? 0.55 : 1) // status OFF dims the whole strip
        .accessibilityElement(children: .contain)
    }

    // MARK: Parts

    /// The program on an LCD; clicking it opens the program menu (bank, then the 100 programs).
    private var programDisplay: some View {
        Menu {
            Section("Bank") {
                Picker("Bank", selection: Binding(
                    get: { track.program >= 100 ? 1 : 0 },
                    set: { model.setProgram($0 * 100 + track.program % 100, forTrack: track.id) }
                )) {
                    Text("A").tag(0)
                    Text("B").tag(1)
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
            Section("Program") {
                Picker("Program", selection: Binding(
                    get: { track.program % 100 },
                    set: { model.setProgram((track.program >= 100 ? 100 : 0) + $0, forTrack: track.id) }
                )) {
                    ForEach(0 ..< 100, id: \.self) { number in
                        Text(programTitle(number)).tag(number)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
        } label: {
            LCDDisplay {
                HStack {
                    LCDText(StripSummary.numberText(for: track), size: 15, weight: .semibold, tracking: 0.5)
                    Spacer(minLength: 2)
                    StateMarker(state: StripSummary.state(for: track), subject: "Track \(track.id)")
                        .help(StripSummary.tooltip(for: track))
                }
                LCDText(StripSummary.labelText(for: track), size: 13, weight: .semibold, face: .condensed, tracking: 1)
                LCDText(track.programLabel, size: 12)
                LCDText(model.programName(track.program) ?? " ", size: 10, dim: true)
            }
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .help(model.programName(track.program).map { "Program \(track.programLabel), \($0). Click to choose another." } ?? "Click to choose a program.")
        .accessibilityLabel("Track \(track.id) program \(track.programLabel) \(model.programName(track.program) ?? "")")
    }

    private var channelRow: some View {
        let stepper = StepperArrows(
            value: Binding(get: { track.channel }, set: { model.setChannel($0, forTrack: track.id) }),
            range: 1 ... 16, label: "Track \(track.id) channel", format: { String(format: "%02d", $0) })
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 2) {
                Text("CH").engraved(10)
                Spacer(minLength: 0)
                stepper
            }
            stepper // not enough width for the label: just the stepper
        }
        .help("MIDI channel. Applies when you choose Send Setup.")
    }

    private var statusRow: some View {
        HStack {
            if !compact { Text("Status").engraved(10) }
            Spacer(minLength: 0)
            Text(track.statusName)
                .font(Theme.Fonts.condensed(11, .semibold))
                .tracking(1)
                .textCase(.uppercase)
                .foregroundStyle(track.statusIndex == 0 ? Theme.scale : Theme.textSoft)
        }
        .help("Track status. Change it in Track Settings.")
    }

    /// The pan knob (still the continuous CC10 control it always was) with the stored position under
    /// it. With the effect send off the track is on a bus, not panned: the knob points up, greyed.
    private var panControl: some View {
        VStack(spacing: 4) {
            Knob(value: model.isMono ? 0 : (track.fxSendOn ? Double(track.pan) : 64), range: 0 ... 127, resetTo: 64,
                 label: "Track \(track.id) pan", valueText: model.isMono ? "mono, held left" : track.panPositionLabel) { model.setPan(Int($0.rounded()), forTrack: track.id) }
                .disabled(!track.fxSendOn || model.isMono)
                .opacity(model.isMono ? 0.45 : 1)
                .help(model.isMono ? "Mono is on (MIDI Setup): the pan is held hard left, the output you monitor. The pan stored in the song is not changed; set it in Track Settings."
                      : track.fxSendOn ? "Pan. Double-click to centre." : "Pan is fixed while the effect send is off. Choose a bus in Track Settings.")
            HStack(spacing: 4) {
                Text(track.panPositionLabel)
                    .font(Theme.Fonts.mono(11, .medium))
                    .textCase(.uppercase)
                    .foregroundStyle(Theme.textSoft)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75) // "BUS C+D" has to fit a 66 pt strip beside its LED
                StateMarker(state: track.state(of: .panPosition), subject: "Track \(track.id) pan")
            }
            .help("Pan saved in the song")
        }
        .padding(.top, 2)
    }

    private var levelReadout: some View {
        HStack(spacing: 5) {
            Text("\(track.volume)").readout(13)
            StateMarker(state: track.state(of: .volume), subject: "Track \(track.id) volume")
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 3)
        .background(Theme.well, in: RoundedRectangle(cornerRadius: Theme.Radius.button))
        .insetShadow(cornerRadius: Theme.Radius.button, radius: 1.5, opacity: 0.7)
    }

    private var settingsButton: some View {
        Button {
            showDetail = true
        } label: {
            Text(StripSummary.settingsText(for: track))
                .font(Theme.Fonts.condensed(11, .semibold))
                .tracking(0.8)
                .foregroundStyle(Theme.buttonText)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity)
                .frame(height: 22)
                .background(Theme.controlSmall, in: RoundedRectangle(cornerRadius: Theme.Radius.button))
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.button).stroke(Theme.controlSmallEdge, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .help("Track settings: label, status, pan bus, transpose and detune")
        .accessibilityLabel("Track \(track.id) settings: label, status, pan bus, transpose and detune")
        .popover(isPresented: $showDetail) { StripDetailView(track: track, model: model) }
    }

    /// A menu entry: the number, and the program's name when it is known.
    private func programTitle(_ number: Int) -> String {
        let index = (track.program >= 100 ? 100 : 0) + number
        let digits = String(format: "%02d", number)
        return model.programName(index).map { "\(digits)  \($0)" } ?? digits
    }
}

#if DEBUG
/// Shows one track from a model, re-reading it as the model changes so edits in the canvas show.
private struct StripPreviewHost: View {
    let model: SynthModel
    var index = 0
    var width: CGFloat = 104

    var body: some View {
        TrackStripView(track: model.tracks[index], model: model, width: width)
            .frame(height: 660)
            .padding(8)
            .background(Theme.recess)
    }
}

/// The six states of `strip-states.png`: same as synth, not sent, sending, different, not read, FX off and muted.
private struct StripStatesPreview: View {
    let model: SynthModel

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0 ..< 6, id: \.self) { index in
                TrackStripView(track: model.tracks[index], model: model)
            }
        }
        .frame(height: 660)
        .padding(10)
        .background(Theme.recess)
    }
}

#Preview("Channel strip (channel-strip.png)") {
    StripPreviewHost(model: SynthModel.preview(), index: 2)
}

#Preview("Strip states (strip-states.png)") {
    StripStatesPreview(model: SynthModel.preview(.stripStates))
}

#Preview("Channel strip: narrowest (66 pt)") {
    StripPreviewHost(model: SynthModel.preview(), index: 0, width: 66)
}

#Preview("Channel strip: muted, transposed") {
    StripPreviewHost(model: SynthModel.preview(), index: 6)
}

#Preview("Channel strip: status OFF") {
    StripPreviewHost(model: SynthModel.preview(), index: 8)
}

#Preview("Channel strip: unsent edits") {
    StripPreviewHost(model: SynthModel.preview(.unsentChanges))
}

#Preview("Channel strip: not connected") {
    StripPreviewHost(model: SynthModel.preview(.disconnected))
}
#endif
