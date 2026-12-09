// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

/// Tabs inside a page (Program: Oscillators, Pitch, Filter…), in the page switch's style at a smaller size: a recessed strip with the
/// chosen tab raised.
struct SubTabs: View {
    let titles: [String]
    @Binding var selection: String

    var body: some View {
        HStack(spacing: 0) {
            ForEach(titles, id: \.self) { title in
                let selected = title == selection
                Button { selection = title } label: {
                    Text(title)
                        .font(Theme.Fonts.condensed(12, .bold))
                        .tracking(1.2)
                        .textCase(.uppercase)
                        .lineLimit(1)
                        .fixedSize()
                        .foregroundStyle(selected ? Color(hex: 0xF2F3F5) : Theme.label)
                        .padding(.horizontal, 12)
                        .frame(height: 26)
                        .background(selected ? Theme.panelEdgeTop : Color.clear, in: RoundedRectangle(cornerRadius: Theme.Radius.button))
                        .overlay(alignment: .top) {
                            if selected { Rectangle().fill(Color.white.opacity(0.1)).frame(height: 1).padding(.horizontal, 1) }
                        }
                        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.button).stroke(selected ? Color.black : Color.clear, lineWidth: 1))
                        .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.button))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(title) tab")
                .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            }
        }
        .padding(3)
        .background(Theme.recessDeep, in: RoundedRectangle(cornerRadius: Theme.Radius.toolbar))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.toolbar).stroke(Color.black, lineWidth: 1))
        .fixedSize()
    }
}
