// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import Korg01WProtocol
import SynthEngine

/// The 01/W's Program page: every field of one program as knobs, steppers and switches, laid out by section like the synth's own
/// pages. Edits are heard at once (the whole program is sent to the synth's Program mode). Views only read and drive
/// `model.programEditor`; every send goes through it.
struct ProgramPage: View {
    let model: SynthModel
    private var editor: ProgramEditor { model.programEditor }

    @State private var renaming = false
    @State private var renameText = ""
    @State private var writeTarget: Int?
    @State private var pendingSlot: Int?
    @State private var confirmingInitialize = false
    @State private var resultText = ""
    @State private var resultOK = true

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

    /// Opening the page edits the program the synth is on, once. Leaving the page stops it (the synth's own sound is put back); coming back starts it again.
    @State private var tried = false

    private func autoOpen() async {
        guard !tried, editor.phase == .closed, editor.unavailableReason == nil else { return }
        tried = true
        await editor.open()
    }

    private var busyTitle: String? {
        if editor.phase == .opening { return editor.message.isEmpty ? "Opening the program…" : editor.message }
        if model.librarian.isBusy { return model.librarian.step.isEmpty ? "Working with the synth…" : model.librarian.step }
        return nil
    }

    private var content: some View {
        VStack(spacing: 0) {
            // The header and the tabs stay put; only the tab's panels scroll.
            header.padding(.horizontal, 16).padding(.top, 12)
            if editor.isOpen {
                tabBar.padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 4)
                ScrollView {
                    Group {
                        if tab == .effects { effects } else { sections }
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
            Text("The old program in that slot is saved to the library first.")
        }
        .confirmationDialog("Discard unwritten edits?", isPresented: Binding(get: { pendingSlot != nil }, set: { if !$0 { pendingSlot = nil } }), titleVisibility: .visible) {
            Button("Discard and Switch", role: .destructive) {
                if let slot = pendingSlot { Task { await editor.open(slot: slot) } }
                pendingSlot = nil
            }
            Button("Cancel", role: .cancel) { pendingSlot = nil }
        } message: {
            Text("This program has changes that are not written to a slot.")
        }
        .confirmationDialog("Initialize this program?", isPresented: $confirmingInitialize, titleVisibility: .visible) {
            Button("Initialize", role: .destructive) { editor.initialize() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Every field goes to its default and the effects go off. The name stays. Revert undoes it until you write.")
        }
        .sheet(isPresented: $renaming) { renameSheet }
    }

    // MARK: Header

    private var slotText: String { editor.slot.map(Librarian.slotName) ?? "---" }

    private var writeTitle: String {
        guard let target = writeTarget else { return "" }
        return "Replace \(Librarian.slotName(target)) \(model.programName(target) ?? "")?"
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text("Program").panelTitle()
                Spacer()
                if editor.isOpen {
                    StepperArrows(value: Binding(get: { editor.slot ?? 0 }, set: { go(to: $0) }), range: 0 ... 199, label: "Program slot",
                                  look: .lcd, format: { _ in "\(slotText)  \(editor.name)" }, lcdTextSize: 15)
                        .frame(width: 330)
                        .disabled(editor.slot == nil)
                        .help(editor.slot == nil ? "The number of this program is not known (it was chosen on the synth). Choose a program from the list." : "Previous or next program")
                    Menu {
                        ForEach(0 ..< 200, id: \.self) { slot in
                            Button("\(Librarian.slotName(slot))  \(model.programName(slot) ?? "")") { go(to: slot) }
                        }
                    } label: {
                        Image(systemName: "list.bullet")
                    }
                    .menuStyle(.borderlessButton).fixedSize()
                    .help("Choose a program from the list")
                    Button("Rename") { renameText = editor.name; renaming = true }
                        .buttonStyle(LitButtonStyle(isOn: false, height: 26, fontSize: 11, secondary: true)).fixedSize()
                    Button("Initialize") { confirmingInitialize = true }
                        .buttonStyle(LitButtonStyle(isOn: false, height: 26, fontSize: 11, secondary: true)).fixedSize()
                        .help("Set every field to its default, keeping the name. Revert undoes it.")
                    Button("Revert") { editor.revert() }
                        .buttonStyle(LitButtonStyle(isOn: false, height: 26, fontSize: 11, secondary: true)).fixedSize()
                        .disabled(!editor.isDirty)
                    Menu {
                        ForEach(0 ..< 200, id: \.self) { slot in
                            Button("\(Librarian.slotName(slot))  \(model.programName(slot) ?? "")") { writeTarget = slot }
                        }
                    } label: {
                        Text("Write To…")
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .disabled(editor.writeUnavailableReason != nil)
                    .help(editor.writeUnavailableReason ?? "Store this program in a slot. The old program there is saved first.")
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
            Text("Program").panelTitle()
            if editor.phase == .opening || (!tried && editor.unavailableReason == nil) {
                // Includes the first frame, before the automatic open has started: no button flashes up.
                Text("Opening the program the synth is on…").font(Theme.Fonts.condensed(13, .medium)).foregroundStyle(Theme.label)
            } else if !tried, let reason = editor.unavailableReason {
                Text(reason).font(Theme.Fonts.condensed(13, .medium)).foregroundStyle(Theme.label)
            } else {
                // Only a failed open leaves the page here (leaving the page is how editing stops).
                Text("Could not open the program").font(Theme.Fonts.condensed(14, .bold)).foregroundStyle(Theme.text)
                Text(editor.message.isEmpty ? "The synth did not answer." : editor.message)
                    .font(Theme.Fonts.condensed(13, .medium)).foregroundStyle(Theme.label).fixedSize(horizontal: false, vertical: true)
                LitButton(title: "Try Again", isOn: editor.unavailableReason == nil, height: 28) { Task { await editor.open() } }
                    .frame(width: 140).disabled(editor.unavailableReason != nil)
                    .help(editor.unavailableReason ?? "Switch the synth to Program mode and read the program it has selected")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .consolePanel()
    }

    // MARK: Sections

    private var sectionTitles: [String] {
        var seen = Set<String>()
        return ProgramParameterCatalog.parameters.map(\.section).filter { seen.insert($0).inserted }
    }

    // MARK: Tabs

    private enum Tab: String, CaseIterable {
        case oscillators = "Oscillators", pitch = "Pitch", filter = "Filter", amplifier = "Amplifier", controllers = "Controllers", effects = "Effects"
    }

    @AppStorage("programTab") private var tabName = Tab.oscillators.rawValue
    /// Which oscillator the Pitch, Filter and Amplifier tabs show (1 or 2): each has its own copy of those sections.
    @AppStorage("programOscillator") private var oscillator = 1

    private var tab: Tab { Tab(rawValue: tabName) ?? .oscillators }

    private var tabBar: some View {
        HStack(spacing: 16) {
            SubTabs(titles: Tab.allCases.map(\.rawValue), selection: $tabName)
            if [.pitch, .filter, .amplifier].contains(tab) {
                SubTabs(titles: ["Osc 1", "Osc 2"], selection: Binding(get: { "Osc \(oscillator)" }, set: { oscillator = $0 == "Osc 2" ? 2 : 1 }))
                    .help("Each oscillator has its own pitch, filter and amplifier settings. A Single program uses only oscillator 1.")
            }
            Spacer(minLength: 0)
        }
    }

    /// The tab a section of the catalogue belongs to.
    private func tab(of title: String) -> Tab {
        if title == "Oscillator" || title == "Oscillator 1" || title == "Oscillator 2" { return .oscillators }
        if title == "Pitch EG" || title.hasSuffix("Pitch EG") || title.hasSuffix("Pitch MG") { return .pitch }
        if title.hasPrefix("VDF") || title == "Cutoff MG" { return .filter }
        if title == "After Touch" || title == "Joystick" { return .controllers }
        return .amplifier // VDA, emphasis, wave shaping
    }

    /// 1 or 2 for a section that belongs to one oscillator, nil for a shared one (Pitch EG, Cutoff MG, controllers).
    private func oscillatorNumber(of title: String) -> Int? {
        title.first { $0 == "1" || $0 == "2" }.flatMap { Int(String($0)) }
    }

    private func isShown(_ title: String) -> Bool {
        let section = tab(of: title)
        guard section == tab else { return false }
        if section == .oscillators { return true }
        return oscillatorNumber(of: title).map { $0 == oscillator } ?? true
    }

    private var sections: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 330), spacing: 12, alignment: .top)], alignment: .leading, spacing: 12) {
            ForEach(sectionTitles.filter(isShown), id: \.self) { title in
                VStack(alignment: .leading, spacing: 10) {
                    Text(title).panelTitle()
                    if let shape = envelope(for: title) { EnvelopeView(shape: shape) }
                    FlowLayout(spacing: 10) {
                        ForEach(ProgramParameterCatalog.parameters.filter { $0.section == title }) { parameter in
                            control(parameter)
                        }
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .consolePanel()
            }
        }
    }

    // MARK: Envelope drawings

    private func level(_ offset: Int) -> Int {
        ProgramParameterCatalog.parameter(offset: offset).map { editor.value(of: $0) } ?? 0
    }

    /// The sketch for a section that is an envelope generator (the offsets are Table 1's; oscillator 2 repeats oscillator 1 at +51).
    private func envelope(for title: String) -> EnvelopeShape? {
        let delta = title.contains("2") ? 51 : 0
        func at(_ offset: Int) -> Int { level(offset + delta) }
        if title == "Pitch EG" {
            return .pitch(startLevel: level(21), attackTime: level(22), attackLevel: level(23), decayTime: level(24),
                          releaseTime: level(25), releaseLevel: level(26))
        }
        if title.hasPrefix("VDF"), title.hasSuffix("EG") {
            return .filter(attackTime: at(57), attackLevel: at(58), decayTime: at(59), breakPoint: at(60), slopeTime: at(61),
                           sustainLevel: at(62), releaseTime: at(63), releaseLevel: at(64))
        }
        if title.hasPrefix("VDA"), title.hasSuffix("EG") {
            return .amplifier(attackTime: at(71), attackLevel: at(72), decayTime: at(73), breakPoint: at(74), slopeTime: at(75),
                              sustainLevel: at(76), releaseTime: at(77))
        }
        if title.hasSuffix("Wave Shaping") {
            return .waveShaping(startLevel: at(83), decayTime: at(84), sustainLevel: at(85))
        }
        return nil
    }

    /// The program's own two effects (bytes 143–171), the same units as the song's Effects page.
    private var effects: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Effects").panelTitle()
            EffectsSection(source: editor)
        }
    }

    private func control(_ parameter: ProgramParameter) -> some View {
        controlBody(parameter)
            .contextMenu {
                Button("Reset to Default (\(parameter.displayText(editor.defaultValue(of: parameter))))") { editor.reset(parameter) }
                    .disabled(editor.value(of: parameter) == editor.defaultValue(of: parameter))
            }
    }

    @ViewBuilder
    private func controlBody(_ parameter: ProgramParameter) -> some View {
        let value = editor.value(of: parameter)
        let binding = Binding(get: { editor.value(of: parameter) }, set: { editor.set(parameter, to: $0) })
        switch parameter.kind {
        case .flag:
            LitButton(title: Self.shortName(parameter.name) + " " + parameter.displayText(value), isOn: value != 0, height: 26, fontSize: 10, toggles: true,
                      accessibilityName: parameter.name) {
                editor.set(parameter, to: value == 0 ? 1 : 0)
            }
            .frame(width: 128)
            .help("\(parameter.name): \(parameter.displayText(value))")
        case .level, .signedLevel, .number:
            VStack(spacing: 3) {
                Knob(value: Double(value), range: Double(parameter.range.lowerBound) ... Double(parameter.range.upperBound),
                     resetTo: Double(editor.defaultValue(of: parameter)), diameter: 40, showsArc: true,
                     arcFromCentre: parameter.range.lowerBound < 0, label: parameter.name, valueText: parameter.displayText(value)) { editor.set(parameter, to: Int($0.rounded())) }
                Text(parameter.displayText(value)).readout(12, weight: .medium)
                Text(parameter.name).engraved(9, tracking: 0.6).multilineTextAlignment(.center).frame(width: 84, height: 24, alignment: .top)
            }
            .frame(width: 88)
            .help("\(parameter.name): \(parameter.range.lowerBound) to \(parameter.range.upperBound)")
        default:
            VStack(alignment: .leading, spacing: 3) {
                Text(parameter.name).engraved(9, tracking: 0.6)
                HStack(spacing: 4) {
                    StepperArrows(value: binding, range: parameter.range, label: parameter.name, look: .lcd,
                                  format: { parameter.displayText($0) }, lcdTextSize: 12, arrowSize: CGSize(width: 22, height: 28))
                        .frame(width: parameter.kind == .multisound ? 200 : 150)
                    if case .multisound = parameter.kind { choiceMenu(parameter, binding) }
                    if case let .choice(names) = parameter.kind, names.count > 8 { choiceMenu(parameter, binding) }
                }
            }
        }
    }

    private func choiceMenu(_ parameter: ProgramParameter, _ binding: Binding<Int>) -> some View {
        Menu {
            ForEach(Array(parameter.range), id: \.self) { value in
                Button("\(value)  \(parameter.displayText(value))") { binding.wrappedValue = value }
            }
        } label: { Image(systemName: "list.bullet") }
            .menuStyle(.borderlessButton).fixedSize()
            .help("Choose from the list")
    }

    /// "Attack Time Keyboard Track Switch" → "Attack Kbd SW", so a switch fits its button.
    static func shortName(_ name: String) -> String {
        var text = name
        for (long, short) in [(" Time", ""), ("Keyboard Track", "Kbd"), ("Velocity", "Vel"), (" Switch", " SW"), (" Polarity", " Pol"),
                              ("Oscillator", "Osc"), (" Enable", ""), ("Wave Shaping", "Shaping")] {
            text = text.replacingOccurrences(of: long, with: short)
        }
        return text
    }

    private var renameSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Rename program").panelTitle()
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
