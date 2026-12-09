// SPDX-License-Identifier: GPL-3.0-or-later
import SynthEngine

extension FieldState {
    /// How bad a state is, for folding several into one LED: different beats not sent beats
    /// sending beats not read beats same.
    var severityRank: Int {
        switch self {
        case .conflict: 4
        case .live: 3
        case .pending: 2
        case .unknown: 1
        case .synced: 0
        }
    }
}

/// What a channel strip shows that is worked out from its track, kept apart from the view so it can
/// be tested.
enum StripSummary {
    /// The strip's top LED stands for these four fields, which have no LED of their own in the design.
    static let foldedFields: [(field: TrackField, name: String)] = [
        (.program, "program"), (.channel, "channel"), (.status, "status"), (.muted, "mute"),
    ]

    /// The worst state among program, channel, status and mute.
    static func state(for track: Track) -> FieldState {
        foldedFields.map { track.state(of: $0.field) }.max { $0.severityRank < $1.severityRank } ?? .unknown
    }

    /// The tooltip for the top LED: what the state means, and which fields are in it.
    static func tooltip(for track: Track) -> String {
        let state = state(for: track)
        let names = foldedFields.filter { track.state(of: $0.field) == state }.map(\.name)
        let fields = names.isEmpty || state == .synced ? "" : " (\(names.joined(separator: ", ")))"
        return StateMarker.explanation(for: state) + fields
    }

    /// The text on the strip's bottom button: the transpose and detune, or three dots when both are zero.
    static func settingsText(for track: Track) -> String {
        var parts: [String] = []
        if track.transpose != 0 { parts.append("\(track.transpose > 0 ? "+" : "")\(track.transpose) ST") }
        if track.detune != 0 { parts.append("\(track.detune > 0 ? "+" : "")\(track.detune) CT") }
        return parts.isEmpty ? "• • •" : parts.joined(separator: " · ")
    }

    /// The label on the program LCD: the track's own name, or a dash.
    static func labelText(for track: Track) -> String {
        track.label.isEmpty ? "—" : track.label
    }

    /// "03", the track number as printed on the LCD.
    static func numberText(for track: Track) -> String { String(format: "%02d", track.id) }
}
