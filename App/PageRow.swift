// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import SynthEngine

/// The row under the message line: the MIXER / EFFECTS switch on the left; on the mixer the LED
/// legend and a MONITOR button on the right, on the effects page a note that effect changes are
/// heard after Send Setup.
struct PageRow: View {
    @Bindable var state: AppState
    @AppStorage(DeveloperMode.key) private var developerMenu = false

    /// A one-line note with a light: the long wording if it fits, else the short one, else nothing.
    private func note(_ long: String, short: String) -> some View {
        ViewThatFits(in: .horizontal) {
            ForEach([long, short], id: \.self) { text in
                HStack(spacing: 8) {
                    LED(.live)
                    Text(text).engraved(12, tracking: 1).lineLimit(1).fixedSize()
                }
            }
            Color.clear.frame(width: 0, height: 0)
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            PageSwitch(page: state.page) { state.go(to: $0) }
            Spacer(minLength: 12)
            switch state.page {
            case .mixer:
                ViewThatFits(in: .horizontal) {
                    LEDLegend()
                    LEDLegend(compact: true)
                    Color.clear.frame(width: 0, height: 0)
                }
                if developerMenu {
                    Button {
                        state.showMonitor.toggle()
                    } label: {
                        Text("Monitor")
                    }
                    .buttonStyle(LitButtonStyle(isOn: state.showMonitor, height: 26, fontSize: 11, secondary: true))
                    .fixedSize()
                    .help(state.showMonitor ? "Hide the MIDI monitor" : "Show the MIDI monitor")
                    .accessibilityLabel(state.showMonitor ? "Hide the MIDI monitor" : "Show the MIDI monitor")
                }
            case .effects:
                note("Effect changes are heard after Send Setup", short: "Heard after Send Setup")
                    .help("The synth has no live message for effects: they change when the setup is sent.")
            case .program, .combination:
                EmptyView() // the page's own header says it
            case .library:
                note("Changes are written with Write Changes, after a backup", short: "Backed up before writing")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

/// The page switch in two groups: SONG (Mixer, Effects: the sequencer's song, sent as a setup) and SOUNDS (Library, Program,
/// Combination: the voices stored in the synth). The groups are labelled and apart so it is clear which world a page is in.
struct PageSwitch: View {
    let page: Page
    let onSelect: (Page) -> Void

    var body: some View {
        HStack(alignment: .bottom, spacing: 14) {
            group("Song", Page.songPages)
            group("Sounds", Page.soundPages)
        }
    }

    private func group(_ title: String, _ pages: [Page]) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).engraved(9, tracking: 1.4).padding(.leading, 4)
            HStack(spacing: 0) {
                ForEach(pages) { candidate in tab(candidate) }
            }
            .padding(3)
            .background(Theme.recessDeep, in: RoundedRectangle(cornerRadius: Theme.Radius.toolbar))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.toolbar).stroke(Color.black, lineWidth: 1))
        }
    }

    private func tab(_ candidate: Page) -> some View {
        let selected = candidate == page
        return Button {
            onSelect(candidate)
        } label: {
            Text(candidate.rawValue)
                .font(Theme.Fonts.condensed(13, .bold))
                .tracking(1.4)
                .textCase(.uppercase)
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(selected ? Color(hex: 0xF2F3F5) : Theme.label)
                .padding(.horizontal, 14)
                .frame(height: 28)
                .background(selected ? Theme.panelEdgeTop : Color.clear, in: RoundedRectangle(cornerRadius: Theme.Radius.button))
                .overlay(alignment: .top) {
                    if selected { Rectangle().fill(Color.white.opacity(0.1)).frame(height: 1).padding(.horizontal, 1) }
                }
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.button).stroke(selected ? Color.black : Color.clear, lineWidth: 1))
                .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.button))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(candidate.rawValue) page")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

/// What each light means, in the design's words: SAME AS SYNTH, NOT SENT, SENDING, DIFFERENT, NOT READ.
/// Replaces the "?" legend button.
struct LEDLegend: View {
    /// Lights only, with the meanings in the tooltips, when the row is too narrow for the words.
    var compact = false

    var body: some View {
        HStack(spacing: 14) {
            ForEach([FieldState.synced, .live, .pending, .conflict, .unknown], id: \.self) { state in
                HStack(spacing: 5) {
                    LED(state)
                    if !compact { Text(state.legendText).engraved(11, tracking: 1).lineLimit(1).fixedSize() }
                }
                .help(StateMarker.explanation(for: state))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(state.legendText): \(StateMarker.explanation(for: state))")
            }
        }
    }
}

#if DEBUG
#Preview("Page row: mixer (mixer.png)", traits: .fixedLayout(width: 1208, height: 60)) {
    PageRow(state: AppState(page: .mixer)).background(Theme.window)
}

#Preview("Page row: effects (effects.png)", traits: .fixedLayout(width: 1208, height: 60)) {
    PageRow(state: AppState(page: .effects)).background(Theme.window)
}

#Preview("Page row: monitor open", traits: .fixedLayout(width: 1208, height: 60)) {
    PageRow(state: AppState(page: .mixer, showMonitor: true)).background(Theme.window)
}
#endif
