// SPDX-License-Identifier: GPL-3.0-or-later
import CoreGraphics
import Testing
@testable import Korg01WEditor

struct KeyWindowDragTests {
    /// 128 keys on a 1280-point bar: 10 points a key.
    private let width: CGFloat = 1280

    @Test func grabbingTheLeftEndMovesTheBottomKey() {
        let drag = KeyWindowDrag(startX: 600, width: width, low: 60, high: 100) // the left end is at x = 600
        #expect(drag.zone == .bottom)
        #expect(drag.window(atX: 500, width: width).low == 50 && drag.window(atX: 500, width: width).high == 100)
    }

    @Test func grabbingTheRightEndMovesTheTopKey() {
        let drag = KeyWindowDrag(startX: 1010, width: width, low: 60, high: 100) // the right end is at x = 1010
        #expect(drag.zone == .top)
        let w = drag.window(atX: 1110, width: width)
        #expect(w.low == 60 && w.high == 110)
    }

    @Test func grabbingTheMiddleSlidesTheWholeWindowKeepingItsWidth() {
        let drag = KeyWindowDrag(startX: 800, width: width, low: 60, high: 100)
        #expect(drag.zone == .move)
        let w = drag.window(atX: 900, width: width)
        #expect(w.low == 70 && w.high == 110)
    }

    @Test func aSlidingWindowStopsAtTheEndsOfTheKeyboard() {
        let drag = KeyWindowDrag(startX: 800, width: width, low: 60, high: 100)
        let right = drag.window(atX: 5000, width: width)
        #expect(right.high == 127 && right.high - right.low == 40)
        let left = drag.window(atX: -5000, width: width)
        #expect(left.low == 0 && left.high == 40)
    }

    @Test func anEndCannotCrossTheOtherEnd() {
        let bottom = KeyWindowDrag(startX: 600, width: width, low: 60, high: 100)
        #expect(bottom.window(atX: 1270, width: width) == (low: 100, high: 100))
        let top = KeyWindowDrag(startX: 1010, width: width, low: 60, high: 100)
        #expect(top.window(atX: 0, width: width) == (low: 60, high: 60))
    }

    @Test func clickingBeyondAnEndPullsThatEndToThePointer() {
        let drag = KeyWindowDrag(startX: 300, width: width, low: 60, high: 100) // left of the window
        #expect(drag.zone == .bottom)
        #expect(drag.window(atX: 300, width: width).low == 30)
    }

    @Test func anEndDoesNotJumpWhenGrabbedAFewPointsOff() {
        let drag = KeyWindowDrag(startX: 604, width: width, low: 60, high: 100)
        #expect(drag.window(atX: 604, width: width).low == 60, "no movement, no change")
    }

    @Test func aNarrowWindowPicksTheNearerEnd() {
        let drag = KeyWindowDrag(startX: 603, width: width, low: 60, high: 60) // both ends within reach
        #expect(drag.zone == .bottom)
    }
}
