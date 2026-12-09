// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

/// Tells a double-click from a single click. A click that ends within `interval` of the last one,
/// without being dragged, is a double-click. A plain class, because it only holds a timestamp and
/// must not trigger a redraw.
final class ClickTimer {
    private var lastClick: Date?
    let interval: TimeInterval

    init(interval: TimeInterval = 0.35) {
        self.interval = interval
    }

    /// Call when a gesture ends. `moved` is true if the pointer travelled (a drag, not a click).
    func registerEnd(moved: Bool, at now: Date = Date()) -> Bool {
        guard !moved else {
            lastClick = nil
            return false
        }
        if let last = lastClick, now.timeIntervalSince(last) <= interval {
            lastClick = nil
            return true
        }
        lastClick = now
        return false
    }
}

/// A horizontal slider that jumps to `resetTo` when double-clicked. SwiftUI's own `Slider` can't
/// do that reliably on macOS, so this one is drawn and handled here.
struct ValueSlider: View {
    let value: Double
    let range: ClosedRange<Double>
    /// Where a double-click puts it.
    let resetTo: Double
    /// Fill from the middle (for pan) instead of from the left.
    var fillFromCentre = false
    let label: String
    let onChange: (Double) -> Void

    @State private var clicks = ClickTimer()
    private let thumb: CGFloat = 16

    var body: some View {
        GeometryReader { geometry in
            let usable = max(geometry.size.width - thumb, 1)
            let fraction = (value - range.lowerBound) / (range.upperBound - range.lowerBound)
            let thumbX = thumb / 2 + CGFloat(fraction) * usable
            let centreX = thumb / 2 + usable / 2
            let fillStart = fillFromCentre ? min(thumbX, centreX) : thumb / 2
            let fillEnd = fillFromCentre ? max(thumbX, centreX) : thumbX

            ZStack(alignment: .leading) {
                Capsule().fill(Theme.slot).frame(height: 4)
                Capsule().fill(Theme.accent.opacity(0.85))
                    .frame(width: max(fillEnd - fillStart, 0), height: 4)
                    .offset(x: fillStart)
                Circle().fill(Color(hex: 0xE8EAED))
                    .frame(width: thumb, height: thumb)
                    .shadow(radius: 1)
                    .offset(x: thumbX - thumb / 2)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        let f = min(max((drag.location.x - thumb / 2) / usable, 0), 1)
                        onChange(range.lowerBound + Double(f) * (range.upperBound - range.lowerBound))
                    }
                    .onEnded { drag in
                        if clicks.registerEnd(moved: abs(drag.translation.width) > 3) { onChange(resetTo) }
                    }
            )
        }
        .frame(height: 20)
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue("\(Int(value.rounded()))")
        .accessibilityAdjustableAction { direction in
            let step = (range.upperBound - range.lowerBound) / 20
            switch direction {
            case .increment: onChange(min(value + step, range.upperBound))
            case .decrement: onChange(max(value - step, range.lowerBound))
            @unknown default: break
            }
        }
    }
}

#if DEBUG
#Preview("Value slider") {
    @Previewable @State var plain = 40.0
    @Previewable @State var pan = 64.0
    VStack(spacing: 16) {
        ValueSlider(value: plain, range: 0 ... 127, resetTo: 0, label: "Plain") { plain = $0 }
        ValueSlider(value: pan, range: 0 ... 127, resetTo: 64, fillFromCentre: true, label: "Pan") { pan = $0 }
    }
    .padding()
    .frame(width: 260)
}
#endif
