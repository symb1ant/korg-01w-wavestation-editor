// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import SynthEngine

/// The Wavestation's setup library: the same sidebar as the 01/W's, listing Multiset setups. Loading a
/// setup puts its values on the strips and sends nothing; writing it to the SR is Send Setup (next step).
struct WavestationLibrarySidebar: View {
    let link: WavestationLink
    @Bindable var state: AppState

    @State private var search = ""
    @State private var selection: UUID?
    @State private var naming = false
    @State private var nameText = ""
    @State private var renaming: MultisetSetup?
    @State private var errorMessage: String?

    private var shown: [MultisetSetup] {
        let query = search.trimmingCharacters(in: .whitespaces).lowercased()
        return query.isEmpty ? link.savedSetups : link.savedSetups.filter { $0.name.lowercased().contains(query) }
    }

    private var selected: MultisetSetup? { link.savedSetups.first { $0.id == selection } }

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
                if link.savedSetups.isEmpty {
                    Text("No setups saved yet.\nConnect to the SR, then choose Save as New.")
                        .font(Theme.Fonts.condensed(13, .medium))
                        .multilineTextAlignment(.center).foregroundStyle(Theme.label).padding()
                }
            }

            if !link.libraryProblems.isEmpty {
                Label(link.libraryProblems.count == 1 ? "1 file couldn't be read." : "\(link.libraryProblems.count) files couldn't be read.", systemImage: "exclamationmark.triangle")
                    .font(Theme.Fonts.condensed(12, .medium)).foregroundStyle(Theme.ledPending)
                    .help(link.libraryProblems.joined(separator: "\n"))
            }

            Grid(horizontalSpacing: 6, verticalSpacing: 6) {
                GridRow {
                    sidebarButton("Import") { importSyx() }
                        .help("Import a Wavestation .syx file (a Multi Mode Setup dump) as a new setup")
                    sidebarButton("Save as New") { nameText = link.currentSetupName; naming = true }
                        .disabled(!link.isConnected || link.refreshStatus != .done)
                        .help("Save the strips as a new setup. Needs the SR's Multiset to have been read.")
                }
                GridRow {
                    sidebarButton("Save") { run { try link.saveChanges() } }
                        .disabled(link.currentSetupID == nil || !link.setupIsModified)
                        .help("Save your changes to the setup you loaded")
                    sidebarButton("Load Setup") { if let setup = selected { link.loadSetup(setup) } }
                        .disabled(selected == nil)
                        .help("Put the selected setup on the strips. Nothing is sent to the SR.")
                }
            }
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 12)
        .alert("Save Setup", isPresented: $naming) {
            TextField("Name", text: $nameText)
            Button("Save") { run { try link.saveAsNewSetup(name: cleaned(nameText)) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Saves the strips as a new setup.")
        }
        .onChange(of: state.saveAsNewRequested) { _, requested in
            if requested {
                state.saveAsNewRequested = false
                if link.isConnected, link.refreshStatus == .done {
                    nameText = link.currentSetupName
                    naming = true
                }
            }
        }
        .alert("Rename Setup", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $nameText)
            Button("Rename") { if let setup = renaming { run { try link.renameSetup(setup.id, to: cleaned(nameText)) } } }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Setup Library", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func row(_ setup: MultisetSetup, number: Int) -> some View {
        let isCurrent = setup.id == link.currentSetupID
        let isSelected = setup.id == selection
        let subtitle = Self.subtitle(multisetNumber: setup.multisetNumber, date: setup.modifiedAt)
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
                    Text(subtitle)
                        .font(Theme.Fonts.condensed(11, .medium))
                        .tracking(0.5)
                        .foregroundStyle(Theme.label)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if isCurrent { LED(link.setupIsModified ? .live : .synced) }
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
        .contextMenu {
            Button("Load") { link.loadSetup(setup) }
            Divider()
            Button("Rename…") { nameText = setup.name; renaming = setup }
            Button("Duplicate") { run { try link.duplicateSetup(setup) } }
            Button("Export…") { exportSyx(setup) }
            Divider()
            Button("Delete", role: .destructive) { run { try link.deleteSetup(setup.id) } }
        }
        .accessibilityLabel("\(setup.name), \(subtitle)\(isCurrent ? (link.setupIsModified ? ", current, edited" : ", current") : "")")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func sidebarButton(_ title: String, action: @escaping () -> Void) -> some View {
        LitButton(title: title, height: 30, unlitText: Theme.text, action: action)
    }

    private func cleaned(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? "Untitled setup" : trimmed
    }

    private func run(_ action: () throws -> some Any) {
        do { _ = try action() } catch { errorMessage = "\(error)" }
    }

    private func exportSyx(_ setup: MultisetSetup) {
        do {
            let data = try link.exportSyx(of: setup)
            FilePanels.saveSyx(data, suggestedName: "\(setup.name).syx", message: "Save this setup as a .syx file")
        } catch {
            errorMessage = "\(error)"
        }
    }

    private func importSyx() {
        guard let data = FilePanels.openSyx() else { return }
        run { try link.importSyx(data, name: "Imported Setup") }
    }

    /// The second line of a setup row: "MULTISET 3 · 20 OCT 18:42".
    static func subtitle(multisetNumber: Int, date: Date, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "d MMM HH:mm"
        return "MULTISET \(multisetNumber) · \(formatter.string(from: date))".uppercased()
    }
}

#if DEBUG
#Preview("Wavestation library", traits: .fixedLayout(width: 232, height: 600)) {
    WavestationLibrarySidebar(link: .inert(status: .connected(channel: 1), enabled: true, sampleMultiset: true), state: AppState(page: .mixer))
        .background(Theme.sidebar)
}
#endif
