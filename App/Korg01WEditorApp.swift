// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import SwiftUI
import SynthEngine

/// `@main` marks the entry point, like `static void Main` in C#.
@main
struct Korg01WEditorApp: App {
    /// `@State` keeps these alive for the life of the app, like fields on the application object.
    @State private var model = SynthModel()
    @State private var link = WavestationLink()
    @State private var state = AppState()

    init() {
        // One window shows the one synth, so there is nothing for a second tab to be: switching this
        // off removes Show Tab Bar, Show All Tabs and the tab bar's "+" button.
        NSWindow.allowsAutomaticWindowTabbing = false
    }

    var body: some Scene {
        WindowGroup("01/W FD & Wavestation SR Editor") {
            ContentView(model: model, link: link, state: state)
        }
        // The top bar is part of the window's content, so the system title bar must be transparent and
        // untitled (`WindowConfigurator` centres the traffic lights in the bar).
        .windowStyle(.hiddenTitleBar)
        // The size the design was drawn at, where all 16 strips fit; macOS remembers the user's own size afterwards.
        .defaultSize(width: 1440, height: 900)
        .commands { AppCommands(model: model, link: link, state: state) }

        // Opened from the Help menu. One small fixed window.
        Window("Keyboard Shortcuts", id: ShortcutsView.windowID) {
            ShortcutsView()
        }
        .windowResizability(.contentSize)

        // Opened from the Developer menu when a capture runs.
        Window("Capture Log", id: CaptureLogView.windowID) {
            CaptureLogView(runner: model.captures)
        }
        .defaultSize(width: 640, height: 420)
    }
}
