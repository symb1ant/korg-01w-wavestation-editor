// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import Testing
@testable import Korg01WEditor
import SynthEngine

@MainActor
struct AppSmokeTests {
    @Test func contentViewBuildsAroundAModel() {
        _ = ContentView(model: SynthModel())
    }
}

@MainActor
struct WindowTabbingTests {
    @Test func theAppSwitchesOffWindowTabs() {
        NSWindow.allowsAutomaticWindowTabbing = true // as macOS has it by default
        _ = Korg01WEditorApp()
        #expect(NSWindow.allowsAutomaticWindowTabbing == false)
    }
}
