// SPDX-License-Identifier: GPL-3.0-or-later
import CoreGraphics
import Testing
@testable import Korg01WEditor

struct EnvelopeShapeTests {
    @Test func amplifierShapeFollowsTheStages() {
        let shape = EnvelopeShape.amplifier(attackTime: 0, attackLevel: 99, decayTime: 50, breakPoint: 60, slopeTime: 20, sustainLevel: 40, releaseTime: 30)
        #expect(shape.points.map(\.y) == [0, 99, 60, 40, 40, 0])
        #expect(shape.points[1].x == EnvelopeShape.width(0))
        #expect(shape.points.map(\.x) == shape.points.map(\.x).sorted())
        #expect(shape.sustain == 3 ... 4 && !shape.isSigned)
        #expect(shape.points[4].x - shape.points[3].x == EnvelopeShape.sustainWidth)
    }

    @Test func longerTimesDrawWiderStages() {
        let slow = EnvelopeShape.amplifier(attackTime: 90, attackLevel: 99, decayTime: 0, breakPoint: 99, slopeTime: 0, sustainLevel: 99, releaseTime: 0)
        let fast = EnvelopeShape.amplifier(attackTime: 5, attackLevel: 99, decayTime: 0, breakPoint: 99, slopeTime: 0, sustainLevel: 99, releaseTime: 0)
        #expect(slow.points[1].x > fast.points[1].x)
    }

    @Test func filterEndsAtItsReleaseLevelAndIsSigned() {
        let shape = EnvelopeShape.filter(attackTime: 10, attackLevel: 80, decayTime: 10, breakPoint: -20, slopeTime: 10, sustainLevel: -50,
                                         releaseTime: 10, releaseLevel: -99)
        #expect(shape.points.last?.y == -99 && shape.isSigned)
    }

    @Test func pitchStartsAtItsStartLevelAndSettlesAtZero() {
        let shape = EnvelopeShape.pitch(startLevel: -40, attackTime: 5, attackLevel: 30, decayTime: 20, releaseTime: 10, releaseLevel: 15)
        #expect(shape.points.map(\.y) == [-40, 30, 0, 0, 15])
        #expect(shape.isSigned)
    }

    @Test func waveShapingHasNoRelease() {
        let shape = EnvelopeShape.waveShaping(startLevel: 99, decayTime: 40, sustainLevel: 20)
        #expect(shape.points.map(\.y) == [99, 20, 20])
    }

    @Test func timesAreClamped() {
        #expect(EnvelopeShape.width(-5) == EnvelopeShape.width(0))
        #expect(EnvelopeShape.width(500) == EnvelopeShape.width(99))
    }
}
