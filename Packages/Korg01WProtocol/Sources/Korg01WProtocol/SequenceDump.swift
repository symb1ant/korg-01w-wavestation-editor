// SPDX-License-Identifier: GPL-3.0-or-later
/// An All Sequence Data dump (function `48`), as described in Korg's MIDI implementation (in the owner's manual) and checked against captures.
///
/// This type keeps every byte of the message, including the ones the app does not
/// model, so parse → `encoded()` reproduces the input exactly. Never build one from
/// scratch: patch fields of a captured template instead.
///
/// `struct` is a value type like a C# struct: assigning it copies it.
public struct SequenceDump: Equatable, Sendable {
    public static let functionCode: UInt8 = 0x48
    /// Control data length for 10 songs, 100 patterns and the end address.
    public static let controlDataLength = 3462

    /// Global Channel as sent in the `3n` byte, 0–15 (channel 1 is 0).
    public var globalChannel: UInt8
    /// Header byte 5. Observed `00`; the manual does not name it, so it is kept as-is.
    public var headerByte5: UInt8
    /// Sequence data size, 14 bits. One unit is 4 steps of 4 bytes.
    public var sequenceSize: UInt16
    /// Unpacked control data followed by sequence data.
    public var data: [UInt8]

    public init(globalChannel: UInt8, headerByte5: UInt8, sequenceSize: UInt16, data: [UInt8]) {
        self.globalChannel = globalChannel
        self.headerByte5 = headerByte5
        self.sequenceSize = sequenceSize
        self.data = data
    }

    /// `throws` replaces exceptions in the signature: callers must write `try`.
    public init(parsing message: [UInt8]) throws {
        guard message.count >= 9 else { throw SysExError.tooShort }
        guard message.first == 0xF0, message.last == 0xF7,
              message[1] == 0x42, message[2] & 0xF0 == 0x30, message[3] == 0x2B
        else { throw SysExError.badFraming }
        guard message[4] == Self.functionCode else { throw SysExError.wrongFunction(message[4]) }
        guard message[6] < 0x80, message[7] < 0x80 else { throw SysExError.badSizeField }

        globalChannel = message[2] & 0x0F
        headerByte5 = message[5]
        sequenceSize = UInt16(message[6]) | UInt16(message[7]) << 7
        data = try SevenBitPacking.unpack(Array(message[8 ..< message.count - 1]))
    }

    public func encoded() -> [UInt8] {
        var out: [UInt8] = [0xF0, 0x42, 0x30 | globalChannel, 0x2B, Self.functionCode, headerByte5,
                            UInt8(sequenceSize & 0x7F), UInt8(sequenceSize >> 7 & 0x7F)]
        out.append(contentsOf: SevenBitPacking.pack(data))
        out.append(0xF7)
        return out
    }
}
