// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import SynthEngine

/// Saved setups: save, load, rename, duplicate, delete, compare, and `.syx` import and export.
struct LibrarySidebar: View {
    let model: SynthModel
    @Bindable var state: AppState

    @State private var search = ""
    @State private var selection: UUID?
    @State private var naming = false
    @State private var nameText = ""
    @State private var renaming: Setup?
    @State private var comparing: Setup?
    @State private var errorMessage: String?

    private var shown: [Setup] {
        let query = search.trimmingCharacters(in: .whitespaces).lowercased()
        return query.isEmpty ? model.savedSetups : model.savedSetups.filter { $0.name.lowercased().contains(query) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Setup Library").engraved(12, weight: .bold, tracking: 2)

            TextField("Search", text: $search)
                .textFieldStyle(.plain)
                .font(Theme.Fonts.condensed(14, .regular))
                .foregroundStyle(Theme.textValue)
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(Theme.well, in: RoundedRectangle(cornerRadius: Theme.Radius.button))
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.button).stroke(Color.black, lineWidth: 1))
                .insetShadow(cornerRadius: Theme.Radius.button, radius: 1.5)
                .accessibilityLabel("Search setups")

            ScrollView {
                VStack(spacing: 6) {
                    ForEach(Array(shown.enumerated()), id: \.element.id) { index, setup in
                        row(setup, number: index + 1)
                    }
                }
            }
            .overlay {
                if model.savedSetups.isEmpty {
                    Text("No setups saved yet.\nConnect to the synth, then choose Save as New.")
                        .font(Theme.Fonts.condensed(13, .medium))
                        .multilineTextAlignment(.center).foregroundStyle(Theme.label).padding()
                }
            }

            if !model.libraryProblems.isEmpty {
                Label(model.libraryProblems.count == 1 ? "1 file couldn't be read." : "\(model.libraryProblems.count) files couldn't be read.", systemImage: "exclamationmark.triangle")
                    .font(Theme.Fonts.condensed(12, .medium)).foregroundStyle(Theme.ledPending)
                    .help(model.libraryProblems.joined(separator: "\n"))
            }

            Grid(horizontalSpacing: 6, verticalSpacing: 6) {
                GridRow {
                    sidebarButton("New") { startNewSetup(model: model, state: state) }
                        .help("Reset everything to defaults for a fresh song. Nothing is sent until you choose Send Setup.")
                    sidebarButton("Import") { importSyx() }
                        .help("Import a .syx file as a new setup")
                }
                GridRow {
                    sidebarButton("Save as New") { nameText = model.currentSetupName; naming = true }
                        .help("Save the current settings as a new setup")
                    sidebarButton("Save") { run { try model.saveChanges() } }
                        .disabled(model.currentSetupID == nil || !model.setupIsModified)
                        .help("Save your changes to the setup you loaded")
                }
                GridRow {
                    sidebarButton("Load Setup") { if let setup = selected { model.loadSetup(setup) } }
                        .disabled(selected == nil)
                        .gridCellColumns(2)
                        .help("Load the selected setup into the strips")
                }
            }
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 12)
        .alert("Save Setup", isPresented: $naming) {
            TextField("Name", text: $nameText)
            Button("Save") { run { try model.saveAsNewSetup(name: cleaned(nameText)) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Saves your current settings as a new setup.")
        }
        .alert("Rename Setup", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $nameText)
            Button("Rename") { if let setup = renaming { run { try model.renameSetup(setup.id, to: cleaned(nameText)) } } }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Setup Library", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
        .onChange(of: state.saveAsNewRequested) { _, requested in
            if requested {
                state.saveAsNewRequested = false
                nameText = model.currentSetupName
                naming = true
            }
        }
        .sheet(item: $comparing) { setup in
            CompareView(saved: setup, working: model.workingSetupSnapshot(), model: model)
        }
    }

    /// One saved setup: its number, name and song with date, and (for the current one) a light that
    /// says whether it still matches what was saved. The current setup is outlined in the accent.
    private func row(_ setup: Setup, number: Int) -> some View {
        let isCurrent = setup.id == model.currentSetupID
        let isSelected = setup.id == selection
        return Button {
            selection = setup.id
        } label: {
            HStack(spacing: 10) {
                Text(String(format: "%02d", number))
                    .font(Theme.Fonts.mono(12, .regular))
                    .foregroundStyle(isCurrent ? Theme.accent : Theme.label)
                VStack(alignment: .leading, spacing: 1) {
                    Text(setup.name)
                        .font(Theme.Fonts.condensed(15, .semibold))
                        .foregroundStyle(isCurrent ? Theme.textValue : Theme.textSoft)
                        .lineLimit(1)
                    Text(SetupRowText.subtitle(songIndex: setup.songIndex, date: setup.modifiedAt))
                        .font(Theme.Fonts.condensed(11, .medium))
                        .tracking(0.5)
                        .foregroundStyle(Theme.label)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if isCurrent { LED(model.setupIsModified ? .live : .synced) }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isCurrent || isSelected ? Theme.controlSmall : Color.clear, in: RoundedRectangle(cornerRadius: Theme.Radius.toolbar))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.toolbar).stroke(isCurrent ? Color.black : Color(hex: 0x24272B), lineWidth: 1))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.toolbar).inset(by: 1).stroke(Theme.accent.opacity(isCurrent ? 0.55 : 0), lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.toolbar))
        }
        .buttonStyle(.plain)
        .contextMenu { menu(for: setup) }
        .accessibilityLabel("\(setup.name), \(SetupRowText.subtitle(songIndex: setup.songIndex, date: setup.modifiedAt))\(isCurrent ? (model.setupIsModified ? ", current, edited" : ", current") : "")")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func sidebarButton(_ title: String, action: @escaping () -> Void) -> some View {
        LitButton(title: title, height: 30, unlitText: Theme.text, action: action)
    }

    private var selected: Setup? {
        model.savedSetups.first { $0.id == selection }
    }

    @ViewBuilder private func menu(for setup: Setup) -> some View {
        Button("Load") { model.loadSetup(setup) }
        Button("Compare with Current Settings…") { comparing = setup }
        Divider()
        Button("Rename…") { nameText = setup.name; renaming = setup }
        Button("Duplicate") { run { try model.duplicateSetup(setup) } }
        Button("Export…") { exportSyx(setup) }
        Divider()
        Button("Delete", role: .destructive) { run { try model.deleteSetup(setup.id) } }
    }

    private func cleaned(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? "Untitled setup" : trimmed
    }

    private func run(_ action: () throws -> some Any) {
        do { _ = try action() } catch { errorMessage = "\(error)" }
    }

    private func exportSyx(_ setup: Setup) {
        do {
            let data = try model.exportSyx(of: setup)
            FilePanels.saveSyx(data, suggestedName: "\(setup.name).syx", message: "Save this setup as a .syx file")
        } catch {
            errorMessage = "\(error)"
        }
    }

    private func importSyx() {
        guard let data = FilePanels.openSyx() else { return }
        run { try model.importSyx(data, name: "Imported Setup", song: model.songIndex) }
    }
}

/// What differs between a saved setup and the working setup.
private struct CompareView: View {
    let saved: Setup
    let working: Setup
    let model: SynthModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let lines = model.differences(of: working, from: saved)
        VStack(alignment: .leading, spacing: 10) {
            Text("“\(saved.name)” → Current Settings").font(.headline)
            if lines.isEmpty {
                Text("No differences.").foregroundStyle(.secondary)
            } else {
                List(lines, id: \.self) { Text($0) }
            }
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 460, height: 360)
    }
}

/// The second line of a setup row: "SONG 0 · 20 OCT 18:42".
enum SetupRowText {
    static func subtitle(songIndex: Int, date: Date, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "d MMM HH:mm"
        return "SONG \(songIndex) · \(formatter.string(from: date))".uppercased()
    }
}

#if DEBUG
#Preview("Library sidebar (mixer.png, left)", traits: .fixedLayout(width: 232, height: 850)) {
    LibrarySidebar(model: SynthModel.preview(), state: AppState(page: .mixer))
        .background(Theme.sidebar)
}

#Preview("Library sidebar: edited setup", traits: .fixedLayout(width: 232, height: 850)) {
    LibrarySidebar(model: SynthModel.preview(.unsentChanges), state: AppState(page: .mixer))
        .background(Theme.sidebar)
}

#Preview("Library sidebar: empty", traits: .fixedLayout(width: 232, height: 850)) {
    LibrarySidebar(model: SynthModel.preview(.disconnected), state: AppState(page: .mixer))
        .background(Theme.sidebar)
}

#Preview("Compare setups") {
    let model = SynthModel.preview(.unsentChanges)
    CompareView(saved: model.savedSetups[0], working: model.workingSetupSnapshot(), model: model)
}
#endif
