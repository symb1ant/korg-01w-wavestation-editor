// SPDX-License-Identifier: GPL-3.0-or-later
import Testing
@testable import MIDITransport

struct SysExUMPTests {
    @Test func inquiryRequestIsOneCompletePacket() {
        let words = SysExUMP.words(for: [0xF0, 0x7E, 0x7F, 0x06, 0x01, 0xF7])
        #expect(words == [0x3004_7E7F, 0x0601_0000])
    }

    @Test func longMessageSplitsIntoStartContinueEnd() {
        let payload: [UInt8] = Array(1 ... 13)
        let words = SysExUMP.words(for: [0xF0] + payload + [0xF7])
        #expect(words.count == 6)
        #expect(words[0] >> 20 & 0xF == 1 && words[0] >> 16 & 0xF == 6) // start, 6 bytes
        #expect(words[2] >> 20 & 0xF == 2 && words[2] >> 16 & 0xF == 6) // continue, 6 bytes
        #expect(words[4] >> 20 & 0xF == 3 && words[4] >> 16 & 0xF == 1) // end, 1 byte
    }

    @Test func assemblerRoundTripsEveryLength() {
        for length in 0 ... 30 {
            let message = [0xF0] + (0 ..< length).map { UInt8($0 * 5 % 128) } + [0xF7]
            var assembler = UMPAssembler()
            #expect(assembler.feed(SysExUMP.words(for: message)) == [message])
        }
    }

    @Test func channelMessagesRoundTrip() {
        #expect(ChannelUMP.word(for: [0xB0, 0x07, 0x64]) == 0x20B0_0764)
        #expect(ChannelUMP.word(for: [0xC3, 0x05]) == 0x20C3_0500)
        #expect(ChannelUMP.word(for: [0xF0, 0x01, 0xF7]) == nil)
        #expect(ChannelUMP.word(for: [0xB0, 0x07]) == nil)
        var assembler = UMPAssembler()
        #expect(assembler.feed([0x20B0_0764, 0x20C3_0500]) == [[0xB0, 0x07, 0x64], [0xC3, 0x05]])
    }

    @Test func assemblerHandlesSplitDelivery() {
        let message: [UInt8] = [0xF0] + Array(1 ... 10) + [0xF7]
        let words = SysExUMP.words(for: message)
        var assembler = UMPAssembler()
        #expect(assembler.feed(Array(words[0 ..< 2])).isEmpty)
        #expect(assembler.feed(Array(words[2 ..< 4])) == [message])
    }

    @Test func assemblerReportsSystemMessages() {
        var assembler = UMPAssembler()
        // Timing clock, active sensing, song select 5 and song position 1000, as type 1 packets.
        let words: [UInt32] = [0x10F8_0000, 0x10FE_0000, 0x10F3_0500, 0x10F2_6807]
        #expect(assembler.feed(words) == [[0xF8], [0xFE], [0xF3, 5], [0xF2, 0x68, 0x07]])
        // A system message in the middle of a SysEx does not break the SysEx.
        let sysEx: [UInt8] = [0xF0] + Array(1 ... 10) + [0xF7]
        let packets = SysExUMP.words(for: sysEx)
        #expect(assembler.feed(Array(packets[0 ..< 2]) + [0x10F8_0000] + Array(packets[2 ..< 4])) == [[0xF8], sysEx])
    }
}

struct PendingBytesTests {
    @Test func countsTheBytesOfAMessageStillArriving() {
        let message: [UInt8] = [0xF0] + Array(repeating: 0x11, count: 40) + [0xF7]
        let words = SysExUMP.words(for: message)
        var assembler = UMPAssembler()
        #expect(assembler.pendingByteCount == 0)
        _ = assembler.feed(Array(words[0 ..< 6])) // three packets: 18 data bytes
        #expect(assembler.pendingByteCount == 19, "F0 plus 18 data bytes so far")
        _ = assembler.feed(Array(words[6...]))
        #expect(assembler.pendingByteCount == 0, "nothing pending once the message is complete")
    }
}
