// SPDX-License-Identifier: GPL-3.0-or-later
/// Writing known fields into a captured dump. The dump is never built from scratch: every byte
/// not named here, including the reserved ones, stays as it was in the dump being patched.
extension SequenceDump {
    private func songBase(_ song: Int) throws -> Int {
        guard (0 ..< Self.songCount).contains(song), data.count >= Self.songLength * Self.songCount else {
            throw SysExError.badIndex
        }
        return song * Self.songLength
    }

    /// Writes one track's settings into song `song`, track `track` (0–15). The channel is written
    /// in both places (song header and track block); the status keeps its upper bits.
    public mutating func setTrack(_ settings: TrackSettings, track: Int, song: Int) throws {
        let base = try songBase(song)
        guard (0 ..< 16).contains(track) else { throw SysExError.badIndex }
        try Self.check(1 ... 16, settings.channel, "channel")
        try Self.check(0 ... 199, settings.program, "program")
        try Self.check(0 ... 127, settings.level, "level")
        try Self.check(-24 ... 24, settings.transpose, "transpose")
        try Self.check(-50 ... 50, settings.detune, "detune")
        try Self.check(0 ... 15, Int(settings.pan.rawValue), "pan")

        let block = base + 77 + track * 11
        data[base + track] = UInt8(settings.channel - 1)
        let statusIndex = base + 16 + track
        data[statusIndex] = data[statusIndex] & ~0x07 | settings.status.rawValue | (settings.muted ? 0x04 : 0)
        data[block] = UInt8(settings.program)
        data[block + 1] = UInt8(settings.level)
        data[block + 2] = UInt8(bitPattern: Int8(settings.transpose))
        data[block + 3] = UInt8(bitPattern: Int8(settings.detune))
        data[block + 4] = settings.pan.rawValue
        data[block + 10] = UInt8(settings.channel - 1)
    }

    /// Writes the song's two effects (song offsets 48 … 76).
    public mutating func setEffects(_ effects: EffectSettings, song: Int) throws {
        let base = try songBase(song)
        let bytes = try effects.encoded()
        data.replaceSubrange(base + 48 ... base + 76, with: bytes)
    }

    private static func check(_ range: ClosedRange<Int>, _ value: Int, _ what: String) throws {
        guard range.contains(value) else { throw SysExError.valueOutOfRange("\(what) \(value) is outside \(range)") }
    }

    /// Unpacked offsets where this dump and `other` differ (a length difference counts as differing).
    public func differingOffsets(from other: SequenceDump) -> [Int] {
        let common = min(data.count, other.data.count)
        var offsets = (0 ..< common).filter { data[$0] != other.data[$0] }
        if data.count != other.data.count { offsets += common ..< max(data.count, other.data.count) }
        return offsets
    }

    /// A readable name for an unpacked offset, for reporting differences ("song 0 track 3 program").
    public static func describe(offset: Int) -> String {
        let trackFields = ["program", "level", "transpose", "detune", "pan", "key window top", "key window bottom",
                           "velocity window top", "velocity window bottom", "control filter", "channel (track block)"]
        switch offset {
        case 0 ..< 2720:
            let song = offset / songLength, rel = offset % songLength
            let prefix = "song \(song) "
            switch rel {
            case 0 ..< 16: return prefix + "track \(rel + 1) channel (header)"
            case 16 ..< 32: return prefix + "track \(rel - 15) status"
            case 32: return prefix + "beat"
            case 33: return prefix + "tempo"
            case 34, 35: return prefix + "track protect"
            case 36: return prefix + "next song"
            case 37 ... 46: return prefix + "name"
            case 47: return prefix + "reserved"
            case 48 ... 76: return prefix + "effects byte \(rel - 48)"
            case 77 ... 252:
                let t = (rel - 77) / 11
                return prefix + "track \(t + 1) \(trackFields[(rel - 77) % 11])"
            case 253 ... 258: return prefix + "reserved"
            case 259 ... 262: return prefix + "metronome / tempo track"
            default: return prefix + "reserved"
            }
        case 2720 ..< 2920: return "pattern control"
        case 2920 ..< 3260: return "track data address"
        case 3260 ..< 3460: return "pattern data address"
        case 3460 ..< 3462: return "end pattern address"
        default: return "sequence data"
        }
    }
}
