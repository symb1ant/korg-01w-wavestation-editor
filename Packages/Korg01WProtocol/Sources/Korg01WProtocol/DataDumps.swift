// SPDX-License-Identifier: GPL-3.0-or-later
/// The data dumps the librarian reads and writes, all checked against real captures from the developer's 01/W FD
/// (`Fixtures/global-data.syx`, `drums-data.syx`, `program-edit-buffer.syx`, `combination-edit-buffer.syx`, and an
/// All Combinations and an All Data dump; captured 2026-11-04). Each keeps every byte it is given, so
/// parse → `encoded()` reproduces the input exactly.

/// Text in program and combination names: the first 10 bytes as ASCII, trailing spaces removed, anything outside
/// printable ASCII shown as "?".
public enum KorgText {
    /// The name at the start of a program or combination's bytes.
    public static func publicName(_ bytes: [UInt8]) -> String { name(bytes) }

    static func name(_ bytes: some Collection<UInt8>) -> String {
        var text = String(bytes.prefix(10).map { (0x20 ... 0x7E).contains($0) ? Character(UnicodeScalar($0)) : "?" })
        while text.last == " " { text.removeLast() }
        return text
    }
}

/// A dump of the form `F0 42 3n 2B <function> <header bytes> <7-to-8-bit packed data> F7`.
public protocol KorgDataDump: Equatable, Sendable {
    static var functionCode: UInt8 { get }
    /// Bytes between the function code and the packed data. Observed: one `00` for `51`, `52` and `4D`; none for `40` and `49`.
    static var headerLength: Int { get }
    /// The unpacked size the manual gives, confirmed by the captures.
    static var dataLength: Int { get }

    /// Global Channel nibble as sent in the `3n` byte, 0–15.
    var globalChannel: UInt8 { get set }
    var header: [UInt8] { get set }
    var data: [UInt8] { get set }
    init(globalChannel: UInt8, header: [UInt8], data: [UInt8])
}

public extension KorgDataDump {
    init(parsing message: [UInt8]) throws {
        let start = 5 + Self.headerLength
        guard message.count > start else { throw SysExError.tooShort }
        guard message.first == 0xF0, message.last == 0xF7, message[1] == 0x42,
              message[2] & 0xF0 == 0x30, message[3] == 0x2B
        else { throw SysExError.badFraming }
        guard message[4] == Self.functionCode else { throw SysExError.wrongFunction(message[4]) }
        let data = try SevenBitPacking.unpack(Array(message[start ..< message.count - 1]))
        guard data.count == Self.dataLength else {
            throw SysExError.wrongDataLength(expected: Self.dataLength, actual: data.count)
        }
        self.init(globalChannel: message[2] & 0x0F, header: Array(message[5 ..< start]), data: data)
    }

    func encoded() -> [UInt8] {
        [0xF0, 0x42, 0x30 | globalChannel, 0x2B, Self.functionCode] + header + SevenBitPacking.pack(data) + [0xF7]
    }
}

/// Global Data dump (`51`): 21 bytes.
public struct GlobalDump: KorgDataDump {
    public static let functionCode: UInt8 = 0x51
    public static let headerLength = 1
    public static let dataLength = 21
    public var globalChannel: UInt8
    public var header: [UInt8]
    public var data: [UInt8]
    public init(globalChannel: UInt8, header: [UInt8], data: [UInt8]) {
        self.globalChannel = globalChannel
        self.header = header
        self.data = data
    }
}

/// Drums Data dump (`52`): 1,680 bytes, 7 × 60 × 2 × 2 (the mapping onto kit numbers is **unverified**).
public struct DrumsDump: KorgDataDump {
    public static let functionCode: UInt8 = 0x52
    public static let headerLength = 1
    public static let dataLength = 1_680
    public var globalChannel: UInt8
    public var header: [UInt8]
    public var data: [UInt8]
    public init(globalChannel: UInt8, header: [UInt8], data: [UInt8]) {
        self.globalChannel = globalChannel
        self.header = header
        self.data = data
    }
}

/// All Combination Parameter dump (`4D`): 200 combinations of 128 bytes (banks A and B).
public struct AllCombinationsDump: KorgDataDump {
    public static let functionCode: UInt8 = 0x4D
    public static let headerLength = 1
    public static let combinationSize = CombinationDump.dataLength
    public static let combinationCount = 200
    public static let dataLength = combinationSize * combinationCount
    public var globalChannel: UInt8
    public var header: [UInt8]
    public var data: [UInt8]
    public init(globalChannel: UInt8, header: [UInt8], data: [UInt8]) {
        self.globalChannel = globalChannel
        self.header = header
        self.data = data
    }

    /// The 128 bytes of combination `index` (0–99 bank A, 100–199 bank B), or nil outside 0–199.
    public func combinationBytes(_ index: Int) -> [UInt8]? {
        guard (0 ..< Self.combinationCount).contains(index) else { return nil }
        return Array(data[index * Self.combinationSize ..< (index + 1) * Self.combinationSize])
    }

    /// Combination `index` as a single-combination dump (as the synth sends it for the edit buffer).
    public func combination(_ index: Int) -> CombinationDump? {
        combinationBytes(index).map { CombinationDump(globalChannel: globalChannel, header: [], data: $0) }
    }

    /// The combination's name (the first 10 bytes, as for programs; confirmed by the captures).
    public func name(_ index: Int) -> String? {
        combinationBytes(index).map { KorgText.name($0) }
    }

    public var names: [String] { (0 ..< Self.combinationCount).map { name($0) ?? "" } }

    /// Replaces combination `index` with `bytes`, which must be 128 bytes.
    public mutating func setCombination(_ index: Int, to bytes: [UInt8]) throws {
        guard (0 ..< Self.combinationCount).contains(index) else { throw SysExError.badIndex }
        guard bytes.count == Self.combinationSize else {
            throw SysExError.wrongDataLength(expected: Self.combinationSize, actual: bytes.count)
        }
        data.replaceSubrange(index * Self.combinationSize ..< (index + 1) * Self.combinationSize, with: bytes)
    }
}

/// Combination Parameter dump (`49`): one combination, 128 bytes. The synth sends it for the combination in its edit
/// buffer; it has no number in it.
public struct CombinationDump: KorgDataDump {
    public static let functionCode: UInt8 = 0x49
    public static let headerLength = 0
    public static let dataLength = 128
    public var globalChannel: UInt8
    public var header: [UInt8]
    public var data: [UInt8]
    public init(globalChannel: UInt8, header: [UInt8], data: [UInt8]) {
        self.globalChannel = globalChannel
        self.header = header
        self.data = data
    }

    public var name: String { KorgText.name(data) }
}

/// Program Parameter dump (`40`): one program, 172 bytes, for the program in the edit buffer; it has no number in it.
public struct ProgramParameterDump: KorgDataDump {
    public static let functionCode: UInt8 = 0x40
    public static let headerLength = 0
    public static let dataLength = ProgramDump.programSize
    public var globalChannel: UInt8
    public var header: [UInt8]
    public var data: [UInt8]
    public init(globalChannel: UInt8, header: [UInt8], data: [UInt8]) {
        self.globalChannel = globalChannel
        self.header = header
        self.data = data
    }

    public var name: String { KorgText.name(data) }
}

/// All Data dump (`50`): global, drums, combinations, programs and the sequencer in one message (`F0 42 3n 2B 50 00
/// <size lo> <size hi> <packed data> F7`). The data is one packed stream (confirmed against a capture from the developer's synth:
/// 65,163 bytes, packed to 74,472) in this order:
///
/// | Bytes | What |
/// | --- | --- |
/// | 21 | Global |
/// | 1,680 | Drums |
/// | 25,600 | 200 combinations |
/// | 34,400 | 200 programs |
/// | 3,462 + sequence data | Sequencer control data, then sequence data |
///
/// Each section equals the matching single dump from the same synth. How many sequence bytes follow the control data for a
/// non-zero size is **unverified** (the capture has size 0); the size field is read as in the All Sequence Data dump.
public struct AllDataDump: Equatable, Sendable {
    public static let functionCode: UInt8 = 0x50
    public static let globalRange = 0 ..< GlobalDump.dataLength
    public static let drumsRange = globalRange.upperBound ..< globalRange.upperBound + DrumsDump.dataLength
    public static let combinationsRange = drumsRange.upperBound ..< drumsRange.upperBound + AllCombinationsDump.dataLength
    public static let programsRange = combinationsRange.upperBound ..< combinationsRange.upperBound + ProgramDump.expectedLength
    public static let sequenceStart = programsRange.upperBound

    public var globalChannel: UInt8
    /// The byte after the function code; observed `00`.
    public var headerByte5: UInt8
    /// Sequence data size, 14 bits (as in `SequenceDump`).
    public var sequenceSize: UInt16
    public var data: [UInt8]

    public init(globalChannel: UInt8, headerByte5: UInt8, sequenceSize: UInt16, data: [UInt8]) {
        self.globalChannel = globalChannel
        self.headerByte5 = headerByte5
        self.sequenceSize = sequenceSize
        self.data = data
    }

    public init(parsing message: [UInt8]) throws {
        guard message.count >= 9 else { throw SysExError.tooShort }
        guard message.first == 0xF0, message.last == 0xF7, message[1] == 0x42,
              message[2] & 0xF0 == 0x30, message[3] == 0x2B
        else { throw SysExError.badFraming }
        guard message[4] == Self.functionCode else { throw SysExError.wrongFunction(message[4]) }
        guard message[6] < 0x80, message[7] < 0x80 else { throw SysExError.badSizeField }
        let data = try SevenBitPacking.unpack(Array(message[8 ..< message.count - 1]))
        let minimum = Self.sequenceStart + SequenceDump.controlDataLength
        guard data.count >= minimum else { throw SysExError.wrongDataLength(expected: minimum, actual: data.count) }
        self.init(globalChannel: message[2] & 0x0F, headerByte5: message[5],
                  sequenceSize: UInt16(message[6]) | UInt16(message[7]) << 7, data: data)
    }

    public func encoded() -> [UInt8] {
        [0xF0, 0x42, 0x30 | globalChannel, 0x2B, Self.functionCode, headerByte5,
         UInt8(sequenceSize & 0x7F), UInt8(sequenceSize >> 7 & 0x7F)] + SevenBitPacking.pack(data) + [0xF7]
    }

    public var global: GlobalDump {
        GlobalDump(globalChannel: globalChannel, header: [0], data: Array(data[Self.globalRange]))
    }

    public var drums: DrumsDump {
        DrumsDump(globalChannel: globalChannel, header: [0], data: Array(data[Self.drumsRange]))
    }

    public var combinations: AllCombinationsDump {
        AllCombinationsDump(globalChannel: globalChannel, header: [0], data: Array(data[Self.combinationsRange]))
    }

    public var programs: ProgramDump {
        ProgramDump(globalChannel: globalChannel, headerByte5: 0, data: Array(data[Self.programsRange]))
    }

    /// The sequencer part as an All Sequence Data dump, as the synth would send it for Refresh.
    public var sequence: SequenceDump {
        SequenceDump(globalChannel: globalChannel, headerByte5: 0, sequenceSize: sequenceSize,
                     data: Array(data[Self.sequenceStart...]))
    }
}
