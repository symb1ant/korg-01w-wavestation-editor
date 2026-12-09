// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// One field of a program's 172 bytes (manual Table 1, p. 206): where it lives, how its bits map to a number, and what
/// the number means. The transcription is checked against all 200 programs of `Fixtures/program-data.syx` (every field
/// of every program is inside its stated range), which is not a proof that every label is right: the names, units and
/// the Table 6 addresses below stay **unverified** until a hardware check.
public struct ProgramParameter: Equatable, Sendable, Identifiable {
    public enum Kind: Equatable, Sendable {
        /// 0…99, stored as is (`00~63`).
        case level
        /// −99…+99, stored as two's complement (`9D~63`).
        case signedLevel
        /// A plain number in `range` (0…9, −12…+12, −50…+50, …); negative ranges are two's complement in the field's bits.
        case number(ClosedRange<Int>)
        /// A key, 0…127 shown as C-1…G9.
        case note
        /// One of a list, stored as the index.
        case choice([String])
        /// One bit: `on` and `off` are the words for 1 and 0 (or the reverse for an inverted bit, see `invertedBit`).
        case flag(on: String, off: String)
        /// Oscillator multisound: the number 0…254 itself (checked against real programs; the manual's "0, 1~FF: OFF, 0~254"
        /// is garbled). Oscillator 2 of a Single-mode program holds 0 and is not used.
        case multisound
        /// Multisound bank: 0…15 internal, 16… external (card).
        case bank
        /// Oscillator octave: −2…+1 = 32′, 16′, 8′, 4′.
        case octave
        /// Output bus pan, 0…14 (A:B balances, C, C+D, D, ALL; manual *5).
        case pan
        /// A program or combination slot, 0…199 (A00…A99, B00…B99). Table 2 `*6`.
        case slot
        /// A timbre's output bus: as `pan`, plus 15 = the program's own (PRG).
        case timbrePan
        /// A MIDI channel stored as 0…15 and shown as 1…16.
        case channel
    }

    /// Byte offset 0…171.
    public let offset: Int
    /// The bits of the byte this field uses (`0xFF` for a whole byte).
    public let mask: UInt8
    public let section: String
    public let name: String
    public let kind: Kind

    public var id: String { "\(offset):\(mask)" }
    var shift: Int { mask.trailingZeroBitCount }

    /// The numbers the field can take.
    public var range: ClosedRange<Int> {
        switch kind {
        case .level: 0 ... 99
        case .signedLevel: -99 ... 99
        case let .number(range): range
        case .note: 0 ... 127
        case let .choice(names): 0 ... (names.count - 1)
        case .flag: 0 ... 1
        case .multisound: 0 ... 254
        case .bank: 0 ... 31
        case .octave: -2 ... 1
        case .pan: 0 ... 14
        case .slot: 0 ... 199
        case .timbrePan: 0 ... 15
        case .channel: 0 ... 15
        }
    }

    /// The field's number in a program's bytes (sign-extended if the range goes below zero).
    public func value(in program: [UInt8]) -> Int {
        guard program.indices.contains(offset) else { return 0 }
        let bits = Int(program[offset] & mask) >> shift
        guard range.lowerBound < 0 else { return bits }
        let width = 8 - mask.leadingZeroBitCount - shift
        return bits & (1 << (width - 1)) != 0 ? bits - (1 << width) : bits
    }

    /// Stores `value` (clamped to `range`) in `program`, leaving every other bit of the byte as it was.
    public func encode(_ value: Int, into program: inout [UInt8]) {
        guard program.indices.contains(offset) else { return }
        let clamped = min(max(value, range.lowerBound), range.upperBound)
        let bits = UInt8(truncatingIfNeeded: clamped << shift) & mask
        program[offset] = program[offset] & ~mask | bits
    }

    /// Whether `program` holds a number this field cannot show (the check against the real captures).
    public func isInRange(in program: [UInt8]) -> Bool { range.contains(value(in: program)) }

    /// The number as the synth's panel would show it.
    public func displayText(_ value: Int) -> String {
        switch kind {
        case .level, .number: return "\(value)"
        case .signedLevel: return value > 0 ? "+\(value)" : "\(value)"
        case .note: return Self.noteName(value)
        case let .choice(names): return names.indices.contains(value) ? names[value] : "?"
        case let .flag(on, off): return value == 0 ? off : on
        case .multisound: return MultisoundNames.all.indices.contains(value) ? MultisoundNames.all[value] : "\(value)"
        case .bank: return value < 16 ? "Int \(value)" : "Ext \(value - 16)"
        case .octave: return ["32'", "16'", "8'", "4'"][min(max(value + 2, 0), 3)]
        case .slot: return String(format: "%@%02d", value < 100 ? "A" : "B", value % 100)
        case .channel: return "\(value + 1)"
        case .timbrePan where value == 15: return "Prg"
        case .timbrePan: return Self.panText(value)
        case .pan: return Self.panText(value)
        }
    }

    private static func panText(_ value: Int) -> String {
        switch value {
        case 0 ... 10: String(format: "%02d:%02d", 10 - value, value)
        case 11: "C"
        case 12: "C+D"
        case 13: "D"
        default: "All"
        }
    }

    public static func noteName(_ note: Int) -> String {
        let names = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
        return "\(names[note % 12])\(note / 12 - 1)"
    }
}

/// Where the synth's panel keeps a parameter, for Parameter Change (`41`; Table 6): page 0–8, stage 0–5, position 0–7
/// (the manual's A–H). **Unverified.** Where the manual's cell spans several positions this is the first.
public struct ParameterAddress: Equatable, Hashable, Sendable {
    public let page: UInt8
    public let stage: UInt8
    public let position: UInt8
}

/// The 172 bytes of a program (Table 1) as a list of fields, and what Parameter Change calls the simple ones.
public enum ProgramParameterCatalog {
    public static let size = 172
    public static let nameRange = 0 ..< 10
    /// Offsets 143–171: the program's effect settings, the same layout as a song's (**unverified**), not listed here.
    public static let effectRange = 143 ..< 172

    /// Every field except the name and the effect block, in offset order.
    public static let parameters: [ProgramParameter] = build()

    public static func parameter(offset: Int, mask: UInt8 = 0xFF) -> ProgramParameter? {
        parameters.first { $0.offset == offset && $0.mask == mask }
    }

    /// The Table 6 address of `parameter`, if it has a single clear cell. Bit fields (waveform and key sync, assign and hold,
    /// the four EG-time switch bytes, wave shaping table and on/off, keyboard track modes) have none: the manual lets the
    /// position choose among them and does not say how, so the editor sends the whole program (`40`) for those.
    public static func address(of parameter: ProgramParameter) -> ParameterAddress? {
        guard parameter.mask == 0xFF else { return nil }
        return addresses[parameter.offset]
    }

    // MARK: Defaults

    /// The value a field goes back to when reset, and what "Initialize Program" sets everywhere: a plain, audible sound (filter
    /// open, amplifier envelope open at full level, no modulation, no wave shaping), chosen from the manual's meanings and from
    /// what the 200 real programs most often hold. There is no initial program in the manual, so these are **the app's choice**.
    public static func defaultValue(of parameter: ProgramParameter) -> Int {
        let base = parameter.offset >= 91 && parameter.offset <= 141 ? parameter.offset - 51 : parameter.offset
        switch (base, parameter.mask) {
        case (29, 0x20), (29, 0x40): return 1 // both oscillators follow the cutoff MG
        case (41, 0x80): return 1 // pitch MG key sync on (as most real programs)
        case (82, 0x80): return 1 // wave shaping off
        case (89, 0x03), (89, 0x30): return 3 // keyboard track modes: All
        case (30, _): return 50 // cutoff MG frequency
        case (37, _): return 2 // joystick pitch bend range
        case (42, _): return 50 // pitch MG frequency
        case (50, _), (65, _): return 99 // VDF cutoff, VDA oscillator level
        case (51, _), (66, _): return 60 // keyboard track keys: C4
        case (58, _), (60, _), (62, _): return 99 // VDF EG attack level, break point, sustain level
        case (72, _), (74, _), (76, _): return 99 // VDA EG attack level, break point, sustain level
        case (68, _): return 50 // VDA velocity sense
        case (77, _): return 12 // VDA release time
        case (83, _): return 99 // wave shaping EG start level
        case (84, _): return 70 // wave shaping EG decay time
        case (85, _): return 20 // wave shaping EG sustain level
        case (90, _): return 5 // pan: 05:05
        default: return parameter.range.contains(0) ? 0 : parameter.range.lowerBound
        }
    }

    /// `program` with every field at its default, keeping the name, the reserved byte and the effect block as they are.
    public static func initialized(_ program: [UInt8]) -> [UInt8] {
        var result = program
        for parameter in parameters { parameter.encode(defaultValue(of: parameter), into: &result) }
        return result
    }

    // MARK: Table 1

    private static func build() -> [ProgramParameter] {
        var list: [ProgramParameter] = []
        func add(_ offset: Int, _ section: String, _ name: String, _ kind: ProgramParameter.Kind, mask: UInt8 = 0xFF) {
            list.append(ProgramParameter(offset: offset, mask: mask, section: section, name: name, kind: kind))
        }
        let waves = ["Triangle", "Up Saw", "Down Saw", "Rectangle", "Random"]
        let modes = ["Off", "Low", "High", "All"]

        add(10, "Oscillator", "Oscillator Mode", .choice(["Single", "Double", "Drums"]))
        add(11, "Oscillator", "Assign", .flag(on: "Mono", off: "Poly"), mask: 0x01)
        add(11, "Oscillator", "Hold", .flag(on: "On", off: "Off"), mask: 0x02)
        add(12, "Oscillator 1", "Multisound", .multisound)
        add(13, "Oscillator 1", "Multisound Bank", .bank)
        add(14, "Oscillator 1", "Octave", .octave)
        add(15, "Oscillator 2", "Multisound", .multisound)
        add(16, "Oscillator 2", "Multisound Bank", .bank)
        add(17, "Oscillator 2", "Octave", .octave)
        add(18, "Oscillator", "Interval", .number(-12 ... 12))
        add(19, "Oscillator", "Detune", .number(-50 ... 50))
        add(20, "Oscillator", "Delay Start", .level)

        add(21, "Pitch EG", "Start Level", .signedLevel)
        add(22, "Pitch EG", "Attack Time", .level)
        add(23, "Pitch EG", "Attack Level", .signedLevel)
        add(24, "Pitch EG", "Decay Time", .level)
        add(25, "Pitch EG", "Release Time", .level)
        add(26, "Pitch EG", "Release Level", .signedLevel)
        add(27, "Pitch EG", "Time Velocity Sense", .signedLevel)
        add(28, "Pitch EG", "Level Velocity Sense", .signedLevel)

        add(29, "Cutoff MG", "Waveform", .choice(waves), mask: 0x07)
        add(29, "Cutoff MG", "Oscillator 1 MG Enable", .flag(on: "On", off: "Off"), mask: 0x20)
        add(29, "Cutoff MG", "Oscillator 2 MG Enable", .flag(on: "On", off: "Off"), mask: 0x40)
        add(29, "Cutoff MG", "Key Sync", .flag(on: "On", off: "Off"), mask: 0x80)
        add(30, "Cutoff MG", "Frequency", .level)
        add(31, "Cutoff MG", "Delay", .level)
        add(32, "Cutoff MG", "Intensity", .level)

        add(33, "After Touch", "Pitch Bend Range", .number(-12 ... 12))
        add(34, "After Touch", "VDF Cutoff", .signedLevel)
        add(35, "After Touch", "VDF MG Intensity", .level)
        add(36, "After Touch", "VDA Amplitude", .signedLevel)
        add(37, "Joystick", "Pitch Bend Range", .number(-12 ... 12))
        add(38, "Joystick", "VDF Sweep Intensity", .signedLevel)
        add(39, "Joystick", "VDF MG Intensity", .level)

        // Oscillator 1's pitch, filter, amplifier and wave shaping blocks (offsets 40–90); oscillator 2 repeats them at +51.
        for (n, delta) in [(1, 0), (2, 51)] {
            let osc = "Oscillator \(n)"
            add(40 + delta, "\(osc) Pitch EG", "Pitch EG Intensity", .signedLevel)
            add(41 + delta, "\(osc) Pitch MG", "Waveform", .choice(waves), mask: 0x07)
            add(41 + delta, "\(osc) Pitch MG", "Key Sync", .flag(on: "On", off: "Off"), mask: 0x80)
            add(42 + delta, "\(osc) Pitch MG", "Frequency", .level)
            add(43 + delta, "\(osc) Pitch MG", "Delay", .level)
            add(44 + delta, "\(osc) Pitch MG", "Fade In", .level)
            add(45 + delta, "\(osc) Pitch MG", "Intensity", .level)
            add(46 + delta, "\(osc) Pitch MG", "Frequency Mod by Keyboard Track", .signedLevel)
            add(47 + delta, "\(osc) Pitch MG", "Intensity Mod by After Touch", .level)
            add(48 + delta, "\(osc) Pitch MG", "Intensity Mod by Joystick", .level)
            add(49 + delta, "\(osc) Pitch MG", "Frequency Mod by After Touch + Joystick", .number(0 ... 9))

            let vdf = "VDF \(n)"
            add(50 + delta, vdf, "Cutoff", .level)
            add(51 + delta, vdf, "Keyboard Track Key", .note)
            add(52 + delta, vdf, "Cutoff Keyboard Track", .signedLevel)
            add(53 + delta, vdf, "EG Intensity", .level)
            add(54 + delta, vdf, "EG Time Keyboard Track", .level)
            add(55 + delta, vdf, "EG Time Velocity Sense", .level)
            add(56 + delta, vdf, "EG Intensity Velocity Sense", .signedLevel)
            let vdfEG: [(String, ProgramParameter.Kind)] = [
                ("Attack Time", .level), ("Attack Level", .signedLevel), ("Decay Time", .level), ("Break Point", .signedLevel),
                ("Slope Time", .level), ("Sustain Level", .signedLevel), ("Release Time", .level), ("Release Level", .signedLevel),
            ]
            for (i, item) in vdfEG.enumerated() { add(57 + i + delta, "\(vdf) EG", item.0, item.1) }

            let vda = "VDA \(n)"
            add(65 + delta, vda, "Oscillator Level", .level)
            add(66 + delta, vda, "Keyboard Track Key", .note)
            add(67 + delta, vda, "Amplitude Keyboard Track Intensity", .signedLevel)
            add(68 + delta, vda, "Amplitude Velocity Sense", .signedLevel)
            add(69 + delta, vda, "EG Time Keyboard Track", .level)
            add(70 + delta, vda, "EG Time Velocity Sense", .level)
            let vdaEG = ["Attack Time", "Attack Level", "Decay Time", "Break Point", "Slope Time", "Sustain Level", "Release Time"]
            for (i, item) in vdaEG.enumerated() { add(71 + i + delta, "\(vda) EG", item, .level) }

            // Bytes 78–81 (+51): per time (attack, decay, slope, release), a switch bit for keyboard-track or velocity
            // influence and a polarity bit (the manual's *3). Bits 0–3 switch, bits 4–7 polarity.
            let times = ["Attack Time", "Decay Time", "Slope Time", "Release Time"]
            let sources: [(Int, String, String)] = [(78, "VDF", "Keyboard Track"), (79, "VDF", "Velocity"),
                                                    (80, "VDA", "Keyboard Track"), (81, "VDA", "Velocity")]
            for (byte, eg, source) in sources {
                for (i, time) in times.enumerated() {
                    add(byte + delta, "\(eg) \(n) EG Switches", "\(time) \(source) Switch", .flag(on: "On", off: "Off"), mask: UInt8(1 << i))
                    add(byte + delta, "\(eg) \(n) EG Switches", "\(time) \(source) Polarity", .flag(on: "−", off: "+"), mask: UInt8(1 << (i + 4)))
                }
            }

            let shaping = "\(osc) Wave Shaping"
            // The manual says 00~59; real programs with wave shaping off hold 3F here, so the range allows it.
            add(82 + delta, shaping, "Table", .choice(WaveShapingNames.all + ["(60)", "(61)", "(62)", "Off (63)"]), mask: 0x3F)
            add(82 + delta, shaping, "Wave Shaping", .flag(on: "Off", off: "On"), mask: 0x80)
            add(83 + delta, shaping, "EG Start Level", .level)
            add(84 + delta, shaping, "EG Decay Time", .level)
            add(85 + delta, shaping, "EG Sustain Level", .level)
            add(86 + delta, shaping, "Velocity Sense", .signedLevel)
            add(87 + delta, "\(osc) Emphasis", "Intensity", .level)
            add(88 + delta, "\(osc) Emphasis", "Velocity Sense", .signedLevel)
            add(89 + delta, "\(vdf) and \(vda)", "VDF Keyboard Track Mode", .choice(modes), mask: 0x03)
            add(89 + delta, "\(vdf) and \(vda)", "VDA Keyboard Track Mode", .choice(modes), mask: 0x30)
            add(90 + delta, osc, "Pan", .pan)
        }
        return list.sorted { ($0.offset, $0.mask) < ($1.offset, $1.mask) }
    }

    // MARK: Table 6 (unverified)

    /// Offset → the first cell the manual's Table 6 gives it, for fields that have a single clear cell.
    private static let addresses: [Int: ParameterAddress] = {
        var table: [Int: ParameterAddress] = [:]
        func put(_ page: UInt8, _ stage: UInt8, _ cells: [(Int, UInt8)]) {
            for (offset, position) in cells { table[offset] = ParameterAddress(page: page, stage: stage, position: position) }
        }
        // Page 0, oscillator: octave, level, pitch EG intensity and pan sit on the multisound rows; interval, detune, delay on row 4.
        put(0, 2, [(65, 3), (14, 4), (40, 5), (90, 7)])
        put(0, 3, [(116, 3), (17, 4), (91, 5), (141, 7)])
        put(0, 4, [(18, 0), (19, 3), (20, 5)])
        put(0, 5, [(21, 0), (22, 1), (23, 2), (24, 3), (25, 4), (26, 5), (28, 6), (27, 7)])
        // Page 1: emphasis and wave shaping.
        put(1, 1, [(87, 0), (88, 5)])
        put(1, 2, [(138, 0), (139, 5)])
        put(1, 4, [(86, 4), (83, 5), (84, 6), (85, 7)])
        put(1, 5, [(137, 4), (134, 5), (135, 6), (136, 7)])
        // Pages 2 to 5: VDF 1, VDF 2, VDA 1, VDA 2. Each has the same rows.
        for (page, vdf, vda) in [(2, true, 1), (3, true, 2), (4, false, 1), (5, false, 2)] as [(UInt8, Bool, Int)] {
            let d = vda == 2 ? 51 : 0
            if vdf {
                put(page, 0, [(50 + d, 0)])
                put(page, 1, [(52 + d, 0), (51 + d, 4)])
                put(page, 2, [(53 + d, 0), (56 + d, 4)])
                put(page, 3, [(55 + d, 0)])
                put(page, 4, [(54 + d, 0)])
                put(page, 5, (0 ..< 8).map { (57 + $0 + d, UInt8($0)) })
            } else {
                put(page, 1, [(68 + d, 0)])
                put(page, 2, [(67 + d, 0), (66 + d, 4)])
                put(page, 3, [(70 + d, 0)])
                put(page, 4, [(69 + d, 0)])
                put(page, 5, (0 ..< 7).map { (71 + $0 + d, UInt8($0)) })
            }
        }
        // Page 6: pitch modulation.
        put(6, 0, [(37, 0), (33, 4)])
        put(6, 2, [(40, 0), (42, 3), (45, 5), (43, 6), (44, 7)])
        put(6, 3, [(46, 0), (49, 3), (47, 5), (48, 6)])
        // Page 7: VDF modulation.
        put(7, 0, [(38, 0), (34, 4)])
        put(7, 1, [(36, 0)])
        put(7, 3, [(30, 3), (32, 5), (31, 6)])
        put(7, 4, [(35, 5), (39, 6)])
        return table
    }()
}

/// Parameter Change (`41`), manual (23) and NOTE 12: `F0 42 3n 2B 41 <page> <stage> <position> <value low> <value high> F7`.
/// The value is 14-bit two's complement, so a negative number has all of bits 13–15 set.
public struct ParameterChange: Equatable, Sendable {
    public var page: UInt8
    public var stage: UInt8
    public var position: UInt8
    public var value: Int

    public init(page: UInt8, stage: UInt8, position: UInt8, value: Int) {
        self.page = page
        self.stage = stage
        self.position = position
        self.value = value
    }

    public init(address: ParameterAddress, value: Int) {
        self.init(page: address.page, stage: address.stage, position: address.position, value: value)
    }

    public func encoded(globalChannel: UInt8) -> [UInt8] {
        let bits = UInt16(bitPattern: Int16(clamping: value))
        return [0xF0, 0x42, 0x30 | globalChannel & 0x0F, 0x2B, 0x41, page & 0x7F, stage & 0x7F, position & 0x7F,
                UInt8(bits & 0x7F), UInt8(bits >> 7 & 0x7F), 0xF7]
    }

    public init(parsing message: [UInt8]) throws {
        guard message.count == 11 else { throw SysExError.tooShort }
        guard message.first == 0xF0, message.last == 0xF7, message[1] == 0x42,
              message[2] & 0xF0 == 0x30, message[3] == 0x2B
        else { throw SysExError.badFraming }
        guard message[4] == 0x41 else { throw SysExError.wrongFunction(message[4]) }
        guard message[5...9].allSatisfy({ $0 < 0x80 }) else { throw SysExError.notSevenBit(offset: 5) }
        let raw = Int(message[8]) | Int(message[9]) << 7
        self.init(page: message[5], stage: message[6], position: message[7], value: raw & 0x2000 != 0 ? raw - 0x4000 : raw)
    }
}
