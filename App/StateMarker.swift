// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import SynthEngine

/// The light beside a control showing how far its value can be trusted (`LED`). The shape differs
/// for each state as well as the colour, so it does not rely on colour alone. The tooltip and the
/// VoiceOver label say what the state means.
struct StateMarker: View {
    let state: FieldState
    /// What the marker is about, for VoiceOver ("Track 3 volume").
    let subject: String
    var channelHelp = false

    var body: some View {
        LED(state)
            .help(help)
            .accessibilityElement()
            .accessibilityLabel("\(subject): \(name)")
    }

    private var name: String {
        switch state {
        case .unknown: "not read from the synth"
        case .pending: "not sent yet"
        case .synced: "matches the synth"
        case .live: "not saved on the synth yet"
        case .conflict: "differs from the synth"
        }
    }

    private var help: String {
        if state == .conflict, channelHelp { return "Different channel from the synth" }
        return Self.explanation(for: state)
    }

    /// One plain sentence for each state, used for the tooltips and the legend.
    static func explanation(for state: FieldState) -> String {
        switch state {
        case .unknown: "Not read from the synth yet."
        case .pending: "Sending…"
        case .synced: "Same as the synth."
        case .live: "Not saved on the synth yet. Choose Send Setup."
        case .conflict: "Different from the synth."
        }
    }
}

#if DEBUG
#Preview("State markers") {
    VStack(alignment: .leading, spacing: 8) {
        ForEach([FieldState.unknown, .pending, .synced, .live, .conflict], id: \.self) { state in
            HStack(spacing: 8) {
                StateMarker(state: state, subject: "Preview")
                Text(StateMarker.explanation(for: state)).font(.callout)
            }
        }
    }
    .padding()
}
#endif
