// SPDX-License-Identifier: GPL-3.0-or-later
/// The Multi Mode Setup dump: `55` and `5E` hold Multisets 1–16 (1377 data bytes), `62` holds all 32
/// plus their names and output/pan values (3778 data bytes). Layouts are from Korg's MIDI implementation (in the owner's manual), checked against captures.
///
/// The dump keeps every byte it was parsed from, including the ones nothing models (the spare byte,
/// the unlisted byte before the names), and the setters change only the bytes they name, so
/// parse → encode reproduces a capture byte for byte and a patched dump differs only where intended.
public struct MultiModeDump: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// `55`
        case basic
        /// `5E`
        case expanded
        /// `62`
        case srExpanded

        public var function: UInt8 {
            switch self {
            case .basic: WavestationMessage.multiModeSetup
            case .expanded: WavestationMessage.multiModeSetupExpanded
            case .srExpanded: WavestationMessage.multiModeSetupSR
            }
        }

        public var multisetCount: Int { self == .srExpanded ? 32 : 16 }
        public var dataSize: Int { self == .srExpanded ? 3778 : 1377 }

        init?(function: UInt8) {
            switch function {
            case WavestationMessage.multiModeSetup: self = .basic
            case WavestationMessage.multiModeSetupExpanded: self = .expanded
            case WavestationMessage.multiModeSetupSR: self = .srExpanded
            default: return nil
            }
        }
    }

    public static let nameLength = 16
    /// 16 Multisets of 86 bytes.
    private static let blockSize = 16 * Multiset.size

    public let kind: Kind
    public var channel: Int
    public private(set) var data: [UInt8]

    public init(parsing bytes: [UInt8]) throws {
        try self.init(WavestationMessage(parsing: bytes))
    }

    public init(_ message: WavestationMessage) throws {
        guard let kind = Kind(function: message.function) else { throw WavestationError.wrongFunction(message.function) }
        guard message.data.count == kind.dataSize else {
            throw WavestationError.wrongSize(expected: kind.dataSize, found: message.data.count)
        }
        self.kind = kind
        channel = message.channel
        data = message.data
    }

    public var message: WavestationMessage { WavestationMessage(channel: channel, function: kind.function, data: data) }
    public func encoded() -> [UInt8] { message.encoded() }

    // MARK: Reading

    public func multiset(_ index: Int) throws -> Multiset {
        try check(index)
        let start = recordStart(index)
        return Multiset(bytes: data[start ..< start + Multiset.size])
    }

    /// The Multiset's name, for `62` only. The manual says 15 characters and a null; characters are read as Latin-1
    /// up to the first null, so the factory name's `A0` byte comes through as a no-break space.
    public func name(_ index: Int) throws -> String? {
        guard kind == .srExpanded else { return nil }
        try check(index)
        let start = namesOffset + index * Self.nameLength
        let raw = data[start ..< start + Self.nameLength].prefix { $0 != 0 }
        return String(raw.map { $0 == 0x7F ? " " : Character(Unicode.Scalar($0)) }) // the SR stores a space as 7F
    }

    /// The 16 output/pan values of one Multiset, for `62` only. Their meaning and upper limit are unverified
    /// (0–15 are stored as sent).
    public func outputs(_ index: Int) throws -> [UInt8]? {
        guard kind == .srExpanded else { return nil }
        try check(index)
        let start = outputsOffset + index * Multiset.channelCount
        return Array(data[start ..< start + Multiset.channelCount])
    }

    // MARK: Patching

    /// Replaces one channel's part; the other 15 parts and every other byte stay as they were.
    public mutating func setPart(_ part: ChannelPart, channel: Int, multiset: Int) throws {
        try check(multiset)
        guard (0 ..< Multiset.channelCount).contains(channel) else { throw WavestationError.badIndex }
        guard part.level <= 127 else { throw WavestationError.valueOutOfRange("level \(part.level)") }
        let start = recordStart(multiset) + 22 + 4 * channel
        data.replaceSubrange(start ..< start + 4, with: [part.enable, part.bank, part.program, part.level])
    }

    /// Replaces a whole Multiset (86 bytes), for copying one from a capture or another dump.
    public mutating func setMultiset(_ value: Multiset, at index: Int) throws {
        try check(index)
        guard value.parts.allSatisfy({ $0.level <= 127 }) else { throw WavestationError.valueOutOfRange("level") }
        let start = recordStart(index)
        data.replaceSubrange(start ..< start + Multiset.size, with: value.bytes)
    }

    /// Sets the effects control channel byte (stored as the channel minus 1).
    public mutating func setFXControlChannel(_ value: UInt8, multiset: Int) throws {
        try check(multiset)
        data[recordStart(multiset)] = value
    }

    /// Sets a name (`62` only): 1 to 15 printable ASCII characters, then nulls to the end of its 16 bytes.
    public mutating func setName(_ name: String, multiset: Int) throws {
        guard kind == .srExpanded else { throw WavestationError.valueOutOfRange("this dump has no names") }
        try check(multiset)
        let characters = Array(name.unicodeScalars)
        guard characters.count <= Self.nameLength - 1, characters.allSatisfy({ $0.isASCII && $0.value >= 0x20 && $0.value < 0x7F }) else {
            throw WavestationError.valueOutOfRange("name")
        }
        let start = namesOffset + multiset * Self.nameLength
        let bytes = characters.map { UInt8($0.value) }
        data.replaceSubrange(start ..< start + Self.nameLength, with: bytes + [UInt8](repeating: 0, count: Self.nameLength - bytes.count))
    }

    /// Sets one channel's output/pan value (`62` only).
    public mutating func setOutput(_ value: UInt8, channel: Int, multiset: Int) throws {
        guard kind == .srExpanded else { throw WavestationError.valueOutOfRange("this dump has no outputs") }
        try check(multiset)
        guard (0 ..< Multiset.channelCount).contains(channel) else { throw WavestationError.badIndex }
        data[outputsOffset + multiset * Multiset.channelCount + channel] = value
    }

    // MARK: Layout

    /// Where Multiset `index` starts. The manual's `multiset_block` is 16 Multisets and a spare byte, and the `62`
    /// holds two of them: so Multisets 16 to 31 start one byte later than 16 × 86 (found on 2026-10-31, when
    /// writing the 86 bytes from the wrong place scrambled a real Multiset; every capture decodes sensibly this way:
    /// enable 1, level 127). The spare byte sits at 1376; the second half ends at 2753, where the names begin.
    private func recordStart(_ index: Int) -> Int {
        index * Multiset.size + (index >= 16 ? 1 : 0)
    }

    /// After the 32 Multisets and the spare byte between the two halves.
    private var namesOffset: Int { 2 * Self.blockSize + 1 }
    private var outputsOffset: Int { namesOffset + 32 * Self.nameLength }

    private func check(_ index: Int) throws {
        guard (0 ..< kind.multisetCount).contains(index) else { throw WavestationError.badIndex }
    }
}
