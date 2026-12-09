// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Testing
@testable import WavestationProtocol

/// Every Wavestation capture in the repo, parsed and encoded again.
struct FixtureTests {
    @Test func everyDataMessageInEveryCaptureRepacksByteForByte() throws {
        var checked = 0
        for url in allWavestationFixtures() {
            let bytes = [UInt8](try Data(contentsOf: url))
            for message in WavestationMessage.split(bytes) {
                guard message.count > 4, WavestationMessage.dataFunctions.contains(message[4]) else { continue }
                let parsed = try WavestationMessage(parsing: message)
                #expect(parsed.encoded() == message, "\(url.lastPathComponent)")
                checked += 1
            }
        }
        // With the experiment captures (kept out of the public repository) the folder holds well over a hundred
        // dumps; without them, at least the public captures. A lower count means the fixtures were not found.
        #expect(checked > (hasExperimentCaptures() ? 150 : 0), "only \(checked) messages found")
    }

    @Test func everyTypedDumpRepacksByteForByte() throws {
        var multi = 0, system = 0, performances = 0
        for url in allWavestationFixtures() {
            for message in WavestationMessage.split([UInt8](try Data(contentsOf: url))) {
                guard message.count > 4 else { continue }
                switch message[4] {
                case 0x55, 0x5E, 0x62:
                    #expect(try MultiModeDump(parsing: message).encoded() == message, "\(url.lastPathComponent)")
                    multi += 1
                case 0x51, 0x5C, 0x61:
                    #expect(try SystemSetupDump(parsing: message).encoded() == message, "\(url.lastPathComponent)")
                    system += 1
                case 0x4D:
                    #expect(try PerformanceBank(parsing: message).encoded() == message, "\(url.lastPathComponent)")
                    performances += 1
                default: break
                }
            }
        }
        let full = hasExperimentCaptures()
        #expect(multi > (full ? 100 : 2) && system >= 3 && performances >= (full ? 1 : 0), "\(multi) \(system) \(performances)")
    }

    @Test func theTwoIdenticalRequestsGaveIdenticalDumps() throws {
        for part in ["1-55", "2-5E", "3-62"] {
            #expect(try loadWavestation("run1-\(part).syx") == loadWavestation("run2-\(part).syx"))
        }
    }

    @Test func fiveEAndFiftyFiveCarryTheSameDataInThisCapture() throws {
        let a = try MultiModeDump(parsing: loadWavestation("run1-1-55.syx"))
        let b = try MultiModeDump(parsing: loadWavestation("run1-2-5E.syx"))
        #expect(a.kind == .basic && b.kind == .expanded)
        #expect(a.data == b.data)
    }

    @Test func theCaptureSizesMatchTheManual() throws {
        #expect(try loadWavestation("run1-1-55.syx").count == 2761)
        #expect(try loadWavestation("run1-3-62.syx").count == 7563)
        #expect(try MultiModeDump(parsing: loadWavestation("run1-3-62.syx")).data.count == 3778)
    }
}

struct DecodeTests {
    @Test func multisetOneAndSeventeenDecodeAsOnTheCapture() throws {
        let dump = try MultiModeDump(parsing: loadWavestation("run1-3-62.syx"))
        let first = try dump.multiset(0)
        #expect(first.fxControlChannel == 0)
        #expect(first.effectsBlock.count == 21)
        #expect(first.parts.map(\.program).prefix(4) == [4, 6, 26, 13])
        #expect(first.parts.allSatisfy { $0.enable == 1 && $0.bank == 2 && $0.level == 127 })

        let seventeenth = try dump.multiset(16)
        // The second half of the `62` starts one byte after 16 × 86 (a spare byte sits between the halves), so
        // its parts read as sensibly as the first half's. Read from the wrong place they showed enable 127.
        #expect(seventeenth.parts[0] == ChannelPart(enable: 1, bank: 10, program: 36, level: 127))
        #expect(seventeenth.parts[1] == ChannelPart(enable: 1, bank: 5, program: 5, level: 127))
        for index in 0 ..< 32 {
            let parts = try dump.multiset(index).parts
            #expect(parts.allSatisfy { $0.enable <= 1 && $0.level <= 127 }, "Multiset \(index): enable is only ever 0 or 1")
        }
        #expect(try dump.name(0)?.hasPrefix("Multiset") == true)
        #expect(try dump.outputs(0) == [UInt8](repeating: 0, count: 16))
    }

    @Test func theBasicDumpHasNoNamesOrOutputs() throws {
        let dump = try MultiModeDump(parsing: loadWavestation("run1-1-55.syx"))
        #expect(try dump.name(0) == nil && dump.outputs(0) == nil)
        #expect(throws: WavestationError.badIndex) { try dump.multiset(16) }
    }

    @Test func systemSetupNamesItsFirstFields() throws {
        let setup = try SystemSetupDump(parsing: loadWavestation("system-setup-1-51.syx"))
        #expect(setup.currentMultiset == 2)
        #expect(setup.masterTune == 0)
        #expect(try SystemSetupDump(parsing: loadWavestation("system-setup-2-5C.syx")).currentMultiset == nil)
        #expect(try SystemSetupDump(parsing: loadWavestation("system-setup-3-61.syx")).data.count == 9)
    }

    @Test func performanceBankReadsNames() throws {
        let bank = try PerformanceBank(parsing: loadWavestation("all-performances-bank0-1-4D.syx"))
        #expect(bank.bank == 0)
        #expect(try bank.name(0).hasPrefix("Ski Jam") && bank.name(1).hasPrefix("Entropy") && bank.name(2).hasPrefix("Pinger"))
        #expect(throws: WavestationError.badIndex) { try bank.name(50) }
    }

    @Test func aDumpOfTheWrongSizeOrKindIsRefused() throws {
        let short = WavestationMessage(channel: 1, function: 0x62, data: [0, 0])
        #expect(throws: WavestationError.wrongSize(expected: 3778, found: 2)) { try MultiModeDump(short) }
        #expect(throws: WavestationError.wrongFunction(0x51)) { try MultiModeDump(parsing: loadWavestation("system-setup-1-51.syx")) }
    }
}

struct PerformanceNameTests {
    private func bank(_ n: Int) throws -> PerformanceBank {
        try PerformanceBank(parsing: loadWavestation("all-performances-bank\(n)-1-4D.syx"))
    }

    /// Captured 2026-10-31, banks 0 to 11 except 3 (the card slot, empty: it did not answer). Each carries its own
    /// bank number, and its checksum covers the nibble data only.
    @Test func everyCapturedBankParsesAndKnowsItsNumber() throws {
        for n in [0, 1, 2, 4, 5, 6, 7, 8, 9, 10, 11] {
            let parsed = try bank(n)
            #expect(Int(parsed.bank) == n)
            #expect(parsed.encoded() == (try loadWavestation("all-performances-bank\(n)-1-4D.syx")))
        }
    }

    /// The bank and program a Multiset part stores are an index into these banks: Multiset 15's channel 1 is bank 2,
    /// program 4, and the SR's own screen showed a sensible name for it (the stored values are not an offset or a
    /// different numbering).
    @Test func aMultisetPartsStoredBankAndProgramNameASound() throws {
        let dump = try MultiModeDump(parsing: loadWavestation("exp/dw-baseline-3-62.syx"))
        let part = try dump.multiset(15).parts[0]
        #expect(part.bank == 2 && part.program == 4)
        #expect(try bank(Int(part.bank)).name(Int(part.program)) == "Mini Lead")

        let scratch = try dump.multiset(31).parts
        #expect(try bank(Int(scratch[0].bank)).name(Int(scratch[0].program)) == "Syn Vox")
        #expect(try bank(Int(scratch[1].bank)).name(Int(scratch[1].program)) == "Joystick Jam #2")
    }

    @Test func aSpaceStoredAs7FReadsAsASpace() throws {
        #expect(try bank(2).name(0) == "The Wave Song")
    }
}
