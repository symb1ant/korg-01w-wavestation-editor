// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

extension View {
    /// A sunken look: a soft shadow just inside the top edge, as on the LCDs, wells and fader slots.
    /// SwiftUI has no inner shadow, so a blurred dark stroke is clipped to the shape.
    func insetShadow(cornerRadius: CGFloat, radius: CGFloat = 2, opacity: Double = 0.8, offsetY: CGFloat = 1) -> some View {
        overlay(
            RoundedRectangle(cornerRadius: cornerRadius)
                .stroke(Color.black.opacity(opacity), lineWidth: radius * 2)
                .blur(radius: radius)
                .offset(y: offsetY)
                .mask(RoundedRectangle(cornerRadius: cornerRadius))
                .allowsHitTesting(false)
        )
    }
}
