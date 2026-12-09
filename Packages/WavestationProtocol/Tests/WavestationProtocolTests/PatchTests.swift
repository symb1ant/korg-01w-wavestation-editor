// SPDX-License-Identifier: GPL-3.0-or-later
import Testing
@testable import WavestationProtocol

struct PatchTests {
    private func baseline() throws -> MultiModeDump { try MultiModeDump(parsing: loadWavestation("run1-3-62.syx")) }

    private func differences(_ a: MultiModeDump, _ b: MultiModeDump) -> [Int] {
        zip(a.data, b.data).enumerated().filter { $0.element.0 != $0.element.1 }.map(\.offset)
    }

    @Test func settingAPartChangesOnlyItsFourBytes() throws {
        var dump = try baseline()
        let original = dump
        try dump.setPart(ChannelPart(enable: 0, bank: 7, program: 99, level: 12), channel: 3, multiset: 5)
        let start = 5 * 86 + 22 + 4 * 3
        #expect(differences(original, dump).allSatisfy { (start ..< start + 4).contains($0) })
        #expect(try dump.multiset(5).parts[3] == ChannelPart(enable: 0, bank: 7, program: 99, level: 12))
        #expect(try dump.multiset(5).parts[2] == original.multiset(5).parts[2])
        // The result is still a valid message.
        #expect(try MultiModeDump(parsing: dump.encoded()) == dump)
    }

    @Test func settingTheSameValuesChangesNothing() throws {
        var dump = try baseline()
        let original = dump
        try dump.setPart(original.multiset(2).parts[9], channel: 9, multiset: 2)
        try dump.setMultiset(original.multiset(20), at: 20)
        #expect(dump == original)
        #expect(dump.encoded() == original.encoded())
    }

    @Test func namesAreWrittenWithNullPadding() throws {
        var dump = try baseline()
        try dump.setName("Pad Stack", multiset: 4)
        #expect(try dump.name(4) == "Pad Stack")
        try dump.setName("Hi", multiset: 4)
        #expect(try dump.name(4) == "Hi") // the longer name's tail is cleared
        #expect(throws: WavestationError.valueOutOfRange("name")) { try dump.setName("This name is far too long", multiset: 4) }
        #expect(throws: WavestationError.valueOutOfRange("name")) { try dump.setName("caf\u{E9}", multiset: 4) }
    }

    @Test func outputsAndTheFXChannelAreBytePatches() throws {
        var dump = try baseline()
        let original = dump
        try dump.setOutput(8, channel: 4, multiset: 3)
        try dump.setFXControlChannel(2, multiset: 3)
        #expect(try dump.outputs(3)?[4] == 8)
        #expect(try dump.multiset(3).fxControlChannel == 2)
        #expect(differences(original, dump).count == 2)
    }

    @Test func badIndexesAndLevelsAreRefused() throws {
        var dump = try baseline()
        let part = ChannelPart(enable: 1, bank: 1, program: 1, level: 1)
        #expect(throws: WavestationError.badIndex) { try dump.setPart(part, channel: 16, multiset: 0) }
        #expect(throws: WavestationError.badIndex) { try dump.setPart(part, channel: 0, multiset: 32) }
        #expect(throws: WavestationError.valueOutOfRange("level 200")) {
            try dump.setPart(ChannelPart(enable: 1, bank: 1, program: 1, level: 200), channel: 0, multiset: 0)
        }
    }

    /// The panel-free experiments edited the working copy one parameter at a time and wrote it after each
    /// change. Patching each previous dump by the same edit must give the next dump exactly.
    @Test func patchingReproducesWhatTheSRStoredAfterEachExperiment() throws {
        func dump(_ name: String) throws -> MultiModeDump { try MultiModeDump(parsing: loadWavestation("exp/write-\(name)-3-62.syx")) }
        var expected = try dump("level-chan0")

        // Multiset 3 (counting from 0) was the write destination.
        var part = try expected.multiset(3).parts[0]
        part.level = 66
        try expected.setPart(part, channel: 0, multiset: 3)
        #expect(expected == (try dump("level-chan1")))

        part = try expected.multiset(3).parts[14]
        part.level = 55
        try expected.setPart(part, channel: 14, multiset: 3)
        #expect(expected == (try dump("level-chan15")))

        part = try expected.multiset(3).parts[1]
        part.enable = 0
        try expected.setPart(part, channel: 1, multiset: 3)
        #expect(expected == (try dump("enable-chan2-off")))

        part = try expected.multiset(3).parts[2]
        part.program = 9
        try expected.setPart(part, channel: 2, multiset: 3)
        #expect(expected == (try dump("program-chan3")))
        #expect(expected.encoded() == (try loadWavestation("exp/write-program-chan3-3-62.syx")))
    }
}

struct ModeTests {
    private func mode(_ name: String) throws -> WavestationMode? {
        try SystemSetupDump(parsing: loadWavestation(name)).mode
    }

    /// Captured 2026-10-31: the same request with the SR in Multi mode, then in Performance mode.
    @Test func systemSetupReportsTheMode() throws {
        #expect(try mode("raw-20261031-095238-1-1-51.syx") == .multi)
        #expect(try mode("raw-20261031-095251-1-1-51.syx") == .performance)
        #expect(try mode("system-setup-1-51.syx") == .multi) // the first capture, taken in Multi mode
    }

    @Test func onlyTheBasicSystemSetupCarriesIt() throws {
        #expect(try mode("raw-20261031-095251-1-2-5C.syx") == nil)
        #expect(try mode("raw-20261031-095251-1-3-61.syx") == nil)
    }

    @Test func otherValuesAreKeptNotGuessed() {
        #expect(WavestationMode(midiMode: 7) == .other(7))
    }
}

struct DumpWriteTests {
    /// 2026-10-31: a `62` sent alone with one byte of Multiset 31 changed was accepted (`23`) and the re-read differed
    /// in that byte only. The byte was channel 1's *program* (38 to 100), not its level as first thought: the second
    /// half of the dump starts one byte later than 16 x 86. Patching the baseline must give the re-read exactly.
    @Test func patchingTheBaselineReproducesWhatTheSRStoredAfterADumpWrite() throws {
        var dump = try MultiModeDump(parsing: loadWavestation("exp/dw-baseline-3-62.syx"))
        var part = try dump.multiset(31).parts[0]
        #expect(part.program == 38)
        part.program = 100
        try dump.setPart(part, channel: 0, multiset: 31)
        #expect(dump.encoded() == (try loadWavestation("exp/dw-test2-3-62.syx")))
    }

    @Test func anUnchangedWriteLeavesTheDumpIdentical() throws {
        #expect(try loadWavestation("exp/dw-test1-3-62.syx") == loadWavestation("exp/dw-baseline-3-62.syx"))
        #expect(try loadWavestation("exp/dw-restored-3-62.syx") == loadWavestation("exp/dw-baseline-3-62.syx"))
    }
}
