// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import SynthEngine
import WavestationProtocol

/// The Wavestation SR page, laid out like the 01/W's Mixer: the message line and the 16 strips (the page row, with the MULTI tab and the
/// light legend, spans the window above the sidebar, as the 01/W's does). The connection, the Multiset display, Refresh and Send Setup are in the top bar
/// (`ChromeBar`). Level, pan and sound changes are sent live and are not stored on the SR until Send Setup.
struct WavestationPage: View {
    let link: WavestationLink
    let state: AppState

    var body: some View {
        let display = ConnectionDisplay.make(wavestation: link.status, interfaceName: link.profile.output?.name)
        VStack(spacing: 0) {
            WavestationMessageLineHost(link: link, state: state)
            WavestationMixerView(link: link)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Wavestation SR: \(display.spoken)")
    }

    // MARK: Text

    static func title(number: Int?, name: String?) -> String {
        let n = number.map { "MULTISET \($0)" } ?? "MULTISET —"
        let trimmed = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{A0}")))
        return trimmed.isEmpty ? n : "\(n) · \(trimmed.uppercased())"
    }

    static func modeName(_ mode: WavestationMode) -> String {
        switch mode {
        case .multi: "MULTI MODE"
        case .performance: "PERFORMANCE MODE"
        case let .other(value): "MODE \(value)"
        }
    }
}

#if DEBUG
#Preview("Wavestation page: Multiset read", traits: .fixedLayout(width: 1208, height: 780)) {
    WavestationPage(link: .inert(status: .connected(channel: 1), enabled: true, sampleMultiset: true), state: AppState(page: .mixer))
        .background(Theme.window)
}

#Preview("Wavestation page: no reply", traits: .fixedLayout(width: 1208, height: 780)) {
    WavestationPage(link: .inert(status: .noReply(channel: 1), enabled: true), state: AppState(page: .mixer)).background(Theme.window)
}

#Preview("Wavestation page: Performance mode", traits: .fixedLayout(width: 1208, height: 780)) {
    let link = WavestationLink.inert(status: .connected(channel: 1), enabled: true, sampleMultiset: true)
    link.setModeForPreview(.performance)
    return WavestationPage(link: link, state: AppState(page: .mixer)).background(Theme.window)
}
#endif
