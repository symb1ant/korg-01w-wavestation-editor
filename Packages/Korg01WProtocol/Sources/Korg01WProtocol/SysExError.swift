// SPDX-License-Identifier: GPL-3.0-or-later
/// Why a SysEx message could not be parsed.
/// A Swift `enum` can carry data per case, like a small C# class hierarchy in one type.
public enum SysExError: Error, Equatable {
    case tooShort
    case badFraming
    case wrongFunction(UInt8)
    /// A byte of 0x80 or more where only 7-bit MIDI data is allowed.
    case notSevenBit(offset: Int)
    /// A lead byte with no data bytes after it.
    case truncatedGroup
    case badSizeField
    case notInquiryReply
    /// The reply's fields do not add up to manufacturer + family(2) + member(2) + revision(4).
    case badInquiryLength
    /// A value to be written is outside the range the dump can hold.
    case valueOutOfRange(String)
    /// A dump whose data is not the size the manual gives for it.
    case wrongDataLength(expected: Int, actual: Int)
    /// The song or track index is outside 0–9 / 0–15.
    case badIndex
}
