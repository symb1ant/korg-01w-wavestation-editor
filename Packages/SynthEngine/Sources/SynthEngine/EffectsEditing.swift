// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Korg01WProtocol

/// Anything that holds a pair of effect processors the Effects units can edit: the song's setup (`SynthModel`), or the
/// effect block of the program or combination being edited (`ProgramEditor`, `CombinationEditor`). The three share one
/// 29-byte layout (manual *15), so the same units and routing panel serve all of them.
@MainActor
public protocol EffectsEditing: AnyObject {
    var effects: EffectSettings { get }
    /// What the synth was last seen to hold, to show whether the effects differ from it.
    var storedEffects: EffectSettings? { get }
    /// What the FX-send switch does (song tracks only); empty where there is no such switch.
    var fxSendOffNote: String { get }
    func editEffects(_ name: String, coalescing key: String?, _ change: (inout EffectSettings) -> Void)
}

extension EffectsEditing {
    func editEffects(_ name: String, _ change: (inout EffectSettings) -> Void) { editEffects(name, coalescing: nil, change) }

    static func clampValue(_ value: Int, _ low: Int, _ high: Int) -> Int { min(max(value, low), high) }

    /// `slot` is 1 or 2. 0 is off, 1–47 are the types in `EffectCatalog`.
    /// Choosing a different type also loads that type's starting parameters, because the eight
    /// parameter bytes mean something different for each type (`EffectParameterCatalog`; the
    /// defaults are placeholders until captured from the synth, **unverified**). Switching an effect
    /// on from off also gives it a moderate balance (`EffectSettings.startingBalance`) if both of
    /// its sides are still at 0, which would be silent.
    public func setEffectType(slot: Int, _ type: Int) {
        let type = Self.clampValue(type, 0, 47)
        let wasOff = (slot == 1 ? effects.type1 : effects.type2) == 0
        guard type != (slot == 1 ? effects.type1 : effects.type2) else { return }
        let defaults = EffectParameterCatalog.defaultBytes(forType: type)
        let sides = slot == 1 ? [0, 1] : [2, 3] // the effect's left and right balance
        editEffects("Change Effect \(slot) Type") { fx in
            if slot == 1 { fx.type1 = type; fx.parameters1 = defaults } else { fx.type2 = type; fx.parameters2 = defaults }
            if wasOff, type != 0, sides.allSatisfy({ fx.balance[$0] == 0 }) {
                for side in sides { fx.balance[side] = EffectSettings.startingBalance }
            }
        }
    }

    /// Sets one named parameter of the effect's current type (`EffectParameterCatalog`), in the
    /// parameter's own terms: the stored number, a signed number, or the 16-bit delay time.
    public func setEffectParameter(slot: Int, parameter: EffectParameter, value: Int) {
        editEffects("Change Effect \(slot) Parameter", coalescing: "fx\(slot)-p\(parameter.offset)") {
            if slot == 1 { parameter.encode(value, into: &$0.parameters1) } else { parameter.encode(value, into: &$0.parameters2) }
        }
    }

    /// `index` is 0–7; the raw byte meaning depends on the effect type (manual p. 208, unverified).
    public func setEffectParameter(slot: Int, index: Int, _ value: Int) {
        guard (0 ..< 8).contains(index) else { return }
        let byte = UInt8(Self.clampValue(value, 0, 255))
        editEffects("Change Effect \(slot) Parameter", coalescing: "fx\(slot)-p\(index)") {
            if slot == 1 { $0.parameters1[index] = byte } else { $0.parameters2[index] = byte }
        }
    }

    /// `index` 0–3 is effect 1 L, 1 R, effect 2 L, 2 R; 0–100 each.
    public func setEffectBalance(index: Int, _ value: Int) {
        guard (0 ..< 4).contains(index) else { return }
        editEffects("Change Effect Balance", coalescing: "fx-balance\(index)") { $0.balance[index] = Self.clampValue(value, 0, 100) }
    }

    public func setEffectPlacement(_ placement: EffectPlacement) {
        editEffects("Change Effect Placement") { $0.placement = placement }
    }

    /// `bit` 0–3 is effect 1 L, 1 R, effect 2 L, 2 R.
    public func setEffectOutput(bit: Int, on: Bool) {
        guard (0 ..< 4).contains(bit) else { return }
        editEffects("Change Effect Outputs") { $0.setOutput(bit, on: on) }
    }

    public func setEffectModulation(slot: Int, source: Int, amount: Int) {
        let source = Self.clampValue(source, 0, 13), amount = Self.clampValue(amount, -15, 15)
        editEffects("Change Effect \(slot) Modulation", coalescing: "fx\(slot)-mod") {
            if slot == 1 { $0.modulationSource1 = source; $0.modulationAmount1 = amount }
            else { $0.modulationSource2 = source; $0.modulationAmount2 = amount }
        }
    }
}
