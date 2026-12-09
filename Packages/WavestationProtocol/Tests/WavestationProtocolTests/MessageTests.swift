// SPDX-License-Identifier: GPL-3.0-or-later
import Testing
@testable import WavestationProtocol

struct MessageTests {
    @Test func dataIsSentLowNibbleFirstWithASevenBitSumChecksum() throws {
        let message = WavestationMessage(channel: 1, function: 0x51, data: [0xA5, 0x3C])
        // A5 -> 05 0A, 3C -> 0C 03; sum 0x05+0x0A+0x0C+0x03 = 0x1E.
        #expect(message.encoded() == [0xF0, 0x42, 0x30, 0x28, 0x51, 0x05, 0x0A, 0x0C, 0x03, 0x1E, 0xF7])
        #expect(try WavestationMessage(parsing: message.encoded()) == message)
    }

    @Test func theChannelIsTheLowNibbleOfTheThirdByte() throws {
        let message = WavestationMessage(channel: 5, function: 0x51, data: [])
        #expect(message.encoded()[2] == 0x34)
        #expect(try WavestationMessage(parsing: [0xF0, 0x42, 0x34, 0x28, 0x51, 0x00, 0xF7]) == message.with(data: []))
    }

    @Test func aWrongChecksumIsRefused() {
        let bad: [UInt8] = [0xF0, 0x42, 0x30, 0x28, 0x51, 0x05, 0x0A, 0x0C, 0x03, 0x1F, 0xF7]
        #expect(throws: WavestationError.badChecksum(expected: 0x1E, found: 0x1F)) { try WavestationMessage(parsing: bad) }
    }

    @Test func framingAndFunctionAreChecked() {
        #expect(throws: WavestationError.tooShort) { try WavestationMessage(parsing: [0xF0, 0xF7]) }
        #expect(throws: WavestationError.badFraming) { try WavestationMessage(parsing: [0xF0, 0x41, 0x30, 0x28, 0x51, 0x00, 0x00, 0xF7]) }
        #expect(throws: WavestationError.badFraming) { try WavestationMessage(parsing: [0xF0, 0x42, 0x30, 0x2B, 0x51, 0x00, 0x00, 0xF7]) }
        #expect(throws: WavestationError.wrongFunction(0x06)) { try WavestationMessage(parsing: [0xF0, 0x42, 0x30, 0x28, 0x06, 0x00, 0x00, 0xF7]) }
    }

    @Test func aNibbleAbove15IsRefused() {
        // Checksum is right (0x10 + 0 = 0x10), but 0x10 is not a nibble.
        #expect(throws: WavestationError.badNibble(offset: 5)) {
            try WavestationMessage(parsing: [0xF0, 0x42, 0x30, 0x28, 0x51, 0x10, 0x00, 0x10, 0xF7])
        }
    }

    @Test func aHighBitInsideTheMessageIsRefused() {
        #expect(throws: WavestationError.notSevenBit(offset: 5)) {
            try WavestationMessage(parsing: [0xF0, 0x42, 0x30, 0x28, 0x51, 0x90, 0x00, 0x10, 0xF7])
        }
    }

    @Test func splitsBackToBackMessages() {
        let a: [UInt8] = [0xF0, 0x42, 0x30, 0x28, 0x23, 0xF7]
        let b: [UInt8] = [0xF0, 0x42, 0x30, 0x28, 0x21, 0xF7]
        #expect(WavestationMessage.split(a + b) == [a, b])
    }
}

private extension WavestationMessage {
    func with(data: [UInt8]) -> WavestationMessage { var copy = self; copy.data = data; return copy }
}

struct RequestTests {
    @Test func requestsMatchWhatWsCaptureSent() throws {
        #expect(WavestationRequest.multiModeSetup(channel: 1) == [0xF0, 0x42, 0x30, 0x28, 0x06, 0xF7])
        #expect(WavestationRequest.systemSetup(channel: 1) == [0xF0, 0x42, 0x30, 0x28, 0x0E, 0xF7])
        #expect(WavestationRequest.allData(channel: 1) == [0xF0, 0x42, 0x30, 0x28, 0x0F, 0xF7])
        #expect(WavestationRequest.performances(bank: 0, channel: 1) == [0xF0, 0x42, 0x30, 0x28, 0x1D, 0x00, 0xF7])
        #expect(WavestationRequest.patches(bank: 4, channel: 1) == [0xF0, 0x42, 0x30, 0x28, 0x1C, 0x04, 0xF7])
        #expect(WavestationRequest.waveSequences(bank: 1, channel: 2) == [0xF0, 0x42, 0x31, 0x28, 0x0C, 0x01, 0xF7])
        #expect(WavestationRequest.performanceMap(channel: 1) == [0xF0, 0x42, 0x30, 0x28, 0x07, 0xF7])
        #expect(WavestationRequest.scales(channel: 1) == [0xF0, 0x42, 0x30, 0x28, 0x08, 0xF7])
        #expect(WavestationRequest.multiModeSetup(channel: 16)[2] == 0x3F)
    }

    @Test func selectUsesTheTrueNumberWithTheRightFunction() throws {
        #expect(try WavestationRequest.selectMultiset(0, channel: 1) == [0xF0, 0x42, 0x30, 0x28, 0x5B, 0x00, 0xF7])
        #expect(try WavestationRequest.selectMultiset(15, channel: 1) == [0xF0, 0x42, 0x30, 0x28, 0x5B, 0x0F, 0xF7])
        #expect(try WavestationRequest.selectMultiset(16, channel: 1) == [0xF0, 0x42, 0x30, 0x28, 0x63, 0x10, 0xF7])
        #expect(throws: WavestationError.badIndex) { try WavestationRequest.selectMultiset(32, channel: 1) }
    }
}
