// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Korg01WProtocol
import Testing
@testable import SynthEngine

/// Choosing an effect type loads its starting parameters, and a named parameter edits only its own bytes.
@MainActor
struct EffectParameterModelTests {
    private func makeModel() -> SynthModel {
        SynthModel(defaults: UserDefaults(suiteName: "EffectParameterModelTests-\(UUID().uuidString)")!)
    }

    @Test func choosingATypeLoadsItsStartingParameters() {
        let model = makeModel()
        model.setEffectType(slot: 1, 1)
        #expect(model.effects.type1 == 1)
        #expect(model.effects.parameters1 == EffectParameterCatalog.defaultBytes(forType: 1))
        #expect(model.effects.parameters1[0] == 0x2F) // Hall's reverb time
        #expect(model.effects.parameters2 == [UInt8](repeating: 0, count: 8)) // slot 2 untouched

        model.setEffectType(slot: 2, 43)
        #expect(model.effects.parameters2[6] == 0b100) // Delay / Flanger's fixed wave shape byte
    }

    @Test func choosingTheSameTypeAgainKeepsEditedParameters() throws {
        let model = makeModel()
        model.setEffectType(slot: 1, 1)
        let damp = try #require(EffectParameterCatalog.layout(forType: 1)?.parameters.first { $0.name == "High Damp" })
        model.setEffectParameter(slot: 1, parameter: damp, value: 77)
        model.setEffectType(slot: 1, 1)
        #expect(damp.value(in: model.effects.parameters1) == 77)
    }

    @Test func switchingToOffClearsTheParameters() {
        let model = makeModel()
        model.setEffectType(slot: 1, 1)
        model.setEffectType(slot: 1, 0)
        #expect(model.effects.type1 == 0)
        #expect(model.effects.parameters1 == [UInt8](repeating: 0, count: 8))
    }

    @Test func aNamedParameterChangesOnlyItsOwnBytes() throws {
        let model = makeModel()
        model.setEffectType(slot: 1, 13) // Stereo Delay
        let before = model.effects.parameters1
        let delayL = try #require(EffectParameterCatalog.layout(forType: 13)?.parameters.first { $0.name == "Delay Time L" })
        model.setEffectParameter(slot: 1, parameter: delayL, value: 500)
        #expect(Array(model.effects.parameters1[0 ... 1]) == [0xF4, 0x01])
        #expect(Array(model.effects.parameters1[2...]) == Array(before[2...]))
        #expect(model.effects.parameters2 == [UInt8](repeating: 0, count: 8))
    }

    @Test func theParametersSurviveEncodingIntoTheSong() throws {
        let model = makeModel()
        model.setEffectType(slot: 1, 1)
        let reverb = try #require(EffectParameterCatalog.layout(forType: 1)?.parameters.first { $0.name == "Reverb Time" })
        model.setEffectParameter(slot: 1, parameter: reverb, value: 0x61)
        var dump = try SequenceDump(parsing: loadFixtureBytes("song-dump.syx"))
        try dump.setEffects(model.effects, song: 0)
        #expect(try #require(dump.song(0)).effects.parameters1[0] == 0x61)
    }

    @Test func aTypeChangeCanBeUndone() {
        let model = makeModel()
        let manager = UndoManager()
        manager.groupsByEvent = false
        model.undoManager = manager
        manager.beginUndoGrouping()
        model.setEffectType(slot: 1, 1)
        manager.endUndoGrouping()
        #expect(model.effects.parameters1[0] == 0x2F)
        manager.undo()
        #expect(model.effects.type1 == 0 && model.effects.parameters1 == [UInt8](repeating: 0, count: 8))
    }

    @Test func switchingAnEffectOnStartsItAtAModerateBalance() {
        let model = makeModel()
        #expect(model.effects.balance == [0, 0, 0, 0])
        model.setEffectType(slot: 1, 1)
        #expect(model.effects.balance == [EffectSettings.startingBalance, EffectSettings.startingBalance, 0, 0])
        model.setEffectType(slot: 2, 19)
        #expect(model.effects.balance == Array(repeating: EffectSettings.startingBalance, count: 4))
    }

    @Test func anExistingBalanceIsNeverOverwritten() {
        let model = makeModel()
        model.setEffectBalance(index: 0, 100) // the user already chose a balance for effect 1
        model.setEffectType(slot: 1, 1)
        #expect(model.effects.balance[0] == 100 && model.effects.balance[1] == 0)

        model.setEffectBalance(index: 2, 55)
        model.setEffectBalance(index: 3, 55)
        model.setEffectType(slot: 2, 19)
        #expect(model.effects.balance[2] == 55 && model.effects.balance[3] == 55)
    }

    @Test func changingBetweenTwoTypesKeepsTheBalance() {
        let model = makeModel()
        model.setEffectType(slot: 1, 1)
        model.setEffectBalance(index: 0, 12)
        model.setEffectBalance(index: 1, 12)
        model.setEffectType(slot: 1, 19) // from one effect to another, not from off
        #expect(Array(model.effects.balance[0 ... 1]) == [12, 12])
        model.setEffectType(slot: 1, 0)
        #expect(Array(model.effects.balance[0 ... 1]) == [12, 12]) // turning it off leaves the balance alone
    }
}
