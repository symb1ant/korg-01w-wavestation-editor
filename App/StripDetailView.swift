// SPDX-License-Identifier: GPL-3.0-or-later
import Korg01WProtocol
import SwiftUI
import SynthEngine

/// Where a track's pan goes: between the A and B buses
/// (both through Effect 1, so the track is panned left to right) or onto bus C, C+D or D (which skip
/// Effect 1), all four buses, or whatever the track's program says. Stored pan positions 0–10 are
/// A…B, then 11–15 in this order.
enum PanBus: CaseIterable {
    case ab, c, cd, d, all, program

    /// The stored pan position a button sets (A…B has its own handling).
    var position: Int? {
        switch self {
        case .ab: nil
        case .c: 11
        case .cd: 12
        case .d: 13
        case .all: 14
        case .program: 15
        }
    }

    func title(forPosition position: Int) -> String {
        switch self {
        case .ab: "A…B · \(StoredPan(rawValue: UInt8(min(max(position, 0), 10))).displayLabel)"
        case .c: "Bus C"
        case .cd: "Bus C+D"
        case .d: "Bus D"
        case .all: "All Buses"
        case .program: "Program"
        }
    }

    /// Whether the button is the lit one for a track at stored pan `position`.
    func isSelected(forPosition position: Int) -> Bool {
        switch self {
        case .ab: (0 ... 10).contains(position)
        default: self.position == position
        }
    }
}

/// Track Settings: the setup fields a strip has no room for (label, status, pan bus, transpose and
/// detune), opened from the strip's bottom button. These are written to the song when the setup is
/// sent; none is heard live. Mute lives on the strip.
struct StripDetailView: View {
    let track: Track
    let model: SynthModel

    private let statuses = ["Off", "Int", "Ext", "Both"]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header

            VStack(alignment: .leading, spacing: 5) {
                Text("Label · not sent to the synth").engraved(11, tracking: 1.2)
                TextField("Label", text: Binding(get: { track.label }, set: { model.setLabel($0, forTrack: track.id) }))
                    .textFieldStyle(.plain)
                    .font(Theme.Fonts.condensed(15, .semibold))
                    .tracking(0.5)
                    .foregroundStyle(Theme.textValue)
                    .padding(.horizontal, 10)
                    .frame(height: 32)
                    .background(Theme.well, in: RoundedRectangle(cornerRadius: Theme.Radius.button))
                    .overlay(RoundedRectangle(cornerRadius: Theme.Radius.button).stroke(Color.black, lineWidth: 1))
                    .insetShadow(cornerRadius: Theme.Radius.button, radius: 1.5)
                    .help("Your own name for this track (not sent to the synth)")
            }

            section("Status", state: track.state(of: .status)) {
                HStack(spacing: 4) {
                    ForEach(statuses.indices, id: \.self) { index in
                        LitButton(title: statuses[index], isOn: track.statusIndex == index, height: 30, toggles: true,
                                  accessibilityName: "Track \(track.id) status \(statuses[index])") {
                            model.setStatus(index, forTrack: track.id)
                        }
                    }
                }
                .help("Track status")
            }

            section("Pan Bus", state: track.state(of: .panPosition)) {
                Grid(horizontalSpacing: 4, verticalSpacing: 4) {
                    GridRow {
                        ForEach(PanBus.allCases.prefix(3), id: \.self) { bus in busButton(bus) }
                    }
                    GridRow {
                        ForEach(PanBus.allCases.suffix(3), id: \.self) { bus in busButton(bus) }
                    }
                }
                .help("Pan saved in the song. A…B pans between the A and B buses, which go through Effect 1; buses C and D skip it.")
            }

            HStack(alignment: .top, spacing: 12) {
                section("Transpose", state: track.state(of: .transpose)) {
                    StepperArrows(value: Binding(get: { track.transpose }, set: { model.setTranspose($0, forTrack: track.id) }),
                                  range: -24 ... 24, label: "Track \(track.id) transpose", look: .lcd,
                                  format: { ($0 > 0 ? "+" : "") + "\($0) ST" })
                        .help("Transpose in semitones")
                }
                section("Detune", state: track.state(of: .detune)) {
                    StepperArrows(value: Binding(get: { track.detune }, set: { model.setDetune($0, forTrack: track.id) }),
                                  range: -50 ... 50, label: "Track \(track.id) detune", look: .lcd,
                                  format: { ($0 > 0 ? "+" : "") + "\($0) CT" })
                        .help("Fine tune in cents")
                }
            }

            VStack(alignment: .leading, spacing: 12) {
                Rectangle().fill(Theme.panelEdge).frame(height: 1)
                Text("Saved to the song when you choose Send Setup. None of these is heard live.")
                    .font(Theme.Fonts.condensed(14, .regular))
                    .foregroundStyle(Theme.label)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(width: 328)
        .background(Theme.panel)
    }

    /// The LCD at the top: the track and its program.
    private var header: some View {
        LCDDisplay(padding: EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12)) {
            HStack {
                LCDText("TRACK \(StripSummary.numberText(for: track))", size: 16, weight: .semibold, tracking: 1)
                Spacer(minLength: 8)
                LCDText(([track.programLabel] + [model.programName(track.program)].compactMap { $0 }).joined(separator: " ").uppercased(),
                        size: 13, dim: true)
            }
        }
    }

    private func busButton(_ bus: PanBus) -> some View {
        // The A…B button shows where the track is panned, or, when it is on a bus, where it would go back to.
        let shown = (0 ... 10).contains(track.panPosition) ? track.panPosition : (track.wetPanPosition ?? 5)
        let title = bus.title(forPosition: shown)
        return LitButton(title: title, isOn: bus.isSelected(forPosition: track.panPosition),
                  height: 30, toggles: true, accessibilityName: "Track \(track.id) pan \(title)") {
            if let position = bus.position {
                model.setPanPosition(position, forTrack: track.id)
            } else if !bus.isSelected(forPosition: track.panPosition) {
                model.setPanPosition(track.wetPanPosition ?? 5, forTrack: track.id) // back to where it was panned
            }
        }
    }

    /// An engraved heading with the field's light, over its control.
    private func section<Content: View>(_ title: String, state: FieldState, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(title).engraved(11, tracking: 1.2)
                StateMarker(state: state, subject: "Track \(track.id) \(title.lowercased())")
            }
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

#if DEBUG
private struct DetailPreviewHost: View {
    let model: SynthModel
    var index = 0

    var body: some View {
        StripDetailView(track: model.tracks[index], model: model)
            .padding(16)
            .background(Theme.window)
    }
}

#Preview("Track settings (track-settings.png)") {
    DetailPreviewHost(model: SynthModel.preview(), index: 2)
}

#Preview("Track settings: FX send off") {
    DetailPreviewHost(model: SynthModel.preview(), index: 7)
}

#Preview("Track settings: unsent edits") {
    DetailPreviewHost(model: SynthModel.preview(.unsentChanges), index: 2)
}

#Preview("Track settings: not connected") {
    DetailPreviewHost(model: SynthModel.preview(.disconnected), index: 0)
}
#endif
