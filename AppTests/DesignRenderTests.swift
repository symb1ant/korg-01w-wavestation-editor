// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import Testing
@testable import Korg01WEditor
import SynthEngine

/// Developer aid for the redesign, skipped unless `TEST_RUNNER_KORG_SCREENSHOTS=1` is set: renders
/// the redesigned views to `build/screens/` so each can be compared with its reference image in
/// the design's reference screens.
@MainActor
struct DesignRenderTests {
    @Test(.enabled(if: RenderSupport.enabled))
    func renderTheme() throws {
        try RenderSupport.render(ThemeSwatches(), name: "theme-tokens")
    }

    @Test(.enabled(if: RenderSupport.enabled))
    func renderComponentGallery() throws {
        try RenderSupport.render(ComponentGallery(), name: "components-gallery")
    }

    @Test(.enabled(if: RenderSupport.enabled))
    func renderStrips() async throws {
        let model = SynthModel.preview(.stripStates)
        func strips(_ indices: [Int], width: CGFloat = 104, model: SynthModel) -> some View {
            HStack(spacing: 6) {
                ForEach(indices, id: \.self) { TrackStripView(track: model.tracks[$0], model: model, width: width) }
            }
            .frame(height: 660)
            .padding(10)
            .background(Theme.recess)
        }
        // strip-states.png: six states side by side.
        try await RenderSupport.renderWindow(strips(Array(0 ..< 6), model: model), size: CGSize(width: 6 * 104 + 5 * 6 + 20, height: 680), name: "strip-states")
        // channel-strip.png: one strip (sample track 3, Lead).
        let sample = SynthModel.preview()
        try await RenderSupport.renderWindow(strips([2], model: sample), size: CGSize(width: 124, height: 680), name: "channel-strip")
        // The narrowest width, a muted strip and a status OFF strip.
        try await RenderSupport.renderWindow(strips([0, 6, 8], width: 66, model: sample), size: CGSize(width: 3 * 66 + 2 * 6 + 20, height: 680), name: "strips-narrow")
    }

    /// The whole window with the connected sample data, at the size of `mixer.png` and `effects.png`
    /// (1440×900), and at the 820×560 minimum.
    @Test(.enabled(if: RenderSupport.enabled))
    func renderWindows() async throws {
        let model = SynthModel.preview()
        for (page, name) in [(Page.mixer, "mixer"), (Page.effects, "effects")] {
            try await RenderSupport.renderFullWindow(ContentView(model: model, state: AppState(page: page)),
                                                    size: CGSize(width: 1440, height: 900), name: "window-\(name)-1440")
        }
        try await RenderSupport.renderFullWindow(ContentView(model: model, state: AppState(page: .mixer)),
                                                size: CGSize(width: 820, height: 560), name: "window-mixer-820")
        try await RenderSupport.renderFullWindow(ContentView(model: SynthModel.preview(.unsentChanges), state: AppState(page: .mixer)),
                                                size: CGSize(width: 1440, height: 900), name: "window-unsent-1440")
        // The middle size of the gate: the strips are at their narrowest and the bay scrolls.
        for (page, name) in [(Page.mixer, "mixer"), (Page.effects, "effects")] {
            try await RenderSupport.renderFullWindow(ContentView(model: model, state: AppState(page: page)),
                                                    size: CGSize(width: 1100, height: 760), name: "window-\(name)-1100")
        }
        // mixer.png has the "setup sent and checked" message showing.
        try await RenderSupport.renderFullWindow(ContentView(model: SynthModel.preview(.sendVerified), state: AppState(page: .mixer)),
                                                size: CGSize(width: 1440, height: 900), name: "window-verified-1440")
        try await RenderSupport.renderFullWindow(ContentView(model: SynthModel.preview(.sendVerified), state: AppState(page: .effects)),
                                                size: CGSize(width: 1440, height: 900), name: "window-verified-effects-1440")
        // Both synths switched on: the top bar gains the switcher.
        let both = WavestationLink.inert(status: .connected(channel: 1), enabled: true, sampleMultiset: true)
        for (synth, name) in [(SynthKind.korg01WFD, "01w"), (.wavestationSR, "wavestation")] {
            for width in [1440.0, 820.0] {
                try await RenderSupport.renderFullWindow(ContentView(model: model, link: both, state: AppState(page: .mixer, activeSynth: synth)),
                                                        size: CGSize(width: width, height: width > 1000 ? 900 : 560), name: "window-two-\(name)-\(Int(width))")
            }
        }
    }

    /// The Wavestation tab with something to say: the message line, in the states the 01/W's has.
    @Test(.enabled(if: RenderSupport.enabled))
    func renderWavestationMessages() async throws {
        let model = SynthModel.preview()
        let silent = WavestationLink.inert(status: .noReply(channel: 1), enabled: true, sampleMultiset: true)
        try await RenderSupport.renderFullWindow(ContentView(model: model, link: silent, state: AppState(page: .mixer, activeSynth: .wavestationSR)),
                                                size: CGSize(width: 1440, height: 900), name: "window-wavestation-noreply-1440")
        let performance = WavestationLink.inert(status: .connected(channel: 1), enabled: true, sampleMultiset: true)
        performance.setModeForPreview(.performance)
        try await RenderSupport.renderFullWindow(ContentView(model: model, link: performance, state: AppState(page: .mixer, activeSynth: .wavestationSR)),
                                                size: CGSize(width: 1440, height: 900), name: "window-wavestation-performance-1440")
        let none = WavestationLink.inert(status: .idle, enabled: true)
        try await RenderSupport.renderFullWindow(ContentView(model: model, link: none, state: AppState(page: .mixer, activeSynth: .wavestationSR)),
                                                size: CGSize(width: 1440, height: 900), name: "window-wavestation-nointerface-1440")
    }

    /// The setup library column, at the size of the left column of `mixer.png`.
    @Test(.enabled(if: RenderSupport.enabled))
    func renderSidebar() async throws {
        for (scenario, name) in [(PreviewScenario.connected, "sidebar"), (.unsentChanges, "sidebar-edited"), (.disconnected, "sidebar-empty")] {
            let view = LibrarySidebar(model: SynthModel.preview(scenario), state: AppState(page: .mixer))
                .frame(width: 232, height: 850)
                .background(Theme.sidebar)
            try await RenderSupport.renderWindow(view, size: CGSize(width: 232, height: 850), name: name)
        }
    }

    /// The Track Settings popover's content, at the size of `track-settings.png` (328 pt panel in a 360 pt frame).
    @Test(.enabled(if: RenderSupport.enabled))
    func renderTrackSettings() async throws {
        let model = SynthModel.preview()
        let view = StripDetailView(track: model.tracks[2], model: model).padding(16).background(Theme.window)
        try await RenderSupport.renderWindow(view, size: CGSize(width: 360, height: 600), name: "track-settings")
        let off = SynthModel.preview()
        let offView = StripDetailView(track: off.tracks[7], model: off).padding(16).background(Theme.window)
        try await RenderSupport.renderWindow(offView, size: CGSize(width: 360, height: 600), name: "track-settings-fx-off")
    }

    /// effects.png: the effects page with the edited setup (blue light on effect 2, "· EDITED" in the song display).
    @Test(.enabled(if: RenderSupport.enabled))
    func renderEffectsPage() async throws {
        try await RenderSupport.renderFullWindow(ContentView(model: SynthModel.preview(.unsentChanges), state: AppState(page: .effects)),
                                                size: CGSize(width: 1440, height: 900), name: "window-effects-edited-1440")
        try await RenderSupport.renderFullWindow(ContentView(model: SynthModel.preview(effectTypes: (43, 21)), state: AppState(page: .effects)),
                                                size: CGSize(width: 1440, height: 900), name: "window-effects-flanger-1440")
        try await RenderSupport.renderFullWindow(ContentView(model: SynthModel.preview(), state: AppState(page: .effects)),
                                                size: CGSize(width: 820, height: 800), name: "window-effects-820")
    }
}
