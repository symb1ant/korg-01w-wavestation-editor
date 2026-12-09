// SPDX-License-Identifier: GPL-3.0-or-later
/// How the two effects are chained (manual note *15-2, bits 4–5 of the I/O byte).
public enum EffectPlacement: UInt8, CaseIterable, Codable, Sendable {
    case serial = 0
    case parallel1 = 1
    case parallel2 = 2

    /// What a track on bus C+D (its FX send "off") gets in this placement, from the owner's manual
    /// (pp. 49–50). **Unverified** on the synth.
    public var busCDNote: String {
        switch self {
        case .serial:
            "Off puts the track on bus C+D. It skips Effect 1 but is still mixed into Effect 2."
        case .parallel1:
            "Off puts the track on bus C+D. It skips Effect 1 and goes through Effect 2 instead. Set Effect 2's balance to 0 for it to be fully dry."
        case .parallel2:
            "Off puts the track on bus C+D. It goes through Effect 2 and then into Effect 1, so it is not dry in this placement."
        }
    }

    public var name: String {
        switch self {
        case .serial: "Serial"
        case .parallel1: "Parallel 1"
        case .parallel2: "Parallel 2"
        }
    }
}

/// The song's two effect processors (song control data offsets 48–76).
///
/// **Unverified:** the meaning of each byte comes from the manual. `Fixtures/song-dump-fx.syx` (one
/// capture with Hall 1 set) agrees with the layout, and the all-default fixtures show every effect
/// off, output 3 pan `65h` and output 4 pan `01h`. The parameter bytes are kept raw here; their
/// per-type meaning (manual p. 208) is in `EffectParameterCatalog`.
public struct EffectSettings: Equatable, Codable, Sendable {
    /// 0 is off, 1–47 are the effect types (`EffectCatalog`).
    public var type1: Int
    public var type2: Int
    /// Effect balance: effect 1 L, 1 R, effect 2 L, 2 R, each 0–100.
    public var balance: [Int]
    /// Raw output 3 and 4 pan (*15-1: `00` off, `01` R, `02`–`64h` 01:99 … 99:01, `65h` L).
    public var output3Pan: UInt8
    public var output4Pan: UInt8
    /// Raw effect I/O byte (*15-2): bits 0–3 are effect 1 L/R and effect 2 L/R on, bits 4–5 the
    /// placement. Other bits are kept as they are.
    public var io: UInt8
    public var parameters1: [UInt8]
    public var parameters2: [UInt8]
    /// Modulation source 0–13 (*15-4) and amount −15…+15 for each effect.
    public var modulationSource1: Int
    public var modulationAmount1: Int
    public var modulationSource2: Int
    public var modulationAmount2: Int

    /// The balance (0–100) an effect starts at when it is switched on from off with both of its
    /// sides at 0. A placeholder: 100 buries the dry sound under the effect, and the manual gives
    /// no default. **Unverified**; chosen by ear.
    public static let startingBalance = 30

    /// A freshly initialised song's effects: both off, output 3 pan `65h` (L), output 4 pan `01h` (R),
    /// everything else zero (as observed in `empty-song.syx` and `song-dump.syx`).
    public static let factoryDefault = EffectSettings(
        type1: 0, type2: 0, balance: [0, 0, 0, 0], output3Pan: 0x65, output4Pan: 0x01, io: 0,
        parameters1: [UInt8](repeating: 0, count: 8), parameters2: [UInt8](repeating: 0, count: 8),
        modulationSource1: 0, modulationAmount1: 0, modulationSource2: 0, modulationAmount2: 0)

    public var placement: EffectPlacement {
        get { EffectPlacement(rawValue: io >> 4 & 0x03) ?? .serial }
        set { io = io & ~0x30 | newValue.rawValue << 4 }
    }

    /// Whether effect 1's left/right and effect 2's left/right outputs are on (I/O bits 0–3).
    public func isOutputOn(_ bit: Int) -> Bool { io >> UInt8(bit) & 1 == 1 }

    public mutating func setOutput(_ bit: Int, on: Bool) {
        if on { io |= 1 << UInt8(bit) } else { io &= ~(1 << UInt8(bit)) }
    }

    /// Decodes the 29 effect bytes of a song (song offsets 48 … 76).
    public init(decoding b: [UInt8]) {
        type1 = Int(b[0])
        type2 = Int(b[1])
        balance = [Int(b[2]), Int(b[3]), Int(b[4]), Int(b[5])]
        output3Pan = b[6]
        output4Pan = b[7]
        io = b[8]
        parameters1 = Array(b[9 ... 16])
        modulationSource1 = Int(b[17])
        modulationAmount1 = Int(Int8(bitPattern: b[18]))
        parameters2 = Array(b[19 ... 26])
        modulationSource2 = Int(b[27])
        modulationAmount2 = Int(Int8(bitPattern: b[28]))
    }

    public init(type1: Int, type2: Int, balance: [Int], output3Pan: UInt8, output4Pan: UInt8, io: UInt8,
                parameters1: [UInt8], parameters2: [UInt8], modulationSource1: Int, modulationAmount1: Int,
                modulationSource2: Int, modulationAmount2: Int) {
        self.type1 = type1
        self.type2 = type2
        self.balance = balance
        self.output3Pan = output3Pan
        self.output4Pan = output4Pan
        self.io = io
        self.parameters1 = parameters1
        self.parameters2 = parameters2
        self.modulationSource1 = modulationSource1
        self.modulationAmount1 = modulationAmount1
        self.modulationSource2 = modulationSource2
        self.modulationAmount2 = modulationAmount2
    }

    /// The 29 bytes for song offsets 48 … 76, or an error if a value is out of range.
    public func encoded() throws -> [UInt8] {
        try Self.check(0 ... 47, type1, "effect 1 type")
        try Self.check(0 ... 47, type2, "effect 2 type")
        guard balance.count == 4 else { throw SysExError.valueOutOfRange("effect balance needs 4 values") }
        for value in balance { try Self.check(0 ... 100, value, "effect balance") }
        guard parameters1.count == 8, parameters2.count == 8 else {
            throw SysExError.valueOutOfRange("each effect needs 8 parameter bytes")
        }
        try Self.check(0 ... 13, modulationSource1, "effect 1 modulation source")
        try Self.check(0 ... 13, modulationSource2, "effect 2 modulation source")
        try Self.check(-15 ... 15, modulationAmount1, "effect 1 modulation amount")
        try Self.check(-15 ... 15, modulationAmount2, "effect 2 modulation amount")
        return [UInt8(type1), UInt8(type2)] + balance.map { UInt8($0) } + [output3Pan, output4Pan, io]
            + parameters1 + [UInt8(modulationSource1), UInt8(bitPattern: Int8(modulationAmount1))]
            + parameters2 + [UInt8(modulationSource2), UInt8(bitPattern: Int8(modulationAmount2))]
    }

    private static func check(_ range: ClosedRange<Int>, _ value: Int, _ what: String) throws {
        guard range.contains(value) else { throw SysExError.valueOutOfRange("\(what) \(value) is outside \(range)") }
    }
}

/// Effect type names (manual p. 208). Type 0 is off.
public enum EffectCatalog {
    public static let names: [String] = [
        "Off",
        "Hall 1", "Hall 2", "Hall 3", "Room 1", "Room 2", "Live Stage", "Wet Plate", "Dry Plate", "Spring",
        "Early Reflection 1", "Early Reflection 2", "Early Reflection 3",
        "Stereo Delay", "Cross Delay", "Dual Delay", "Multi Tap Delay 1", "Multi Tap Delay 2", "Multi Tap Delay 3",
        "Stereo Chorus 1", "Stereo Chorus 2", "Quadrature Chorus", "X-Over Chorus", "Harmonic Chorus",
        "Symphonic Ensemble", "Flanger 1", "Flanger 2", "X-Over Flanger", "Exciter", "Enhancer", "Distortion",
        "Over Drive", "Phaser 1", "Phaser 2", "Rotary Speaker", "Auto Pan", "Tremolo", "Parametric EQ",
        "Chorus-Delay", "Flanger-Delay", "Delay/Hall", "Delay/Room", "Delay/Chorus", "Delay/Flanger",
        "Delay/Distortion", "Delay/Over Drive", "Delay/Phaser", "Delay/Rotary Speaker",
    ]

    public static func name(for type: Int) -> String {
        names.indices.contains(type) ? names[type] : "Type \(type)"
    }

    /// Modulation source names (manual note *15-4). Values 8–13 combine the value slider with
    /// one of the other sources; their exact pairing is **unverified**.
    public static func modulationSourceName(_ source: Int) -> String {
        switch source {
        case 0: "None"
        case 1: "Joystick +Y"
        case 2: "Joystick −Y"
        case 3: "Aftertouch"
        case 4: "Pedal 1"
        case 5: "Pedal 2"
        case 6: "VDA EG"
        case 7: "Value slider"
        case 8 ... 13: "Value slider + source \(source - 7)"
        default: "Source \(source)"
        }
    }
}
