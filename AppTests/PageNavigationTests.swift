// SPDX-License-Identifier: GPL-3.0-or-later
import Testing
@testable import Korg01WEditor

@MainActor
struct PageNavigationTests {
    @Test func leavingAnEditorPageWithUnwrittenEditsAsksFirstAndStaysPut() {
        let state = AppState(page: .program)
        state.hasUnwrittenEdits = { true }
        state.go(to: .combination)
        #expect(state.page == .program, "the page being left is not replaced before the answer")
        if case let .leaveProgram(target)? = state.pendingDiscard { #expect(target == .combination) } else { Issue.record("no prompt") }
    }

    @Test func leavingWithNothingUnwrittenJustGoes() {
        let state = AppState(page: .program)
        state.hasUnwrittenEdits = { false }
        state.go(to: .combination)
        #expect(state.page == .combination && state.pendingDiscard == nil)
    }

    @Test func otherPagesNeverAsk() {
        let state = AppState(page: .mixer)
        state.hasUnwrittenEdits = { true }
        state.go(to: .effects)
        #expect(state.page == .effects && state.pendingDiscard == nil)
    }
}
