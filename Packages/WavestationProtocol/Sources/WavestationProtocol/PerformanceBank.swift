// SPDX-License-Identifier: GPL-3.0-or-later
/// One bank of 50 performances, from `4D`: a plain bank byte, then 50 × 181 data bytes. The first 16 bytes
/// of each performance are its name. The rest is not decoded.
public struct PerformanceBank: Equatable, Sendable {
    public static let performanceSize = 181
    public static let performanceCount = 50

    public var channel: Int
    public var bank: UInt8
    public private(set) var data: [UInt8]

    public init(parsing bytes: [UInt8]) throws {
        try self.init(WavestationMessage(parsing: bytes))
    }

    public init(_ message: WavestationMessage) throws {
        guard message.function == WavestationMessage.allPerformances, let bank = message.bank else {
            throw WavestationError.wrongFunction(message.function)
        }
        let expected = Self.performanceSize * Self.performanceCount
        guard message.data.count == expected else { throw WavestationError.wrongSize(expected: expected, found: message.data.count) }
        channel = message.channel
        self.bank = bank
        data = message.data
    }

    public var message: WavestationMessage {
        WavestationMessage(channel: channel, function: WavestationMessage.allPerformances, bank: bank, data: data)
    }

    public func encoded() -> [UInt8] { message.encoded() }

    /// A performance's name: up to 15 characters, read up to the first null. The SR stores a space as `7F` in
    /// some names ("The\u{7F}Wave\u{7F}Song"), so that reads as a space; trailing padding is dropped.
    public func name(_ index: Int) throws -> String {
        guard (0 ..< Self.performanceCount).contains(index) else { throw WavestationError.badIndex }
        let start = index * Self.performanceSize
        let text = String(data[start ..< start + 16].prefix { $0 != 0 }.map { $0 == 0x7F ? " " : Character(Unicode.Scalar($0)) })
        return String(text.reversed().drop { $0 == " " }.reversed()) // names are padded with spaces to 15 characters
    }
}
