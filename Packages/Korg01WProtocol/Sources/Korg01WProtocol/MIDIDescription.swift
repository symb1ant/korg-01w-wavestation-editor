// SPDX-License-Identifier: GPL-3.0-or-later
/// What kind of message it is, for filtering a monitor.
public enum MessageCategory: Sendable, CaseIterable {
    case note
    case controller
    case program
    /// Pitch bend, aftertouch and the like.
    case otherChannel
    case sysEx
    /// Clock, active sensing, start/stop and other system messages.
    case system
}

public struct MIDIDescription: Equatable, Sendable {
    /// A plain-English line, for example "Volume 100, channel 3".
    public var summary: String
    public var category: MessageCategory
    /// True for constant background traffic (timing clock, active sensing) that a monitor hides
    /// by default.
    public var isNoise: Bool
}

/// Names MIDI messages in plain English for the monitor. Pure: it only reads bytes.
///
/// For SysEx only the first bytes matter (the header and function code), so a long message may be
/// passed truncated together with its full length.
public enum MIDIDescriber {
    private static let noteNames = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]

    /// "C4" for key 60 (middle C).
    public static func noteName(_ key: UInt8) -> String {
        "\(noteNames[Int(key % 12)])\(Int(key / 12) - 1)"
    }

    public static func controllerName(_ number: UInt8) -> String {
        switch number {
        case 0: "Bank select (MSB)"
        case 1: "Modulation"
        case 6: "Data entry (MSB)"
        case 7: "Volume"
        case 10: "Pan"
        case 11: "Expression"
        case 12: "Effect 1 control"
        case 13: "Effect 2 control"
        case 32: "Bank select (LSB)"
        case 38: "Data entry (LSB)"
        case 64: "Damper pedal"
        case 91: "Effect 1 on/off"
        case 92: "Effect 2 on/off"
        case 100: "RPN (LSB)"
        case 101: "RPN (MSB)"
        case 121: "Reset all controllers"
        case 123: "All notes off"
        default: "Controller \(number)"
        }
    }

    /// Describes one complete message. `length` is the message's full size when `bytes` has been
    /// cut short (long SysEx); it defaults to `bytes.count`.
    public static func describe(_ bytes: [UInt8], length: Int? = nil) -> MIDIDescription {
        guard let status = bytes.first else {
            return MIDIDescription(summary: "Empty message", category: .system, isNoise: false)
        }
        let total = length ?? bytes.count
        if status == 0xF0 { return describeSysEx(bytes, total: total) }
        if status >= 0xF1 { return describeSystem(bytes) }
        return describeChannel(bytes)
    }

    // MARK: Channel messages

    private static func describeChannel(_ b: [UInt8]) -> MIDIDescription {
        let channel = Int(b[0] & 0x0F) + 1
        let d1 = b.count > 1 ? b[1] : 0
        let d2 = b.count > 2 ? b[2] : 0
        let where_ = "channel \(channel)"
        switch b[0] & 0xF0 {
        case 0x80:
            return MIDIDescription(summary: "Note off \(noteName(d1)), \(where_)", category: .note, isNoise: false)
        case 0x90:
            let summary = d2 == 0 ? "Note off \(noteName(d1)), \(where_)" : "Note on \(noteName(d1)), velocity \(d2), \(where_)"
            return MIDIDescription(summary: summary, category: .note, isNoise: false)
        case 0xA0:
            return MIDIDescription(summary: "Key pressure \(d2) on \(noteName(d1)), \(where_)", category: .otherChannel, isNoise: false)
        case 0xB0:
            var value = "\(d2)"
            if d1 == 32, d2 <= 3 { value += " (bank \(["A", "B", "C", "D"][Int(d2)]))" }
            return MIDIDescription(summary: "\(controllerName(d1)) \(value), \(where_)", category: .controller, isNoise: false)
        case 0xC0:
            return MIDIDescription(summary: "Program change \(d1), \(where_)", category: .program, isNoise: false)
        case 0xD0:
            return MIDIDescription(summary: "Channel pressure \(d1), \(where_)", category: .otherChannel, isNoise: false)
        case 0xE0:
            let bend = (Int(d2) << 7 | Int(d1)) - 8192
            return MIDIDescription(summary: "Pitch bend \(bend >= 0 ? "+" : "")\(bend), \(where_)", category: .otherChannel, isNoise: false)
        default:
            return MIDIDescription(summary: "Unknown message", category: .otherChannel, isNoise: false)
        }
    }

    // MARK: System messages

    private static func describeSystem(_ b: [UInt8]) -> MIDIDescription {
        func system(_ text: String, noise: Bool = false) -> MIDIDescription {
            MIDIDescription(summary: text, category: .system, isNoise: noise)
        }
        switch b[0] {
        case 0xF8: return system("Timing clock", noise: true)
        case 0xFE: return system("Active sensing", noise: true)
        case 0xFA: return system("Start")
        case 0xFB: return system("Continue")
        case 0xFC: return system("Stop")
        case 0xFF: return system("System reset")
        case 0xF2:
            let position = b.count > 2 ? Int(b[2]) << 7 | Int(b[1]) : 0
            return system("Song position \(position)")
        case 0xF3: return system("Song select \(b.count > 1 ? Int(b[1]) : 0)")
        default: return system("System message \(hex(b))")
        }
    }

    // MARK: System exclusive

    private static func describeSysEx(_ b: [UInt8], total: Int) -> MIDIDescription {
        func sysEx(_ text: String) -> MIDIDescription { MIDIDescription(summary: text, category: .sysEx, isNoise: false) }

        // Universal Device Inquiry: F0 7E <ch> 06 01 F7 (request) / 06 02 … (reply).
        if b.count >= 5, b[1] == 0x7E, b[3] == 0x06 {
            if b[4] == 0x01 { return sysEx("Device inquiry request") }
            if b[4] == 0x02, let reply = try? DeviceInquiryReply(parsing: b) {
                let model = reply.manufacturer == [0x42] ? "Korg " + (reply.unverifiedModelName ?? "device") : "Device \(hex(reply.manufacturer))"
                let channel = reply.channel < 0x10 ? ", Global Channel \(reply.channel + 1)" : ""
                return sysEx("Device inquiry reply: \(model)\(channel)")
            }
            return sysEx("Device inquiry reply")
        }

        // Korg 01/W series: F0 42 3n 2B <function> …
        if b.count >= 5, b[1] == 0x42, b[2] & 0xF0 == 0x30, b[3] == 0x2B {
            let size = formatBytes(total)
            switch b[4] {
            case 0x12: return sysEx("Mode request")
            case 0x18: return sysEx("Song data request")
            case 0x1C: return sysEx("Program data request")
            case 0x1D: return sysEx("Combination data request")
            case 0x0E: return sysEx("Global data request")
            case 0x0F: return sysEx("All data request")
            case 0x48: return sysEx("Song data, \(size)")
            case 0x4C: return sysEx("Program data, \(size)")
            case 0x4D: return sysEx("Combination data, \(size)")
            case 0x51: return sysEx("Global data, \(size)")
            case 0x50: return sysEx("All data, \(size)")
            case 0x42:
                let mode = b.count > 5 ? SynthMode(rawValue: b[5])?.name : nil
                return sysEx(mode.map { "Mode data: \($0)" } ?? "Mode data")
            case 0x4E:
                let mode = b.count > 5 ? SynthMode(rawValue: b[5])?.name : nil
                return sysEx(mode.map { "Change mode to \($0)" } ?? "Change mode")
            case 0x23: return sysEx("Loaded successfully")
            case 0x24: return sysEx("Load failed (for example memory protected)")
            case 0x26: return sysEx("Could not read the message (format error)")
            case 0x21: return sysEx("Write completed")
            case 0x22: return sysEx("Write failed")
            default: return sysEx("Korg 01/W message (function \(hex([b[4]])), \(size))")
            }
        }
        return sysEx("System exclusive, \(formatBytes(total))")
    }

    private static func formatBytes(_ count: Int) -> String {
        "\(count) byte\(count == 1 ? "" : "s")"
    }

    /// "F0 42 30" style hex.
    public static func hex(_ bytes: [UInt8]) -> String {
        bytes.map { byte in
            let digits = String(byte, radix: 16, uppercase: true)
            return digits.count == 1 ? "0" + digits : digits
        }.joined(separator: " ")
    }
}
