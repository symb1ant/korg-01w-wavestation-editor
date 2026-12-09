// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import SwiftUI
import Korg01WProtocol
import SynthEngine

/// The 01/W's Combination page: the eight timbres of one combination as strips (program, level, pan, transpose, detune,
/// channel, key and velocity windows, receive switches) with the key windows drawn on a keyboard so splits and layers show.
/// Edits are heard at once (the whole combination is sent to the synth's Combination mode). Views only read and drive
/// `model.combinationEditor`. The combination's own two effects are at the bottom, the same units as the song's Effects page.
struct CombinationPage: View {
    let model: SynthModel
    private var editor: CombinationEditor { model.combinationEditor }

    @State private var renaming = false
    @State private var renameText = ""
    @State private var writeTarget: Int?
    @State private var pendingSlot: Int?
    @State private var confirmingInitialize = false
    @State private var resultText = ""
    @State private var resultOK = true
    @AppStorage("combinationTab") private var tabName = "Timbres"

    private func comboName(_ slot: Int) -> String { model.librarian.combinations.name(slot) }

    var body: some View {
        VStack(spacing: 0) {
            // Pinned above the page: while the synth is being talked to for a while, say so.
            if let title = busyTitle {
                BusyBanner(title: title, detail: model.librarian.bytesReceived > 0 ? "\(model.librarian.bytesReceived.formatted()) bytes received" : nil)
                    .padding(.horizontal, 16).padding(.top, 12)
            }
            content
        }
        .task(id: editor.unavailableReason) { await autoOpen() }
    }

    /// Opening the page edits the combination the synth is on, once. Leaving the page stops it (the synth's own sound is put back); coming back starts it again.
    @State private var tried = false

    private func autoOpen() async {
        guard !tried, editor.phase == .closed, editor.unavailableReason == nil else { return }
        tried = true
        await editor.open()
    }

    private var busyTitle: String? {
        if editor.phase == .opening { return editor.message.isEmpty ? "Opening the combination…" : editor.message }
        if model.librarian.isBusy { return model.librarian.step.isEmpty ? "Working with the synth…" : model.librarian.step }
        return nil
    }

    private var content: some View {
        VStack(spacing: 0) {
            // The header and the tabs stay put; only the tab's panels scroll.
            header.padding(.horizontal, 16).padding(.top, 12)
            if editor.isOpen {
                SubTabs(titles: ["Timbres", "Effects"], selection: $tabName)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 4)
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if tabName == "Effects" {
                            EffectsSection(source: editor)
                        } else {
                            keyboardPanel
                            ScrollView(.horizontal) {
                                HStack(alignment: .top, spacing: 10) {
                                    ForEach(0 ..< CombinationParameterCatalog.timbreCount, id: \.self) { strip($0) }
                                }
                                .padding(.bottom, 6)
                            }
                        }
                    }
                    .padding(16)
                }
            } else {
                ScrollView { startPanel.padding(16) }
            }
        }
        .confirmationDialog(writeTitle, isPresented: Binding(get: { writeTarget != nil }, set: { if !$0 { writeTarget = nil } }), titleVisibility: .visible) {
            Button("Write", role: .destructive) {
                if let target = writeTarget { Task { let result = await editor.write(to: target); resultText = result.text; resultOK = result.succeeded } }
                writeTarget = nil
            }
            Button("Cancel", role: .cancel) { writeTarget = nil }
        } message: {
            Text("The old combination in that slot is saved to the library first.")
        }
        .confirmationDialog("Discard unwritten edits?", isPresented: Binding(get: { pendingSlot != nil }, set: { if !$0 { pendingSlot = nil } }), titleVisibility: .visible) {
            Button("Discard and Switch", role: .destructive) {
                if let slot = pendingSlot { Task { await editor.open(slot: slot) } }
                pendingSlot = nil
            }
            Button("Cancel", role: .cancel) { pendingSlot = nil }
        } message: {
            Text("This combination has changes that are not written to a slot.")
        }
        .confirmationDialog("Initialize this combination?", isPresented: $confirmingInitialize, titleVisibility: .visible) {
            Button("Initialize", role: .destructive) { editor.initialize() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Every timbre goes to its defaults and the effects go off. The name stays. Revert undoes it until you write.")
        }
        .sheet(isPresented: $renaming) { renameSheet }
    }

    // MARK: Header

    private var slotText: String { editor.slot.map(Librarian.slotName) ?? "---" }

    private var writeTitle: String {
        guard let target = writeTarget else { return "" }
        return "Replace \(Librarian.slotName(target)) \(comboName(target))?"
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text("Combination").panelTitle()
                Spacer()
                if editor.isOpen {
                    StepperArrows(value: Binding(get: { editor.slot ?? 0 }, set: { go(to: $0) }), range: 0 ... 199, label: "Combination slot",
                                  look: .lcd, format: { _ in "\(slotText)  \(editor.name)" }, lcdTextSize: 15)
                        .frame(width: 330)
                        .disabled(editor.slot == nil)
                        .help(editor.slot == nil ? "The number of this combination is not known. Choose one from the list." : "Previous or next combination")
                    Menu {
                        ForEach(0 ..< 200, id: \.self) { slot in
                            Button("\(Librarian.slotName(slot))  \(comboName(slot))") { go(to: slot) }
                        }
                    } label: { Image(systemName: "list.bullet") }
                        .menuStyle(.borderlessButton).fixedSize()
                        .help("Choose a combination from the list (read the combinations in Library ▸ Sounds to see names)")
                    Button("Rename") { renameText = editor.name; renaming = true }
                        .buttonStyle(LitButtonStyle(isOn: false, height: 26, fontSize: 11, secondary: true)).fixedSize()
                    Button("Initialize") { confirmingInitialize = true }
                        .buttonStyle(LitButtonStyle(isOn: false, height: 26, fontSize: 11, secondary: true)).fixedSize()
                        .help("Set every timbre field to its default, keeping the name. Revert undoes it.")
                    Button("Revert") { editor.revert() }
                        .buttonStyle(LitButtonStyle(isOn: false, height: 26, fontSize: 11, secondary: true)).fixedSize()
                        .disabled(!editor.isDirty)
                    Menu {
                        ForEach(0 ..< 200, id: \.self) { slot in
                            Button("\(Librarian.slotName(slot))  \(comboName(slot))") { writeTarget = slot }
                        }
                    } label: { Text("Write To…") }
                        .menuStyle(.borderlessButton).fixedSize()
                        .disabled(editor.writeUnavailableReason != nil)
                        .help(editor.writeUnavailableReason ?? "Store this combination in a slot. The old combination there is saved first.")
                    LED(editor.isDirty ? .live : .synced)
                }
            }
            if !editor.message.isEmpty || !resultText.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    LED(resultText.isEmpty || resultOK ? .synced : .conflict)
                    Text(resultText.isEmpty ? editor.message : resultText).font(Theme.Fonts.condensed(13, .medium)).foregroundStyle(Theme.text)
                        .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .consolePanel()
        .onChange(of: editor.message) { _, _ in resultText = "" }
    }

    private func go(to slot: Int) {
        guard slot != editor.slot || editor.slot == nil else { return }
        if editor.isDirty { pendingSlot = slot } else { Task { await editor.open(slot: slot) } }
    }

    private var startPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Combination").panelTitle()
            if editor.phase == .opening || (!tried && editor.unavailableReason == nil) {
                // Includes the first frame, before the automatic open has started: no button flashes up.
                Text("Opening the combination the synth is on…").font(Theme.Fonts.condensed(13, .medium)).foregroundStyle(Theme.label)
            } else if !tried, let reason = editor.unavailableReason {
                Text(reason).font(Theme.Fonts.condensed(13, .medium)).foregroundStyle(Theme.label)
            } else {
                // Only a failed open leaves the page here (leaving the page is how editing stops).
                Text("Could not open the combination").font(Theme.Fonts.condensed(14, .bold)).foregroundStyle(Theme.text)
                Text(editor.message.isEmpty ? "The synth did not answer." : editor.message)
                    .font(Theme.Fonts.condensed(13, .medium)).foregroundStyle(Theme.label).fixedSize(horizontal: false, vertical: true)
                LitButton(title: "Try Again", isOn: editor.unavailableReason == nil, height: 28) { Task { await editor.open() } }
                    .frame(width: 140).disabled(editor.unavailableReason != nil)
                    .help(editor.unavailableReason ?? "Switch the synth to Combination mode and read the combination it has selected")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .consolePanel()
    }

    // MARK: Key windows

    private func field(_ f: CombinationParameterCatalog.Field, _ n: Int) -> ProgramParameter { CombinationParameterCatalog.field(f, timbre: n) }
    private func value(_ f: CombinationParameterCatalog.Field, _ n: Int) -> Int { editor.value(of: field(f, n)) }

    /// Each timbre's key window as a bar over C-1 … G9, with the octave marks, so a split or a layer shows at a glance.
    private var keyboardPanel: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Key windows").panelTitle()
            ForEach(0 ..< CombinationParameterCatalog.timbreCount, id: \.self) { n in
                HStack(spacing: 8) {
                    Text("\(n + 1)").engraved(10, tracking: 0.6).frame(width: 14)
                    KeyWindowBar(low: value(.keyBottom, n), high: value(.keyTop, n), dimmed: value(.status, n) != 0) { low, high in
                        // The far end first, so the window is never upside down between the two changes.
                        if low > value(.keyBottom, n) {
                            editor.set(field(.keyTop, n), to: high); editor.set(field(.keyBottom, n), to: low)
                        } else {
                            editor.set(field(.keyBottom, n), to: low); editor.set(field(.keyTop, n), to: high)
                        }
                    }
                    .frame(height: 16)
                    Text(window(n)).readout(11, weight: .medium).frame(width: 90, alignment: .trailing)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .consolePanel()
    }

    private func window(_ n: Int) -> String {
        let top = field(.keyTop, n), bottom = field(.keyBottom, n)
        return "\(bottom.displayText(value(.keyBottom, n))) – \(top.displayText(value(.keyTop, n)))"
    }

    // MARK: Strips

    private func strip(_ n: Int) -> some View {
        let program = field(.program, n)
        let slot = value(.program, n)
        let off = value(.status, n) != 0
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Timbre \(n + 1)").panelTitle()
                Spacer()
                toggle(.status, n, title: "")
            }
            StepperArrows(value: Binding(get: { slot }, set: { editor.set(program, to: $0) }), range: 0 ... 199, label: "Timbre \(n + 1) program",
                          look: .lcd, format: { "\(program.displayText($0)) \(model.programName($0) ?? "")" }, lcdTextSize: 12,
                          arrowSize: CGSize(width: 22, height: 28))
                .frame(width: 190)
            HStack(alignment: .top, spacing: 6) {
                knob(.level, n); knob(.transpose, n); knob(.detune, n)
            }
            HStack(spacing: 6) {
                stepper(.pan, n, width: 96); stepper(.channel, n, width: 88)
            }
            HStack(spacing: 6) {
                stepper(.keyBottom, n, width: 84); stepper(.keyTop, n, width: 84)
            }
            HStack(spacing: 6) {
                stepper(.velocityBottom, n, width: 84); stepper(.velocityTop, n, width: 84)
            }
            HStack(spacing: 6) { toggle(.source, n, title: "Src"); toggle(.programChange, n, title: "PC") }
            HStack(spacing: 6) { toggle(.damper, n, title: "Damp"); toggle(.afterTouch, n, title: "AT"); toggle(.controlChange, n, title: "CC") }
        }
        .padding(12)
        .frame(width: 214, alignment: .leading)
        .consolePanel()
        .opacity(off ? 0.55 : 1)
    }

    private func knob(_ f: CombinationParameterCatalog.Field, _ n: Int) -> some View {
        let parameter = field(f, n)
        let v = editor.value(of: parameter)
        return VStack(spacing: 2) {
            Knob(value: Double(v), range: Double(parameter.range.lowerBound) ... Double(parameter.range.upperBound),
                 resetTo: Double(editor.defaultValue(of: parameter)), diameter: 40, showsArc: true,
                 arcFromCentre: parameter.range.lowerBound < 0, label: parameter.name, valueText: parameter.displayText(v)) { editor.set(parameter, to: Int($0.rounded())) }
            Text(parameter.displayText(v)).readout(11, weight: .medium)
            Text(Self.short(parameter.name)).engraved(9, tracking: 0.6)
        }
        .frame(width: 60)
        .help("\(parameter.name): \(parameter.range.lowerBound) to \(parameter.range.upperBound). Double-click to reset.")
        .contextMenu { resetItem(parameter) }
    }

    private func stepper(_ f: CombinationParameterCatalog.Field, _ n: Int, width: CGFloat) -> some View {
        let parameter = field(f, n)
        return VStack(alignment: .leading, spacing: 2) {
            Text(Self.short(parameter.name)).engraved(9, tracking: 0.6)
            StepperArrows(value: Binding(get: { editor.value(of: parameter) }, set: { editor.set(parameter, to: $0) }), range: parameter.range,
                          label: "Timbre \(n + 1) \(parameter.name)", look: .lcd, format: { parameter.displayText($0) }, lcdTextSize: 11,
                          arrowSize: CGSize(width: 18, height: 26))
                .frame(width: width)
        }
        .contextMenu { resetItem(parameter) }
    }

    @ViewBuilder
    private func resetItem(_ parameter: ProgramParameter) -> some View {
        Button("Reset to Default (\(parameter.displayText(editor.defaultValue(of: parameter))))") { editor.reset(parameter) }
            .disabled(editor.value(of: parameter) == editor.defaultValue(of: parameter))
    }

    private func toggle(_ f: CombinationParameterCatalog.Field, _ n: Int, title: String) -> some View {
        let parameter = field(f, n)
        let v = editor.value(of: parameter)
        let isStatus = f == .status
        // Status is stored as 1 = Off, so "lit" means on; the others are lit when enabled / external.
        let lit = isStatus ? v == 0 : v != 0
        let text = isStatus ? (v == 0 ? "ON" : "OFF") : (f == .source ? (v == 0 ? "INT" : "EXT") : title)
        return LitButton(title: text, isOn: lit, height: 22, fontSize: 9, toggles: true, accessibilityName: "Timbre \(n + 1) \(parameter.name)") {
            editor.set(parameter, to: v == 0 ? 1 : 0)
        }
        .frame(width: isStatus ? 52 : 58)
        .help("\(parameter.name): \(parameter.displayText(v))")
        .contextMenu { resetItem(parameter) }
    }

    static func short(_ name: String) -> String {
        [("Output ", ""), ("Velocity Window ", "Vel "), ("Key Window ", "Key "), ("MIDI ", "")]
            .reduce(name) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
    }

    private var renameSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Rename combination").panelTitle()
            TextField("Name", text: $renameText).textFieldStyle(.roundedBorder).font(Theme.Fonts.mono(14, .medium)).frame(width: 220)
                .onChange(of: renameText) { _, text in
                    let cleaned = String(text.unicodeScalars.filter { (0x20 ... 0x7E).contains($0.value) }.prefix(10).map(Character.init))
                    if cleaned != text { renameText = cleaned }
                }
                .onSubmit { editor.rename(to: renameText); renaming = false }
            Text("Up to 10 letters, digits and symbols.").engraved(11, tracking: 0.6)
            HStack {
                Spacer()
                Button("Cancel") { renaming = false }.keyboardShortcut(.cancelAction)
                Button("Rename") { editor.rename(to: renameText); renaming = false }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .background(Theme.panel)
        .preferredColorScheme(.dark)
    }
}

/// A key window as a bar over the 128 keys, with a mark at each C, that can be dragged: the left end sets the bottom key, the right end
/// the top key, the middle slides the whole window (`KeyWindowDrag`). Over a part that can be grabbed the pointer changes (left-right
/// arrows on an end, an open hand in the middle, a closed one while sliding) and that part lights up in the accent colour.
private struct KeyWindowBar: View {
    let low: Int
    let high: Int
    let dimmed: Bool
    let onChange: (_ low: Int, _ high: Int) -> Void

    @State private var drag: KeyWindowDrag?
    @State private var hover: KeyWindowDrag.Zone?
    @State private var pushedCursor = false

    /// The part that is lit: the one being dragged, else the one under the pointer.
    private var lit: KeyWindowDrag.Zone? { drag?.zone ?? hover }

    var body: some View {
        GeometryReader { geometry in
            let step = geometry.size.width / 128
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 2).fill(Color.black.opacity(0.35))
                ForEach(0 ..< 11, id: \.self) { octave in
                    Rectangle().fill(Color.white.opacity(0.12)).frame(width: 1).offset(x: step * CGFloat(octave * 12))
                }
                if high >= low {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(barColour)
                        .frame(width: max(step * CGFloat(high - low + 1), 2))
                        .offset(x: step * CGFloat(low))
                    // The two ends, as handles: wider and orange when they are the part about to be (or being) dragged.
                    handle(lit == .bottom).offset(x: step * CGFloat(low))
                    handle(lit == .top).offset(x: step * CGFloat(high + 1) - (lit == .top ? 4 : 2))
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case let .active(point):
                    let zone = KeyWindowDrag(startX: point.x, width: geometry.size.width, low: low, high: high).zone
                    hover = zone
                    if drag == nil { setCursor(for: zone) }
                case .ended:
                    hover = nil
                    if drag == nil { restoreCursor() }
                }
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let width = geometry.size.width
                        if drag == nil {
                            drag = KeyWindowDrag(startX: value.startLocation.x, width: width, low: low, high: high)
                            if drag?.zone == .move { NSCursor.closedHand.set() }
                        }
                        guard let drag else { return }
                        let window = drag.window(atX: value.location.x, width: width)
                        if window.low != low || window.high != high { onChange(window.low, window.high) }
                    }
                    .onEnded { value in
                        drag = nil
                        hover = KeyWindowDrag(startX: value.location.x, width: geometry.size.width, low: low, high: high).zone
                        if let hover { setCursor(for: hover) }
                    }
            )
        }
        .onDisappear { restoreCursor() }
        .help("Drag the left end for the lowest key, the right end for the highest, or the middle to slide the whole window.")
    }

    private var barColour: Color {
        if lit == .move { return Theme.accent.opacity(dimmed ? 0.5 : 0.85) }
        return dimmed ? Color.gray.opacity(0.5) : Theme.text.opacity(0.85)
    }

    private func handle(_ isLit: Bool) -> some View {
        Rectangle().fill(isLit ? Theme.accent : Color.white.opacity(0.9)).frame(width: isLit ? 4 : 2)
    }

    private func setCursor(for zone: KeyWindowDrag.Zone) {
        restoreCursor()
        (zone == .move ? NSCursor.openHand : NSCursor.resizeLeftRight).push()
        pushedCursor = true
    }

    private func restoreCursor() {
        if pushedCursor { NSCursor.pop(); pushedCursor = false }
    }
}
