// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// The 128 bytes of a combination (manual Table 2, p. 206) as a list of fields, checked against the 200 combinations of
/// a capture from the developer's synth (every field of every combination is inside its stated range). Bytes 0–9 are the name,
/// 10 is reserved, 11–39 are the combination's effect settings (**not modelled here**, copied whole), and eight timbres of
/// 11 bytes follow from byte 40. The labels and units stay **unverified** until a hardware check.
public enum CombinationParameterCatalog {
    public static let size = 128
    public static let nameRange = 0 ..< 10
    public static let effectRange = 11 ..< 40
    public static let timbreCount = 8
    public static let timbreSize = 11
    public static let timbreStart = 40

    /// Fields of timbre `n` (0…7), in offset order.
    public static func timbre(_ n: Int) -> [ProgramParameter] { timbres[n] }

    /// One named field of timbre `n`.
    public static func field(_ field: Field, timbre n: Int) -> ProgramParameter {
        timbres[n].first { $0.name == field.rawValue }!
    }

    public enum Field: String, CaseIterable, Sendable {
        case program = "Program", level = "Output Level", transpose = "Transpose", detune = "Detune", pan = "Pan"
        case keyTop = "Key Window Top", keyBottom = "Key Window Bottom"
        case velocityTop = "Velocity Window Top", velocityBottom = "Velocity Window Bottom"
        case programChange = "Receive Program Change", damper = "Receive Damper", afterTouch = "Receive After Touch"
        case controlChange = "Receive Control Change"
        case channel = "MIDI Channel", status = "Timbre Mode", source = "Source"
    }

    /// What a field goes back to: program A00, full level, no transpose or detune, pan 05:05, the whole keyboard and velocity range,
    /// all four receive switches on, channel 1, timbre on, internal (the app's choice, like the unused timbres of real combinations).
    public static func defaultValue(of parameter: ProgramParameter) -> Int {
        let field = parameter.name
        switch field {
        case Field.level.rawValue, Field.keyTop.rawValue, Field.velocityTop.rawValue: return 127
        case Field.velocityBottom.rawValue: return 1
        case Field.pan.rawValue: return 5
        case Field.programChange.rawValue, Field.damper.rawValue, Field.afterTouch.rawValue, Field.controlChange.rawValue: return 1
        default: return 0
        }
    }

    /// `combination` with every timbre field at its default, keeping the name and the effect block.
    public static func initialized(_ combination: [UInt8]) -> [UInt8] {
        var result = combination
        for n in 0 ..< timbreCount {
            for parameter in timbre(n) { parameter.encode(defaultValue(of: parameter), into: &result) }
        }
        return result
    }

    private static let timbres: [[ProgramParameter]] = (0 ..< timbreCount).map { n in
        let base = timbreStart + n * timbreSize
        let section = "Timbre \(n + 1)"
        func add(_ delta: Int, _ name: String, _ kind: ProgramParameter.Kind, mask: UInt8 = 0xFF) -> ProgramParameter {
            ProgramParameter(offset: base + delta, mask: mask, section: section, name: name, kind: kind)
        }
        let on = ProgramParameter.Kind.flag(on: "Enabled", off: "Disabled")
        return [
            add(0, Field.program.rawValue, .slot),
            add(1, Field.level.rawValue, .number(0 ... 127)),
            add(2, Field.transpose.rawValue, .number(-24 ... 24)),
            add(3, Field.detune.rawValue, .number(-50 ... 50)),
            // Real combinations also set bit 4 here (byte 21 = pan 5 + 16 in 44 timbres); the manual does not say what it is,
            // so it is left alone.
            add(4, Field.pan.rawValue, .timbrePan, mask: 0x0F),
            add(5, Field.keyTop.rawValue, .note),
            add(6, Field.keyBottom.rawValue, .note),
            add(7, Field.velocityTop.rawValue, .number(1 ... 127)),
            add(8, Field.velocityBottom.rawValue, .number(1 ... 127)),
            add(9, Field.programChange.rawValue, on, mask: 0x01),
            add(9, Field.damper.rawValue, on, mask: 0x02),
            add(9, Field.afterTouch.rawValue, on, mask: 0x04),
            add(9, Field.controlChange.rawValue, on, mask: 0x08),
            add(10, Field.channel.rawValue, .channel, mask: 0x0F),
            // bit 4: 0 = ON, 1 = OFF. bit 5: 0 = INT, 1 = EXT.
            add(10, Field.status.rawValue, .flag(on: "Off", off: "On"), mask: 0x10),
            add(10, Field.source.rawValue, .flag(on: "External", off: "Internal"), mask: 0x20),
        ]
    }
}
