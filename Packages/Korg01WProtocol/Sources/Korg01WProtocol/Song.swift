// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// Track status (manual note *11): bits 0–1 are the mode, bit 2 is mute.
public enum TrackStatus: UInt8, Codable, Sendable {
    case off = 0, int, ext, both

    public var name: String {
        switch self {
        case .off: "OFF"
        case .int: "INT"
        case .ext: "EXT"
        case .both: "BOTH"
        }
    }
}

/// A track's stored pan (manual note *5): `0–10` is A10:B0 … A0:B10, then C, C+D, D, ALL, PRG.
/// This is an output position, not the 0–127 live CC10 value; how the two relate is **unverified**.
public struct StoredPan: Equatable, Codable, Sendable {
    public let rawValue: UInt8

    public init(rawValue: UInt8) {
        self.rawValue = rawValue
    }

    /// A plain left/right label for people: L5 (hard left) … L1, C, R1 … R5 (hard right), then the
    /// special routings by name. The routings are the effects' input buses (manual pp. 49–50, 107):
    /// A and B go through Effect 1, C and D skip it. Assumes output A is left and B is right, which is **unverified**
    /// (it matches how CC10 maps onto the positions, itself an assumption). `label` is the manual's
    /// notation, kept for the decoder and docs.
    public var displayLabel: String {
        switch rawValue {
        case 0 ... 4: "L\(5 - Int(rawValue))"
        case 5: "C"
        case 6 ... 10: "R\(Int(rawValue) - 5)"
        case 11: "Bus C"
        case 12: "Bus C+D"
        case 13: "Bus D"
        case 14: "All buses"
        case 15: "Program"
        default: "?"
        }
    }

    public var label: String {
        switch rawValue {
        case 0 ... 10: "A\(10 - Int(rawValue)):B\(rawValue)"
        case 11: "C"
        case 12: "C+D"
        case 13: "D"
        case 14: "ALL"
        case 15: "PRG"
        default: "?"
        }
    }
}

/// One track's stored settings, read from a sequence dump.
public struct TrackSettings: Equatable, Codable, Sendable {
    /// MIDI channel 1–16, from the song header (offsets 0–15). The track block repeats it.
    public var channel: Int
    /// Channel from the track block (+10); the synth keeps the two equal.
    public var blockChannel: Int
    public var status: TrackStatus
    public var muted: Bool
    /// 0–99 is bank A, 100–199 is bank B (manual note *6).
    public var program: Int
    /// Output level 0–127.
    public var level: Int
    public var pan: StoredPan
    /// Signed, −24…+24. **Unverified**: only the zero default has been captured.
    public var transpose: Int
    /// Signed, −50…+50. **Unverified**: only the zero default has been captured.
    public var detune: Int

    public init(channel: Int, blockChannel: Int? = nil, status: TrackStatus, muted: Bool, program: Int,
                level: Int, pan: StoredPan, transpose: Int, detune: Int) {
        self.channel = channel
        self.blockChannel = blockChannel ?? channel
        self.status = status
        self.muted = muted
        self.program = program
        self.level = level
        self.pan = pan
        self.transpose = transpose
        self.detune = detune
    }
}

public struct Song: Equatable, Sendable {
    public var index: Int
    public var name: String
    /// BPM, 40–240.
    public var tempo: Int
    public var tracks: [TrackSettings]
    public var effects: EffectSettings
}

extension SequenceDump {
    public static let songCount = 10
    static let songLength = 272

    /// Decodes song 0–9 from the control data, or nil if the index is out of range or the data is short.
    public func song(_ index: Int) -> Song? {
        guard (0 ..< Self.songCount).contains(index), data.count >= Self.songLength * Self.songCount else { return nil }
        let base = index * Self.songLength
        let song = Array(data[base ..< base + Self.songLength])

        let tracks = (0 ..< 16).map { t -> TrackSettings in
            let block = 77 + t * 11
            let status = song[16 + t]
            return TrackSettings(
                channel: Int(song[t] & 0x0F) + 1,
                blockChannel: Int(song[block + 10] & 0x0F) + 1,
                status: TrackStatus(rawValue: status & 0x03) ?? .off,
                muted: status & 0x04 != 0,
                program: Int(song[block]),
                level: Int(song[block + 1]),
                pan: StoredPan(rawValue: song[block + 4]),
                transpose: Int(Int8(bitPattern: song[block + 2])),
                detune: Int(Int8(bitPattern: song[block + 3]))
            )
        }
        let name = String(song[37 ... 46].map { Character(UnicodeScalar($0 & 0x7F)) })
        let effects = EffectSettings(decoding: Array(song[48 ... 76]))
        return Song(index: index, name: name.trimmingCharacters(in: .whitespaces), tempo: Int(song[33]),
                    tracks: tracks, effects: effects)
    }
}

extension Song {
    /// True when the song's track and effect settings are the ones a freshly initialised synth has
    /// (as captured in `empty-song.syx` and `song-dump.syx`): the name "New Song", every track on
    /// its own channel at level 127 with status BOTH, pan A5:B5, no mute, no transpose or detune,
    /// and no effects. Programs are ignored, because they are the part you are likely to have
    /// changed by hand. Used to offer restoring a saved setup after a power cycle.
    public var looksFactoryDefault: Bool {
        guard name == "New Song", tracks.count == 16 else { return false }
        for (i, track) in tracks.enumerated() {
            guard track.channel == i + 1, track.blockChannel == i + 1, track.status == .both, !track.muted,
                  track.level == 127, track.pan.rawValue == 5, track.transpose == 0, track.detune == 0
            else { return false }
        }
        let e = effects
        return e.type1 == 0 && e.type2 == 0 && e.balance == [0, 0, 0, 0]
            && e.output3Pan == 0x65 && e.output4Pan == 0x01 && e.io == 0
            && e.parameters1 == [UInt8](repeating: 0, count: 8) && e.parameters2 == [UInt8](repeating: 0, count: 8)
            && e.modulationSource1 == 0 && e.modulationAmount1 == 0
            && e.modulationSource2 == 0 && e.modulationAmount2 == 0
    }
}
