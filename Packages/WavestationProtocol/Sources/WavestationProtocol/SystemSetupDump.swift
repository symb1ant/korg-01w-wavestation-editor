// SPDX-License-Identifier: GPL-3.0-or-later
/// Which mode the SR is in, as System Setup's `midi_mode` byte reports it. The values 1 (Performance) and 2
/// (Multi) come from two captures, one mode switch each (2026-10-31); nothing else has been seen, so
/// anything else is `.other` and **unverified**.
public enum WavestationMode: Equatable, Sendable {
    case performance, multi
    case other(UInt8)

    public init(midiMode: UInt8) {
        switch midiMode {
        case 1: self = .performance
        case 2: self = .multi
        default: self = .other(midiMode)
        }
    }
}

/// The System Setup dump: `51` (34 data bytes), `5C` (20) and `61` (9). Only the first fields of `51`
/// are named; everything is kept as raw bytes so it re-encodes byte for byte.
public struct SystemSetupDump: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case basic, expanded, srExpanded

        public var function: UInt8 {
            switch self {
            case .basic: WavestationMessage.systemSetup
            case .expanded: WavestationMessage.systemSetupExpanded
            case .srExpanded: WavestationMessage.systemSetupSR
            }
        }

        public var dataSize: Int {
            switch self {
            case .basic: 34
            case .expanded: 20
            case .srExpanded: 9
            }
        }
    }

    public let kind: Kind
    public var channel: Int
    public private(set) var data: [UInt8]

    public init(parsing bytes: [UInt8]) throws {
        try self.init(WavestationMessage(parsing: bytes))
    }

    public init(_ message: WavestationMessage) throws {
        switch message.function {
        case WavestationMessage.systemSetup: kind = .basic
        case WavestationMessage.systemSetupExpanded: kind = .expanded
        case WavestationMessage.systemSetupSR: kind = .srExpanded
        default: throw WavestationError.wrongFunction(message.function)
        }
        guard message.data.count == kind.dataSize else {
            throw WavestationError.wrongSize(expected: kind.dataSize, found: message.data.count)
        }
        channel = message.channel
        data = message.data
    }

    public var message: WavestationMessage { WavestationMessage(channel: channel, function: kind.function, data: data) }
    public func encoded() -> [UInt8] { message.encoded() }

    /// The current Multiset, 0 to 31 (`51` only). Seen to follow `CURRENT_MULTISET` changes in the first probe.
    public var currentMultiset: Int? { kind == .basic ? Int(data[0]) : nil }

    /// Master tune as stored (`51` only), byte 2. What the units mean is unverified.
    public var masterTune: UInt8? { kind == .basic ? data[2] : nil }

    /// The SR's mode (`51` only), from `midi_mode`, data byte 6. Two captures back this: see `WavestationMode`.
    public var mode: WavestationMode? { kind == .basic ? WavestationMode(midiMode: data[6]) : nil }
}
