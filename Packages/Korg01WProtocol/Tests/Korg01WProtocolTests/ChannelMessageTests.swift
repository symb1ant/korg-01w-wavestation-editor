// SPDX-License-Identifier: GPL-3.0-or-later
import Testing
@testable import Korg01WProtocol

struct ChannelMessageTests {
    @Test func encodesControlAndProgramChange() {
        #expect(ChannelMessage.controlChange(channel: 0, controller: 7, value: 100).bytes == [0xB0, 0x07, 0x64])
        #expect(ChannelMessage.controlChange(channel: 15, controller: 10, value: 64).bytes == [0xBF, 0x0A, 0x40])
        #expect(ChannelMessage.programChange(channel: 3, program: 5).bytes == [0xC3, 0x05])
    }

    @Test func helpersClampOutOfRangeInput() {
        #expect(ChannelMessage.volume(channel: 0, 200).bytes == [0xB0, 0x07, 0x7F])
        #expect(ChannelMessage.volume(channel: 0, -5).bytes == [0xB0, 0x07, 0x00])
        #expect(ChannelMessage.pan(channel: 99, 64).bytes == [0xBF, 0x0A, 0x40])
    }

    @Test func programSelectSendsBankThenProgramChange() {
        // B09 on channel 1 (wire channel 0): the fixture's track 1 program.
        let select = ProgramSelect(dumpProgram: 109)
        #expect(select.bank == .b && select.number == 9)
        #expect(select.messages(channel: 0).map(\.bytes) == [[0xB0, 0x00, 0x00], [0xB0, 0x20, 0x01], [0xC0, 0x09]])
        #expect(ProgramSelect(bank: .a, number: 150).number == 99)
        #expect(ProgramSelect(dumpProgram: 0).messages(channel: 2).map(\.bytes) ==
            [[0xB2, 0x00, 0x00], [0xB2, 0x20, 0x00], [0xC2, 0x00]])
    }

    @Test func parsesWhatItEncodes() {
        let messages: [ChannelMessage] = [
            .controlChange(channel: 9, controller: 11, value: 127), .programChange(channel: 15, program: 99),
        ]
        for message in messages { #expect(ChannelMessage(parsing: message.bytes) == message) }
    }

    @Test func rejectsOtherMessages() {
        #expect(ChannelMessage(parsing: []) == nil)
        #expect(ChannelMessage(parsing: [0x90, 60, 100]) == nil) // note on
        #expect(ChannelMessage(parsing: [0xB0, 7]) == nil) // truncated
        #expect(ChannelMessage(parsing: [0xB0, 7, 0x80]) == nil) // data byte with high bit
        #expect(ChannelMessage(parsing: [0xF0, 0x7E, 0xF7]) == nil)
    }
}
