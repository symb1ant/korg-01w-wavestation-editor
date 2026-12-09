// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

/// A dark LCD window with amber text: the program on a strip, the song display in the toolbar,
/// an effect's type. Put `LCDText` lines (or any views) inside.
struct LCDDisplay<Content: View>: View {
    var padding = EdgeInsets(top: 6, leading: 6, bottom: 5, trailing: 6)
    var alignment: HorizontalAlignment = .leading
    var spacing: CGFloat = 2
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: alignment, spacing: spacing, content: content)
            .padding(padding)
            .background(Theme.lcd, in: RoundedRectangle(cornerRadius: Theme.Radius.button))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.button).stroke(Color.black, lineWidth: 1))
            .insetShadow(cornerRadius: Theme.Radius.button)
    }
}

/// One line of LCD text. `dim` is the second-line colour (program name, mode); `face` picks the
/// mono readout font or the condensed label font (the strip's label line is condensed upper case).
struct LCDText: View {
    enum Face { case mono, condensed }

    let text: String
    var size: CGFloat = 12
    var weight: Font.Weight = .medium
    var face: Face = .mono
    var dim = false
    var tracking: CGFloat = 0

    init(_ text: String, size: CGFloat = 12, weight: Font.Weight = .medium, face: Face = .mono, dim: Bool = false, tracking: CGFloat = 0) {
        self.text = text
        self.size = size
        self.weight = weight
        self.face = face
        self.dim = dim
        self.tracking = tracking
    }

    var body: some View {
        Text(text)
            .font(face == .mono ? Theme.Fonts.mono(size, weight) : Theme.Fonts.condensed(size, weight))
            .tracking(tracking)
            .textCase(face == .condensed ? .uppercase : nil)
            .foregroundStyle(dim ? Theme.lcdDim : Theme.accent)
            .lineLimit(1)
            .truncationMode(.tail)
    }
}
