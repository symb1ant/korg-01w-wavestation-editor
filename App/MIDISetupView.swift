// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import SynthEngine

/// MIDI Setup: one card per synth with its MIDI output, input and global channel, and a light showing
/// whether it answers. Changing one synth's card never reconnects the other.
struct MIDISetupView: View {
    let model: SynthModel
    let link: WavestationLink
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("MIDI Setup").font(Theme.Fonts.condensed(18, .bold)).tracking(1).textCase(.uppercase)
            Text("Each synth keeps its own interface and channel. Choosing an output also chooses the input on the same device.")
                .font(.caption).foregroundStyle(.secondary)

            SynthCard(
                title: "01/W FD",
                display: ConnectionDisplay.make(status: model.status, interfaceName: model.selectedOutput?.name),
                enabled: nil
            ) {
                PortRows(outputs: model.outputs, inputs: model.inputs,
                         output: model.selectedOutput, input: model.selectedInput,
                         outputMissing: model.selectedOutputIsMissing, inputMissing: model.selectedInputIsMissing,
                         selectOutput: { choice in Task { await model.selectOutput(choice) } },
                         selectInput: { choice in Task { await model.selectInput(choice) } })
                labelled("Global channel") {
                    Text(model.globalChannel.map { "Auto: the synth says \($0)" } ?? "Auto: read from the synth")
                        .foregroundStyle(.secondary)
                }
                labelled("Monitoring") {
                    HStack {
                        LitButton(title: model.isMono ? "Mono" : "Stereo", isOn: model.isMono, height: 24, toggles: true,
                                  accessibilityName: "Monitor the 01/W in mono") { model.setMono(!model.isMono) }
                            .frame(width: 70)
                        Text("Mono greys the pan knobs and holds every pan hard left, for a single mono monitor. The pan stored in the song is not changed.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }

            SynthCard(
                title: "Wavestation SR",
                display: ConnectionDisplay.make(wavestation: link.status, interfaceName: link.profile.output?.name),
                enabled: Binding(get: { link.isEnabled }, set: { on in Task { await link.setEnabled(on) } })
            ) {
                if link.isEnabled {
                    PortRows(outputs: link.outputs, inputs: link.inputs,
                             output: link.profile.output, input: link.profile.input,
                             outputMissing: link.selectedOutputIsMissing, inputMissing: link.selectedInputIsMissing,
                             selectOutput: { choice in Task { await link.selectOutput(choice) } },
                             selectInput: { choice in Task { await link.selectInput(choice) } })
                    labelled("Global channel") {
                        HStack {
                            Picker("Global channel", selection: Binding(
                                get: { link.profile.fixedChannel ?? 1 },
                                set: { channel in Task { await link.setFixedChannel(channel) } }
                            )) {
                                ForEach(1 ... 16, id: \.self) { Text("\($0)").tag($0) }
                            }
                            .labelsHidden()
                            .frame(width: 70)
                            Button("Detect") { Task { await link.detectChannel() } }
                                .disabled(link.isDetecting || link.profile.output == nil)
                                .help("Ask the SR on each channel in turn and keep the one that answers")
                            if link.isDetecting { ProgressView().controlSize(.small) }
                        }
                    }
                    if let message = link.detectMessage {
                        Text(message).font(.caption).foregroundStyle(.secondary)
                    }
                    labelled("Monitoring") {
                        HStack {
                            LitButton(title: link.isMono ? "Mono" : "Stereo", isOn: link.isMono, height: 24, toggles: true,
                                      accessibilityName: "Monitor the Wavestation SR in mono") { link.setMono(!link.isMono) }
                                .frame(width: 70)
                            Text("Mono greys the pan knobs and holds every pan hard left, for a single mono monitor.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                } else {
                    Text("Switch this on to add the Wavestation SR to the window.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 520)
        .onAppear {
            model.refreshPorts()
            link.refreshPorts()
        }
    }
}

/// A recessed card: a light and the synth's name and status, an optional on/off switch, then its settings.
private struct SynthCard<Content: View>: View {
    let title: String
    let display: ConnectionDisplay
    /// nil when the synth cannot be switched off.
    let enabled: Binding<Bool>?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                LED(style: display.led).scaleEffect(1.1)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(Theme.Fonts.condensed(15, .bold)).tracking(0.5)
                    Text(statusLine).font(Theme.Fonts.condensed(11, .medium)).tracking(0.8).foregroundStyle(Theme.label)
                }
                Spacer()
                if let enabled {
                    LitButton(title: enabled.wrappedValue ? "On" : "Off", isOn: enabled.wrappedValue, height: 24, toggles: true,
                              accessibilityName: "Use the \(title)") { enabled.wrappedValue.toggle() }
                        .frame(width: 56)
                }
            }
            content
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.recess, in: RoundedRectangle(cornerRadius: Theme.Radius.panel))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.panel).stroke(Color.black, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(title): \(display.spoken)")
    }

    private var statusLine: String {
        display.subtitle.isEmpty ? display.title : "\(display.title) · \(display.subtitle)"
    }
}

/// The Output and Input pickers for one synth.
private struct PortRows: View {
    let outputs: [PortChoice]
    let inputs: [PortChoice]
    let output: PortSelection?
    let input: PortSelection?
    let outputMissing: Bool
    let inputMissing: Bool
    let selectOutput: (PortChoice?) -> Void
    let selectInput: (PortChoice?) -> Void

    var body: some View {
        labelled("Output") {
            // `Binding(get:set:)` builds a two-way binding by hand: the picker reads through
            // `get` and calls `set` when the user chooses, like a property with a getter and setter.
            Picker("Output", selection: Binding(
                get: { output?.uniqueID },
                set: { id in selectOutput(outputs.first { $0.uniqueID == id }) }
            )) {
                Text("None").tag(Int32?.none)
                ForEach(outputs) { Text($0.name).tag(Optional($0.uniqueID)) }
                if outputMissing, let missing = output { Text("\(missing.name) (missing)").tag(missing.uniqueID) }
            }
            .labelsHidden()
        }
        labelled("Input") {
            Picker("Input", selection: Binding(
                get: { input?.uniqueID },
                set: { id in selectInput(inputs.first { $0.uniqueID == id }) }
            )) {
                Text("None").tag(Int32?.none)
                ForEach(inputs) { Text($0.name).tag(Optional($0.uniqueID)) }
                if inputMissing, let missing = input { Text("\(missing.name) (missing)").tag(missing.uniqueID) }
            }
            .labelsHidden()
        }
    }
}

/// A settings row: a fixed-width title, then the control.
private func labelled(_ title: String, @ViewBuilder content: () -> some View) -> some View {
    HStack {
        Text(title).frame(width: 100, alignment: .leading)
        content()
        Spacer(minLength: 0)
    }
}

#if DEBUG
#Preview("MIDI Setup: Wavestation connected") {
    MIDISetupView(model: SynthModel.preview(), link: .inert(status: .connected(channel: 1), enabled: true))
}

#Preview("MIDI Setup: Wavestation off") {
    MIDISetupView(model: SynthModel.preview(), link: .inert())
}

#Preview("MIDI Setup: nothing connected") {
    MIDISetupView(model: SynthModel.preview(.disconnected), link: .inert(status: .noReply(channel: 1), enabled: true))
}
#endif
