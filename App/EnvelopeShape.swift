// SPDX-License-Identifier: GPL-3.0-or-later
import CoreGraphics

/// The outline of one of a program's envelope generators as a list of points, drawn schematically: each stage's width follows its
/// time setting (0…99) and each level is the setting itself, so the drawing shows the shape you are building, not seconds. The
/// stages follow the manual's Table 1: start → attack → decay (to the break point) → slope (to the sustain level) → a held
/// sustain → release. Pure, so it is tested without a screen.
struct EnvelopeShape: Equatable {
    /// Points from left to right: x in stage units (0 at the start), y in −99…+99 (or 0…99).
    var points: [CGPoint]
    /// The index of the point where the sustain begins and where it ends (the held part is drawn dashed), or nil if none.
    var sustain: ClosedRange<Int>?
    /// Whether levels can go below zero (then the zero line is drawn in the middle).
    var isSigned: Bool

    /// The width of the held sustain, in stage units.
    static let sustainWidth: CGFloat = 40
    /// A stage of time `t` is this wide: a minimum so a time of 0 still shows as a step, plus the time itself.
    static func width(_ time: Int) -> CGFloat { 6 + CGFloat(min(max(time, 0), 99)) * 0.9 }

    /// Appends a point `time` stage-units after the last one.
    private static func step(_ points: inout [CGPoint], time: Int, level: Int) {
        points.append(CGPoint(x: (points.last?.x ?? 0) + width(time), y: CGFloat(level)))
    }

    /// The amplifier envelope: from 0 up to the attack level, down to the break point, along the slope to the sustain level,
    /// held, then down to 0 on release.
    static func amplifier(attackTime: Int, attackLevel: Int, decayTime: Int, breakPoint: Int, slopeTime: Int, sustainLevel: Int,
                          releaseTime: Int) -> EnvelopeShape {
        var p = [CGPoint(x: 0, y: 0)]
        step(&p, time: attackTime, level: attackLevel)
        step(&p, time: decayTime, level: breakPoint)
        step(&p, time: slopeTime, level: sustainLevel)
        let sustainStart = p.count - 1
        p.append(CGPoint(x: p.last!.x + sustainWidth, y: CGFloat(sustainLevel)))
        step(&p, time: releaseTime, level: 0)
        return EnvelopeShape(points: p, sustain: sustainStart ... sustainStart + 1, isSigned: false)
    }

    /// The filter envelope: as the amplifier's, with signed levels and a release level.
    static func filter(attackTime: Int, attackLevel: Int, decayTime: Int, breakPoint: Int, slopeTime: Int, sustainLevel: Int,
                       releaseTime: Int, releaseLevel: Int) -> EnvelopeShape {
        var shape = amplifier(attackTime: attackTime, attackLevel: attackLevel, decayTime: decayTime, breakPoint: breakPoint,
                              slopeTime: slopeTime, sustainLevel: sustainLevel, releaseTime: releaseTime)
        shape.points[shape.points.count - 1].y = CGFloat(releaseLevel)
        shape.isSigned = true
        return shape
    }

    /// The pitch envelope: from the start level to the attack level, decaying to 0 (the played pitch), held, then to the release level.
    static func pitch(startLevel: Int, attackTime: Int, attackLevel: Int, decayTime: Int, releaseTime: Int, releaseLevel: Int) -> EnvelopeShape {
        var p = [CGPoint(x: 0, y: CGFloat(startLevel))]
        step(&p, time: attackTime, level: attackLevel)
        step(&p, time: decayTime, level: 0)
        let sustainStart = p.count - 1
        p.append(CGPoint(x: p.last!.x + sustainWidth, y: 0))
        step(&p, time: releaseTime, level: releaseLevel)
        return EnvelopeShape(points: p, sustain: sustainStart ... sustainStart + 1, isSigned: true)
    }

    /// The wave shaping envelope: from the start level, decaying to the sustain level, then held (no release).
    static func waveShaping(startLevel: Int, decayTime: Int, sustainLevel: Int) -> EnvelopeShape {
        var p = [CGPoint(x: 0, y: CGFloat(startLevel))]
        step(&p, time: decayTime, level: sustainLevel)
        let sustainStart = p.count - 1
        p.append(CGPoint(x: p.last!.x + sustainWidth, y: CGFloat(sustainLevel)))
        return EnvelopeShape(points: p, sustain: sustainStart ... sustainStart + 1, isSigned: false)
    }

    var totalWidth: CGFloat { points.last?.x ?? 0 }
}
