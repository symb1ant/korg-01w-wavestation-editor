// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import SynthEngine

/// The menu bar: keyboard shortcuts for the everyday actions, view switching, and the Debug menu.
struct AppCommands: Commands {
    let model: SynthModel
    let link: WavestationLink
    let state: AppState
    @Environment(\.openWindow) private var openWindow
    @AppStorage(DeveloperMode.key) private var developerMenu = false

    /// Whether the Wavestation SR is the tab showing. The shared commands act on the tab showing; the 01/W's own are
    /// greyed while the SR is.
    private var onSR: Bool { state.shownSynth(wavestationEnabled: link.isEnabled) == .wavestationSR }
    /// The SR's Multi page: the Multiset commands belong to it, not to the Library page, where their buttons are hidden.
    private var onSRMulti: Bool { onSR && state.wavestationTab == .multi }

    var body: some Commands {
        // One window, so there is nothing to put under File > New: "New Window" is removed (New Setup is the 01/W's, in its menu).
        CommandGroup(replacing: .newItem) {}

        // The standard Help menu has nothing to show without a Help Book, so it opens the shortcuts instead.
        CommandGroup(replacing: .help) {
            Button("Keyboard Shortcuts") { openWindow(id: ShortcutsView.windowID) }
                .keyboardShortcut("/", modifiers: [.command, .shift])
        }

        // One menu for each synth, with all of its commands. The two menus share their shortcuts (⌘R, ⌘↩, ⌘S, ⇧⌘S), which is
        // fine because each menu's items are greyed unless its synth's tab is the one showing, so only one can fire.
        CommandMenu("01/W FD") {
            Button("New Setup") { startNewSetup(model: model, state: state) }
                .keyboardShortcut(AppShortcut.newSetup)
                .disabled(onSR)
            Divider()
            Button("Refresh") {
                if model.hasUnsentChanges { state.pendingDiscard = .refresh } else { Task { await model.refresh() } }
            }
            .keyboardShortcut(AppShortcut.refresh)
            .disabled(onSR || model.refreshDisabledReason != nil)
            Button("Send Setup") { Task { await model.sendSetup() } }
                .keyboardShortcut(AppShortcut.sendSetup)
                .disabled(onSR || !model.canSendSetup)
            Divider()
            Button("Save Changes") { try? model.saveChanges() }
                .keyboardShortcut(AppShortcut.saveChanges)
                .disabled(onSR || model.currentSetupID == nil || !model.setupIsModified)
            Button("Save as New…") { state.saveAsNewRequested = true }
                .keyboardShortcut(AppShortcut.saveAsNew)
                .disabled(onSR)
            Divider()
            Button("Read Program Names") { Task { await model.readProgramNames() } }
                .disabled(onSR || !model.canReadProgramData)
            Button("Import Program Names…") {
                if let data = FilePanels.openSyx() { model.importProgramNamesFile(data) }
            }
            .disabled(onSR)
            Divider()
            Button("Mixer") { state.go(to: .mixer) }.keyboardShortcut(AppShortcut.mixer).disabled(onSR)
            Button("Effects") { state.go(to: .effects) }.keyboardShortcut(AppShortcut.effects).disabled(onSR)
            Button("Data") { state.go(to: .library) }.disabled(onSR)
            Button("Program") { state.go(to: .program) }.disabled(onSR)
            Button("Combination") { state.go(to: .combination) }.disabled(onSR)
        }

        CommandMenu("Wavestation SR") {
            Button("Refresh") {
                if link.hasUnsentChanges { state.pendingDiscard = .wavestationRefresh } else { Task { await link.refresh() } }
            }
            .keyboardShortcut(AppShortcut.refresh)
            .disabled(!onSRMulti || link.refreshDisabledReason != nil)
            Button("Send Setup") { Task { await link.sendSetup() } }
                .keyboardShortcut(AppShortcut.sendSetup)
                .disabled(!onSRMulti || link.sendSetupDisabledReason != nil)
            Divider()
            Button("Save Changes") { try? link.saveChanges() }
                .keyboardShortcut(AppShortcut.saveChanges)
                .disabled(!onSRMulti || link.currentSetupID == nil || !link.setupIsModified)
            Button("Save as New…") { state.saveAsNewRequested = true }
                .keyboardShortcut(AppShortcut.saveAsNew)
                .disabled(!onSRMulti)
        }

        CommandGroup(after: .toolbar) {
            Divider()
            Button("01/W FD") { state.activeSynth = .korg01WFD }.keyboardShortcut(AppShortcut.show01W)
            Button("Wavestation SR") { state.activeSynth = .wavestationSR }
                .keyboardShortcut(AppShortcut.showWavestation)
                .disabled(!link.isEnabled)
            Divider()
            Button("MIDI Setup…") { state.showMIDISetup = true }
        }

        // The tools for working on the app (the MIDI monitor, the 01/W's test sends and sweeps). Hidden unless the
        // developer preference is on; they are all for the 01/W.
        if developerMenu {
            CommandMenu("Developer") {
                Button(state.showMonitor ? "Hide MIDI Monitor" : "Show MIDI Monitor") { state.showMonitor.toggle() }
                    .keyboardShortcut(AppShortcut.monitor)
                Button("Timing…") { state.showTiming = true }
                Divider()
                Button("Test Write Without Changes (01/W)") { Task { await model.testWriteWithoutChanges() } }
                    .disabled(!model.canSendSetup)
                Toggle("Apply Live State After Send (01/W)", isOn: Binding(get: { model.applyLiveStateAfterSend }, set: { model.applyLiveStateAfterSend = $0 }))
                Button("Show Backups Folder (01/W)") { NSWorkspace.shared.open(model.backupsFolderURL) }
                Divider()
                Button("Save Last Song Data…") { Task { saveSysEx(await model.lastCapture().dump, suggestedName: "song-data.syx") } }
                Button("Save Last Mode Data…") { Task { saveSysEx(await model.lastCapture().mode, suggestedName: "mode-data.syx") } }
                Button("Read Program Data…") { Task { await readAndSavePrograms() } }
                    .disabled(!model.canReadProgramData)
                Divider()
                // Each saves its file by itself (no dialog) and writes its result in the Capture Log window. Run them top to bottom.
                Menu("Capture from 01/W") {
                    ForEach(Array(CaptureKind.allCases.enumerated()), id: \.element) { index, kind in
                        Button("\(index + 1). \(kind.title)") {
                            openWindow(id: CaptureLogView.windowID)
                            Task { await model.captures.run(kind) }
                        }
                        .disabled(model.captures.unavailableReason != nil)
                    }
                }
                Button("Show Capture Log") { openWindow(id: CaptureLogView.windowID) }
                Button("Show Captures Folder") {
                    try? FileManager.default.createDirectory(at: model.captures.folder, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(model.captures.folder)
                }
                Divider()
                Button("Test Parameter Change: VDF 1 Cutoff (01/W)") { Task { _ = await model.programEditor.testCutoffSweep() } }
                    .disabled(!model.programEditor.isOpen)
                Divider()
                Button("Sweep All Volumes (Gentle)") { Task { await model.runSweep(intervalMillis: 50) } }
                    .disabled(model.isProbing || model.isSweeping)
                Button("Sweep All Volumes (Fast)") { Task { await model.runSweep(intervalMillis: 16) } }
                    .disabled(model.isProbing || model.isSweeping)
            }
        }
    }

    /// Reads all 200 programs from the synth (about 13 seconds), then asks where to save them.
    @MainActor
    private func readAndSavePrograms() async {
        guard await model.readProgramData(), let bytes = await model.lastProgramCapture() else { return }
        saveSysEx(bytes, suggestedName: "program-data.syx")
    }

    /// Asks where to save the last SysEx received, for adding a real capture to Fixtures/.
    @MainActor
    private func saveSysEx(_ bytes: [UInt8]?, suggestedName: String) {
        guard let bytes else {
            NSSound.beep()
            return
        }
        FilePanels.saveSyx(Data(bytes), suggestedName: suggestedName,
                           message: "Save the last data received from the synth. You can add it to the project's Fixtures folder.")
    }
}

/// Starts a new setup, asking first if that would lose settings that are not saved anywhere.
@MainActor
func startNewSetup(model: SynthModel, state: AppState) {
    if model.newSetupNeedsConfirmation { state.pendingDiscard = .newSetup } else { model.newSetup() }
}
