// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

/// An envelope drawn as a line over a faint fill, with a dot at each stage and the held sustain dashed. Schematic: see `EnvelopeShape`.
struct EnvelopeView: View {
    let shape: EnvelopeShape
    var height: CGFloat = 64

    var body: some View {
        Canvas { context, size in
            let inset: CGFloat = 6
            let width = size.width - inset * 2, drawHeight = size.height - inset * 2
            let low: CGFloat = shape.isSigned ? -99 : 0
            func point(_ p: CGPoint) -> CGPoint {
                CGPoint(x: inset + p.x / max(shape.totalWidth, 1) * width, y: inset + (99 - p.y) / (99 - low) * drawHeight)
            }
            let base = point(CGPoint(x: 0, y: shape.isSigned ? 0 : 0)).y
            // The zero line (the middle when signed, the bottom when not).
            var zero = Path()
            zero.move(to: CGPoint(x: inset, y: base))
            zero.addLine(to: CGPoint(x: size.width - inset, y: base))
            context.stroke(zero, with: .color(Theme.scale.opacity(0.5)), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))

            let points = shape.points.map(point)
            guard let first = points.first else { return }
            var fill = Path()
            fill.move(to: CGPoint(x: first.x, y: base))
            for p in points { fill.addLine(to: p) }
            fill.addLine(to: CGPoint(x: points.last!.x, y: base))
            fill.closeSubpath()
            context.fill(fill, with: .color(Theme.accent.opacity(0.14)))

            for index in 1 ..< points.count {
                var segment = Path()
                segment.move(to: points[index - 1])
                segment.addLine(to: points[index])
                let held = shape.sustain.map { $0.contains(index - 1) && $0.contains(index) } ?? false
                context.stroke(segment, with: .color(Theme.accent),
                               style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round, dash: held ? [4, 3] : []))
            }
            for p in points {
                context.fill(Path(ellipseIn: CGRect(x: p.x - 2.5, y: p.y - 2.5, width: 5, height: 5)), with: .color(Theme.accent))
            }
        }
        .frame(height: height)
        .frame(maxWidth: .infinity)
        .background(Theme.sidebar, in: RoundedRectangle(cornerRadius: Theme.Radius.toolbar))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.toolbar).stroke(Color.black, lineWidth: 1))
        .help("The envelope's shape. Each stage is as wide as its time and as high as its level; it is a sketch, not to scale in seconds.")
        .accessibilityHidden(true)
    }
}
