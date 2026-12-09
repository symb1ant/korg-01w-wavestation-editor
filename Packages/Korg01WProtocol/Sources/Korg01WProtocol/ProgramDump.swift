// SPDX-License-Identifier: GPL-3.0-or-later
/// An All Program Parameter dump (function `4C`): the 200 programs of banks A and B, 172 bytes
/// each (manual (15) and NOTE 4: 34,400 bytes, sent 7-to-8-bit packed as 39,315 MIDI bytes, which
/// takes about 12.6 s on a DIN cable).
///
/// `Fixtures/program-data.syx` (a real capture from the developer's 01/W FD) confirms the framing, the size,
/// and that each program starts with its 10-character name. The sound parameters after the name are
/// not decoded and remain **unverified**.
public struct ProgramDump: Equatable, Sendable {
    public static let functionCode: UInt8 = 0x4C
    public static let programSize = 172
    public static let programCount = 200
    /// The unpacked size the manual gives: 200 programs of 172 bytes.
    public static let expectedLength = programSize * programCount

    /// Global Channel nibble as sent in the `3n` byte, 0–15.
    public var globalChannel: UInt8
    /// The byte after the function code. The manual shows it as `00`.
    public var headerByte5: UInt8
    /// Unpacked program data.
    public var data: [UInt8]

    public init(globalChannel: UInt8, headerByte5: UInt8, data: [UInt8]) {
        self.globalChannel = globalChannel
        self.headerByte5 = headerByte5
        self.data = data
    }

    public init(parsing message: [UInt8]) throws {
        guard message.count >= 8 else { throw SysExError.tooShort }
        guard message.first == 0xF0, message.last == 0xF7, message[1] == 0x42,
              message[2] & 0xF0 == 0x30, message[3] == 0x2B
        else { throw SysExError.badFraming }
        guard message[4] == Self.functionCode else { throw SysExError.wrongFunction(message[4]) }
        globalChannel = message[2] & 0x0F
        headerByte5 = message[5]
        data = try SevenBitPacking.unpack(Array(message[6 ..< message.count - 1]))
    }

    public func encoded() -> [UInt8] {
        [0xF0, 0x42, 0x30 | globalChannel, 0x2B, Self.functionCode, headerByte5]
            + SevenBitPacking.pack(data) + [0xF7]
    }

    /// The program's name: the first 10 bytes of its data as ASCII, with trailing spaces removed and
    /// any byte outside printable ASCII shown as "?". Confirmed against the real capture (A00 is
    /// "Ephemerals"). Nil if the program is not in the data.
    public func name(_ index: Int) -> String? {
        guard let bytes = programBytes(index) else { return nil }
        return KorgText.name(bytes)
    }

    /// The names of all 200 programs (empty strings for any missing).
    public var names: [String] {
        (0 ..< Self.programCount).map { name($0) ?? "" }
    }

    /// True when the data is exactly 200 programs of 172 bytes, as the manual says.
    public var hasExpectedLength: Bool { data.count == Self.expectedLength }

    /// The raw 172 bytes of program `index` (0–99 bank A, 100–199 bank B), if present.
    public func programBytes(_ index: Int) -> [UInt8]? {
        let start = index * Self.programSize
        guard index >= 0, start + Self.programSize <= data.count else { return nil }
        return Array(data[start ..< start + Self.programSize])
    }
}
