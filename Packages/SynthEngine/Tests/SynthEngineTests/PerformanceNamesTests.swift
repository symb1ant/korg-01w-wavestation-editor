// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Testing
@testable import SynthEngine

struct PerformanceNamesTests {
    @Test func theNamesCoverTheSoundsMultiset15Plays() {
        // Multiset 15's channel 1 is bank 2, program 4; channel 3 is bank 2, program 26.
        #expect(PerformanceNames.name(bank: 2, program: 4) == "Mini Lead")
        #expect(PerformanceNames.name(bank: 2, program: 26) == "Tine Piano")
        #expect(PerformanceNames.name(bank: 8, program: 10) == "Joystick Jam #2")
    }

    @Test func theRAMBanksAreIncludedBecauseTheyComeFilledWithFactorySounds() {
        #expect(PerformanceNames.name(bank: 0, program: 0) == "Ski Jam") // RAM1
        #expect(PerformanceNames.name(bank: 1, program: 0) == "Pharoah's Jig") // RAM2
        #expect(PerformanceNames.name(bank: 4, program: 2) == "Wow Clavi") // RAM3
    }

    @Test func theCardSlotAndOutOfRangeProgramsHaveNoName() {
        #expect(PerformanceNames.names(bank: 3) == nil)
        #expect(PerformanceNames.name(bank: 3, program: 0) == nil)
        #expect(PerformanceNames.name(bank: 2, program: 50) == nil)
        #expect(PerformanceNames.name(bank: 2, program: -1) == nil)
        #expect(PerformanceNames.name(bank: 12, program: 0) == nil)
    }

    @Test func everyBankTheAppOffersHasFiftyNames() {
        for bank in WavestationBanks.displayOrder {
            let names = PerformanceNames.names(bank: bank)
            #expect(names?.count == 50, "bank \(bank)")
            #expect(names?.allSatisfy { !$0.isEmpty } == true, "bank \(bank)")
        }
    }
}

struct WavestationBanksTests {
    private func bytes(_ bank: Int, _ program: Int, channel: Int = 0) -> [[UInt8]] {
        WavestationBanks.selection(bank: bank, program: program, channel: channel).map(\.bytes)
    }

    /// The ten pairs checked on the SR's PERFORM screen (2026-11-01): each (Bank Select LSB, Program Change) landed on the
    /// bank and performance written beside it.
    @Test func theBankSelectAndProgramChangeThatWereCheckedOnTheSR() {
        #expect(bytes(0, 0).last == [0xC0, 0]) // RAM1:0
        #expect(bytes(0, 5).last == [0xC0, 5]) // RAM1:5
        #expect(bytes(1, 0).last == [0xC0, 50]) // RAM2:0
        #expect(bytes(1, 49).last == [0xC0, 99]) // RAM2:49
        #expect(bytes(2, 4) == [[0xB0, 0, 0], [0xB0, 32, 1], [0xC0, 4]]) // ROM11:4 "Mini Lead"
        #expect(bytes(4, 2) == [[0xB0, 0, 0], [0xB0, 32, 2], [0xC0, 2]]) // RAM3:2
        #expect(bytes(5, 2) == [[0xB0, 0, 0], [0xB0, 32, 2], [0xC0, 52]]) // ROM4:2
        #expect(bytes(7, 10) == [[0xB0, 0, 0], [0xB0, 32, 3], [0xC0, 60]]) // ROM6:10
        #expect(bytes(10, 0) == [[0xB0, 0, 0], [0xB0, 32, 5], [0xC0, 0]]) // ROM9:0
        #expect(bytes(11, 0) == [[0xB0, 0, 0], [0xB0, 32, 5], [0xC0, 50]]) // ROM10:0
    }

    @Test func theChannelAndTheRangeAreRespected() {
        #expect(bytes(2, 4, channel: 9).first == [0xB9, 0, 0])
        #expect(bytes(0, 80).last == [0xC0, 49]) // past the bank's 50: the last one
        #expect(bytes(0, -3).last == [0xC0, 0])
    }

    @Test func theLabelsFollowTheBankOrder() {
        #expect(WavestationBanks.label(0) == "RAM1")
        #expect(WavestationBanks.label(2) == "ROM11")
        #expect(WavestationBanks.label(3) == "CARD")
        #expect(WavestationBanks.label(4) == "RAM3")
        #expect(WavestationBanks.label(11) == "ROM10")
        #expect(WavestationBanks.label(13) == "B13")
        #expect(WavestationBanks.labels.count == WavestationBanks.count)
    }
}

struct SoundMenuOrderTests {
    @Test func theMenuListsEveryBankButTheCardSlotOnceInTheOrderOfTheBankButton() {
        let labels = WavestationBanks.displayOrder.map(WavestationBanks.label)
        #expect(labels == ["RAM1", "RAM2", "RAM3", "ROM4", "ROM5", "ROM6", "ROM7", "ROM8", "ROM9", "ROM10", "ROM11"])
        #expect(Set(WavestationBanks.displayOrder) == Set(0 ..< WavestationBanks.count).subtracting([3]))
    }
}
