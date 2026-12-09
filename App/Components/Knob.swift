// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import SwiftUI

/// The geometry of a rotary knob, kept apart from the view so it can be tested: the pointer sweeps
/// 270° from −135° (fully anticlockwise) to +135°, with straight up in the middle.
enum KnobMath {
    static let startAngle = -135.0
    static let sweep = 270.0
    /// Points of drag for a full sweep, normally and with Option held.
    static let travel = 150.0
    static let fineTravel = 600.0

    /// Where `value` sits in `range`, 0…1 (clamped).
    static func fraction(of value: Double, in range: ClosedRange<Double>) -> Double {
        let span = range.upperBound - range.lowerBound
        guard span > 0 else { return 0 }
        return min(max((value - range.lowerBound) / span, 0), 1)
    }

    /// The pointer angle in degrees, 0 being straight up.
    static func angle(forFraction fraction: Double) -> Double {
        startAngle + min(max(fraction, 0), 1) * sweep
    }

    /// The value after dragging `translationY` points from `start` (dragging up, a negative
    /// translation, turns it up). `travel` is how many points a full sweep takes.
    static func value(draggedFrom start: Double, translationY: Double, in range: ClosedRange<Double>, travel: Double = KnobMath.travel) -> Double {
        let span = range.upperBound - range.lowerBound
        let moved = start - translationY / travel * span
        return min(max(moved, range.lowerBound), range.upperBound)
    }

    /// The part of the sweep a value arc covers, as fractions 0…1 along the sweep with `from <= to`.
    /// A signed parameter (`fromCentre`) draws from straight up to the pointer, otherwise from the start.
    static func arc(forFraction fraction: Double, fromCentre: Bool) -> (from: Double, to: Double) {
        let f = min(max(fraction, 0), 1)
        guard fromCentre else { return (0, f) }
        return (min(f, 0.5), max(f, 0.5))
    }
}

/// A rotary knob: a dark well, a cap with a highlight and a pointer. Drag up or down to change it;
/// double-click to reset. With `showsArc` an accent arc around the cap shows the value.
struct Knob: View {
    let value: Double
    let range: ClosedRange<Double>
    /// What a double-click sets it to.
    let resetTo: Double
    var diameter: CGFloat = 40
    /// The colour of the dark well the cap sits in: `Theme.well` on a strip, the surface colour
    /// around the knob on the effects page, where the well merges into its group.
    var wellColor: Color = Theme.well
    var showsArc = false
    /// For signed parameters: the arc runs from straight up instead of from the start.
    var arcFromCentre = false
    /// VoiceOver: what the knob is, and its value in words ("4.9 s").
    let label: String
    var valueText: String?
    let onChange: (Double) -> Void

    @Environment(\.isEnabled) private var isEnabled
    @State private var clicks = ClickTimer()
    @State private var dragStart: Double?

    private var fraction: Double { KnobMath.fraction(of: value, in: range) }

    /// Geometry from the design mockup: a strip knob (40) is a bare well with a 32 pt
    /// cap; knobs with a value ring (balance 46, effects 54) have a 3 pt ring, a well inside it, and
    /// a 34 or 40 pt cap with a 11 or 13 pt pointer.
    private var ringWidth: CGFloat { showsArc ? 3 : 0 }
    private var capInset: CGFloat { showsArc ? (diameter >= 50 ? 7 : 6) : 4 }
    private var pointerLength: CGFloat { showsArc && diameter >= 50 ? 13 : 11 }

    var body: some View {
        ZStack {
            if showsArc {
                // The ring: a grey track along the whole sweep with the accent part on top.
                let arc = KnobMath.arc(forFraction: fraction, fromCentre: arcFromCentre)
                KnobArc(from: 0, to: 1)
                    .stroke(Theme.control, style: StrokeStyle(lineWidth: ringWidth, lineCap: .butt))
                    .padding(ringWidth / 2)
                KnobArc(from: arc.from, to: arc.to)
                    .stroke(Theme.accent, style: StrokeStyle(lineWidth: ringWidth, lineCap: .butt))
                    .padding(ringWidth / 2)
                    .opacity(isEnabled ? 1 : 0.4)
                Circle().fill(wellColor).padding(ringWidth)
            } else {
                Circle().fill(wellColor)
                    .insetShadow(cornerRadius: diameter / 2, radius: 1.5)
            }
            cap
        }
        .frame(width: diameter, height: diameter)
        .contentShape(Circle())
        .gesture(drag)
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue(valueText ?? "\(Int(value.rounded()))")
        .accessibilityAdjustableAction { direction in
            let step = (range.upperBound - range.lowerBound) / 20
            switch direction {
            case .increment: onChange(min(value + step, range.upperBound))
            case .decrement: onChange(max(value - step, range.lowerBound))
            @unknown default: break
            }
        }
    }

    private var cap: some View {
        let capDiameter = diameter - capInset * 2
        return ZStack {
            Circle()
                .fill(RadialGradient(colors: [Color(hex: 0x4A4E55), Color(hex: 0x24272B)],
                                     center: UnitPoint(x: 0.35, y: 0.3), startRadius: 0, endRadius: capDiameter * 0.7))
                .overlay(Circle().stroke(Color.black, lineWidth: 1))
                .shadow(color: .black.opacity(0.6), radius: 1.5, y: 2)
            // The pointer: a 2 pt line 3 pt below the cap's top edge, turned to the value.
            Capsule()
                .fill(isEnabled ? Color(hex: 0xF2F3F5) : Theme.scale)
                .frame(width: 2, height: pointerLength)
                .offset(y: -capDiameter / 2 + 3 + pointerLength / 2)
                .rotationEffect(.degrees(KnobMath.angle(forFraction: fraction)))
        }
        .frame(width: capDiameter, height: capDiameter)
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { drag in
                guard isEnabled else { return }
                let start = dragStart ?? value
                dragStart = start
                // Holding Option slows the knob right down, for parameters with many steps (delay times).
                let travel = NSEvent.modifierFlags.contains(.option) ? KnobMath.fineTravel : KnobMath.travel
                onChange(KnobMath.value(draggedFrom: start, translationY: drag.translation.height, in: range, travel: travel))
            }
            .onEnded { drag in
                defer { dragStart = nil }
                guard isEnabled else { return }
                let moved = abs(drag.translation.width) > 3 || abs(drag.translation.height) > 3
                if clicks.registerEnd(moved: moved) { onChange(resetTo) }
            }
    }
}

/// An arc along the knob's sweep from `from` to `to` (fractions 0…1 of the 270°).
private struct KnobArc: Shape {
    let from: Double
    let to: Double

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard to > from else { return path }
        // SwiftUI angles start at 3 o'clock and run clockwise; the knob's 0° is straight up.
        let start = Angle.degrees(KnobMath.angle(forFraction: from) - 90)
        let end = Angle.degrees(KnobMath.angle(forFraction: to) - 90)
        path.addArc(center: CGPoint(x: rect.midX, y: rect.midY), radius: min(rect.width, rect.height) / 2,
                    startAngle: start, endAngle: end, clockwise: false)
        return path
    }
}
