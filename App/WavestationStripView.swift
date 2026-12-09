// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import SynthEngine

/// One Multiset part as a console channel strip: the same build as the 01/W's `TrackStripView`
/// (LCD, pan knob, fader, level readout, sync lights) with the Wavestation's own fields. Level is
/// CC7 and pan is CC10, both heard at once and not stored on the SR; the program steps with the
/// arrows, in the part's current bank (Bank Select is unverified).
struct WavestationStripView: View {
    let part: WavestationPart
    let link: WavestationLink
    var width: CGFloat = 104
    @State private var editingLabel = false

    private var channel: Int { part.channel }
    private var isOff: Bool { part.enable == 0 }
    private var compact: Bool { width < 80 }

    var body: some View {
        VStack(spacing: 8) {
            programDisplay
            programRow
            statusRow
            panControl
            Fader(value: part.level, label: "Channel \(channel) level") { link.setLevel($0, channel: channel) }
                .help("Level (CC7). Double-click to reset.")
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
        .opacity(isOff ? 0.55 : 1)
        .accessibilityElement(children: .contain)
    }

    /// "ON" and "OFF" for the two known values; anything else is shown as it is, because the SR does not call it On.
    static func enableText(_ enable: Int) -> String {
        switch enable {
        case 0: "OFF"
        case 1: "ON"
        default: "PLAY \(enable)"
        }
    }

    // MARK: Parts

    /// The part on an LCD, as the 01/W's strip has it: the channel number and its sync light, the part's label, the bank and
    /// program, and the sound's name. Clicking it opens the menu of sounds.
    private var programDisplay: some View {
        let name = link.soundName(bank: part.bank, program: part.program)
        let bankName = WavestationBanks.label(part.bank)
        let label = link.labels[channel - 1]
        return soundMenu {
            LCDDisplay {
                HStack {
                    LCDText(String(format: "%02d", channel), size: 15, weight: .semibold, tracking: 0.5)
                    Spacer(minLength: 2)
                    StateMarker(state: link.state(of: .program, channel: channel), subject: "Channel \(channel) program")
                }
                LCDText(label.isEmpty ? "—" : label, size: 13, weight: .semibold, face: .condensed, tracking: 1)
                    .lineLimit(1)
                LCDText("\(bankName) \(String(format: "%02d", part.program))", size: 12)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6) // "ROM11 15" has to fit a 66 pt strip
                LCDText(name ?? " ", size: 10, dim: true) // the sound's name, when the bank has names
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
        .help("\(name.map { "\($0). " } ?? "")\(bankName), program \(part.program). Click to choose a sound. Sent at once, and not stored on the SR until Send Setup.")
        .accessibilityLabel("Channel \(channel)\(label.isEmpty ? "" : " \(label)"), program \(part.program) in bank \(bankName)\(name.map { ", \($0)" } ?? "")")
    }

    /// The program stepper under the LCD: the 01/W's channel stepper, for the program within the bank.
    private var programRow: some View {
        let stepper = StepperArrows(
            value: Binding(get: { part.program }, set: { link.setProgram($0, channel: channel) }),
            range: 0 ... WavestationBanks.performancesPerBank - 1, label: "Channel \(channel) program",
            format: { String(format: "%02d", $0) })
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 2) {
                Text("PRG").engraved(10)
                Spacer(minLength: 0)
                stepper
            }
            stepper // not enough width for the label: just the stepper
        }
        .help("Program within the bank. Sent at once, and not stored on the SR until Send Setup.")
    }

    /// Whether the Multiset lets the part sound: the 01/W's status row.
    private var statusRow: some View {
        HStack {
            if !compact { Text("Part").engraved(10) }
            Spacer(minLength: 0)
            Text(Self.enableText(part.enable))
                .font(Theme.Fonts.condensed(11, .semibold))
                .tracking(1)
                .textCase(.uppercase)
                .foregroundStyle(isOff ? Theme.scale : part.enable == 1 ? Theme.textSoft : Theme.ledPending)
        }
        .help(part.enable == 0 || part.enable == 1
              ? "Whether the Multiset lets this part sound. Changing it is not supported yet."
              : "The stored Play value is \(part.enable). Only 0 (off) and 1 (on) are known to be valid; the SR's own screen showed 127 as PLAY: 2.")
    }

    /// The "…" button under the level, as on the 01/W's strip: opens the part's settings, which is its label.
    private var settingsButton: some View {
        Button {
            editingLabel = true
        } label: {
            Text("…")
                .font(Theme.Fonts.condensed(11, .semibold))
                .tracking(0.8)
                .foregroundStyle(Theme.buttonText)
                .frame(maxWidth: .infinity)
                .frame(height: 22)
                .background(Theme.controlSmall, in: RoundedRectangle(cornerRadius: Theme.Radius.button))
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.button).stroke(Theme.controlSmallEdge, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .help("Part settings: its label. Saved with a setup, not sent to the SR.")
        .accessibilityLabel("Channel \(channel) settings: label")
        .popover(isPresented: $editingLabel) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Channel \(channel)").engraved(11, tracking: 1.2)
                Text("Label · not sent to the SR").engraved(11, tracking: 1.2)
                TextField("Label", text: Binding(get: { link.labels[channel - 1] }, set: { link.setLabel($0, channel: channel) }))
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 200)
                    .onSubmit { editingLabel = false }
                    .accessibilityLabel("Channel \(channel) label")
            }
            .padding(14)
            .onDisappear { link.trimLabel(channel: channel) }
        }
    }

    /// The program's LCD as a menu of sounds: the banks in the order the SR's BANK button cycles them, each opening its 50
    /// sounds by name (by number where a bank has no names). Choosing one sets the bank and the program together.
    private func soundMenu<Content: View>(@ViewBuilder label: () -> Content) -> some View {
        Menu {
            ForEach(WavestationBanks.displayOrder, id: \.self) { bank in
                let names = PerformanceNames.names(bank: bank)
                Menu {
                    ForEach(0 ..< WavestationBanks.performancesPerBank, id: \.self) { program in
                        let title = names.map { "\(String(format: "%02d", program))  \($0[program])" } ?? String(format: "%02d", program)
                        Button {
                            link.setSound(bank: bank, program: program, channel: channel)
                        } label: {
                            if bank == part.bank && program == part.program { Label(title, systemImage: "checkmark") } else { Text(title) }
                        }
                    }
                } label: {
                    Text(bank == part.bank ? "\(WavestationBanks.label(bank))  ✓" : WavestationBanks.label(bank))
                }
            }
        } label: { label() }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
    }

    /// The pan knob is the live CC10 position. Until it is moved the SR's own pan is unknown to the
    /// app (the stored output/pan value is unverified), so the knob rests at centre with an unknown light.
    private var panControl: some View {
        let live = link.livePans[channel - 1]
        let mono = link.isMono
        return VStack(spacing: 4) {
            Knob(value: Double(mono ? 0 : live ?? 64), range: 0 ... 127, resetTo: 64,
                 label: "Channel \(channel) pan", valueText: mono ? "mono, held left" : live.map(String.init) ?? "not set") {
                link.setPan(Int($0.rounded()), channel: channel)
            }
            .disabled(mono)
            .opacity(mono ? 0.45 : 1)
            HStack(spacing: 4) {
                if mono {
                    Text("MONO").font(Theme.Fonts.mono(11, .medium)).foregroundStyle(Theme.scale)
                } else {
                    Text(live.map(String.init) ?? "—").font(Theme.Fonts.mono(11, .medium)).foregroundStyle(Theme.textSoft)
                    StateMarker(state: link.state(of: .pan, channel: channel), subject: "Channel \(channel) pan")
                }
            }
            .help(mono ? "Mono is on for this synth (MIDI Setup): the pan is held hard left, the output you monitor."
                       : "Pan (CC10): 0 is bus A, 127 is bus B. Not shown on the SR's screen.")
        }
        .padding(.top, 2)
    }

    private var levelReadout: some View {
        HStack(spacing: 5) {
            Text("\(part.level)").readout(13)
            StateMarker(state: link.state(of: .level, channel: channel), subject: "Channel \(channel) level")
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 3)
        .background(Theme.well, in: RoundedRectangle(cornerRadius: Theme.Radius.button))
        .insetShadow(cornerRadius: Theme.Radius.button, radius: 1.5, opacity: 0.7)
    }
}

/// The 16 Wavestation strips, laid out and sized as `MixerView` does.
struct WavestationMixerView: View {
    let link: WavestationLink

    var body: some View {
        GeometryReader { geometry in
            let width = MixerView.stripWidth(forPageWidth: geometry.size.width)
            ScrollView([.horizontal, .vertical]) {
                HStack(alignment: .top, spacing: 6) {
                    ForEach(link.parts) { WavestationStripView(part: $0, link: link, width: width) }
                }
                .padding(10)
                .frame(minHeight: geometry.size.height - 16, alignment: .top)
                .background(Theme.recess, in: RoundedRectangle(cornerRadius: Theme.Radius.panel))
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.panel).stroke(Color.black, lineWidth: 1))
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
                .disabled(link.isInPerformanceMode) // the SR is not playing its Multi parts: nothing here would be heard
                .opacity(link.isInPerformanceMode ? 0.5 : 1)
            }
        }
    }
}
