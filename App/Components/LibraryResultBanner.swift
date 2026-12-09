// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

/// What the last backup, restore or write did, pinned above a Library page (the buttons are far down it) until dismissed.
struct LibraryResultBanner: View {
    let text: String
    let succeeded: Bool
    let onDismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            LED(succeeded ? .synced : .conflict)
            Text(text).font(Theme.Fonts.condensed(13, .medium)).foregroundStyle(Theme.text)
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button("Dismiss", action: onDismiss)
                .buttonStyle(LitButtonStyle(isOn: false, height: 24, fontSize: 11, secondary: true)).fixedSize()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .consolePanel()
    }
}
