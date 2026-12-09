// SPDX-License-Identifier: GPL-3.0-or-later
import Testing
@testable import Korg01WProtocol

// Swift Testing: `@Test` is xUnit's `[Fact]`, `#expect` is `Assert`.
struct SevenBitPackingTests {
    @Test func packsFullGroupAndShortTail() {
        // Full group: high bits of bytes 0, 2 and 6 set -> lead 0b100_0101.
        let full: [UInt8] = [0x81, 0x02, 0x83, 0x04, 0x05, 0x06, 0xFF]
        #expect(SevenBitPacking.pack(full) == [0x45, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x7F])
        // Short tail of 4 bytes (the shape of the fixture's last group).
        let tail: [UInt8] = [0x80, 0x00, 0x00, 0x80]
        #expect(SevenBitPacking.pack(tail) == [0x09, 0x00, 0x00, 0x00, 0x00])
    }

    @Test func roundTripsEveryLength() throws {
        for length in 0 ... 30 {
            let data = (0 ..< length).map { UInt8(truncatingIfNeeded: $0 &* 37 &+ 11) }
            #expect(try SevenBitPacking.unpack(SevenBitPacking.pack(data)) == data)
        }
    }

    @Test func rejectsEightBitInput() {
        #expect(throws: SysExError.notSevenBit(offset: 2)) {
            try SevenBitPacking.unpack([0x00, 0x01, 0x80])
        }
    }

    @Test func rejectsLoneLeadByte() {
        #expect(throws: SysExError.truncatedGroup) {
            try SevenBitPacking.unpack([0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x00])
        }
    }
}
