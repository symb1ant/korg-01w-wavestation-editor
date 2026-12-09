// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Testing
@testable import Korg01WProtocol

struct CombinationParameterTests {
    private func fixture(_ name: String) throws -> [UInt8] {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 5 { url.deleteLastPathComponent() }
        return try readFixture(url.appendingPathComponent("Fixtures/\(name)"))
    }

    @Test func everyFieldOfEveryRealCombinationIsInRange() throws {
        let all = try AllCombinationsDump(parsing: try fixture("all-combinations.syx"))
        for index in 0 ..< 200 {
            let bytes = try #require(all.combinationBytes(index))
            for timbre in 0 ..< 8 {
                for field in CombinationParameterCatalog.timbre(timbre) {
                    #expect(field.isInRange(in: bytes), "combination \(index) timbre \(timbre + 1) \(field.name) = \(field.value(in: bytes))")
                }
            }
        }
    }

    @Test func timbresReadFromTheEditBufferCapture() throws {
        let dump = try CombinationDump(parsing: try fixture("combination-edit-buffer.syx"))
        #expect(dump.name == "DawnOfTime")
        let bytes = dump.data
        let first = CombinationParameterCatalog.field(.program, timbre: 0)
        #expect(first.value(in: bytes) == 88)
        #expect(first.displayText(88) == "A88")
        #expect(CombinationParameterCatalog.field(.detune, timbre: 0).value(in: bytes) == -3)
        #expect(CombinationParameterCatalog.field(.status, timbre: 5).value(in: bytes) == 1)
        #expect(CombinationParameterCatalog.field(.status, timbre: 0).value(in: bytes) == 0)
    }

    @Test func fieldsDoNotOverlapAndStayInsideTheirTimbre() {
        for n in 0 ..< 8 {
            for field in CombinationParameterCatalog.timbre(n) {
                #expect(field.offset >= 40 + 11 * n && field.offset < 51 + 11 * n)
            }
        }
    }

    @Test func encodeKeepsOtherBits() throws {
        var bytes = try CombinationDump(parsing: try fixture("combination-edit-buffer.syx")).data
        let status = CombinationParameterCatalog.field(.status, timbre: 0)
        let channel = CombinationParameterCatalog.field(.channel, timbre: 0)
        channel.encode(5, into: &bytes)
        status.encode(1, into: &bytes)
        #expect(channel.value(in: bytes) == 5)
        #expect(status.value(in: bytes) == 1)
        #expect(bytes[50] == 0x15)
    }
}

struct VoiceEffectBlockTests {
    private func fixture(_ name: String) throws -> [UInt8] {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 5 { url.deleteLastPathComponent() }
        return try readFixture(url.appendingPathComponent("Fixtures/\(name)"))
    }

    @Test func everyRealProgramsEffectBlockDecodesAndEncodesToTheSameBytes() throws {
        let dump = try ProgramDump(parsing: try fixture("program-data.syx"))
        for index in 0 ..< 200 {
            let bytes = try #require(dump.programBytes(index))
            let block = Array(bytes[ProgramParameterCatalog.effectRange])
            #expect(try EffectSettings(decoding: block).encoded() == block, "program \(index)")
        }
    }

    @Test func everyRealCombinationsEffectBlockDecodesAndEncodesToTheSameBytes() throws {
        let all = try AllCombinationsDump(parsing: try fixture("all-combinations.syx"))
        for index in 0 ..< 200 {
            let bytes = try #require(all.combinationBytes(index))
            let block = Array(bytes[CombinationParameterCatalog.effectRange])
            #expect(try EffectSettings(decoding: block).encoded() == block, "combination \(index)")
        }
    }
}
