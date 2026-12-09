// SPDX-License-Identifier: GPL-3.0-or-later
/// Why a Wavestation SysEx message could not be parsed or a value could not be written.
public enum WavestationError: Error, Equatable {
    case tooShort
    /// Not `F0 42 3n 28 … F7`.
    case badFraming
    /// A function code this type does not handle.
    case wrongFunction(UInt8)
    /// A byte of 0x80 or more where only 7-bit MIDI data is allowed.
    case notSevenBit(offset: Int)
    /// A nibble byte above 0x0F, or an odd number of them.
    case badNibble(offset: Int)
    case badChecksum(expected: UInt8, found: UInt8)
    /// The decoded data is not the size this message always has.
    case wrongSize(expected: Int, found: Int)
    /// A Multiset, channel or performance index out of range.
    case badIndex
    case valueOutOfRange(String)
}
