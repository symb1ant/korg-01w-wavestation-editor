// SPDX-License-Identifier: GPL-3.0-or-later
/// MIDI 1.0 channel messages the editor sends to a track's channel (manual 2-1, p. 200).
///
/// An `enum` with associated values is a tagged union: each case carries its own fields.
/// Channels are 0–15 on the wire (channel 1 is 0). `bytes` masks to 7 bits / 4 bits; use the
/// clamping helpers below (`.volume`, `.pan`) when the input may be out of range.
public enum ChannelMessage: Equatable, Sendable {
    case controlChange(channel: UInt8, controller: UInt8, value: UInt8)
    case programChange(channel: UInt8, program: UInt8)

    public var bytes: [UInt8] {
        switch self {
        case let .controlChange(channel, controller, value):
            [0xB0 | channel & 0x0F, controller & 0x7F, value & 0x7F]
        case let .programChange(channel, program):
            [0xC0 | channel & 0x0F, program & 0x7F]
        }
    }

    /// Parses one complete control change or program change; returns nil for anything else.
    public init?(parsing bytes: [UInt8]) {
        guard let status = bytes.first, bytes.dropFirst().allSatisfy({ $0 < 0x80 }) else { return nil }
        switch (status & 0xF0, bytes.count) {
        case (0xB0, 3): self = .controlChange(channel: status & 0x0F, controller: bytes[1], value: bytes[2])
        case (0xC0, 2): self = .programChange(channel: status & 0x0F, program: bytes[1])
        default: return nil
        }
    }
}

/// Controller numbers the 01/W responds to on a track's channel.
public enum Controller {
    public static let bankSelectMSB: UInt8 = 0
    public static let volume: UInt8 = 7
    public static let pan: UInt8 = 10
    public static let expression: UInt8 = 11
    /// Value 0–3 selects bank A–D.
    public static let bankSelectLSB: UInt8 = 32
}

extension ChannelMessage {
    /// CC7, clamped to 0–127. `channel` is 0–15.
    public static func volume(channel: Int, _ value: Int) -> ChannelMessage {
        .controlChange(channel: clamp(channel, 15), controller: Controller.volume, value: clamp(value, 127))
    }

    /// CC10, clamped to 0–127 (64 is centre). How 0–127 maps onto the synth's 11 pan steps is
    /// **unverified**.
    public static func pan(channel: Int, _ value: Int) -> ChannelMessage {
        .controlChange(channel: clamp(channel, 15), controller: Controller.pan, value: clamp(value, 127))
    }

    static func clamp(_ value: Int, _ upper: Int) -> UInt8 {
        UInt8(min(max(value, 0), upper))
    }
}

public enum ProgramBank: UInt8, CaseIterable, Sendable {
    case a = 0, b, c, d
}

/// A program choice on a track: bank select (CC0 = 0, CC32 = bank) followed by Program Change.
/// The 01/W applies the bank on the Program Change.
public struct ProgramSelect: Equatable, Sendable {
    public var bank: ProgramBank
    /// 0–99.
    public var number: Int

    public init(bank: ProgramBank, number: Int) {
        self.bank = bank
        self.number = min(max(number, 0), 99)
    }

    /// From the dump's program encoding (as a sequence dump stores it): 0–99 is bank A, 100–199 is bank B.
    public init(dumpProgram index: Int) {
        let clamped = min(max(index, 0), 199)
        self.init(bank: clamped >= 100 ? .b : .a, number: clamped % 100)
    }

    public func messages(channel: Int) -> [ChannelMessage] {
        let ch = ChannelMessage.clamp(channel, 15)
        return [
            .controlChange(channel: ch, controller: Controller.bankSelectMSB, value: 0),
            .controlChange(channel: ch, controller: Controller.bankSelectLSB, value: bank.rawValue),
            .programChange(channel: ch, program: UInt8(number)),
        ]
    }
}
