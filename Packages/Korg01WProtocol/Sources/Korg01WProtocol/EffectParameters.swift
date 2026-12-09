// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// One of an effect's eight parameter bytes (song effect offsets 09–16 and 19–26), as manual p. 208
/// (*15-3) describes it for one effect type: its name, how the stored byte maps to the number the
/// synth's panel shows, and the range the byte may take.
///
/// **Unverified:** everything here is transcribed from the manual and has not been checked against
/// a capture. In particular the units other than Hz are inferred (the manual gives only numbers),
/// the one-byte delay times whose manual range runs to twice the byte's maximum are assumed to
/// step by 2, and the defaults are placeholders (only Hall's reverb time, `2F`, is the manual's).
public struct EffectParameter: Equatable, Sendable, Identifiable {
    public struct Choice: Equatable, Sendable {
        public let raw: Int
        public let name: String
    }

    public enum Kind: Equatable, Sendable {
        /// One byte, shown as `base + step × raw`.
        case linear(range: ClosedRange<Int>, base: Double, step: Double, decimals: Int)
        /// One byte holding a two's complement number (for example `F4` is −12).
        case signed(range: ClosedRange<Int>)
        /// Two bytes, low byte first (`offset`, then `offset + 1`), shown as the number itself.
        case wide(range: ClosedRange<Int>)
        /// A modulation speed (manual *15-3-2): 0.03–3.00 Hz, then 3.1–13.0 Hz, then 14–30 Hz.
        case lfoSpeed
        /// One of a few named values (waveforms and similar).
        case choice([Choice])
    }

    /// Byte position 0–7 within the effect's parameters. For `.wide` the low byte; the high byte
    /// follows.
    public let offset: Int
    public let name: String
    public let kind: Kind
    /// "ms", "dB", "Hz", "s", or "" for a plain number. Inferred, see above.
    public let unit: String
    /// The stored value a freshly chosen effect starts at (in the same terms as `value(in:)`).
    public let defaultRaw: Int

    public var id: Int { offset }

    /// The bytes this parameter occupies.
    public var width: Int {
        if case .wide = kind { 2 } else { 1 }
    }

    /// The smallest and largest stored values, in the same terms as `value(in:)`.
    public var rawRange: ClosedRange<Int> {
        switch kind {
        case let .linear(range, _, _, _), let .signed(range), let .wide(range): range
        case .lfoSpeed: 0 ... 216
        case let .choice(choices): (choices.map(\.raw).min() ?? 0) ... (choices.map(\.raw).max() ?? 0)
        }
    }

    public var choices: [Choice]? {
        if case let .choice(list) = kind { list } else { nil }
    }

    /// The parameter's stored value in `bytes` (an effect's 8 parameter bytes): the byte, the
    /// signed byte, or the 16-bit number, depending on the kind.
    public func value(in bytes: [UInt8]) -> Int {
        guard bytes.indices.contains(offset) else { return 0 }
        switch kind {
        case .signed:
            return Int(Int8(bitPattern: bytes[offset]))
        case .wide:
            let high = bytes.indices.contains(offset + 1) ? Int(bytes[offset + 1]) : 0
            return Int(bytes[offset]) | high << 8
        default:
            return Int(bytes[offset])
        }
    }

    /// Writes `value` (clamped to `rawRange`) into `bytes`.
    public func encode(_ value: Int, into bytes: inout [UInt8]) {
        guard bytes.indices.contains(offset), offset + width <= bytes.count else { return }
        let clamped = min(max(value, rawRange.lowerBound), rawRange.upperBound)
        switch kind {
        case .signed:
            bytes[offset] = UInt8(bitPattern: Int8(clamped))
        case .wide:
            bytes[offset] = UInt8(clamped & 0xFF)
            bytes[offset + 1] = UInt8(clamped >> 8 & 0xFF)
        default:
            bytes[offset] = UInt8(clamped)
        }
    }

    /// The number as the panel would show it, without the unit: "4.9", "-12", "500", "Triangle".
    public func displayValue(_ raw: Int) -> String {
        switch kind {
        case let .linear(_, base, step, decimals):
            return Self.format(base + step * Double(raw), decimals: decimals)
        case .signed:
            return raw > 0 ? "+\(raw)" : "\(raw)"
        case .wide:
            return "\(raw)"
        case .lfoSpeed:
            switch raw {
            case ..<0: return Self.format(0.03, decimals: 2)
            case 0 ... 99: return Self.format(0.03 * Double(raw + 1), decimals: 2)
            case 100 ... 199: return Self.format(3.1 + 0.1 * Double(raw - 100), decimals: 1)
            case 200 ... 216: return Self.format(Double(14 + raw - 200), decimals: 0)
            default: return "30"
            }
        case let .choice(choices):
            return choices.first { $0.raw == raw }?.name ?? "Other (\(raw))"
        }
    }

    /// The number with its unit: "4.9 s", "-12 dB", "500 ms".
    public func displayText(_ raw: Int) -> String {
        let number = displayValue(raw)
        return unit.isEmpty || choices != nil ? number : "\(number) \(unit)"
    }

    private static func format(_ value: Double, decimals: Int) -> String {
        String(format: "%.\(decimals)f", value)
    }
}

/// An effect type's parameters: which of the eight bytes mean something, and the bytes the effect
/// does not use (manual "NUL", which "must be 00") or fixes at a set value ("bit1 ← 1" and so on).
public struct EffectLayout: Equatable, Sendable {
    public let parameters: [EffectParameter]
    /// Bytes no control edits, by position, with the value they must hold. Every position that is
    /// neither a parameter nor listed here must be `00`.
    public let fixedBytes: [Int: UInt8]

    /// The 8 bytes a freshly chosen effect starts with.
    public var defaultBytes: [UInt8] {
        var bytes = [UInt8](repeating: 0, count: 8)
        for (position, value) in fixedBytes where bytes.indices.contains(position) { bytes[position] = value }
        for parameter in parameters { parameter.encode(parameter.defaultRaw, into: &bytes) }
        return bytes
    }
}

/// Per-type parameter layouts for the 47 effects (manual p. 208, *15-3). See `EffectParameter` for
/// what is and isn't verified.
public enum EffectParameterCatalog {
    /// The layout for effect `type` (1–47), or nil for off (0) or a value outside the types.
    public static func layout(forType type: Int) -> EffectLayout? {
        layouts.indices.contains(type) ? layouts[type] : nil
    }

    /// The 8 parameter bytes a newly chosen `type` starts with (all zero for off).
    public static func defaultBytes(forType type: Int) -> [UInt8] {
        layout(forType: type)?.defaultBytes ?? [UInt8](repeating: 0, count: 8)
    }

    // MARK: Building blocks

    /// A plain 1:1 number.
    private static func number(_ offset: Int, _ name: String, _ range: ClosedRange<Int> = 0 ... 99, unit: String = "",
                               start: Int? = nil) -> EffectParameter {
        EffectParameter(offset: offset, name: name, kind: .linear(range: range, base: 0, step: 1, decimals: 0), unit: unit,
                        defaultRaw: start ?? (range.lowerBound + range.upperBound) / 2)
    }

    /// A one-byte time in milliseconds.
    private static func millis(_ offset: Int, _ name: String, _ range: ClosedRange<Int>, start: Int = 0) -> EffectParameter {
        number(offset, name, range, unit: "ms", start: start)
    }

    private static func eq(_ offset: Int, _ name: String) -> EffectParameter {
        EffectParameter(offset: offset, name: name, kind: .signed(range: -12 ... 12), unit: "dB", defaultRaw: 0)
    }

    private static func feedback(_ offset: Int, _ name: String = "Feedback") -> EffectParameter {
        EffectParameter(offset: offset, name: name, kind: .signed(range: -99 ... 99), unit: "", defaultRaw: 0)
    }

    /// A two-byte delay time, 0–500 ms.
    private static func delay(_ offset: Int, _ name: String = "Delay Time") -> EffectParameter {
        EffectParameter(offset: offset, name: name, kind: .wide(range: 0 ... 500), unit: "ms", defaultRaw: 250)
    }

    private static func speed(_ offset: Int, _ name: String = "Mod Speed") -> EffectParameter {
        EffectParameter(offset: offset, name: name, kind: .lfoSpeed, unit: "Hz", defaultRaw: 30)
    }

    /// Reverb time, 0.2 s upward in steps of 0.1 s (`2F` is 4.9 s).
    private static func reverbTime(_ offset: Int, max: Int) -> EffectParameter {
        EffectParameter(offset: offset, name: "Reverb Time", kind: .linear(range: 0 ... max, base: 0.2, step: 0.1, decimals: 1),
                        unit: "s", defaultRaw: 0x2F)
    }

    /// The modulation generator status (*15-3-3): waveform in bit 0, with the other bits fixed by the type.
    private static func waveform(_ offset: Int, fixedBits: Int) -> EffectParameter {
        EffectParameter(offset: offset, name: "Mod Waveform",
                        kind: .choice([EffectParameter.Choice(raw: fixedBits, name: "Sine"),
                                       EffectParameter.Choice(raw: fixedBits | 1, name: "Triangle")]),
                        unit: "", defaultRaw: fixedBits)
    }

    private static func layout(_ parameters: [EffectParameter], fixed: [Int: UInt8] = [:]) -> EffectLayout {
        EffectLayout(parameters: parameters, fixedBytes: fixed)
    }

    // MARK: The layouts

    private static let layouts: [EffectLayout?] = {
        let hall = layout([
            reverbTime(0, max: 0x61), number(2, "High Damp", start: 0), millis(3, "Pre Delay", 0 ... 200),
            number(4, "E.R Level", start: 50), eq(6, "EQ High"), eq(7, "EQ Low"),
        ])
        let plate = layout([
            EffectParameter(offset: 0, name: "Pre Delay", kind: .wide(range: 0 ... 400), unit: "ms", defaultRaw: 0),
            number(2, "E.R Level", 1 ... 10, start: 5), number(3, "Reverb Time"), number(4, "High Damp", start: 0),
            eq(6, "EQ Low"), eq(7, "EQ High"),
        ])
        let earlyReflection = layout([
            EffectParameter(offset: 0, name: "E.R Time", kind: .linear(range: 0 ... 0x46, base: 100, step: 10, decimals: 0),
                            unit: "ms", defaultRaw: 20),
            millis(1, "Pre Delay", 0 ... 200), eq(6, "EQ High"), eq(7, "EQ Low"),
        ])
        let stereoDelay = layout([
            delay(0, "Delay Time L"), feedback(2), number(3, "High Damp", start: 0), delay(4, "Delay Time R"),
            eq(6, "EQ High"), eq(7, "EQ Low"),
        ])
        let dualDelay = layout([
            delay(0, "Delay Time L"), feedback(2, "Feedback L"), number(3, "High Damp L", start: 0),
            delay(4, "Delay Time R"), feedback(6, "Feedback R"), number(7, "High Damp R", start: 0),
        ])
        let multiTap = layout([
            delay(0, "Delay Time 1"), delay(2, "Delay Time 2"), feedback(4), eq(6, "EQ Low"), eq(7, "EQ High"),
        ])
        let stereoChorus = layout([
            number(0, "Mod Depth"), speed(1), waveform(2, fixedBits: 0b010), millis(4, "Delay Time", 0 ... 200, start: 20),
            eq(6, "EQ High"), eq(7, "EQ Low"),
        ])
        let quadratureChorus = layout([
            millis(0, "Delay Time L", 0 ... 250, start: 20), millis(1, "Delay Time R", 0 ... 250, start: 20),
            number(2, "Mod Speed", 1 ... 99), number(3, "Mod Depth"),
            EffectParameter(offset: 4, name: "Mod Waveform",
                            kind: .choice([EffectParameter.Choice(raw: 0xEB, name: "Triangle +10"),
                                           EffectParameter.Choice(raw: 0xFF, name: "Triangle -10"),
                                           EffectParameter.Choice(raw: 0x00, name: "Sine -10"),
                                           EffectParameter.Choice(raw: 0x14, name: "Sine +10")]),
                            unit: "", defaultRaw: 0x00),
            eq(6, "EQ Low"), eq(7, "EQ High"),
        ])
        let harmonicChorus = layout([
            delay(0, "Delay Time L"), delay(2, "Delay Time R"), number(4, "Mod Speed", 1 ... 99), number(5, "Mod Depth"),
            number(6, "Filter Split Point", 0 ... 18, start: 9),
        ])
        let symphonic = layout([number(0, "Mod Depth"), eq(6, "EQ High"), eq(7, "EQ Low")])
        let flanger = layout([
            millis(0, "Delay Time", 0 ... 200, start: 10), number(1, "Mod Depth"), number(2, "Mod Speed", 1 ... 99),
            feedback(3, "Resonance"), eq(6, "EQ Low"), eq(7, "EQ High"),
        ])
        let exciter = layout([
            feedback(0, "Blend"),
            EffectParameter(offset: 1, name: "Emphatic Point", kind: .linear(range: 0 ... 9, base: 1, step: 1, decimals: 0),
                            unit: "", defaultRaw: 4),
            eq(6, "EQ High"), eq(7, "EQ Low"),
        ])
        let enhancer = layout([
            number(0, "Harmonic Density", 1 ... 99), number(1, "Hot Spot", 1 ... 20), number(2, "Stereo Width"),
            number(3, "Delay", 1 ... 99), eq(6, "EQ Low"), eq(7, "EQ High"),
        ])
        let distortion = layout([
            number(0, "Drive (Edge)", 1 ... 111), number(1, "Hot Spot"), number(2, "Resonance"), number(3, "Out Level", start: 70),
            eq(6, "EQ Low"), eq(7, "EQ High"),
        ])
        let phaser1 = layout([
            number(0, "Mod Depth"), speed(1), waveform(2, fixedBits: 0b010), feedback(3), number(4, "Manual"),
        ])
        let phaser2 = layout([
            number(0, "Mod Depth"), speed(1), waveform(2, fixedBits: 0b000), feedback(3), number(4, "Manual"),
        ])
        let rotary = layout([
            number(0, "Vibrato Depth", 0 ... 15), number(1, "Acceleration", 1 ... 15), number(2, "Slow Speed", 1 ... 99),
            number(3, "Fast Speed", 1 ... 99),
        ])
        let autoPan = layout([
            number(0, "Depth"), speed(1, "Speed"), waveform(2, fixedBits: 0b010), feedback(3, "Shape"),
            eq(6, "EQ High"), eq(7, "EQ Low"),
        ])
        let tremolo = layout([
            number(0, "Depth"), speed(1, "Speed"), waveform(2, fixedBits: 0b000), feedback(3, "Shape"),
            eq(6, "EQ High"), eq(7, "EQ Low"),
        ])
        let parametricEQ = layout([
            number(0, "Low Freq", 0 ... 29), eq(1, "Low Gain"), number(2, "Mid Freq"), eq(3, "Mid Gain"),
            number(4, "Mid Width"), number(5, "High Freq", 0 ... 29), eq(6, "High Gain"),
        ])
        let chorusDelay = layout([
            millis(0, "Delay Time", 0 ... 50, start: 10), number(1, "Mod Speed", 1 ... 99), number(2, "Mod Depth"),
            feedback(3),
            EffectParameter(offset: 4, name: "Delay Time 2", kind: .linear(range: 0 ... 0xE1, base: 0, step: 2, decimals: 0),
                            unit: "ms", defaultRaw: 100),
            feedback(5, "Feedback 2"),
        ])
        let delayHall = layout([
            delay(0), feedback(2), number(3, "Delay High Damp", start: 0), reverbTime(4, max: 0x61),
            number(6, "Reverb High Damp", start: 0), millis(7, "Pre Delay", 0 ... 150),
        ])
        let delayRoom = layout([
            delay(0), feedback(2), number(3, "Delay High Damp", start: 0), reverbTime(4, max: 0x2F),
            number(6, "Reverb High Damp", start: 0), millis(7, "Pre Delay", 0 ... 150),
        ])
        let delayChorus = layout([
            delay(0), feedback(2), number(3, "Delay High Damp", start: 0), number(4, "Depth"), speed(5),
            waveform(6, fixedBits: 0b000),
        ])
        let delayFlanger = layout([
            delay(0), feedback(2), number(3, "Delay High Damp", start: 0), number(4, "Depth"), speed(5),
            feedback(7, "Flanger Feedback"),
        ], fixed: [6: 0b100])
        let delayDistortion = layout([
            delay(0), feedback(2), number(3, "Drive", 1 ... 111), number(4, "Hot Spot", 1 ... 99), number(5, "Resonance"),
            number(6, "Out Level", 1 ... 99, start: 70),
        ])
        let delayPhaser = layout([
            delay(0), feedback(2), number(3, "Delay High Damp", start: 0), number(4, "Depth"), speed(5),
            feedback(6, "Phaser Feedback"),
        ])
        let delayRotary = layout([
            delay(0), feedback(2), number(3, "Acceleration", 1 ... 15), number(4, "Slow Speed", 1 ... 99),
            number(5, "Fast Speed", 1 ... 99),
        ])

        var table: [EffectLayout?] = [nil]
        table += [EffectLayout](repeating: hall, count: 6)             // 1–6 Hall 1–3, Room 1–2, Live Stage
        table += [EffectLayout](repeating: plate, count: 3)            // 7–9 Wet Plate, Dry Plate, Spring
        table += [EffectLayout](repeating: earlyReflection, count: 3)  // 10–12
        table += [EffectLayout](repeating: stereoDelay, count: 2)      // 13–14 Stereo, Cross Delay
        table += [dualDelay]                                           // 15
        table += [EffectLayout](repeating: multiTap, count: 3)         // 16–18
        table += [EffectLayout](repeating: stereoChorus, count: 2)     // 19–20
        table += [EffectLayout](repeating: quadratureChorus, count: 2) // 21–22 Quadrature, X-Over Chorus
        table += [harmonicChorus, symphonic]                           // 23, 24
        table += [EffectLayout](repeating: flanger, count: 3)          // 25–27 Flanger 1–2, X-Over Flanger
        table += [exciter, enhancer]                                   // 28, 29
        table += [EffectLayout](repeating: distortion, count: 2)       // 30–31 Distortion, Over Drive
        table += [phaser1, phaser2, rotary, autoPan, tremolo, parametricEQ] // 32–37
        table += [EffectLayout](repeating: chorusDelay, count: 2)      // 38–39 Chorus-Delay, Flanger-Delay
        table += [delayHall, delayRoom, delayChorus, delayFlanger]     // 40–43
        table += [EffectLayout](repeating: delayDistortion, count: 2)  // 44–45
        table += [delayPhaser, delayRotary]                            // 46–47
        return table
    }()
}
