// SPDX-License-Identifier: GPL-3.0-or-later
import Korg01WProtocol

/// How far a strip's value can be trusted (shown as a marker next to the control).
public enum FieldState: Equatable, Sendable {
    /// Never read from the synth, or the link is down.
    case unknown
    /// Changed in the app, not yet sent.
    case pending
    /// Matches what the synth has stored in the song.
    case synced
    /// Differs from the synth's stored song: heard live, or waiting for "Send setup" to write it.
    /// A refresh would throw it away; sending the setup makes it stored.
    case live
    /// The app and synth disagree.
    case conflict
}

public enum TrackField: Hashable, Sendable {
    case volume, pan, program, channel, status, muted, panPosition, transpose, detune
}

/// A track's settings as last read from the synth's song data.
public struct StoredTrack: Equatable, Sendable {
    public var channel: Int
    /// 0–99 is bank A, 100–199 is bank B.
    public var program: Int
    public var level: Int
    /// The raw stored pan position 0–15 and its label, for example "C" or "L3" (`StoredPan.displayLabel`).
    public var panPosition: Int
    public var panLabel: String
    /// 0 OFF, 1 INT, 2 EXT, 3 BOTH.
    public var statusIndex: Int
    public var statusLabel: String
    public var muted: Bool
    public var transpose: Int
    public var detune: Int

    init(_ settings: TrackSettings) {
        channel = settings.channel
        program = settings.program
        level = settings.level
        panPosition = Int(settings.pan.rawValue)
        panLabel = settings.pan.displayLabel
        statusIndex = Int(settings.status.rawValue)
        statusLabel = settings.status.name
        muted = settings.muted
        transpose = settings.transpose
        detune = settings.detune
    }
}

/// One of the 16 song tracks: the working setup for it (what "Send setup" would write), the live
/// pan used for auditioning, and what the synth was last seen to hold.
public struct Track: Equatable, Sendable, Identifiable {
    /// Track number, 1–16.
    public let id: Int
    /// The settings that will be written to the song, edited in the app.
    public internal(set) var setup: TrackSetup
    /// The pan slider, as CC10 (0–127; 64 is centre). It is the one pan control: moving it also sets
    /// the song's stored pan position (`panPosition`) through `panPosition(forLivePan:)`.
    public var pan: Int
    /// From the last refresh; nil until one succeeds.
    public internal(set) var stored: StoredTrack?

    var pending: Set<TrackField> = []
    var live: Set<TrackField> = []
    var conflicts: Set<TrackField> = []

    /// The channel (1–16) this track should be on. It takes effect when the setup is sent.
    public internal(set) var channel: Int {
        get { setup.settings.channel }
        set { setup.settings.channel = newValue }
    }

    /// The channel live messages are sent on: the track's real channel in the song once known,
    /// otherwise the channel above.
    public var addressChannel: Int { stored?.channel ?? channel }

    /// 0–99 is bank A, 100–199 is bank B (the dump's encoding, manual note *6).
    public internal(set) var program: Int {
        get { setup.settings.program }
        set { setup.settings.program = newValue }
    }

    /// 0–127. Sent live as CC7 and written as the song's output level. They are treated as the
    /// same parameter (confirmed by the developer's gate test; the manual does not say).
    public internal(set) var volume: Int {
        get { setup.settings.level }
        set { setup.settings.level = newValue }
    }

    /// 0 OFF, 1 INT, 2 EXT, 3 BOTH.
    public internal(set) var statusIndex: Int {
        get { Int(setup.settings.status.rawValue) }
        set { setup.settings.status = TrackStatus(rawValue: UInt8(min(max(newValue, 0), 3))) ?? .both }
    }

    public var statusName: String { setup.settings.status.name }

    public internal(set) var muted: Bool {
        get { setup.settings.muted }
        set { setup.settings.muted = newValue }
    }

    /// The pan position to store in the song, 0–15 (L5 … C … R5, then Out C, Out C+D, Out D, All outs, Program).
    public internal(set) var panPosition: Int {
        get { Int(setup.settings.pan.rawValue) }
        set { setup.settings.pan = StoredPan(rawValue: UInt8(min(max(newValue, 0), 15))) }
    }

    public var panPositionLabel: String { setup.settings.pan.displayLabel }

    /// The pan positions that skip Effect 1: bus C, C+D and D (`panPosition` 11–13).
    static let fxOffPositions = 11 ... 13
    /// Where switching the FX send off puts a track: bus C+D, which reaches both outputs.
    static let fxOffPosition = 12

    /// Whether the track feeds the effects' A and B inputs (or ALL, or its program's own routing)
    /// rather than bus C, C+D or D, which skip Effect 1 (manual pp. 49–50). The track's "FX send".
    public var fxSendOn: Bool { !Self.fxOffPositions.contains(panPosition) }

    /// The pan position to go back to when the FX send is switched on again.
    public internal(set) var wetPanPosition: Int? {
        get { setup.wetPanPosition }
        set { setup.wetPanPosition = newValue }
    }

    public internal(set) var transpose: Int {
        get { setup.settings.transpose }
        set { setup.settings.transpose = newValue }
    }

    public internal(set) var detune: Int {
        get { setup.settings.detune }
        set { setup.settings.detune = newValue }
    }

    /// Your own name for the track. Kept in the library only.
    public internal(set) var label: String {
        get { setup.label }
        set { setup.label = newValue }
    }

    public var programLabel: String {
        "\(program >= 100 ? "B" : "A")\(String(format: "%02d", program % 100))"
    }

    /// Defaults from the fixture: track 1 on B09, track 2 on A01, the rest on A00; channel N,
    /// level 127, pan centre. Shown as `unknown` until the first refresh.
    public static func initial(_ id: Int) -> Track {
        var track = Track(id: id, setup: .defaults(track: id), pan: 64, stored: nil)
        track.program = id == 1 ? 109 : (id == 2 ? 1 : 0)
        return track
    }

    /// The song stores pan as one of 11 positions (A10:B0 … A0:B10, position 5 is centre) plus
    /// four special routings (11–15). The slider is 0–127, so a slider value maps to the nearest
    /// of the 11 positions.
    ///
    /// **Unverified:** that CC10 maps *linearly* onto the 11 positions. Centre (64 ↔ 5) and the two
    /// ends (0 ↔ 0, 127 ↔ 10) are the safe parts; the positions in between are an assumption to
    /// check by ear (set the slider, Send, and listen for it not to move).
    public static func panPosition(forLivePan value: Int) -> Int {
        Int((Double(min(max(value, 0), 127)) * 10 / 127).rounded())
    }

    /// The slider value for a stored position 0–10, or nil for the special routings 11–15, which
    /// have no place on the slider. Inverse of `panPosition(forLivePan:)` (same assumption).
    public static func livePan(forPosition position: Int) -> Int? {
        (0 ... 10).contains(position) ? Int((Double(position) * 127 / 10).rounded()) : nil
    }

    public func state(of field: TrackField) -> FieldState {
        if conflicts.contains(field) { return .conflict }
        if pending.contains(field) { return .pending }
        // The live pan has no stored counterpart to compare with.
        if field == .pan { return live.contains(.pan) ? .live : .unknown }
        guard let stored else { return live.contains(field) ? .live : .unknown }
        return workingValue(field) == storedValue(field, stored) ? .synced : .live
    }

    private func workingValue(_ field: TrackField) -> Int {
        switch field {
        case .volume: volume
        case .program: program
        case .channel: channel
        case .status: statusIndex
        case .muted: muted ? 1 : 0
        case .panPosition: panPosition
        case .transpose: transpose
        case .detune: detune
        case .pan: pan
        }
    }

    private func storedValue(_ field: TrackField, _ stored: StoredTrack) -> Int {
        switch field {
        case .volume: stored.level
        case .program: stored.program
        case .channel: stored.channel
        case .status: stored.statusIndex
        case .muted: stored.muted ? 1 : 0
        case .panPosition: stored.panPosition
        case .transpose: stored.transpose
        case .detune: stored.detune
        case .pan: pan
        }
    }

    /// True if any setup field differs from what the synth holds (nothing to compare before a refresh).
    var differsFromStored: Bool {
        guard stored != nil else { return false }
        return [TrackField.volume, .program, .channel, .status, .muted, .panPosition, .transpose, .detune]
            .contains { state(of: $0) == .live }
    }

    /// The user changed `field` in the app. Live controls are pending until the engine sends them.
    mutating func markEdited(_ field: TrackField, sendsLive: Bool) {
        conflicts.remove(field)
        if sendsLive { pending.insert(field) }
        live.insert(field)
    }

    /// Drops what the app knew about the synth (the link is down).
    mutating func forgetSynth() {
        stored = nil
        pending = []
        live = []
        conflicts = []
    }
}
