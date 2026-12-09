// SPDX-License-Identifier: GPL-3.0-or-later
import Testing
@testable import Korg01WProtocol

struct MIDIDescriptionTests {
    private func summary(_ bytes: [UInt8], length: Int? = nil) -> String {
        MIDIDescriber.describe(bytes, length: length).summary
    }

    @Test func channelMessagesGetPlainNames() {
        #expect(summary([0xB2, 7, 100]) == "Volume 100, channel 3")
        #expect(summary([0xB0, 10, 64]) == "Pan 64, channel 1")
        #expect(summary([0xBF, 91, 127]) == "Effect 1 on/off 127, channel 16")
        #expect(summary([0xB0, 0, 0]) == "Bank select (MSB) 0, channel 1")
        #expect(summary([0xB0, 32, 1]) == "Bank select (LSB) 1 (bank B), channel 1")
        #expect(summary([0xB0, 99, 5]) == "Controller 99 5, channel 1")
        #expect(summary([0xC4, 9]) == "Program change 9, channel 5")
        #expect(summary([0x90, 60, 100]) == "Note on C4, velocity 100, channel 1")
        #expect(summary([0x90, 60, 0]) == "Note off C4, channel 1", "note on with velocity 0 is a note off")
        #expect(summary([0x80, 61, 0]) == "Note off C#4, channel 1")
        #expect(summary([0xE0, 0, 64]) == "Pitch bend +0, channel 1")
        #expect(summary([0xE0, 0, 0]) == "Pitch bend -8192, channel 1")
        #expect(summary([0xD3, 50]) == "Channel pressure 50, channel 4")
    }

    @Test func categoriesAndNoise() {
        #expect(MIDIDescriber.describe([0xB0, 7, 1]).category == .controller)
        #expect(MIDIDescriber.describe([0xC0, 1]).category == .program)
        #expect(MIDIDescriber.describe([0x90, 60, 1]).category == .note)
        #expect(MIDIDescriber.describe([0xE0, 0, 0]).category == .otherChannel)
        #expect(MIDIDescriber.describe([0xF0, 0x42, 0xF7]).category == .sysEx)
        #expect(MIDIDescriber.describe([0xF8]).category == .system)
        #expect(MIDIDescriber.describe([0xF8]).isNoise && MIDIDescriber.describe([0xFE]).isNoise)
        #expect(!MIDIDescriber.describe([0xFA]).isNoise && !MIDIDescriber.describe([0xB0, 7, 1]).isNoise)
        #expect(summary([0xF8]) == "Timing clock" && summary([0xFC]) == "Stop")
        #expect(summary([0xF3, 5]) == "Song select 5")
    }

    @Test func noteNames() {
        #expect(MIDIDescriber.noteName(60) == "C4" && MIDIDescriber.noteName(21) == "A0" && MIDIDescriber.noteName(0) == "C-1")
    }

    /// Real captures from the developer's 01/W FD.
    @Test func realCapturesAreNamedInPlainEnglish() throws {
        #expect(summary(try loadFixture("device-inquiry.syx")) == "Device inquiry reply: Korg 01/W FD, Global Channel 1")
        #expect(summary(try loadFixture("mode-data.syx")) == "Mode data: Sequencer")
        let dump = try loadFixture("song-dump.syx")
        #expect(summary(dump) == "Song data, 3966 bytes")
        // A long message can be passed cut short, with its real length.
        #expect(summary(Array(dump.prefix(64)), length: dump.count) == "Song data, 3966 bytes")
    }

    @Test func requestsAndAcknowledgements() {
        #expect(summary(DeviceInquiry.request()) == "Device inquiry request")
        #expect(summary(KorgSysEx.allSequenceDumpRequest(globalChannel: 0)) == "Song data request")
        #expect(summary(KorgSysEx.modeRequest(globalChannel: 0)) == "Mode request")
        #expect(summary(KorgSysEx.modeChange(globalChannel: 0, to: .sequencer)) == "Change mode to Sequencer")
        #expect(summary([0xF0, 0x42, 0x30, 0x2B, 0x23, 0xF7]) == "Loaded successfully")
        #expect(summary([0xF0, 0x42, 0x30, 0x2B, 0x24, 0xF7]).hasPrefix("Load failed"))
        #expect(summary([0xF0, 0x42, 0x30, 0x2B, 0x26, 0xF7]).hasPrefix("Could not read"))
        #expect(summary([0xF0, 0x42, 0x30, 0x2B, 0x7F, 0xF7]) == "Korg 01/W message (function 7F, 6 bytes)")
        #expect(summary([0xF0, 0x41, 0x10, 0x16, 0x12, 0xF7]) == "System exclusive, 6 bytes")
        #expect(summary([0xF0, 0xF7]) == "System exclusive, 2 bytes")
    }

    @Test func hexFormatting() {
        #expect(MIDIDescriber.hex([0xF0, 0x0A, 0x7E]) == "F0 0A 7E")
        #expect(MIDIDescriber.hex([]) == "")
        #expect(summary([]) == "Empty message")
    }
}
