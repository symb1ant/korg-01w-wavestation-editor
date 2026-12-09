// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import SynthEngine
import UniformTypeIdentifiers

/// The 01/W's Library page: back up everything the synth stores to files, restore it, and rearrange programs and
/// combinations. Views only read `model.librarian` and its banks; every send and every write goes through them.
struct LibraryPage: View {
    let model: SynthModel
    /// Asks the window to edit a stored slot on the Program or Combination page.
    var onEdit: (SlotKind, Int) -> Void = { _, _ in }
    private var librarian: Librarian { model.librarian }

    @State private var partsToBackUp: Set<LibraryPart> = [.everything]
    @State private var backups: [LibraryBackup] = []
    @State private var resultText = ""
    @State private var resultOK = true
    @State private var restoring: LibraryBackup?
    @State private var showAllBackups = false
    @State private var kind: SlotKind = .program
    @State private var bankIndex = 0
    @State private var selection: Int?
    @State private var swapFrom: Int?
    @State private var renaming: Int?
    @State private var renameText = ""
    @State private var confirmWrite = false
    @State private var confirmReload = false

    private var bank: SoundBank { kind == .program ? librarian.programs : librarian.combinations }

    var body: some View {
        VStack(spacing: 0) {
            // Pinned above the scrolling page, so it is seen wherever the page is scrolled to.
            if librarian.isBusy { busyPanel.padding(.horizontal, 16).padding(.top, 12) }
            if !resultText.isEmpty, !librarian.isBusy {
                LibraryResultBanner(text: resultText, succeeded: resultOK) { resultText = "" }.padding(.horizontal, 16).padding(.top, 12)
            }
            page
        }
    }

    private var page: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                modeNote
                backUpPanel
                backupsPanel
                soundsPanel
            }
            .padding(16)
        }
        .onAppear { backups = librarian.backups() }
        .confirmationDialog("Restore \(restoring?.part.title ?? "") to the synth?", isPresented: Binding(get: { restoring != nil }, set: { if !$0 { restoring = nil } }),
                            titleVisibility: .visible) {
            Button("Restore", role: .destructive) {
                if let backup = restoring { Task { await restore(backup) } }
                restoring = nil
            }
            Button("Cancel", role: .cancel) { restoring = nil }
        } message: {
            Text(restoreMessage)
        }
        .confirmationDialog("Write \(bank.pendingSlots.count) changed \(kind.noun)\(bank.pendingSlots.count == 1 ? "" : "s") to the synth?",
                            isPresented: $confirmWrite, titleVisibility: .visible) {
            Button("Write Changes", role: .destructive) { Task { await write() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(writeMessage)
        }
        .confirmationDialog("Read from the synth again?", isPresented: $confirmReload, titleVisibility: .visible) {
            Button("Discard Changes and Read", role: .destructive) { Task { await bank.loadFromSynth() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The \(bank.pendingSlots.count) changed slot\(bank.pendingSlots.count == 1 ? "" : "s") that are not written yet will be lost.")
        }
        .sheet(item: Binding(get: { renaming.map(SlotID.init) }, set: { renaming = $0?.value })) { slot in
            renameSheet(slot.value)
        }
    }

    private var restoreMessage: String {
        guard let backup = restoring else { return "" }
        let when = backup.date.formatted(date: .abbreviated, time: .shortened)
        return "This replaces the synth's \(backup.part.title.lowercased()) with the file from \(when). What the synth holds now is backed up first."
    }

    private var writeMessage: String {
        "These slots will be overwritten: \(bank.writeSummary). All \(kind.noun)s are backed up first, and the synth is switched to \(kind.mode.name) mode for a few seconds."
    }

    // MARK: Notes and progress

    private var modeNote: some View {
        HStack(spacing: 8) {
            LED(.unknown)
            Text("Backing up and restoring work in any mode. Writing programs or combinations puts the synth in Program or Combination mode for a few seconds, then back.")
                .font(Theme.Fonts.condensed(13, .medium)).foregroundStyle(Theme.label)
        }
    }

    private var busyPanel: some View {
        BusyBanner(title: librarian.step.isEmpty ? "Working with the synth…" : librarian.step,
                   detail: librarian.bytesReceived > 0 ? "\(librarian.bytesReceived.formatted()) bytes received" : nil,
                   onStop: { Task { await librarian.stopWaiting() } })
    }

    private func report(_ result: LibraryResult) {
        resultText = result.text
        resultOK = result.succeeded
        backups = librarian.backups()
    }

    // MARK: Back up

    private var backUpPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Back Up").panelTitle()
            HStack(spacing: 8) {
                ForEach(LibraryPart.allCases) { part in
                    LitButton(title: part.title, isOn: partsToBackUp.contains(part), height: 28, toggles: true) {
                        if partsToBackUp.contains(part) { partsToBackUp.remove(part) } else { partsToBackUp.insert(part) }
                    }
                    .frame(width: 112)
                }
                Spacer()
                LitButton(title: "Back Up", isOn: !partsToBackUp.isEmpty && librarian.unavailableReason == nil, height: 28) {
                    Task { await backUp() }
                }
                .frame(width: 100)
                .disabled(partsToBackUp.isEmpty || librarian.unavailableReason != nil)
                .help(librarian.unavailableReason ?? "Read the ticked parts from the synth and save them as files")
            }
            Text("Everything takes 25 to 95 seconds; Combinations about 10, Programs about 13.").engraved(11, tracking: 0.6)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .consolePanel()
    }

    private func backUp() async {
        let parts = LibraryPart.allCases.filter(partsToBackUp.contains)
        report(await librarian.backUp(parts))
    }

    // MARK: Backups

    private var backupsPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Backups").panelTitle()
                Spacer()
                Button("Show Folder") { NSWorkspace.shared.open(librarian.folder) }
                    .buttonStyle(LitButtonStyle(isOn: false, height: 24, fontSize: 11, secondary: true)).fixedSize()
                    .disabled(!FileManager.default.fileExists(atPath: librarian.folder.path))
            }
            if backups.isEmpty {
                Text("No backups yet.").font(Theme.Fonts.condensed(13, .medium)).foregroundStyle(Theme.label)
            }
            ForEach(showAllBackups ? backups : Array(backups.prefix(Self.backupsShown))) { backup in
                HStack(spacing: 12) {
                    LCDDisplay(padding: EdgeInsets(top: 4, leading: 8, bottom: 4, trailing: 8)) {
                        LCDText(backup.part.title, size: 12, face: .condensed, tracking: 1)
                    }
                    .frame(width: 130)
                    Text(backup.date.formatted(date: .abbreviated, time: .standard)).readout(12, weight: .medium)
                    Text(Self.contents(of: backup.part)).engraved(10, tracking: 0.6).lineLimit(1)
                    Spacer()
                    if backup.part == .programs || backup.part == .combinations {
                        Button("View") {
                            kind = backup.part == .programs ? .program : .combination
                            bank.load(backup: backup)
                            bankIndex = 0
                        }
                        .buttonStyle(LitButtonStyle(isOn: false, height: 24, fontSize: 11, secondary: true)).fixedSize()
                        .help("Show this backup's \(backup.part.title.lowercased()) below, read-only")
                    }
                    Button("Restore") { restoring = backup }
                        .buttonStyle(LitButtonStyle(isOn: false, height: 24, fontSize: 11, secondary: true)).fixedSize()
                        .disabled(librarian.unavailableReason != nil)
                        .help(librarian.unavailableReason ?? "Send this backup to the synth (the current one is backed up first)")
                }
            }
            if backups.count > Self.backupsShown {
                Button(showAllBackups ? "Show Latest \(Self.backupsShown)" : "Show All \(backups.count)") { showAllBackups.toggle() }
                    .buttonStyle(LitButtonStyle(isOn: false, height: 24, fontSize: 11, secondary: true)).fixedSize()
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .consolePanel()
    }

    private static let backupsShown = 6

    private static func contents(of part: LibraryPart) -> String {
        switch part {
        case .everything: "Programs, combinations, drum kits, global settings and the song"
        case .programs: "200 programs"
        case .combinations: "200 combinations"
        case .drums: "The four drum kits"
        case .global: "Global settings"
        }
    }

    private func restore(_ backup: LibraryBackup) async {
        report(await librarian.restore(backup))
        // The names the Mixer shows and the grids may be out of date.
        if backup.part == .programs || backup.part == .everything { await librarian.programs.loadFromSynth() }
    }

    // MARK: Programs and combinations

    private var soundsPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text("Sounds").panelTitle()
                Spacer()
                LitButton(title: "Programs", isOn: kind == .program, height: 26, toggles: true) { kind = .program; selection = nil; swapFrom = nil }
                    .frame(width: 100)
                LitButton(title: "Combinations", isOn: kind == .combination, height: 26, toggles: true) { kind = .combination; selection = nil; swapFrom = nil }
                    .frame(width: 112)
            }
            HStack(spacing: 8) {
                LitButton(title: "Bank A", isOn: bankIndex == 0, height: 26, toggles: true) { bankIndex = 0 }.frame(width: 80)
                LitButton(title: "Bank B", isOn: bankIndex == 1, height: 26, toggles: true) { bankIndex = 1 }.frame(width: 80)
                Text(sourceText).engraved(11, tracking: 1).padding(.leading, 6)
                Spacer()
                Button("Read from Synth") {
                    if bank.hasPending { confirmReload = true } else { Task { await bank.loadFromSynth() } }
                }
                .buttonStyle(LitButtonStyle(isOn: false, height: 26, fontSize: 11, secondary: true)).fixedSize()
                .disabled(librarian.unavailableReason != nil)
                .help(librarian.unavailableReason ?? "Read all 200 from the synth (about 10 to 13 seconds)")
                Button("Discard") { bank.discardChanges() }
                    .buttonStyle(LitButtonStyle(isOn: false, height: 26, fontSize: 11, secondary: true)).fixedSize()
                    .disabled(!bank.hasPending)
                LitButton(title: bank.hasPending ? "Write Changes (\(bank.pendingSlots.count))" : "Write Changes",
                          isOn: bank.hasPending && librarian.unavailableReason == nil, tint: Theme.ledLive, height: 26, fontSize: 11) {
                    confirmWrite = true
                }
                .frame(width: 150)
                .disabled(!bank.hasPending || librarian.unavailableReason != nil)
                .help(librarian.unavailableReason ?? "Store the changed slots in the synth, after a backup")
            }
            if !bank.message.isEmpty {
                Text(bank.message).font(Theme.Fonts.condensed(13, .medium)).foregroundStyle(Theme.text).fixedSize(horizontal: false, vertical: true)
            }
            if bank.isLoaded {
                grid
                Text(swapFrom.map { "Click the slot to swap \(SoundBank.slotName($0)) with." } ?? "Double-click a slot to edit it live. Drag a slot onto another to copy it. Right-click for more.")
                    .engraved(11, tracking: 0.6)
            } else {
                Text("Read from the synth to see its \(kind == .program ? "programs" : "combinations"), or View a backup above.")
                    .font(Theme.Fonts.condensed(13, .medium)).foregroundStyle(Theme.label)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .consolePanel()
    }

    private var sourceText: String {
        switch bank.source {
        case .none: "Not read yet"
        case .synth: "Showing what the synth holds"
        case let .backup(name): "Showing backup \(name.prefix(15)) (read-only)"
        }
    }

    private var grid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 6)], spacing: 6) {
            ForEach(bankIndex * 100 ..< bankIndex * 100 + 100, id: \.self) { slot in
                cell(slot)
            }
        }
    }

    private func cell(_ slot: Int) -> some View {
        let pending = bank.isPending(slot)
        let selected = selection == slot
        return HStack(spacing: 6) {
            LED(pending ? .live : (bank.isEditable ? .synced : .unknown))
            Text(SoundBank.slotName(slot)).font(Theme.Fonts.mono(11, .semibold)).foregroundStyle(Theme.label)
            Text(bank.name(slot)).font(Theme.Fonts.mono(12, .medium)).foregroundStyle(pending ? Theme.ledLive : Theme.accent).lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .frame(height: 26)
        .background(Theme.lcd, in: RoundedRectangle(cornerRadius: Theme.Radius.button))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.button).stroke(selected || swapFrom == slot ? Theme.accent : Color.black, lineWidth: 1))
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { if canEdit(slot) { onEdit(kind, slot) } }
        .onTapGesture {
            if let from = swapFrom {
                bank.swap(from, slot)
                swapFrom = nil
            }
            selection = slot
        }
        .draggable("slot:\(slot)")
        .dropDestination(for: String.self) { items, _ in
            guard bank.isEditable, let text = items.first, text.hasPrefix("slot:"), let from = Int(text.dropFirst(5)) else { return false }
            bank.copy(from: from, to: slot)
            return true
        }
        .contextMenu {
            Button("Edit on the \(kind == .program ? "Program" : "Combination") Page") { onEdit(kind, slot) }.disabled(!canEdit(slot))
            Divider()
            Button("Rename…") { renameText = bank.name(slot); renaming = slot }.disabled(!bank.isEditable)
            Button("Swap With…") { swapFrom = slot }.disabled(!bank.isEditable)
            Button("Revert") { bank.revert(slot) }.disabled(!bank.isPending(slot))
            Divider()
            Button("Import…") {
                if let data = FilePanels.openSyx() { bank.importItem(data, into: slot) }
            }
            .disabled(!bank.isEditable)
            Button("Export…") {
                if let bytes = bank.exportItem(slot) {
                    FilePanels.saveSyx(Data(bytes), suggestedName: "\(kind.noun)-\(SoundBank.slotName(slot))-\(bank.name(slot)).syx",
                                       message: "Save this \(kind.noun) as a file you can import into any slot.")
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(SoundBank.slotName(slot)) \(bank.name(slot))\(pending ? ", not written" : "")")
    }

    /// A stored slot can be edited live when the grid shows the synth's own contents and the slot has no unwritten change here
    /// (the editor reads the slot from the synth, so a pending change would not be in it).
    private func canEdit(_ slot: Int) -> Bool { bank.source == .synth && !bank.isPending(slot) && librarian.unavailableReason == nil }

    private func write() async {
        report(await bank.writeChanges())
    }

    private func renameSheet(_ slot: Int) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Rename \(SoundBank.slotName(slot))").panelTitle()
            TextField("Name", text: $renameText)
                .textFieldStyle(.roundedBorder)
                .font(Theme.Fonts.mono(14, .medium))
                .frame(width: 220)
                .onChange(of: renameText) { _, text in
                    let cleaned = String(text.unicodeScalars.filter { (0x20 ... 0x7E).contains($0.value) }.prefix(10).map(Character.init))
                    if cleaned != text { renameText = cleaned }
                }
                .onSubmit { finishRename(slot) }
            Text("Up to 10 letters, digits and symbols.").engraved(11, tracking: 0.6)
            HStack {
                Spacer()
                Button("Cancel") { renaming = nil }.keyboardShortcut(.cancelAction)
                Button("Rename") { finishRename(slot) }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .background(Theme.panel)
        .preferredColorScheme(.dark)
    }

    private func finishRename(_ slot: Int) {
        bank.rename(slot, to: renameText)
        renaming = nil
    }
}

private struct SlotID: Identifiable {
    let value: Int
    var id: Int { value }
}
