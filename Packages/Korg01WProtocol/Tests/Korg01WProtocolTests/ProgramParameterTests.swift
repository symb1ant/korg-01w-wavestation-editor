// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Testing
@testable import Korg01WProtocol

struct ProgramParameterCatalogTests {
    private func programs() throws -> [[UInt8]] {
        let dump = try ProgramDump(parsing: loadFixture("program-data.syx"))
        return (0 ..< 200).compactMap(dump.programBytes)
    }

    /// The transcription check: every field of every program on the real 01/W is a value the manual allows.
    @Test func everyFieldOfEveryRealProgramIsInRange() throws {
        var bad: [String] = []
        for (index, program) in try programs().enumerated() {
            for parameter in ProgramParameterCatalog.parameters where !parameter.isInRange(in: program) {
                bad.append("program \(index) \(parameter.section) \(parameter.name) (byte \(parameter.offset)) = \(parameter.value(in: program))")
            }
        }
        #expect(bad.isEmpty, Comment(rawValue: bad.prefix(10).joined(separator: "\n")))
    }

    @Test func reservedBytesAreZeroInRealPrograms() throws {
        for program in try programs() {
            #expect(program[142] == 0)
        }
    }

    @Test func fieldsStayInsideTheProgramAndTheirBitsNeverOverlap() {
        var used = [UInt8](repeating: 0, count: ProgramParameterCatalog.size)
        for parameter in ProgramParameterCatalog.parameters {
            #expect((10 ..< 143).contains(parameter.offset), "\(parameter.name)")
            #expect(used[parameter.offset] & parameter.mask == 0, "\(parameter.section) \(parameter.name) overlaps at byte \(parameter.offset)")
            used[parameter.offset] |= parameter.mask
        }
    }

    /// Every bit of bytes 10–141 belongs to a field, except the ones the manual leaves unused.
    @Test func everyByteFrom10To141IsAccountedFor() {
        var used = [UInt8](repeating: 0, count: ProgramParameterCatalog.size)
        for parameter in ProgramParameterCatalog.parameters { used[parameter.offset] |= parameter.mask }
        let unusedBits: [Int: UInt8] = [11: 0xFC, 29: 0x18, 41: 0x78, 92: 0x78, 82: 0x40, 133: 0x40, 89: 0xCC, 140: 0xCC]
        for offset in 10 ..< 142 {
            let expected = UInt8(0xFF) & ~(unusedBits[offset] ?? 0)
            #expect(used[offset] == expected, "byte \(offset): fields use \(String(used[offset], radix: 2)), expected \(String(expected, radix: 2))")
        }
    }

    @Test func oscillatorTwoRepeatsOscillatorOneAtPlus51() {
        for parameter in ProgramParameterCatalog.parameters where (40 ... 90).contains(parameter.offset) {
            let twin = ProgramParameterCatalog.parameters.first { $0.offset == parameter.offset + 51 && $0.mask == parameter.mask }
            #expect(twin?.kind == parameter.kind, "byte \(parameter.offset) \(parameter.name)")
        }
    }

    @Test func decodeAndEncodeKeepOtherBits() {
        var program = [UInt8](repeating: 0, count: 172)
        program[29] = 0b1110_0011 // key sync, both enables, waveform Down Saw + 1
        let waveform = ProgramParameterCatalog.parameter(offset: 29, mask: 0x07)!
        #expect(waveform.value(in: program) == 3)
        waveform.encode(1, into: &program)
        #expect(program[29] == 0b1110_0001)
        waveform.encode(99, into: &program) // clamped to the last choice, Random = 4
        #expect(program[29] == 0b1110_0100)

        let cutoffKeyTrack = ProgramParameterCatalog.parameter(offset: 52)!
        cutoffKeyTrack.encode(-99, into: &program)
        #expect(program[52] == 0x9D && cutoffKeyTrack.value(in: program) == -99)
        cutoffKeyTrack.encode(500, into: &program)
        #expect(program[52] == 0x63)

        let interval = ProgramParameterCatalog.parameter(offset: 18)!
        interval.encode(-12, into: &program)
        #expect(program[18] == 0xF4 && interval.value(in: program) == -12)

        let octave = ProgramParameterCatalog.parameter(offset: 14)!
        octave.encode(-2, into: &program)
        #expect(program[14] == 0xFE && octave.displayText(-2) == "32'" && octave.displayText(1) == "4'")
    }

    @Test func aFieldInTheLowNibbleDoesNotDisturbTheHighNibble() {
        var program = [UInt8](repeating: 0, count: 172)
        program[78] = 0b1010_0101
        let polarity = ProgramParameterCatalog.parameters.first { $0.offset == 78 && $0.mask == 0x10 }!
        #expect(polarity.value(in: program) == 0)
        polarity.encode(1, into: &program)
        #expect(program[78] == 0b1011_0101)
    }

    @Test func realProgramReadsAsExpected() throws {
        // A00 "Ephemerals": the edit-buffer capture is the same program.
        let program = try ProgramParameterDump(parsing: loadFixture("program-edit-buffer.syx")).data
        let mode = ProgramParameterCatalog.parameter(offset: 10)!
        #expect(program.count == 172 && mode.range == 0 ... 2)
        for parameter in ProgramParameterCatalog.parameters {
            #expect(parameter.isInRange(in: program), "\(parameter.name)")
        }
    }

    @Test func displayText() {
        let pan = ProgramParameterCatalog.parameter(offset: 90)!
        #expect([0, 5, 10, 11, 12, 13, 14].map(pan.displayText) == ["10:00", "05:05", "00:10", "C", "C+D", "D", "All"])
        let multisound = ProgramParameterCatalog.parameter(offset: 12)!
        #expect(multisound.range == 0 ... 254 && multisound.displayText(0) == "A. Piano" && multisound.displayText(254) == "Sine")
        #expect(ProgramParameter.noteName(0) == "C-1" && ProgramParameter.noteName(60) == "C4" && ProgramParameter.noteName(127) == "G9")
        #expect(ProgramParameterCatalog.parameter(offset: 53)!.displayText(99) == "99")
        #expect(ProgramParameterCatalog.parameter(offset: 56)!.displayText(5) == "+5")
    }
}

struct ParameterAddressTests {
    @Test func addressesAreInRangeAndNoCellIsUsedTwice() {
        var seen: [ParameterAddress: Int] = [:]
        for parameter in ProgramParameterCatalog.parameters {
            guard let address = ProgramParameterCatalog.address(of: parameter) else { continue }
            #expect(address.page <= 8 && address.stage <= 5 && address.position <= 7, "\(parameter.name)")
            if let other = seen[address] { Issue.record("byte \(parameter.offset) and byte \(other) share \(address)") }
            seen[address] = parameter.offset
        }
        #expect(seen.count > 90)
    }

    @Test func bitFieldsHaveNoAddress() {
        for parameter in ProgramParameterCatalog.parameters where parameter.mask != 0xFF {
            #expect(ProgramParameterCatalog.address(of: parameter) == nil)
        }
    }

    @Test func aFewAddressesAreReadFromTheManual() {
        func address(_ offset: Int) -> ParameterAddress? { ProgramParameterCatalog.parameter(offset: offset).flatMap(ProgramParameterCatalog.address(of:)) }
        #expect(address(50) == ParameterAddress(page: 2, stage: 0, position: 0)) // VDF 1 cutoff
        #expect(address(101) == ParameterAddress(page: 3, stage: 0, position: 0)) // VDF 2 cutoff
        #expect(address(64) == ParameterAddress(page: 2, stage: 5, position: 7)) // VDF 1 EG release level
        #expect(address(77) == ParameterAddress(page: 4, stage: 5, position: 6)) // VDA 1 EG release time
        #expect(address(128) == ParameterAddress(page: 5, stage: 5, position: 6)) // VDA 2 EG release time
        #expect(address(28) == ParameterAddress(page: 0, stage: 5, position: 6)) // pitch EG level velocity sense
        #expect(address(27) == ParameterAddress(page: 0, stage: 5, position: 7)) // pitch EG time velocity sense
    }
}

struct ParameterChangeTests {
    @Test func positiveValueIsTwoSevenBitBytesLowFirst() {
        let message = ParameterChange(page: 2, stage: 0, position: 0, value: 99).encoded(globalChannel: 0)
        #expect(message == [0xF0, 0x42, 0x30, 0x2B, 0x41, 2, 0, 0, 0x63, 0x00, 0xF7])
        #expect(ParameterChange(page: 0, stage: 0, position: 0, value: 255).encoded(globalChannel: 3)[8 ... 9] == [0x7F, 0x01])
    }

    @Test func negativeValuesAreFourteenBitTwoComplement() {
        let minusOne = ParameterChange(page: 0, stage: 0, position: 0, value: -1).encoded(globalChannel: 0)
        #expect(minusOne[8 ... 9] == [0x7F, 0x7F])
        let minus99 = ParameterChange(page: 0, stage: 0, position: 0, value: -99).encoded(globalChannel: 0)
        #expect(minus99[8 ... 9] == [0x1D, 0x7F])
    }

    @Test func roundTripsEveryValueTheSynthTakes() throws {
        for value in -99 ... 255 {
            let message = ParameterChange(page: 6, stage: 3, position: 7, value: value).encoded(globalChannel: 5)
            #expect(message.dropFirst().dropLast().allSatisfy { $0 < 0x80 })
            #expect(try ParameterChange(parsing: message) == ParameterChange(page: 6, stage: 3, position: 7, value: value))
        }
    }

    @Test func badMessagesAreRefused() {
        #expect(throws: SysExError.tooShort) { try ParameterChange(parsing: [0xF0, 0xF7]) }
        #expect(throws: SysExError.wrongFunction(0x40)) { try ParameterChange(parsing: [0xF0, 0x42, 0x30, 0x2B, 0x40, 0, 0, 0, 0, 0, 0xF7]) }
    }
}

struct SoundNameTests {
    @Test func countsAndSpotChecksFromTheManualsLastPage() {
        #expect(WaveShapingNames.all.count == 60 && DrumSoundNames.all.count == 119)
        #expect(WaveShapingNames.all[0] == "Sine" && WaveShapingNames.all[59] == "Wurly" && WaveShapingNames.all[34] == "Experiment")
        #expect(DrumSoundNames.all[0] == "Fat Kick" && DrumSoundNames.all[118] == "Metronome2" && DrumSoundNames.all[63] == "WoodBlockH")
        #expect(DrumSoundNames.all[100] == "Thing" && DrumSoundNames.all[57] == "OpenTriang")
        #expect(Set(WaveShapingNames.all).count == 60 && Set(DrumSoundNames.all).count == 119)
        #expect(DrumSoundNames.all.allSatisfy { $0.count <= 10 } && WaveShapingNames.all.allSatisfy { $0.count <= 10 })
    }

    @Test func theWaveShapingTableShowsItsName() {
        let table = ProgramParameterCatalog.parameter(offset: 82, mask: 0x3F)!
        #expect(table.range == 0 ... 63 && table.displayText(0) == "Sine" && table.displayText(59) == "Wurly" && table.displayText(63) == "Off (63)")
    }
}

struct MultisoundNameTests {
    @Test func theListHas255NamesFromAPianoToSine() {
        #expect(MultisoundNames.all.count == 255 && MultisoundNames.all.first == "A. Piano" && MultisoundNames.all.last == "Sine")
        #expect(MultisoundNames.all.allSatisfy { !$0.isEmpty && $0 == $0.trimmingCharacters(in: .whitespaces) })
    }

    /// The numbering check: programs whose names say what the waveform is use the matching multisound number directly.
    @Test func realProgramsUseTheMatchingMultisound() throws {
        let dump = try ProgramDump(parsing: loadFixture("program-data.syx"))
        let oscillator1 = ProgramParameterCatalog.parameter(offset: 12)!
        for (slot, expected) in [(13, "Alto Sax"), (57, "Harp"), (61, "Clav"), (75, "Log Drum"), (87, "Air Vox"), (70, "Alia Bass"), (1, "A. Piano")] {
            let program = try #require(dump.programBytes(slot))
            #expect(oscillator1.displayText(oscillator1.value(in: program)) == expected, "A\(slot) \(dump.name(slot) ?? "")")
        }
    }
}
