// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import Testing
@testable import Korg01WEditor

struct ShortcutTests {
    @Test func everyShortcutHasADistinctKeyCombination() {
        let combos = AppShortcut.allCases.map(\.display)
        #expect(Set(combos).count == combos.count, "\(combos)")
    }

    @Test func theDisplayedKeysMatchTheMenus() {
        #expect(AppShortcut.sendSetup.display == "⌘↩")
        #expect(AppShortcut.saveAsNew.display == "⇧⌘S")
        #expect(AppShortcut.monitor.display == "⌥⌘M")
        #expect(AppShortcut.refresh.display == "⌘R")
        #expect(AppShortcut.mixer.display == "⌘1" && AppShortcut.effects.display == "⌘2")
    }

    @Test func everyShortcutIsListedUnderAHeadingTheWindowShows() {
        let shown = Set(["Both synths (the tab showing)", "01/W FD only", "Window", "Developer"])
        #expect(AppShortcut.allCases.allSatisfy { shown.contains($0.group) })
    }
}
