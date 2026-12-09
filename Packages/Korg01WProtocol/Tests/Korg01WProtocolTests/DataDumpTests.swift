// SPDX-License-Identifier: GPL-3.0-or-later
import Testing
@testable import Korg01WProtocol

/// Captures taken from the developer's 01/W FD with the app's Developer menu (2026-11-04).
struct DataDumpFixtureTests {
    @Test func globalRepacksByteForByte() throws {
        let bytes = try loadFixture("global-data.syx")
        let dump = try GlobalDump(parsing: bytes)
        #expect(bytes.count == 31 && dump.data.count == 21 && dump.header == [0] && dump.globalChannel == 0)
        #expect(dump.encoded() == bytes)
    }

    @Test func drumsRepackByteForByte() throws {
        let bytes = try loadFixture("drums-data.syx")
        let dump = try DrumsDump(parsing: bytes)
        #expect(dump.data.count == 1_680)
        #expect(dump.encoded() == bytes)
    }

    @Test func allCombinationsRepackAndAreNamed() throws {
        let bytes = try loadFixture("all-combinations.syx")
        let dump = try AllCombinationsDump(parsing: bytes)
        #expect(dump.encoded() == bytes)
        #expect(Array(dump.names.prefix(4)) == ["DawnOfTime", "MIDI Piano", "The Finale", "SuperSynth"])
        #expect(dump.name(200) == nil && dump.combination(-1) == nil)
    }

    @Test func programEditBufferRepacksAndIsNamed() throws {
        let bytes = try loadFixture("program-edit-buffer.syx")
        let dump = try ProgramParameterDump(parsing: bytes)
        #expect(dump.header.isEmpty && dump.data.count == 172 && dump.name == "Ephemerals")
        #expect(dump.encoded() == bytes)
        // It is program A00 of the full dump captured earlier.
        let all = try ProgramDump(parsing: loadFixture("program-data.syx"))
        #expect(all.programBytes(0) == dump.data)
    }

    @Test func combinationEditBufferRepacksAndIsCombinationA00() throws {
        let bytes = try loadFixture("combination-edit-buffer.syx")
        let dump = try CombinationDump(parsing: bytes)
        #expect(dump.header.isEmpty && dump.name == "DawnOfTime")
        #expect(dump.encoded() == bytes)
        let all = try AllCombinationsDump(parsing: loadFixture("all-combinations.syx"))
        #expect(all.combination(0) == dump)
    }

    /// The All Data dump is the five single dumps in one packed stream.
    @Test func allDataIsTheSumOfItsParts() throws {
        let bytes = try loadFixture("all-data.syx")
        let all = try AllDataDump(parsing: bytes)
        #expect(bytes.count == 74_481 && all.sequenceSize == 0 && all.headerByte5 == 0)
        #expect(all.data.count == 65_163)
        #expect(all.encoded() == bytes)

        #expect(all.global.data == (try GlobalDump(parsing: loadFixture("global-data.syx"))).data)
        #expect(all.drums.data == (try DrumsDump(parsing: loadFixture("drums-data.syx"))).data)
        #expect(all.combinations == (try AllCombinationsDump(parsing: loadFixture("all-combinations.syx"))))
        #expect(all.programs.data == (try ProgramDump(parsing: loadFixture("program-data.syx"))).data)
        #expect(all.programs.hasExpectedLength)
        // Each part re-encodes to a dump the synth would accept on its own.
        #expect(all.global.encoded() == (try loadFixture("global-data.syx")))
        #expect(all.combinations.encoded() == (try loadFixture("all-combinations.syx")))
        #expect(all.sequence.data.count == SequenceDump.controlDataLength)
        #expect(all.sequence.song(0) != nil)
    }
}

struct DataDumpRejectionTests {
    private func global() throws -> [UInt8] { try loadFixture("global-data.syx") }

    @Test func wrongFunctionIsRefused() throws {
        #expect(throws: SysExError.wrongFunction(0x51)) { try DrumsDump(parsing: global()) }
    }

    @Test func wrongSizeIsRefused() throws {
        // The drums data is not 21 bytes.
        let drums = try loadFixture("drums-data.syx")
        var asGlobal = drums
        asGlobal[4] = 0x51
        #expect(throws: SysExError.wrongDataLength(expected: 21, actual: 1_680)) { try GlobalDump(parsing: asGlobal) }
    }

    @Test func badFramingAndShortMessagesAreRefused() throws {
        var bytes = try global()
        bytes[bytes.count - 1] = 0x00
        #expect(throws: SysExError.badFraming) { try GlobalDump(parsing: bytes) }
        #expect(throws: SysExError.tooShort) { try GlobalDump(parsing: [0xF0, 0x42, 0x30, 0x2B, 0x51, 0xF7]) }
        #expect(throws: SysExError.tooShort) { try AllDataDump(parsing: [0xF0, 0xF7]) }
    }

    @Test func aCombinationCanBeReplacedInAnAllCombinationsDump() throws {
        var all = try AllCombinationsDump(parsing: loadFixture("all-combinations.syx"))
        let edit = try CombinationDump(parsing: loadFixture("combination-edit-buffer.syx"))
        try all.setCombination(5, to: edit.data)
        #expect(all.combination(5) == edit && all.name(5) == "DawnOfTime" && all.name(4) != "DawnOfTime")
        #expect(throws: SysExError.badIndex) { try all.setCombination(200, to: edit.data) }
        #expect(throws: SysExError.wrongDataLength(expected: 128, actual: 3)) { try all.setCombination(0, to: [1, 2, 3]) }
    }
}
