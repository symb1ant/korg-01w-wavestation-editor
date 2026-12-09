// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

/// "Something is happening and takes a while": a moving bar with what the app is waiting for, pinned above a page. The bar does not
/// show real progress (the synth does not say how far along it is); it shows that the app is working and has not hung.
struct BusyBanner: View {
    let title: String
    var detail: String?
    var onStop: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text(title).font(Theme.Fonts.condensed(14, .semibold)).foregroundStyle(Theme.text)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                if let onStop {
                    Button("Stop Waiting", action: onStop)
                        .buttonStyle(LitButtonStyle(isOn: false, height: 26, fontSize: 11, secondary: true)).fixedSize()
                        .help("Stop waiting for the synth. It cannot be told to stop sending, so other transfers wait until it has finished.")
                }
            }
            ProgressView().progressViewStyle(.linear).tint(Theme.accent)
            if let detail { Text(detail).readout(12, weight: .medium) }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .consolePanel()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Working: \(title)")
    }
}
