// SPDX-License-Identifier: GPL-3.0-or-later
/// A data message from or to the Wavestation SR: `F0 42 3n 28 <function> <nibble data…> <checksum> F7`,
/// where `n` is the global channel minus 1. The data bytes are sent as two MIDI bytes each, low 4 bits
/// first. The checksum is the sum of the nibble bytes as sent, modulo 128, header not included.
/// Both were confirmed against real captures.
public struct WavestationMessage: Equatable, Sendable {
    /// Global channel, 1–16.
    public var channel: Int
    public var function: UInt8
    /// The plain bank byte that `4D` (All Performance Dump) carries before its data; nil for every other message.
    public var bank: UInt8?
    /// The decoded data, one byte per two nibbles.
    public var data: [UInt8]

    /// The functions that carry nibble data and a checksum.
    public static let multiModeSetup: UInt8 = 0x55
    public static let multiModeSetupExpanded: UInt8 = 0x5E
    public static let multiModeSetupSR: UInt8 = 0x62
    public static let systemSetup: UInt8 = 0x51
    public static let systemSetupExpanded: UInt8 = 0x5C
    public static let systemSetupSR: UInt8 = 0x61
    public static let allPerformances: UInt8 = 0x4D

    public static let dataFunctions: Set<UInt8> = [
        multiModeSetup, multiModeSetupExpanded, multiModeSetupSR,
        systemSetup, systemSetupExpanded, systemSetupSR, allPerformances,
    ]

    public init(channel: Int, function: UInt8, bank: UInt8? = nil, data: [UInt8]) {
        self.channel = channel
        self.function = function
        self.bank = bank
        self.data = data
    }

    /// Parses and checks a whole message, including its checksum.
    public init(parsing bytes: [UInt8]) throws {
        guard bytes.count >= 7 else { throw WavestationError.tooShort }
        guard bytes[0] == 0xF0, bytes[1] == 0x42, bytes[2] & 0xF0 == 0x30, bytes[3] == 0x28, bytes[bytes.count - 1] == 0xF7 else {
            throw WavestationError.badFraming
        }
        let function = bytes[4]
        guard Self.dataFunctions.contains(function) else { throw WavestationError.wrongFunction(function) }
        for (offset, byte) in bytes.enumerated() where offset > 0 && offset < bytes.count - 1 && byte >= 0x80 {
            throw WavestationError.notSevenBit(offset: offset)
        }
        let body = Array(bytes[5 ..< bytes.count - 2])
        let found = bytes[bytes.count - 2]
        // `4D`'s checksum covers the nibble data only, not its plain bank byte (checked on banks 1 and 2 and 4 to 11,
        // 2026-10-31; bank 0 sums the same either way, which is why the first capture could not say).
        let nibbles = function == Self.allPerformances ? Array(body.dropFirst()) : body
        let expected = Self.checksum(of: nibbles)
        guard expected == found else { throw WavestationError.badChecksum(expected: expected, found: found) }

        guard nibbles.count % 2 == 0 else { throw WavestationError.badNibble(offset: bytes.count - 2) }
        if let bad = nibbles.firstIndex(where: { $0 > 0x0F }) { throw WavestationError.badNibble(offset: 5 + bad) }

        channel = Int(bytes[2] & 0x0F) + 1
        self.function = function
        bank = function == Self.allPerformances ? body.first : nil
        data = stride(from: 0, to: nibbles.count, by: 2).map { nibbles[$0] | nibbles[$0 + 1] << 4 }
    }

    public func encoded() -> [UInt8] {
        var nibbles: [UInt8] = []
        for byte in data { nibbles += [byte & 0x0F, byte >> 4] }
        let body: [UInt8] = (bank.map { [$0] } ?? []) + nibbles
        return [0xF0, 0x42, 0x30 | UInt8((channel - 1) & 0x0F), 0x28, function] + body + [Self.checksum(of: nibbles), 0xF7]
    }

    /// The sum of the nibble bytes, modulo 128 (the plain bank byte of `4D`, if any, is not included).
    public static func checksum(of body: [UInt8]) -> UInt8 {
        UInt8(truncatingIfNeeded: body.reduce(0) { $0 + Int($1) } & 0x7F)
    }

    /// Splits a capture that holds several messages back to back.
    public static func split(_ bytes: [UInt8]) -> [[UInt8]] {
        var messages: [[UInt8]] = []
        var start = 0
        while start < bytes.count, let end = bytes[start...].firstIndex(of: 0xF7) {
            messages.append(Array(bytes[start ... end]))
            start = end + 1
        }
        return messages
    }
}
