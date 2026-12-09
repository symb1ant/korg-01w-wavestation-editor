// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import SynthEngine

/// The preference that shows the developer tools (the Developer menu and the MIDI monitor). They are for working on the app, not
/// for playing, so they are hidden by default. Switch them on with `defaults write <the app's bundle id> developerMenu -bool YES`
/// (the bundle id is in `project.yml`), and off again with `-bool NO`.
enum DeveloperMode {
    static let key = "developerMenu"
}

/// The app's keyboard shortcuts, in one place so the menus and the Keyboard Shortcuts window
/// (Help menu) cannot disagree. Menu items attach one with `.keyboardShortcut(AppShortcut.refresh)`.
enum AppShortcut: CaseIterable {
    case newSetup, refresh, sendSetup, saveChanges, saveAsNew, mixer, effects, monitor, show01W, showWavestation

    var title: String {
        switch self {
        case .newSetup: "New Setup"
        case .refresh: "Refresh from the Synth"
        case .sendSetup: "Send Setup"
        case .saveChanges: "Save Changes"
        case .saveAsNew: "Save as New Setup"
        case .mixer: "Show Mixer"
        case .effects: "Show Effects"
        case .monitor: "Show or Hide the MIDI Monitor (developer menu)"
        case .show01W: "Show the 01/W FD"
        case .showWavestation: "Show the Wavestation SR"
        }
    }

    var key: KeyEquivalent {
        switch self {
        case .newSetup: "n"
        case .refresh: "r"
        case .sendSetup: .return
        case .saveChanges, .saveAsNew: "s"
        case .mixer: "1"
        case .effects: "2"
        case .monitor: "m"
        case .show01W: "1"
        case .showWavestation: "2"
        }
    }

    var modifiers: EventModifiers {
        switch self {
        case .saveAsNew: [.command, .shift]
        // ⌘1 and ⌘2 already switch pages, so the synths take ⌥⌘1 and ⌥⌘2.
        case .monitor, .show01W, .showWavestation: [.command, .option]
        default: .command
        }
    }

    /// For the shortcuts window: "⇧⌘S", "⌥⌘M", "⌘↩". Modifiers in the system's order: ⌃ ⌥ ⇧ ⌘.
    var display: String {
        var text = ""
        if modifiers.contains(.control) { text += "⌃" }
        if modifiers.contains(.option) { text += "⌥" }
        if modifiers.contains(.shift) { text += "⇧" }
        if modifiers.contains(.command) { text += "⌘" }
        return text + (key == .return ? "↩" : String(key.character).uppercased())
    }

    /// The heading the shortcut is listed under.
    var group: String {
        switch self {
        case .refresh, .sendSetup, .saveChanges, .saveAsNew: "Both synths (the tab showing)"
        case .newSetup, .mixer, .effects: "01/W FD only"
        case .show01W, .showWavestation: "Window"
        case .monitor: "Developer"
        }
    }
}

extension AppShortcut {
    static func shortcut(for kind: SynthKind) -> AppShortcut {
        switch kind {
        case .korg01WFD: .show01W
        case .wavestationSR: .showWavestation
        }
    }
}

extension View {
    func keyboardShortcut(_ shortcut: AppShortcut) -> some View {
        keyboardShortcut(shortcut.key, modifiers: shortcut.modifiers)
    }
}

/// The Help menu's Keyboard Shortcuts window: the menu shortcuts above, then the mouse tips that
/// have no menu item.
struct ShortcutsView: View {
    static let windowID = "shortcuts"
    @AppStorage(DeveloperMode.key) private var developerMenu = false
    private var groups: [String] { ["Both synths (the tab showing)", "01/W FD only", "Window"] + (developerMenu ? ["Developer"] : []) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Keyboard Shortcuts").font(.title3.bold())

            ForEach(groups, id: \.self) { group in
                VStack(alignment: .leading, spacing: 4) {
                    Text(group).font(.headline)
                    ForEach(AppShortcut.allCases.filter { $0.group == group }, id: \.self) { shortcut in
                        row(shortcut.title, shortcut.display)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Editing").font(.headline)
                row("Undo", "⌘Z")
                row("Redo", "⇧⌘Z")
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Mouse").font(.headline)
                row("Reset a pan slider to the centre", "Double-click")
                row("Reset a volume fader to 127", "Double-click")
                row("Reset an effect slider to its starting value", "Double-click")
                row("Describe any control", "Hover")
            }
        }
        .padding(20)
        .frame(width: 400)
    }

    private func row(_ title: String, _ keys: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(keys).monospacedDigit().foregroundStyle(.secondary)
        }
    }
}

#if DEBUG
#Preview("Keyboard shortcuts") {
    ShortcutsView()
}
#endif
