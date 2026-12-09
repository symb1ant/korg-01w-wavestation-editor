// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

/// The arithmetic of a stepper, apart from the view so it can be tested.
enum Stepping {
    /// `value` moved by `delta` and kept inside `range`.
    static func moved(_ value: Int, by delta: Int, in range: ClosedRange<Int>) -> Int {
        min(max(value + delta, range.lowerBound), range.upperBound)
    }
}

/// ◀ value ▶ : a number between two small arrow keys, for a channel, transpose, detune or a
/// modulation amount. `.plain` shows the value as bare mono text (the strip's channel); `.lcd` puts
/// it in an amber LCD between larger arrows (Track Settings).
struct StepperArrows: View {
    enum Look { case plain, lcd }

    @Binding var value: Int
    let range: ClosedRange<Int>
    /// VoiceOver: what is being stepped ("Track 3 channel").
    let label: String
    var look: Look = .plain
    var step = 1
    var format: (Int) -> String = { String($0) }
    /// The LCD's text size in `.lcd` (14 pt in Track Settings).
    var lcdTextSize: CGFloat = 14
    /// The arrow keys' size when it should differ from the look's default (the effects page uses 18 × 28).
    var arrowSize: CGSize?
    var plainValueWeight: Font.Weight = .semibold
    /// Width reserved for the number in `.plain`, so two-digit changes don't move the arrows.
    var valueWidth: CGFloat = 18

    var body: some View {
        HStack(spacing: look == .plain ? 3 : 4) {
            arrow(direction: -1)
            switch look {
            case .plain:
                Text(format(value))
                    .font(Theme.Fonts.mono(13, plainValueWeight))
                    .foregroundStyle(Theme.textValue)
                    .frame(minWidth: valueWidth)
                    .lineLimit(1)
            case .lcd:
                LCDDisplay(padding: EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 8), alignment: .center) {
                    // As tall as the arrow keys: the height goes on the text, inside the LCD's background.
                    LCDText(format(value), size: lcdTextSize, weight: .semibold).frame(maxWidth: .infinity, minHeight: 34)
                }
            }
            arrow(direction: 1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(format(value))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: value = Stepping.moved(value, by: step, in: range)
            case .decrement: value = Stepping.moved(value, by: -step, in: range)
            @unknown default: break
            }
        }
    }

    private func arrow(direction: Int) -> some View {
        let size = arrowSize ?? (look == .plain ? CGSize(width: 14, height: 18) : CGSize(width: 26, height: 34))
        let atEnd = direction < 0 ? value <= range.lowerBound : value >= range.upperBound
        return Button {
            value = Stepping.moved(value, by: direction * step, in: range)
        } label: {
            ArrowGlyph(pointsRight: direction > 0)
                .fill(Theme.buttonText)
                .frame(width: 9, height: 9)
                .frame(width: size.width, height: size.height)
                .background(Theme.controlSmall, in: RoundedRectangle(cornerRadius: 2))
                .overlay(RoundedRectangle(cornerRadius: 2).stroke(Theme.controlSmallEdge, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .opacity(atEnd ? 0.4 : 1)
        .disabled(atEnd)
        .accessibilityHidden(true)
    }
}

/// A small solid triangle pointing left or right.
struct ArrowGlyph: Shape {
    let pointsRight: Bool

    func path(in rect: CGRect) -> Path {
        var path = Path()
        if pointsRight {
            path.move(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        } else {
            path.move(to: CGPoint(x: rect.maxX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        }
        path.closeSubpath()
        return path
    }
}

/// One small arrow key (◀ or ▶) in the console style: the stepper's, the song display's and the
/// effect type row's arrows.
struct ArrowKey: View {
    let pointsRight: Bool
    var size = CGSize(width: 26, height: 34)
    var isEnabled = true
    /// VoiceOver and the tooltip: "Previous effect type".
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ArrowGlyph(pointsRight: pointsRight)
                .fill(Theme.buttonText)
                .frame(width: 9, height: 9)
                .frame(width: size.width, height: size.height)
                .background(Theme.controlSmall, in: RoundedRectangle(cornerRadius: Theme.Radius.button))
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.button).stroke(Theme.controlSmallEdge, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.4)
        .help(label)
        .accessibilityLabel(label)
    }
}
