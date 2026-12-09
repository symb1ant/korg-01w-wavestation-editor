// SPDX-License-Identifier: GPL-3.0-or-later
import Testing
@testable import Korg01WProtocol

struct ProgramDumpTests {
    /// Synthetic: 200 programs of 172 bytes with a recognisable pattern. Not a capture.
    private func syntheticDump(globalChannel: UInt8 = 0) -> ProgramDump {
        let data = (0 ..< ProgramDump.expectedLength).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ $0 / 172) }
        return ProgramDump(globalChannel: globalChannel, headerByte5: 0, data: data)
    }

    @Test func buildsTheRequest() {
        #expect(KorgSysEx.allProgramDumpRequest(globalChannel: 0) == [0xF0, 0x42, 0x30, 0x2B, 0x1C, 0x00, 0xF7])
        #expect(KorgSysEx.allProgramDumpRequest(globalChannel: 4) == [0xF0, 0x42, 0x34, 0x2B, 0x1C, 0x00, 0xF7])
    }

    @Test func packsToTheSizeTheManualGives() {
        // Manual NOTE 4: 34,400 bytes become 39,315 MIDI bytes, plus 6 header bytes and the EOX.
        let bytes = syntheticDump().encoded()
        #expect(ProgramDump.expectedLength == 34_400)
        #expect(bytes.count == 39_315 + 6 + 1)
    }

    @Test func unpacksAndRepacksByteForByte() throws {
        let original = syntheticDump(globalChannel: 2)
        let bytes = original.encoded()
        let parsed = try ProgramDump(parsing: bytes)
        #expect(parsed == original && parsed.hasExpectedLength)
        #expect(parsed.encoded() == bytes)
        #expect(parsed.globalChannel == 2)
    }

    @Test func givesEachProgramsBytes() {
        let dump = syntheticDump()
        #expect(dump.programBytes(0)?.count == 172 && dump.programBytes(199)?.count == 172)
        #expect(dump.programBytes(1) == Array(dump.data[172 ..< 344]))
        #expect(dump.programBytes(200) == nil && dump.programBytes(-1) == nil)
    }

    @Test func isRecognisedAsAKorgMessage() throws {
        guard case let .programDump(parsed) = try KorgMessage(parsing: syntheticDump().encoded()) else {
            Issue.record("expected a program dump")
            return
        }
        #expect(parsed.hasExpectedLength)
        #expect(MIDIDescriber.describe(Array(syntheticDump().encoded().prefix(64)), length: 39_322).summary == "Program data, 39322 bytes")
    }

    @Test func rejectsWhatIsNotAProgramDump() {
        #expect(throws: SysExError.wrongFunction(0x48)) { try ProgramDump(parsing: [0xF0, 0x42, 0x30, 0x2B, 0x48, 0x00, 0x00, 0xF7]) }
        #expect(throws: SysExError.badFraming) { try ProgramDump(parsing: [0xF0, 0x41, 0x30, 0x2B, 0x4C, 0x00, 0x00, 0xF7]) }
        #expect(throws: SysExError.tooShort) { try ProgramDump(parsing: [0xF0, 0xF7]) }
        #expect(throws: SysExError.self) { try ProgramDump(parsing: [0xF0, 0x42, 0x30, 0x2B, 0x4C, 0x00, 0x80, 0x00, 0xF7]) } // 8-bit byte
    }
}
