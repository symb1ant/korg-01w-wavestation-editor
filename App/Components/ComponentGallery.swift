// SPDX-License-Identifier: GPL-3.0-or-later
#if DEBUG
import SwiftUI
import SynthEngine

/// Every shared component in every state, for checking against the design (the LEDs and
/// buttons against `strip-states.png`, the knobs against `effects.png`, the steppers and LCDs
/// against `track-settings.png`, the message lines against `mixer.png`).
struct ComponentGallery: View {
    @State private var channel = 3
    @State private var transpose = 12
    @State private var detune = 0
    @State private var level = 96
    @State private var panValue = 90.0
    @State private var depth = 49.0
    @State private var eq = 12.0

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            section("LEDs (strip-states.png, legend in mixer.png)") {
                HStack(spacing: 22) {
                    ForEach([FieldState.synced, .live, .pending, .conflict, .unknown], id: \.self) { state in
                        HStack(spacing: 6) {
                            LED(state)
                            Text(state.legendText).engraved(10, tracking: 1.2)
                        }
                    }
                }
            }

            section("LCDs (channel-strip.png, mixer.png toolbar)") {
                HStack(alignment: .top, spacing: 16) {
                    LCDDisplay {
                        HStack { LCDText("03", size: 15, weight: .semibold); Spacer(); LED(.synced) }
                        LCDText("Lead", size: 13, weight: .semibold, face: .condensed, tracking: 1)
                        LCDText("B09", size: 12)
                        LCDText("Sync Lead", size: 10, dim: true)
                    }
                    .frame(width: 92)
                    LCDDisplay(padding: EdgeInsets(top: 8, leading: 14, bottom: 8, trailing: 14)) {
                        HStack { LCDText("Song 0", size: 17, weight: .semibold, tracking: 1); Spacer(minLength: 60); LCDText("Sample Song", size: 17, weight: .semibold, tracking: 1) }
                        HStack { LCDText("Sequencer mode", size: 12, dim: true, tracking: 1); Spacer(); LCDText("Studio Template · Edited", size: 12, dim: true, tracking: 1) }
                    }
                    .frame(width: 300)
                }
            }

            section("Lit buttons (strip-states.png, track-settings.png)") {
                HStack(spacing: 8) {
                    LitButton(title: "FX", isOn: true, toggles: true) {}.frame(width: 50)
                    LitButton(title: "FX", isOn: false, toggles: true) {}.frame(width: 50)
                    LitButton(title: "M", isOn: true, tint: Theme.mute, toggles: true) {}.frame(width: 50)
                    LitButton(title: "M", isOn: false, toggles: true) {}.frame(width: 50)
                    LitButton(title: "Both", isOn: true, height: 30, fontSize: 13, toggles: true) {}.frame(width: 90)
                    LitButton(title: "Off", isOn: false, height: 30, fontSize: 13, toggles: true) {}.frame(width: 90)
                    LitButton(title: "Disabled", isOn: false, toggles: true) {}.frame(width: 90).disabled(true)
                    LitButton(title: "Send Setup", isOn: true, height: 36, fontSize: 14) {}.frame(width: 150)
                    LitButton(title: "Monitor", secondary: true) {}.frame(width: 90)
                }
            }

            section("Knobs (strip pan 40 pt, effects 54 pt, balance 46 pt: effects.png)") {
                HStack(alignment: .top, spacing: 18) {
                    ForEach([0.0, 25, 50, 64, 100, 127], id: \.self) { v in
                        Knob(value: v, range: 0 ... 127, resetTo: 64, label: "Pan") { _ in }
                    }
                    Knob(value: 50, range: 0 ... 127, resetTo: 64, label: "Pan, FX off") { _ in }.disabled(true)
                    Knob(value: 61, range: 0 ... 127, resetTo: 0, diameter: 54, wellColor: Theme.sidebar, showsArc: true, label: "Reverb Time") { _ in }
                    Knob(value: 0, range: 0 ... 99, resetTo: 0, diameter: 54, wellColor: Theme.sidebar, showsArc: true, label: "High Damp") { _ in }
                    Knob(value: 49, range: 0 ... 99, resetTo: 0, diameter: 54, wellColor: Theme.sidebar, showsArc: true, label: "Mod Depth") { _ in }
                    Knob(value: 0, range: -12 ... 12, resetTo: 0, diameter: 54, wellColor: Theme.sidebar, showsArc: true, arcFromCentre: true, label: "EQ High") { _ in }
                    Knob(value: 3, range: -12 ... 12, resetTo: 0, diameter: 54, wellColor: Theme.sidebar, showsArc: true, arcFromCentre: true, label: "EQ High") { _ in }
                    Knob(value: -8, range: -12 ... 12, resetTo: 0, diameter: 54, wellColor: Theme.sidebar, showsArc: true, arcFromCentre: true, label: "EQ Low") { _ in }
                    Knob(value: 30, range: 0 ... 100, resetTo: 0, diameter: 46, wellColor: Theme.panel, showsArc: true, label: "FX1 L") { _ in }
                }
            }

            section("Fader (channel-strip.png)") {
                HStack(alignment: .top, spacing: 30) {
                    Fader(value: level, label: "Volume") { level = $0 }.frame(width: 70, height: 260)
                    Fader(value: 127, label: "Volume") { _ in }.frame(width: 70, height: 260)
                    Fader(value: 0, label: "Volume") { _ in }.frame(width: 70, height: 260)
                    Fader(value: 70, label: "Volume") { _ in }.frame(width: 70, height: 120)
                }
            }

            section("Steppers (channel-strip.png CH, track-settings.png TRANSPOSE and DETUNE)") {
                HStack(spacing: 30) {
                    HStack(spacing: 6) {
                        Text("CH").engraved(10)
                        StepperArrows(value: $channel, range: 1 ... 16, label: "Channel", format: { String(format: "%02d", $0) })
                    }
                    StepperArrows(value: $transpose, range: -24 ... 24, label: "Transpose", look: .lcd,
                                  format: { ($0 > 0 ? "+" : "") + "\($0) ST" })
                        .frame(width: 200)
                    StepperArrows(value: $detune, range: -50 ... 50, label: "Detune", look: .lcd, format: { ($0 > 0 ? "+" : "") + "\($0) CT" })
                        .frame(width: 200)
                }
            }

            section("Message line (mixer.png)") {
                VStack(spacing: 8) {
                    MessageLine(messages: MessageQueue.messages(for: MessageSnapshot(write: .verified(Date()), hasBackup: true)), perform: { _ in })
                    MessageLine(messages: MessageQueue.messages(for: MessageSnapshot(write: .failed("The synth refused the setup. Its memory may be protected."))), perform: { _ in })
                    MessageLine(messages: MessageQueue.messages(for: MessageSnapshot(isOnline: false, restoreOfferName: "Studio Template", write: .verified(Date()))), perform: { _ in })
                    MessageLine(messages: MessageQueue.messages(for: MessageSnapshot(restoreOfferName: "Studio Template")), perform: { _ in })
                    MessageLine(messages: MessageQueue.messages(for: MessageSnapshot(programRead: .reading, programReadProgress: 14_320)), perform: { _ in })
                    MessageLine(messages: MessageQueue.messages(for: MessageSnapshot(write: .mismatch(["song 0 track 1 program"]))), perform: { _ in })
                    MessageLine(messages: MessageQueue.messages(for: MessageSnapshot(refresh: .done, songIndex: 0, songName: "Sample Song")), perform: { _ in })
                    MessageLine(messages: [], perform: { _ in })
                }
            }
        }
        .padding(24)
        .frame(width: 1060, alignment: .leading)
        .background(Theme.panel)
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).engraved(10, tracking: 1.4)
            content()
        }
    }
}

#Preview("Component gallery") {
    ComponentGallery()
}
#endif
