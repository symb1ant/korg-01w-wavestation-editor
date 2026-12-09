// SPDX-License-Identifier: GPL-3.0-or-later
import Testing
@testable import Korg01WProtocol

struct DeviceInquiryTests {
    @Test func requestBytes() {
        #expect(DeviceInquiry.request() == [0xF0, 0x7E, 0x7F, 0x06, 0x01, 0xF7])
        #expect(DeviceInquiry.request(channel: 0x00) == [0xF0, 0x7E, 0x00, 0x06, 0x01, 0xF7])
    }

    /// Synthetic bytes in the standard layout; the family/revision values are arbitrary, not Korg's.
    @Test func parsesStandardLayout() throws {
        let bytes: [UInt8] = [0xF0, 0x7E, 0x00, 0x06, 0x02, 0x42, 0x11, 0x22, 0x00, 0x00,
                              0x01, 0x02, 0x03, 0x04, 0xF7]
        let reply = try DeviceInquiryReply(parsing: bytes)
        #expect(reply.channel == 0)
        #expect(reply.manufacturer == [0x42])
        #expect(reply.family == [0x11, 0x22])
        #expect(reply.member == [0x00, 0x00])
        #expect(reply.revision == [1, 2, 3, 4])
        #expect(reply.unverifiedModelName == "01/W FD")
    }

    /// Real capture from the developer's 01/W FD (Global Channel 1).
    @Test func parsesRealCapture() throws {
        let bytes = try loadFixture("device-inquiry.syx")
        #expect(bytes == [0xF0, 0x7E, 0x00, 0x06, 0x02, 0x42, 0x2B, 0x00, 0x00, 0x00,
                          0x1F, 0x00, 0x01, 0x00, 0xF7])
        let reply = try DeviceInquiryReply(parsing: bytes)
        #expect(reply.channel == 0)
        #expect(reply.manufacturer == [0x42])
        #expect(reply.family == [0x2B, 0x00])
        #expect(reply.member == [0x00, 0x00])
        #expect(reply.revision == [0x1F, 0x00, 0x01, 0x00])
        #expect(reply.unverifiedModelName == "01/W FD")
    }

    @Test func parsesThreeByteManufacturerId() throws {
        let bytes: [UInt8] = [0xF0, 0x7E, 0x7F, 0x06, 0x02, 0x00, 0x21, 0x09,
                              1, 2, 3, 4, 5, 6, 7, 8, 0xF7]
        #expect(try DeviceInquiryReply(parsing: bytes).manufacturer == [0x00, 0x21, 0x09])
    }

    @Test func rejectsOtherMessages() {
        #expect(throws: SysExError.notInquiryReply) {
            try DeviceInquiryReply(parsing: [0xF0, 0x42, 0x30, 0x2B, 0x23, 0xF7])
        }
        #expect(throws: SysExError.badInquiryLength) {
            try DeviceInquiryReply(parsing: [0xF0, 0x7E, 0x00, 0x06, 0x02, 0x42, 0x00, 0xF7])
        }
        #expect(throws: SysExError.tooShort) { try DeviceInquiryReply(parsing: [0xF0, 0xF7]) }
    }
}
