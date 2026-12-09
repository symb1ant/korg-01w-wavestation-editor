// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Testing
@testable import Korg01WEditor

struct ClickTimerTests {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    @Test func twoQuickClicksAreADoubleClick() {
        let timer = ClickTimer()
        #expect(!timer.registerEnd(moved: false, at: t0))
        #expect(timer.registerEnd(moved: false, at: t0.addingTimeInterval(0.2)))
    }

    @Test func slowClicksAreNot() {
        let timer = ClickTimer()
        #expect(!timer.registerEnd(moved: false, at: t0))
        #expect(!timer.registerEnd(moved: false, at: t0.addingTimeInterval(1)))
    }

    @Test func aDragIsNeverAClickAndBreaksTheSequence() {
        let timer = ClickTimer()
        #expect(!timer.registerEnd(moved: false, at: t0))
        #expect(!timer.registerEnd(moved: true, at: t0.addingTimeInterval(0.1))) // dragged: not a click
        #expect(!timer.registerEnd(moved: false, at: t0.addingTimeInterval(0.2))) // so this starts over
    }

    @Test func aDoubleClickIsUsedUpSoATripleDoesNotResetAgain() {
        let timer = ClickTimer()
        _ = timer.registerEnd(moved: false, at: t0)
        #expect(timer.registerEnd(moved: false, at: t0.addingTimeInterval(0.1)))
        #expect(!timer.registerEnd(moved: false, at: t0.addingTimeInterval(0.2)))
    }
}
