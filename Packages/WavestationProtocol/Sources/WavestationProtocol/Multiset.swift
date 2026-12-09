// SPDX-License-Identifier: GPL-3.0-or-later
/// One channel's part in a Multiset: four bytes in the dump, in this order.
public struct ChannelPart: Equatable, Sendable {
    /// 1 for on and 0 for off in the captures; Multisets 17–32 also show 127 (what other values do is unverified).
    public var enable: UInt8
    /// Bank number (Appendix 2 of Korg's MIDI implementation; `WavestationBanks` in SynthEngine maps it).
    public var bank: UInt8
    public var program: UInt8
    /// 0–127.
    public var level: UInt8

    public init(enable: UInt8, bank: UInt8, program: UInt8, level: UInt8) {
        self.enable = enable
        self.bank = bank
        self.program = program
        self.level = level
    }
}

/// One Multiset as it sits in a dump: 86 bytes. The effects block is kept as raw bytes because its
/// bit-packing is not decoded; to change effects, copy the stored block whole.
public struct Multiset: Equatable, Sendable {
    public static let size = 86
    public static let effectsBlockSize = 21
    public static let channelCount = 16

    /// Stored as the channel minus 1; a value with the top bit set (130 in the capture) is probably "none" (unverified).
    public var fxControlChannel: UInt8
    public var effectsBlock: [UInt8]
    public var parts: [ChannelPart]

    public init(fxControlChannel: UInt8, effectsBlock: [UInt8], parts: [ChannelPart]) {
        precondition(effectsBlock.count == Self.effectsBlockSize && parts.count == Self.channelCount)
        self.fxControlChannel = fxControlChannel
        self.effectsBlock = effectsBlock
        self.parts = parts
    }

    init(bytes: ArraySlice<UInt8>) {
        let b = Array(bytes)
        fxControlChannel = b[0]
        effectsBlock = Array(b[1 ..< 22])
        parts = (0 ..< Self.channelCount).map { i in
            ChannelPart(enable: b[22 + 4 * i], bank: b[23 + 4 * i], program: b[24 + 4 * i], level: b[25 + 4 * i])
        }
    }

    var bytes: [UInt8] {
        [fxControlChannel] + effectsBlock + parts.flatMap { [$0.enable, $0.bank, $0.program, $0.level] }
    }
}
