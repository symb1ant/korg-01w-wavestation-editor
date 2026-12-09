// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

/// The geometry of a vertical fader, apart from the view so it can be tested. The cap is 26 pt
/// tall and its centre travels the track, so at 127 it is at the top and at 0 at the bottom.
enum FaderMath {
    static let capHeight: CGFloat = 26
    static let maximum = 127

    /// 0…1, clamped.
    static func fraction(of value: Int) -> Double {
        Double(min(max(value, 0), maximum)) / Double(maximum)
    }

    /// The cap's top edge, measured from the top of the track.
    static func capTop(value: Int, height: CGFloat) -> CGFloat {
        CGFloat(1 - fraction(of: value)) * max(height - capHeight, 0)
    }

    /// The value for a pointer at `y` (from the top of the track): the cap's centre follows the pointer.
    static func value(forPointerY y: CGFloat, height: CGFloat) -> Int {
        let travel = max(height - capHeight, 1)
        let f = 1 - Double((y - capHeight / 2) / travel)
        return Int((min(max(f, 0), 1) * Double(maximum)).rounded())
    }

    /// The centre of the scale mark for a fraction of the travel, 0 at the top.
    static func markY(index: Int, count: Int, height: CGFloat) -> CGFloat {
        capHeight / 2 + CGFloat(index) / CGFloat(max(count - 1, 1)) * max(height - capHeight, 0)
    }
}

/// A vertical level fader 0–127: a black slot, a thin accent line up to the cap, a grey cap with a
/// white centre line, and a scale (127, 96, 64, 32, 0) on the left. Drag to set it; double-click
/// to return it to `resetTo`.
struct Fader: View {
    let value: Int
    let label: String
    var resetTo = 127
    let onChange: (Int) -> Void

    @State private var clicks = ClickTimer()

    private let scale = ["127", "—", "96", "—", "64", "—", "32", "—", "0"]

    var body: some View {
        GeometryReader { geometry in
            let height = geometry.size.height
            HStack(alignment: .top, spacing: 6) {
                // Scale marks, centred on the heights the cap's centre reaches.
                ZStack(alignment: .topTrailing) {
                    ForEach(scale.indices, id: \.self) { index in
                        Text(scale[index])
                            .font(Theme.Fonts.mono(8, .regular))
                            .foregroundStyle(Theme.scale)
                            .position(x: 8, y: FaderMath.markY(index: index, count: scale.count, height: height))
                    }
                }
                .frame(width: 16, height: height) // "127" in 8 pt mono is about 14 pt wide; 16 + 6 + 30 fits a 66 pt strip
                .accessibilityHidden(true)

                ZStack(alignment: .top) {
                    RoundedRectangle(cornerRadius: 3).fill(Theme.slot)
                        .frame(width: 6)
                        .insetShadow(cornerRadius: 3, radius: 1.5)
                        .frame(maxHeight: .infinity)
                    // The accent line from the bottom up to the cap.
                    let top = FaderMath.capTop(value: value, height: height) + FaderMath.capHeight / 2
                    RoundedRectangle(cornerRadius: 1).fill(Theme.accent.opacity(0.85))
                        .frame(width: 2, height: max(height - top, 0))
                        .offset(y: top)
                        .frame(maxHeight: .infinity, alignment: .top)
                    cap
                        .offset(y: FaderMath.capTop(value: value, height: height))
                }
                .frame(width: 30, height: height)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { drag in onChange(FaderMath.value(forPointerY: drag.location.y, height: height)) }
                        .onEnded { drag in
                            if clicks.registerEnd(moved: abs(drag.translation.height) > 3) { onChange(resetTo) }
                        }
                )
            }
            .frame(maxWidth: .infinity)
        }
        .frame(minHeight: 90, maxHeight: .infinity)
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue("\(value)")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: onChange(min(value + 5, FaderMath.maximum))
            case .decrement: onChange(max(value - 5, 0))
            @unknown default: break
            }
        }
    }

    private var cap: some View {
        RoundedRectangle(cornerRadius: 3)
            .fill(LinearGradient(stops: [.init(color: Color(hex: 0x5A5F66), location: 0), .init(color: Color(hex: 0x2F3237), location: 0.45),
                                         .init(color: Color(hex: 0x26292D), location: 0.55), .init(color: Color(hex: 0x3D4147), location: 1)],
                                 startPoint: .top, endPoint: .bottom))
            .overlay(RoundedRectangle(cornerRadius: 3).stroke(Color.black, lineWidth: 1))
            .overlay(Rectangle().fill(Color(hex: 0xE8EAED)).frame(height: 2).padding(.horizontal, 3))
            .shadow(color: .black.opacity(0.6), radius: 2, y: 3)
            .frame(width: 30, height: FaderMath.capHeight)
    }
}
