// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

/// The look of a console button: unlit it is a flat grey key with grey text; lit it is filled with
/// the accent (or another tint) with dark text and a glow. A 1 px black edge and a faint top
/// highlight make it read as raised.
struct LitButtonStyle: ButtonStyle {
    var isOn: Bool
    var tint: Color = Theme.accent
    var height: CGFloat = 26
    var fontSize: CGFloat = 12
    /// The smaller secondary look (arrow keys, MONITOR, SHOW BACKUP): `controlSmall` with its own edge.
    var secondary = false
    /// The text colour when unlit: grey for FX and M, light for the sidebar's NEW, IMPORT and SAVE.
    var unlitText: Color?

    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.button)
        configuration.label
            .font(Theme.Fonts.condensed(fontSize, .bold))
            .tracking(1.2)
            .textCase(.uppercase)
            .lineLimit(1)
            .foregroundStyle(isOn ? Theme.onLit : (unlitText ?? (secondary ? Theme.buttonText : Theme.label)))
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .background(shape.fill(isOn ? tint : (secondary ? Theme.controlSmall : Theme.control)))
            .overlay(alignment: .top) {
                // The faint highlight along the top edge.
                Rectangle()
                    .fill(Color.white.opacity(isOn ? 0.35 : 0.06))
                    .frame(height: 1)
                    .padding(.horizontal, 1)
                    .padding(.top, 1)
            }
            .overlay(shape.stroke(secondary && !isOn ? Theme.controlSmallEdge : Color.black, lineWidth: 1))
            .shadow(color: isOn ? tint.opacity(0.7) : .clear, radius: 6)
            .brightness(configuration.isPressed ? -0.1 : 0)
            .opacity(isEnabled ? 1 : 0.45)
            .contentShape(shape)
    }
}

/// A console button. `toggles` buttons (FX, M, STATUS, placement, outputs) report on or off to
/// VoiceOver; plain ones (NEW, IMPORT, REFRESH) are momentary.
struct LitButton: View {
    let title: String
    var isOn = false
    var tint: Color = Theme.accent
    var height: CGFloat = 26
    var fontSize: CGFloat = 12
    var toggles = false
    var secondary = false
    var unlitText: Color?
    /// What VoiceOver reads when it should differ from the visible text ("Track 3 effect send" for "FX").
    var accessibilityName: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) { Text(title) }
            .buttonStyle(LitButtonStyle(isOn: isOn, tint: tint, height: height, fontSize: fontSize, secondary: secondary, unlitText: unlitText))
            .accessibilityLabel(accessibilityName ?? title)
            .accessibilityValue(toggles ? (isOn ? "on" : "off") : "")
            .accessibilityAddTraits(toggles ? .isToggle : [])
    }
}
