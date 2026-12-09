// SPDX-License-Identifier: GPL-3.0-or-later
/// A backup file: the Wavestation SR's dump messages back to back, kept as the raw bytes the SR sent.
/// Nothing is decoded, so unpacking and re-encoding reproduces the file byte for byte. Every message is
/// checked on the way in (framing, 7-bit data, a known function, checksum); a file with a damaged or
/// unknown message is refused whole, so nothing is sent to the SR from it.
public struct WavestationBackup: Equatable, Sendable {
    public struct Message: Equatable, Sendable {
        public let bytes: [UInt8]
        public var function: UInt8 { bytes[4] }
        /// Global channel, 1–16.
        public var channel: Int { Int(bytes[2] & 0x0F) + 1 }
        /// The plain bank byte that `4C`, `4D` and `54` carry before their data (0 to 11); nil for every other message.
        public var bank: UInt8? { WavestationBackup.bankFunctions.contains(function) ? bytes[5] : nil }
    }

    /// Dump functions a backup may hold: All Data, System Setup (plain, expanded, SR), Multi Mode Setup (the same),
    /// Performance Map (the same), Scales, and the bank dumps (patches, performances, wave sequences).
    public static let functions: Set<UInt8> = [
        0x50, 0x51, 0x5C, 0x61, 0x55, 0x5E, 0x62, 0x5D, 0x5F, 0x60, 0x5A, 0x4C, 0x4D, 0x54,
    ]
    /// The dumps that start with a plain bank byte, which their checksum does not cover (confirmed on `4D`, `4C`
    /// and `54` captures, 2026-11-08).
    static let bankFunctions: Set<UInt8> = [0x4C, 0x4D, 0x54]

    public private(set) var messages: [Message]

    public init(parsing bytes: [UInt8]) throws {
        let parts = WavestationMessage.split(bytes)
        // Bytes after the last F7 would be silently dropped, and the file would no longer round trip.
        guard !parts.isEmpty, parts.reduce(0, { $0 + $1.count }) == bytes.count else { throw WavestationError.badFraming }
        messages = try parts.map(Self.check)
    }

    /// Builds a backup from messages that were each checked as they arrived.
    public init(messages parts: [[UInt8]]) throws {
        guard !parts.isEmpty else { throw WavestationError.tooShort }
        messages = try parts.map(Self.check)
    }

    public func encoded() -> [UInt8] { messages.flatMap(\.bytes) }

    /// The same messages addressed to another global channel (1–16). The header is outside the checksum.
    public func readdressed(toChannel channel: Int) throws -> WavestationBackup {
        guard (1 ... 16).contains(channel) else { throw WavestationError.badIndex }
        var copy = self
        copy.messages = messages.map { message in
            var bytes = message.bytes
            bytes[2] = 0x30 | UInt8(channel - 1)
            return Message(bytes: bytes)
        }
        return copy
    }

    /// RAM and card banks that the bank dumps in this backup cover, in the order first met.
    public var banks: [UInt8] {
        var seen: [UInt8] = []
        for case let bank? in messages.map(\.bank) where !seen.contains(bank) { seen.append(bank) }
        return seen
    }

    /// The ten messages the SR sends for an All Data request, in order (captured 2026-11-08).
    public static let allDataReply: [UInt8] = [0x50, 0x5F, 0x60, 0x5E, 0x62, 0x4D, 0x4C, 0x54, 0x5C, 0x61]

    /// A request that reads back part of a backup, and the reply messages it should bring.
    public struct Request: Equatable, Sendable {
        public let bytes: [UInt8]
        public let expected: [UInt8]

        public init(bytes: [UInt8], expected: [UInt8]) {
            self.bytes = bytes
            self.expected = expected
        }
    }

    /// The requests that read the same parts from the SR again, one per part, in the order the backup first holds them.
    /// An All Data reply (`50` and the nine after it) is one request; every other message maps to the request for its dump.
    public func requests(channel: Int) -> [Request] {
        var out: [Request] = []
        func add(_ bytes: [UInt8], _ functions: [UInt8]) {
            if let at = out.firstIndex(where: { $0.bytes == bytes }) {
                let merged = out[at].expected + functions.filter { !out[at].expected.contains($0) }
                out[at] = Request(bytes: bytes, expected: merged)
            } else {
                out.append(Request(bytes: bytes, expected: functions))
            }
        }
        var index = 0
        while index < messages.count {
            let message = messages[index]
            switch message.function {
            case 0x50:
                let following = messages[index...].prefix(Self.allDataReply.count).map(\.function)
                if following == Self.allDataReply {
                    add(WavestationRequest.allData(channel: channel), following)
                    index += following.count
                    continue
                }
                add(WavestationRequest.allData(channel: channel), [0x50])
            case 0x4D: add(WavestationRequest.performances(bank: Int(message.bank ?? 0), channel: channel), [0x4D])
            case 0x4C: add(WavestationRequest.patches(bank: Int(message.bank ?? 0), channel: channel), [0x4C])
            case 0x54: add(WavestationRequest.waveSequences(bank: Int(message.bank ?? 0), channel: channel), [0x54])
            case 0x55, 0x5E, 0x62: add(WavestationRequest.multiModeSetup(channel: channel), [message.function])
            case 0x51, 0x5C, 0x61: add(WavestationRequest.systemSetup(channel: channel), [message.function])
            case 0x5D, 0x5F, 0x60: add(WavestationRequest.performanceMap(channel: channel), [message.function])
            default: add(WavestationRequest.scales(channel: channel), [message.function])
            }
            index += 1
        }
        return out
    }

    /// What in this backup is not in `readBack`, byte for byte (the channel is ignored), named by message. Empty means
    /// the SR holds exactly what the backup holds.
    public func differences(from readBack: WavestationBackup) -> [String] {
        func normalised(_ message: Message) -> [UInt8] { var bytes = message.bytes; bytes[2] = 0x30; return bytes }
        let have = Set(readBack.messages.map(normalised))
        return messages.filter { !have.contains(normalised($0)) }.map { message in
            let code = String(message.function, radix: 16, uppercase: true)
            return message.bank.map { "\(code) (bank \($0))" } ?? code
        }
    }

    private static func check(_ bytes: [UInt8]) throws -> Message {
        guard bytes.count >= 7 else { throw WavestationError.tooShort }
        guard bytes[0] == 0xF0, bytes[1] == 0x42, bytes[2] & 0xF0 == 0x30, bytes[3] == 0x28, bytes[bytes.count - 1] == 0xF7 else {
            throw WavestationError.badFraming
        }
        guard functions.contains(bytes[4]) else { throw WavestationError.wrongFunction(bytes[4]) }
        for (offset, byte) in bytes.enumerated() where offset > 0 && offset < bytes.count - 1 && byte >= 0x80 {
            throw WavestationError.notSevenBit(offset: offset)
        }
        let body = bytes[5 ..< bytes.count - 2]
        let summed = bankFunctions.contains(bytes[4]) ? body.dropFirst() : body
        let expected = WavestationMessage.checksum(of: Array(summed))
        guard expected == bytes[bytes.count - 2] else {
            throw WavestationError.badChecksum(expected: expected, found: bytes[bytes.count - 2])
        }
        return Message(bytes: bytes)
    }
}
