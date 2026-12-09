// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Korg01WProtocol

/// One track's part of a setup: what gets written to the song, plus an app-side label.
public struct TrackSetup: Codable, Equatable, Sendable {
    public var settings: TrackSettings
    /// Your own name for the track ("Bass"). Kept in the library only; the synth has no field for it.
    public var label: String
    /// The pan position (0–15) the track had before its FX send was switched off, so switching it
    /// back on restores it. App-side only: not in the song. Nil when the send is on.
    public var wetPanPosition: Int?

    public init(settings: TrackSettings, label: String = "", wetPanPosition: Int? = nil) {
        self.settings = settings
        self.label = label
        self.wetPanPosition = wetPanPosition
    }

    /// The fixture's defaults: channel N, BOTH, level 127, pan A5:B5, program A00.
    public static func defaults(track id: Int) -> TrackSetup {
        TrackSetup(settings: TrackSettings(channel: id, status: .both, muted: false, program: 0, level: 127,
                                           pan: StoredPan(rawValue: 5), transpose: 0, detune: 0))
    }
}

/// A named snapshot of one song's track and effect settings, saved in the library as JSON. It
/// carries the dump it was built from, so the bytes the app does not model are kept when it is
/// written back (the dump is never built from scratch).
public struct Setup: Codable, Equatable, Sendable, Identifiable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var id: UUID
    public var name: String
    public var createdAt: Date
    public var modifiedAt: Date
    /// Which of the synth's 10 songs this setup describes (0–9).
    public var songIndex: Int
    /// Always 16.
    public var tracks: [TrackSetup]
    public var effects: EffectSettings
    /// The `.syx` bytes of the dump this was built from (stored as base64 in the JSON file).
    public var templateDump: Data

    public init(id: UUID = UUID(), name: String, songIndex: Int, tracks: [TrackSetup], effects: EffectSettings,
                templateDump: Data, now: Date = Date()) {
        schemaVersion = Self.currentSchemaVersion
        self.id = id
        self.name = name
        createdAt = Self.wholeSeconds(now)
        modifiedAt = Self.wholeSeconds(now)
        self.songIndex = songIndex
        self.tracks = tracks
        self.effects = effects
        self.templateDump = templateDump
    }

    /// A setup describing song `song` of `dump`, with the dump kept as its template.
    public init?(name: String, song: Int, dump: SequenceDump, labels: [String] = [], now: Date = Date()) {
        guard let decoded = dump.song(song) else { return nil }
        let tracks = decoded.tracks.enumerated().map { i, settings in
            TrackSetup(settings: settings, label: labels.indices.contains(i) ? labels[i] : "")
        }
        self.init(name: name, songIndex: song, tracks: tracks, effects: decoded.effects,
                  templateDump: Data(dump.encoded()), now: now)
    }

    /// Writes this setup's tracks and effects into `dump` (song `songIndex`), leaving every other
    /// byte as it was. Throws, changing nothing the caller keeps, if a value does not fit.
    public func apply(to dump: inout SequenceDump) throws {
        var patched = dump
        for (t, track) in tracks.enumerated() { try patched.setTrack(track.settings, track: t, song: songIndex) }
        try patched.setEffects(effects, song: songIndex)
        dump = patched
    }

    /// The setup written into its own template: the `.syx` to export.
    public func exportedDump() throws -> SequenceDump {
        var dump = try SequenceDump(parsing: [UInt8](templateDump))
        try apply(to: &dump)
        return dump
    }

    /// JSON dates keep whole seconds, so dates are rounded down when they are set. That keeps a
    /// setup equal to the copy read back from disk.
    public static func wholeSeconds(_ date: Date) -> Date {
        Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded(.down))
    }

    /// Fields that differ from `other`, for the diff view ("Track 3 level: 127 → 60").
    public func differences(from other: Setup, includingLabels: Bool = true) -> [String] {
        var out: [String] = []
        if songIndex != other.songIndex { out.append("Song: \(other.songIndex) → \(songIndex)") }
        for (i, (mine, theirs)) in zip(tracks, other.tracks).enumerated() {
            let n = i + 1
            let a = mine.settings, b = theirs.settings
            if a.channel != b.channel { out.append("Track \(n) channel: \(b.channel) → \(a.channel)") }
            if a.status != b.status { out.append("Track \(n) status: \(b.status.name) → \(a.status.name)") }
            if a.muted != b.muted { out.append("Track \(n) mute: \(b.muted ? "on" : "off") → \(a.muted ? "on" : "off")") }
            if a.program != b.program { out.append("Track \(n) program: \(Self.programLabel(b.program)) → \(Self.programLabel(a.program))") }
            if a.level != b.level { out.append("Track \(n) level: \(b.level) → \(a.level)") }
            if a.pan != b.pan { out.append("Track \(n) pan: \(b.pan.displayLabel) → \(a.pan.displayLabel)") }
            if a.transpose != b.transpose { out.append("Track \(n) transpose: \(b.transpose) → \(a.transpose)") }
            if a.detune != b.detune { out.append("Track \(n) detune: \(b.detune) → \(a.detune)") }
            if includingLabels, mine.label != theirs.label { out.append("Track \(n) label: “\(theirs.label)” → “\(mine.label)”") }
        }
        let (e, f) = (effects, other.effects)
        if e.type1 != f.type1 { out.append("Effect 1: \(EffectCatalog.name(for: f.type1)) → \(EffectCatalog.name(for: e.type1))") }
        if e.type2 != f.type2 { out.append("Effect 2: \(EffectCatalog.name(for: f.type2)) → \(EffectCatalog.name(for: e.type2))") }
        if e.placement != f.placement { out.append("Effect placement: \(f.placement.name) → \(e.placement.name)") }
        if e.balance != f.balance { out.append("Effect balance: \(f.balance) → \(e.balance)") }
        if e.parameters1 != f.parameters1 { out.append("Effect 1 parameters changed") }
        if e.parameters2 != f.parameters2 { out.append("Effect 2 parameters changed") }
        if e.io != f.io || e.output3Pan != f.output3Pan || e.output4Pan != f.output4Pan
            || e.modulationSource1 != f.modulationSource1 || e.modulationAmount1 != f.modulationAmount1
            || e.modulationSource2 != f.modulationSource2 || e.modulationAmount2 != f.modulationAmount2 {
            out.append("Effect routing or modulation changed")
        }
        return out
    }

    static func programLabel(_ program: Int) -> String {
        "\(program >= 100 ? "B" : "A")\(String(format: "%02d", program % 100))"
    }
}
