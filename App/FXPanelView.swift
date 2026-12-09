// SPDX-License-Identifier: GPL-3.0-or-later
import Korg01WProtocol
import SwiftUI
import SynthEngine

// MARK: - Pure helpers (tested)

/// The sync light of one effect unit: its type, parameters, modulation and left/right balance against
/// what the synth was last seen to hold.
enum EffectSlotSummary {
    static func state(slot: Int, effects: EffectSettings, stored: EffectSettings?) -> FieldState {
        guard let stored else { return .unknown }
        func fields(_ e: EffectSettings) -> [AnyHashable] {
            slot == 1
                ? [e.type1, e.parameters1, e.modulationSource1, e.modulationAmount1, e.balance[0], e.balance[1]]
                : [e.type2, e.parameters2, e.modulationSource2, e.modulationAmount2, e.balance[2], e.balance[3]]
        }
        return fields(effects) == fields(stored) ? .synced : .live
    }
}

/// The signal-path diagram of the routing panel: what feeds what for each placement, from the owner's
/// manual (pp. 49–50). Only Serial is drawn in the design mockup; Parallel and Parallel 2 are derived
/// from the manual and **unverified** on the synth.
enum RoutingDiagram {
    struct Node: Equatable {
        enum Style: Equatable {
            /// An input bus or an output.
            case plain
            /// An effect that is on.
            case effect
            /// An effect that is off.
            case effectOff
            /// A bus that goes round an effect (dashed).
            case skip
        }
        var text: String
        var style: Style
    }

    static func rows(placement: EffectPlacement, type1: Int, type2: Int) -> [[Node]] {
        func effect(_ number: Int, _ type: Int) -> Node {
            let name = type == 0 ? "OFF" : EffectCatalog.name(for: type).uppercased()
            return Node(text: "EFFECT \(number) · \(name)", style: type == 0 ? .effectOff : .effect)
        }
        let ab = Node(text: "BUS A·B", style: .plain), cd = Node(text: "BUS C·D", style: .plain)
        let out12 = Node(text: "OUT 1/L · 2/R", style: .plain), out34 = Node(text: "OUT 3 · 4", style: .plain)
        switch placement {
        case .serial:
            return [[ab, effect(1, type1), effect(2, type2), out12],
                    [cd, Node(text: "SKIPS EFFECT 1", style: .skip), out34]]
        case .parallel1:
            return [[ab, effect(1, type1), out12],
                    [cd, effect(2, type2), out34]]
        case .parallel2:
            return [[ab, effect(1, type1), out12],
                    [cd, effect(2, type2), Node(text: "INTO EFFECT 1", style: .skip)]]
        }
    }
}

// MARK: - The page

/// The song's two effect processors: each effect is a unit with
/// its type on an LCD and the type's named parameters as knobs, then a routing panel for placement,
/// outputs and balance. Everything here is written when the setup is sent; the synth has no live
/// message for it. Names, ranges and units come from the manual (`EffectParameterCatalog`) and are
/// **unverified** against the synth's panel; the raw bytes stay under "Raw Bytes".
struct FXPanelView: View {
    let model: SynthModel

    var body: some View {
        ScrollView {
            EffectsSection(source: model)
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
        }
    }
}

/// The two effect units and the routing panel for anything that can be edited as effects: the song (the Effects page), or the
/// program or combination being edited (a section of the Program and Combination pages).
struct EffectsSection: View {
    let source: any EffectsEditing

    var body: some View {
        VStack(spacing: 14) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 400), spacing: 14, alignment: .top)], alignment: .leading, spacing: 14) {
                EffectUnit(model: source, slot: 1)
                EffectUnit(model: source, slot: 2)
            }
            RoutingPanel(model: source)
        }
    }
}

extension View {
    /// A raised panel: `panel` colour with the lighter top edge.
    func consolePanel() -> some View {
        background(Theme.panel, in: RoundedRectangle(cornerRadius: Theme.Radius.panel))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.panel)
                    .stroke(LinearGradient(colors: [Theme.panelEdgeTop, Theme.panelEdge], startPoint: .top, endPoint: .bottom), lineWidth: 1)
            )
    }

    func panelTitle() -> some View {
        font(Theme.Fonts.condensed(14, .bold)).tracking(2.4).textCase(.uppercase).foregroundStyle(Theme.buttonText)
    }
}

/// One effect: title and light, type LCD with ◀ ▶, parameter knobs, modulation, and the raw bytes.
private struct EffectUnit: View {
    let model: any EffectsEditing
    let slot: Int

    @State private var showRawBytes = false

    private var type: Int { slot == 1 ? model.effects.type1 : model.effects.type2 }
    private var parameters: [UInt8] { slot == 1 ? model.effects.parameters1 : model.effects.parameters2 }
    private var modSource: Int { slot == 1 ? model.effects.modulationSource1 : model.effects.modulationSource2 }
    private var modAmount: Int { slot == 1 ? model.effects.modulationAmount1 : model.effects.modulationAmount2 }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Effect \(slot)").panelTitle()
                Spacer()
                StateMarker(state: EffectSlotSummary.state(slot: slot, effects: model.effects, stored: model.storedEffects),
                            subject: "Effect \(slot)")
            }
            typeRow
            parameterWell
            modulationRow
            if showRawBytes { rawByteSliders }
        }
        .padding(.top, 14)
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity)
        .consolePanel()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Effect \(slot)")
    }

    // MARK: Type

    private var typeRow: some View {
        HStack(spacing: 6) {
            ArrowKey(pointsRight: false, size: CGSize(width: 26, height: 40), isEnabled: type > 0, label: "Previous effect type") {
                model.setEffectType(slot: slot, type - 1)
            }
            Menu {
                Picker("Type", selection: Binding(get: { type }, set: { model.setEffectType(slot: slot, $0) })) {
                    ForEach(EffectCatalog.names.indices, id: \.self) { index in
                        Text("\(String(format: "%02d", index))  \(EffectCatalog.names[index])").tag(index)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: {
                LCDDisplay(padding: EdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 14)) {
                    HStack(spacing: 14) {
                        LCDText(String(format: "%02d", type), size: 13, dim: true)
                        LCDText(EffectCatalog.name(for: type).uppercased(), size: 17, weight: .semibold, tracking: 1.5)
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, minHeight: 40)
                }
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .help("Effect type. Click for the full list.")
            .accessibilityLabel("Effect \(slot) type: \(EffectCatalog.name(for: type)). Choose a type")
            ArrowKey(pointsRight: true, size: CGSize(width: 26, height: 40), isEnabled: type < 47, label: "Next effect type") {
                model.setEffectType(slot: slot, type + 1)
            }
        }
    }

    // MARK: Parameters

    @ViewBuilder private var parameterWell: some View {
        Group {
            if type == 0 {
                Text("This effect is off.").engraved(11, tracking: 1.2).frame(maxWidth: .infinity, minHeight: 60)
            } else if let layout = EffectParameterCatalog.layout(forType: type) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8, alignment: .top), count: 4), spacing: 16) {
                    ForEach(layout.parameters) { parameter in cell(for: parameter) }
                }
            }
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity)
        .background(Theme.sidebar, in: RoundedRectangle(cornerRadius: Theme.Radius.toolbar))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.toolbar).stroke(Color.black, lineWidth: 1))
    }

    /// One parameter: a knob (or, for a choice such as a waveform, an LCD button), its name and its value.
    private func cell(for parameter: EffectParameter) -> some View {
        let raw = parameter.value(in: parameters)
        let setter = { (value: Int) in model.setEffectParameter(slot: slot, parameter: parameter, value: value) }
        return VStack(spacing: 6) {
            if let choices = parameter.choices {
                Menu {
                    Picker(parameter.name, selection: Binding(get: { raw }, set: setter)) {
                        ForEach(choices, id: \.raw) { Text($0.name).tag($0.raw) }
                        if !choices.contains(where: { $0.raw == raw }) { Text("Other (\(raw))").tag(raw) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } label: {
                    LCDDisplay(padding: EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4), alignment: .center) {
                        LCDText(parameter.displayText(raw).uppercased(), size: 12, weight: .semibold).frame(maxWidth: .infinity, minHeight: 54)
                    }
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .help("\(parameter.name). Click to choose.")
                .accessibilityLabel("\(parameter.name): \(parameter.displayText(raw)). Choose")
            } else {
                Knob(value: Double(raw),
                     range: Double(parameter.rawRange.lowerBound) ... Double(parameter.rawRange.upperBound),
                     resetTo: Double(parameter.defaultRaw), diameter: 54, wellColor: Theme.sidebar, showsArc: true,
                     arcFromCentre: isSigned(parameter), label: "Effect \(slot) \(parameter.name)",
                     valueText: parameter.displayText(raw)) { setter(Int($0.rounded())) }
                    .help("\(parameter.name). Drag to change, hold Option for fine steps, double-click to reset.")
            }
            Text(parameter.name).engraved(11, tracking: 1).multilineTextAlignment(.center).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            Text(parameter.choices == nil ? parameter.displayText(raw) : " ").readout(12, weight: .medium)
        }
        .accessibilityElement(children: .contain)
    }

    private func isSigned(_ parameter: EffectParameter) -> Bool {
        if case .signed = parameter.kind { true } else { false }
    }

    // MARK: Modulation and raw bytes

    private var modulationRow: some View {
        HStack(spacing: 10) {
            Text("Modulation").engraved(11, tracking: 1.2)
            Menu {
                Picker("Modulation source", selection: Binding(get: { modSource }, set: { model.setEffectModulation(slot: slot, source: $0, amount: modAmount) })) {
                    ForEach(0 ... 13, id: \.self) { Text(EffectCatalog.modulationSourceName($0)).tag($0) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: {
                LCDDisplay(padding: EdgeInsets(top: 0, leading: 12, bottom: 0, trailing: 12)) {
                    LCDText(EffectCatalog.modulationSourceName(modSource).uppercased(), size: 12).frame(minHeight: 28)
                }
                .frame(maxWidth: 140)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Modulation source")
            .accessibilityLabel("Effect \(slot) modulation source: \(EffectCatalog.modulationSourceName(modSource)). Choose")

            Text("Amount").engraved(11, tracking: 1.2)
            StepperArrows(value: Binding(get: { modAmount }, set: { model.setEffectModulation(slot: slot, source: modSource, amount: $0) }),
                          range: -15 ... 15, label: "Effect \(slot) modulation amount", arrowSize: CGSize(width: 18, height: 28),
                          plainValueWeight: .regular, valueWidth: 28)
                .help("Modulation amount")
            Spacer(minLength: 8)
            Button {
                showRawBytes.toggle()
            } label: {
                Text("Raw Bytes \(showRawBytes ? "▾" : "▸")")
                    .font(Theme.Fonts.condensed(11, .bold))
                    .tracking(1.2)
                    .textCase(.uppercase)
                    .foregroundStyle(Theme.label)
                    .padding(.horizontal, 10)
                    .frame(height: 24)
                    .overlay(RoundedRectangle(cornerRadius: Theme.Radius.button).stroke(Theme.controlSmallEdge, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .help("Show the eight stored parameter bytes")
            .accessibilityLabel("Raw bytes")
            .accessibilityValue(showRawBytes ? "shown" : "hidden")
        }
    }

    private var rawByteSliders: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(0 ..< 8, id: \.self) { i in
                HStack(spacing: 6) {
                    Text("P\(i + 1)").engraved(10, tracking: 1).frame(width: 22, alignment: .leading)
                    ValueSlider(value: Double(min(parameters[i], 127)), range: 0 ... 127, resetTo: 0,
                                label: "Effect \(slot) parameter \(i + 1)") { model.setEffectParameter(slot: slot, index: i, Int($0.rounded())) }
                    Text("\(parameters[i])").font(Theme.Fonts.mono(11, .regular)).foregroundStyle(Theme.textValue).frame(width: 30, alignment: .trailing)
                }
                .help("Parameter byte \(i + 1). Double-click to reset.")
            }
            Text("The stored bytes, 0–255, shown here as 0–127 at most.").font(Theme.Fonts.condensed(11, .regular)).foregroundStyle(Theme.label)
        }
    }
}

/// How the effects are chained and balanced: placement, the signal path, outputs and balance.
private struct RoutingPanel: View {
    let model: any EffectsEditing
    private let outputNames = ["FX1 L", "FX1 R", "FX2 L", "FX2 R"]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 24) {
                left.frame(minWidth: 380)
                right.frame(width: 330)
            }
            VStack(alignment: .leading, spacing: 24) {
                left
                right
            }
        }
        .padding(.top, 14)
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .consolePanel()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Routing")
    }

    private var left: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Text("Routing").panelTitle()
                Spacer(minLength: 8)
                HStack(spacing: 4) {
                    ForEach(EffectPlacement.allCases, id: \.self) { placement in
                        LitButton(title: buttonTitle(placement), isOn: model.effects.placement == placement, height: 28, toggles: true,
                                  accessibilityName: "Placement \(placement.name)") {
                            model.setEffectPlacement(placement)
                        }
                        .fixedSize()
                    }
                }
                .help("How the two effects are connected")
            }
            diagram
        }
    }

    /// The design labels the three buttons SERIAL, PARALLEL and PARALLEL 2.
    private func buttonTitle(_ placement: EffectPlacement) -> String {
        placement == .parallel1 ? "Parallel" : placement.name
    }

    /// The signal path for the chosen placement, with the note on where an FX-off track goes.
    private var diagram: some View {
        let rows = RoutingDiagram.rows(placement: model.effects.placement, type1: model.effects.type1, type2: model.effects.type2)
        return VStack(alignment: .leading, spacing: 10) {
            ForEach(rows.indices, id: \.self) { index in
                FlowLayout(spacing: 8, lineSpacing: 8) {
                    ForEach(rows[index].indices, id: \.self) { column in
                        HStack(spacing: 8) {
                            if column > 0 { Text("→").font(Theme.Fonts.mono(12, .regular)).foregroundStyle(Theme.scale) }
                            node(rows[index][column])
                        }
                    }
                }
            }
            if !model.fxSendOffNote.isEmpty {
                Text(model.fxSendOffNote)
                    .font(Theme.Fonts.condensed(12, .medium))
                    .tracking(0.5)
                    .foregroundStyle(Theme.label)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.sidebar, in: RoundedRectangle(cornerRadius: Theme.Radius.toolbar))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.toolbar).stroke(Color.black, lineWidth: 1))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Signal path. " + rows.map { $0.map(\.text).joined(separator: ", then ") }.joined(separator: ". ") + ". " + model.fxSendOffNote)
    }

    private func node(_ node: RoutingDiagram.Node) -> some View {
        let colour: Color = switch node.style {
        case .plain: Theme.textValue
        case .effect: Theme.accent
        case .effectOff, .skip: Theme.label
        }
        let border: Color = node.style == .effect ? Theme.accent : Color(hex: 0x4A4E55)
        return Text(node.text)
            .font(Theme.Fonts.mono(12, .regular))
            .foregroundStyle(colour)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.button)
                .stroke(border, style: StrokeStyle(lineWidth: 1, dash: node.style == .skip || node.style == .effectOff ? [3, 3] : [])))
    }

    private var right: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Outputs").engraved(11, tracking: 1.2)
            Grid(horizontalSpacing: 6) {
                GridRow {
                    ForEach(0 ..< 4, id: \.self) { bit in
                        LitButton(title: outputNames[bit], isOn: model.effects.isOutputOn(bit), height: 28, toggles: true,
                                  accessibilityName: "Output \(outputNames[bit])") {
                            model.setEffectOutput(bit: bit, on: !model.effects.isOutputOn(bit))
                        }
                    }
                }
            }
            Text("Balance").engraved(11, tracking: 1.2)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                ForEach(0 ..< 4, id: \.self) { index in
                    VStack(spacing: 6) {
                        Knob(value: Double(model.effects.balance[index]), range: 0 ... 100, resetTo: 0, diameter: 46,
                             wellColor: Theme.panel, showsArc: true, label: "Balance \(outputNames[index])",
                             valueText: "\(model.effects.balance[index])") { model.setEffectBalance(index: index, Int($0.rounded())) }
                            .help("Effect balance, 0 to 100. Drag to change, hold Option for fine steps, double-click to reset.")
                        Text(outputNames[index]).engraved(11, tracking: 1)
                        Text("\(model.effects.balance[index])").readout(12, weight: .regular)
                    }
                }
            }
        }
    }
}

#if DEBUG
#Preview("Effects page (effects.png)", traits: .fixedLayout(width: 1208, height: 780)) {
    FXPanelView(model: SynthModel.preview()).background(Theme.window)
}

#Preview("Effects page: unsent edits", traits: .fixedLayout(width: 1208, height: 820)) {
    FXPanelView(model: SynthModel.preview(.unsentChanges)).background(Theme.window)
}

#Preview("Effects page: Delay / Flanger and Quadrature Chorus", traits: .fixedLayout(width: 1208, height: 820)) {
    FXPanelView(model: SynthModel.preview(effectTypes: (43, 21))).background(Theme.window)
}

#Preview("Effects page: Parametric EQ and Plate", traits: .fixedLayout(width: 1208, height: 820)) {
    FXPanelView(model: SynthModel.preview(effectTypes: (37, 7))).background(Theme.window)
}

#Preview("Effects page: both off", traits: .fixedLayout(width: 1208, height: 640)) {
    FXPanelView(model: SynthModel.preview(effectTypes: (0, 0))).background(Theme.window)
}

#Preview("Effects page: narrow (588 pt)", traits: .fixedLayout(width: 588, height: 1300)) {
    FXPanelView(model: SynthModel.preview()).background(Theme.window)
}
#endif
