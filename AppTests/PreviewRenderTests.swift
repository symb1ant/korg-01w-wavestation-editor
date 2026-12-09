// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import SwiftUI
import Testing
@testable import Korg01WEditor
import SynthEngine

/// Every preview scenario lays out inside a real window without opening CoreMIDI. This is a check on
/// the sample data and the views together; the Xcode canvas itself is not run here.
@MainActor
struct PreviewRenderTests {
    @Test func everyScenarioLaysOutOnBothPages() {
        for scenario in PreviewScenario.allCases {
            for page in Page.allCases {
                let host = NSHostingView(rootView: ContentView(model: SynthModel.preview(scenario),
                                                               state: AppState(page: page, showMonitor: scenario == .connected)))
                host.frame = NSRect(x: 0, y: 0, width: 1100, height: 720)
                host.layoutSubtreeIfNeeded()
                #expect(host.fittingSize.width > 0, "\(scenario) \(page)")
            }
        }
    }
}
