// SPDX-License-Identifier: GPL-3.0-or-later
/// Requests the SR answers. All are short, plain (not nibbled) messages `F0 42 3n 28 <function> … F7`.
public enum WavestationRequest {
    /// Multi Mode Setup: the SR answers with `55`, `5E` and `62`.
    public static func multiModeSetup(channel: Int) -> [UInt8] { frame(channel, 0x06) }

    /// System Setup: the SR answers with `51`, `5C` and `61`.
    public static func systemSetup(channel: Int) -> [UInt8] { frame(channel, 0x0E) }

    /// All Data: ten messages, about 423 KB. Read-only, but large.
    public static func allData(channel: Int) -> [UInt8] { frame(channel, 0x0F) }

    /// One bank of 50 performances; the SR answers with `4D`. Banks 0 to 11; bank 3 (the card slot) does not answer when empty.
    public static func performances(bank: Int, channel: Int) -> [UInt8] { frame(channel, 0x1D, UInt8(truncatingIfNeeded: bank)) }

    /// One bank of patches; the SR answers with `4C`. Banks 0 to 11 (RAM1, RAM2 and RAM3 are 0, 1 and 4).
    public static func patches(bank: Int, channel: Int) -> [UInt8] { frame(channel, 0x1C, UInt8(truncatingIfNeeded: bank)) }

    /// One bank of wave sequences; the SR answers with `54`. Banks as for `patches`.
    public static func waveSequences(bank: Int, channel: Int) -> [UInt8] { frame(channel, 0x0C, UInt8(truncatingIfNeeded: bank)) }

    /// Performance Map: the SR answers with `5D`, `5F` and `60`.
    public static func performanceMap(channel: Int) -> [UInt8] { frame(channel, 0x07) }

    /// Micro Tune Scales: the SR answers with `5A`.
    public static func scales(channel: Int) -> [UInt8] { frame(channel, 0x08) }

    /// Selects a Multiset, 0 to 31: `5B n` for 0 to 15 and `63 n` for 16 to 31, with `n` the true number
    /// (confirmed by captures; the panel numbers Multisets from 0).
    public static func selectMultiset(_ number: Int, channel: Int) throws -> [UInt8] {
        guard (0 ... 31).contains(number) else { throw WavestationError.badIndex }
        return frame(channel, number < 16 ? 0x5B : 0x63, UInt8(number))
    }

    private static func frame(_ channel: Int, _ function: UInt8, _ extra: UInt8...) -> [UInt8] {
        [0xF0, 0x42, 0x30 | UInt8((channel - 1) & 0x0F), 0x28, function] + extra + [0xF7]
    }
}
