// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import SwiftUI
import SynthEngine

/// The Wavestation SR's Library page: back up everything the SR stores to files, restore a backup, and look inside one without the
/// SR. There is no slot editing; a restore puts the file back whole, after saving what it replaces. Views only read
/// `link.librarian`; every send goes through it.
struct WavestationLibraryPage: View {
    let link: WavestationLink
    private var librarian: WavestationLibrarian { link.librarian }

    @State private var partsToBackUp: Set<WavestationLibraryPart> = [.everything]
    @State private var backups: [WavestationLibraryBackup] = []
    @State private var resultText = ""
    @State private var resultOK = true
    @State private var restoring: WavestationLibraryBackup?
    @State private var showAllBackups = false
    @State private var viewing: WavestationLibraryBackup?
    @State private var viewedBanks: [WavestationBackupBank] = []
    @State private var viewedBank = 0

    var body: some View {
        VStack(spacing: 0) {
            // Pinned above the scrolling page, so it is seen wherever the page is scrolled to.
            if librarian.isBusy { busyPanel.padding(.horizontal, 16).padding(.top, 12) }
            if !resultText.isEmpty, !librarian.isBusy {
                LibraryResultBanner(text: resultText, succeeded: resultOK) { resultText = "" }.padding(.horizontal, 16).padding(.top, 12)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    note
                    backUpPanel
                    backupsPanel
                    if viewing != nil { viewPanel }
                }
                .padding(16)
            }
        }
        .onAppear { backups = librarian.backups() }
        .confirmationDialog("Restore \(restoring?.contents ?? "") to the SR?", isPresented: Binding(get: { restoring != nil }, set: { if !$0 { restoring = nil } }),
                            titleVisibility: .visible) {
            Button("Restore", role: .destructive) {
                if let backup = restoring { Task { await restore(backup) } }
                restoring = nil
            }
            Button("Cancel", role: .cancel) { restoring = nil }
        } message: {
            Text(restoreMessage)
        }
    }

    private var restoreMessage: String {
        guard let backup = restoring else { return "" }
        let when = backup.date.formatted(date: .abbreviated, time: .shortened)
        return "This replaces everything the SR holds in these parts with the file from \(when). What the SR holds now is backed up first. "
            + "If the SR refuses it, switch Memory Protect off (GLOBAL page, Protect Int) and try again."
    }

    // MARK: Notes and progress

    private var note: some View {
        HStack(spacing: 8) {
            LED(.unknown)
            Text("The SR's memory is not kept for ever: old units lose it when the battery fails. A backup is a file on this Mac. The card slot is not included.")
                .font(Theme.Fonts.condensed(13, .medium)).foregroundStyle(Theme.label)
        }
    }

    private var busyPanel: some View {
        BusyBanner(title: librarian.step.isEmpty ? "Working with the SR…" : librarian.step, detail: nil,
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
                ForEach(WavestationLibraryPart.allCases) { part in
                    LitButton(title: part.title, isOn: partsToBackUp.contains(part), height: 28, toggles: true) { toggle(part) }
                        .frame(width: part == .performanceMap ? 138 : 96)
                }
                Spacer()
                LitButton(title: "Back Up", isOn: !partsToBackUp.isEmpty && librarian.unavailableReason == nil, height: 28) {
                    Task { await backUp() }
                }
                .frame(width: 100)
                .disabled(partsToBackUp.isEmpty || librarian.unavailableReason != nil)
                .help(librarian.unavailableReason ?? "Read the ticked parts from the SR and save them as a file")
            }
            Text("Everything is RAM1, RAM2, RAM3, the Multisets, the global settings, the scales and the Performance Map, and takes a minute or more.")
                .engraved(11, tracking: 0.6)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .consolePanel()
    }

    /// Everything already holds every other part, so ticking it clears them and ticking another clears it.
    private func toggle(_ part: WavestationLibraryPart) {
        if part == .everything {
            partsToBackUp = partsToBackUp.contains(.everything) ? [] : [.everything]
        } else {
            partsToBackUp.remove(.everything)
            if partsToBackUp.contains(part) { partsToBackUp.remove(part) } else { partsToBackUp.insert(part) }
        }
    }

    private func backUp() async {
        report(await librarian.backUp(WavestationLibraryPart.allCases.filter(partsToBackUp.contains)))
    }

    // MARK: Backups

    private static let backupsShown = 6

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
                row(backup)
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

    private func row(_ backup: WavestationLibraryBackup) -> some View {
        HStack(spacing: 12) {
            Text(backup.date.formatted(date: .abbreviated, time: .standard)).readout(12, weight: .medium)
                .frame(width: 230, alignment: .leading)
            LCDDisplay(padding: EdgeInsets(top: 4, leading: 8, bottom: 4, trailing: 8)) {
                LCDText(backup.contents, size: 12, face: .condensed, tracking: 1)
            }
            .frame(width: 300, alignment: .leading)
            Text(WavestationLibrarian.sizeText(backup.size)).engraved(10, tracking: 0.6).lineLimit(1)
                .frame(width: 70, alignment: .trailing)
            Spacer()
            Button("View") { show(backup) }
                .buttonStyle(LitButtonStyle(isOn: viewing == backup, height: 24, fontSize: 11, secondary: true)).fixedSize()
                .help("List the performances in this backup, without the SR")
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([backup.url]) }
                .buttonStyle(LitButtonStyle(isOn: false, height: 24, fontSize: 11, secondary: true)).fixedSize()
            Button("Restore") { restoring = backup }
                .buttonStyle(LitButtonStyle(isOn: false, height: 24, fontSize: 11, secondary: true)).fixedSize()
                .disabled(librarian.unavailableReason != nil)
                .help(librarian.unavailableReason ?? "Send this backup to the SR (what it holds now is backed up first)")
        }
    }

    private func restore(_ backup: WavestationLibraryBackup) async {
        report(await librarian.restore(backup))
        if viewing != nil { show(viewing!) }
    }

    // MARK: View

    private func show(_ backup: WavestationLibraryBackup) {
        viewing = backup
        viewedBanks = librarian.performanceBanks(in: backup)
        viewedBank = 0
    }

    private var viewPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text("Performances in \(viewing?.date.formatted(date: .abbreviated, time: .shortened) ?? "")").panelTitle()
                Spacer()
                ForEach(Array(viewedBanks.enumerated()), id: \.offset) { index, bank in
                    LitButton(title: bank.label, isOn: viewedBank == index, height: 26, toggles: true) { viewedBank = index }.frame(width: 80)
                }
                Button("Close") { viewing = nil }
                    .buttonStyle(LitButtonStyle(isOn: false, height: 26, fontSize: 11, secondary: true)).fixedSize()
            }
            if viewedBanks.indices.contains(viewedBank) {
                let bank = viewedBanks[viewedBank]
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 6)], spacing: 6) {
                    ForEach(Array(bank.names.enumerated()), id: \.offset) { index, name in
                        HStack(spacing: 6) {
                            Text(String(format: "%02d", index)).font(Theme.Fonts.mono(11, .semibold)).foregroundStyle(Theme.label)
                            Text(name).font(Theme.Fonts.mono(12, .medium)).foregroundStyle(Theme.accent).lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 8)
                        .frame(height: 26)
                        .background(Theme.lcd, in: RoundedRectangle(cornerRadius: Theme.Radius.button))
                        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.button).stroke(Color.black, lineWidth: 1))
                        .accessibilityElement(children: .combine)
                    }
                }
            } else {
                Text("This backup holds no performances (it has only the parts you ticked).")
                    .font(Theme.Fonts.condensed(13, .medium)).foregroundStyle(Theme.label)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .consolePanel()
    }
}

#if DEBUG
#Preview("Wavestation Library page: empty", traits: .fixedLayout(width: 1208, height: 780)) {
    WavestationLibraryPage(link: .inert(status: .connected(channel: 1), enabled: true, sampleMultiset: true)).background(Theme.window)
}
#endif
