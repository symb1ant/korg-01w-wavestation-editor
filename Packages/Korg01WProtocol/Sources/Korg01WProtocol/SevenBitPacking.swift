// SPDX-License-Identifier: GPL-3.0-or-later
/// 7-to-8-bit packing used by 01/W data dumps (manual NOTE 2).
///
/// Each group of up to 7 data bytes becomes 1 + k MIDI bytes. The lead byte holds
/// bit 7 of data byte `j` in its bit `j`; the data bytes follow with bit 7 cleared.
/// `[UInt8]` is Swift's `byte[]`.
public enum SevenBitPacking {
    public static func pack(_ data: [UInt8]) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(data.count + data.count / 7 + 1)
        var index = 0
        while index < data.count {
            let group = data[index ..< min(index + 7, data.count)]
            var lead: UInt8 = 0
            for (j, byte) in group.enumerated() {
                lead |= (byte >> 7) << UInt8(j)
            }
            out.append(lead)
            out.append(contentsOf: group.map { $0 & 0x7F })
            index += 7
        }
        return out
    }

    public static func unpack(_ midi: [UInt8]) throws -> [UInt8] {
        if let bad = midi.firstIndex(where: { $0 >= 0x80 }) {
            throw SysExError.notSevenBit(offset: bad)
        }
        var out: [UInt8] = []
        out.reserveCapacity(midi.count)
        var index = 0
        while index < midi.count {
            let group = midi[index ..< min(index + 8, midi.count)]
            guard group.count >= 2 else { throw SysExError.truncatedGroup }
            let lead = group[group.startIndex]
            for (j, byte) in group.dropFirst().enumerated() {
                out.append(byte | ((lead >> UInt8(j)) & 1) << 7)
            }
            index += 8
        }
        return out
    }
}
