// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import SynthEngine

/// How an LED is drawn: shape and colour both carry the meaning, so it reads without colour
/// (the design's sync-state LEDs).
struct LEDStyle: Equatable {
    enum Shape: Equatable { case circle, diamond, square, triangle, ring }

    var shape: Shape
    var color: Color
    /// Lit shapes glow; the triangle and the ring do not (as in the mockup).
    var glows: Bool

    static let synced = LEDStyle(shape: .circle, color: Theme.ledSynced, glows: true)
    static let live = LEDStyle(shape: .diamond, color: Theme.ledLive, glows: true)
    static let pending = LEDStyle(shape: .square, color: Theme.ledPending, glows: true)
    static let conflict = LEDStyle(shape: .triangle, color: Theme.ledConflict, glows: false)
    static let unknown = LEDStyle(shape: .ring, color: Theme.ledUnknown, glows: false)
    /// A warning in the message line: the triangle in amber, so it differs from an error by colour only
    /// within the same "needs attention" shape.
    static let warning = LEDStyle(shape: .triangle, color: Theme.ledPending, glows: false)
}

extension FieldState {
    var ledStyle: LEDStyle {
        switch self {
        case .synced: .synced
        case .live: .live
        case .pending: .pending
        case .conflict: .conflict
        case .unknown: .unknown
        }
    }

    /// The legend text beside each LED (`mixer.png`).
    var legendText: String {
        switch self {
        case .synced: "Same as synth"
        case .live: "Not sent"
        case .pending: "Sending"
        case .conflict: "Different"
        case .unknown: "Not read"
        }
    }
}

/// A 7 pt indicator light: filled circle, diamond, filled square, triangle or hollow ring.
struct LED: View {
    let style: LEDStyle

    init(_ state: FieldState) { style = state.ledStyle }
    init(style: LEDStyle) { self.style = style }

    var body: some View {
        shape
            .frame(width: 10, height: 10) // room for the diamond and the 10×8 triangle
            .accessibilityHidden(true) // the owning control says what the state is (see `StateMarker`)
    }

    @ViewBuilder private var shape: some View {
        switch style.shape {
        case .circle:
            Circle().fill(style.color).frame(width: 7, height: 7).glow(style)
        case .diamond:
            Rectangle().fill(style.color).frame(width: 7, height: 7).rotationEffect(.degrees(45)).glow(style)
        case .square:
            Rectangle().fill(style.color).frame(width: 7, height: 7).glow(style)
        case .triangle:
            LEDTriangle().fill(style.color).frame(width: 10, height: 8)
        case .ring:
            Circle().strokeBorder(style.color, lineWidth: 1.5).frame(width: 7, height: 7)
        }
    }
}

private struct LEDTriangle: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

private extension View {
    @ViewBuilder func glow(_ style: LEDStyle) -> some View {
        if style.glows { shadow(color: style.color.opacity(0.75), radius: 6) } else { self }
    }
}
