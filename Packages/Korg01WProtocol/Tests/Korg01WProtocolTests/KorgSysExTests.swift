// SPDX-License-Identifier: GPL-3.0-or-later
import Testing
@testable import Korg01WProtocol

struct KorgSysExTests {
    @Test func buildsRequests() {
        #expect(KorgSysEx.allSequenceDumpRequest(globalChannel: 0) == [0xF0, 0x42, 0x30, 0x2B, 0x18, 0x00, 0xF7])
        #expect(KorgSysEx.modeRequest(globalChannel: 2) == [0xF0, 0x42, 0x32, 0x2B, 0x12, 0xF7])
        #expect(KorgSysEx.modeChange(globalChannel: 0, to: .sequencer) == [0xF0, 0x42, 0x30, 0x2B, 0x4E, 0x06, 0x00, 0xF7])
    }

    @Test func parsesAcknowledgements() throws {
        #expect(try KorgMessage(parsing: [0xF0, 0x42, 0x30, 0x2B, 0x23, 0xF7]) == .loadCompleted)
        #expect(try KorgMessage(parsing: [0xF0, 0x42, 0x30, 0x2B, 0x24, 0xF7]) == .loadError)
        #expect(try KorgMessage(parsing: [0xF0, 0x42, 0x30, 0x2B, 0x26, 0xF7]) == .formatError)
        #expect(try KorgMessage(parsing: [0xF0, 0x42, 0x30, 0x2B, 0x7F, 0xF7]) == .other(function: 0x7F))
    }

    /// Synthetic: the card and PCM bytes are arbitrary until a real Mode Data capture exists.
    @Test func parsesModeData() throws {
        let message = try KorgMessage(parsing: [0xF0, 0x42, 0x30, 0x2B, 0x42, 0x06, 0x00, 0x11, 0x02, 0xF7])
        #expect(message == .modeData(ModeData(rawMode: 6, mode: .sequencer, cardVariation: 0x11, pcmMemoryStatus: 0x02)))
        let unknown = try KorgMessage(parsing: [0xF0, 0x42, 0x30, 0x2B, 0x42, 0x05, 0x00, 0x00, 0x00, 0xF7])
        #expect(unknown == .modeData(ModeData(rawMode: 5, mode: nil, cardVariation: 0, pcmMemoryStatus: 0)))
    }

    @Test func modeDataOfAnotherLengthStillGivesTheMode() throws {
        // The manual's layout is unverified; a shorter or longer reply must not look like silence.
        let short = try KorgMessage(parsing: [0xF0, 0x42, 0x30, 0x2B, 0x42, 0x06, 0xF7])
        #expect(short == .modeData(ModeData(rawMode: 6, mode: .sequencer, cardVariation: 0, pcmMemoryStatus: 0)))
        let long = try KorgMessage(parsing: [0xF0, 0x42, 0x30, 0x2B, 0x42, 0x02, 0x00, 0x01, 0x02, 0x03, 0xF7])
        #expect(long == .modeData(ModeData(rawMode: 2, mode: .program, cardVariation: 1, pcmMemoryStatus: 2)))
    }

    @Test func parsesTheFixtureAsADump() throws {
        let bytes = try loadFixture("empty-song.syx")
        guard case let .sequenceDump(dump) = try KorgMessage(parsing: bytes) else {
            Issue.record("expected a sequence dump")
            return
        }
        #expect(dump.encoded() == bytes)
    }

    @Test func rejectsForeignMessages() {
        #expect(throws: SysExError.badFraming) { try KorgMessage(parsing: [0xF0, 0x7E, 0x00, 0x06, 0x02, 0x42, 0xF7]) }
        #expect(throws: SysExError.tooShort) { try KorgMessage(parsing: [0xF0, 0xF7]) }
    }
}
