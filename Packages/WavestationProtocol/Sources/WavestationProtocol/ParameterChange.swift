// SPDX-License-Identifier: GPL-3.0-or-later
/// A Parameter Change message: `41` (parameters 0–379), `42` (380–406) or `43` (407 and up), the number
/// as two 7-bit bytes (low first), the value as ASCII text, `00`, `F7`. The encoding matches the messages
/// the SR's own panel sends (captured by listening to it). Parameters edit the SR's working copy;
/// nothing reaches stored memory until `EXECUTE_WRITE`.
public struct ParameterChange: Equatable, Sendable {
    public var number: Int
    /// The value as the SR reads it: a signed decimal such as `+5` or `-1`, or text for names.
    public var text: String

    /// Numbers from the Reference Guide's parameter table (read from the page images; the OCR copy drifts).
    public enum Number {
        public static let currentMultiset = 28
        public static let multisetFXControlChannel = 29
        public static let multisetChannel = 30
        public static let multisetChannelEnable = 31
        public static let multisetLevel = 32
        public static let multisetProgramBank = 33
        public static let multisetProgramNumber = 34
        public static let masterTune = 42
        public static let fxPlacement = 257
        public static let currentFX = 266
        public static let fxProgram = 267
        public static let multisetName = 432
        public static let multisetOutput = 433
        public static let executeWrite = 466
        public static let executeCompare = 467
    }

    public init(number: Int, text: String) {
        self.number = number
        self.text = text
    }

    /// A numeric value, sent with an explicit sign as the panel does (`+5`, `+0`, `-1`).
    public init(number: Int, value: Int) {
        self.init(number: number, text: value < 0 ? "-\(-value)" : "+\(value)")
    }

    /// The numeric value, when the text is one. Swift's `Int(_:)` reads a leading "+" or "-".
    public var intValue: Int? { Int(text) }

    /// True for the EXECUTE_ actions (450–484), which run commands such as writing memory. Callers
    /// should refuse to send these except the specific ones they mean to.
    public var isExecuteAction: Bool { (450 ... 484).contains(number) }

    public func encoded(channel: Int) throws -> [UInt8] {
        guard (0 ... 0x3FFF).contains(number) else { throw WavestationError.valueOutOfRange("parameter \(number)") }
        let function: UInt8 = number <= 379 ? 0x41 : number <= 406 ? 0x42 : 0x43
        // A space is sent as 7F, as the SR stores it.
        let value = try text.unicodeScalars.map { scalar -> UInt8 in
            guard scalar.isASCII, scalar.value >= 0x20 else { throw WavestationError.valueOutOfRange("text") }
            return scalar == " " ? 0x7F : UInt8(scalar.value)
        }
        return [0xF0, 0x42, 0x30 | UInt8((channel - 1) & 0x0F), 0x28, function, UInt8(number & 0x7F), UInt8(number >> 7)]
            + value + [0x00, 0xF7]
    }

    init?(parsing bytes: [UInt8]) {
        guard bytes.count >= 9, [0x41, 0x42, 0x43].contains(bytes[4]), bytes[bytes.count - 2] == 0x00 else { return nil }
        number = Int(bytes[5]) | Int(bytes[6]) << 7
        text = String(decoding: bytes[7 ..< bytes.count - 2].map { $0 == 0x7F ? 0x20 : $0 }, as: UTF8.self)
    }
}
