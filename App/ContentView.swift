// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import SynthEngine

/// The window: the setup library on the left; on the right a Mixer or Effects page; connection,
/// song, refresh and Send Setup in the toolbar. Everything resizes to fit, so nothing can spill
/// past the window's edges. Views bind to `SynthModel` only.
struct ContentView: View {
    let model: SynthModel
    let link: WavestationLink
    @Bindable var state: AppState
    @Environment(\.undoManager) private var undoManager
    @AppStorage(DeveloperMode.key) private var developerMenu = false

    /// `link` defaults to one that is switched off and never touches MIDI, so a window built without
    /// a Wavestation (previews, tests) is the 01/W window alone.
    init(model: SynthModel, link: WavestationLink = .inert(), state: AppState = AppState()) {
        self.model = model
        self.link = link
        self.state = state
    }

    var body: some View {
        VStack(spacing: 0) {
            ChromeBar(model: model, link: link, state: state)
            switch state.shownSynth(wavestationEnabled: link.isEnabled) {
            case .korg01WFD:
                // The page tabs span the window above the sidebar, so they stay put when the sidebar goes (sound pages).
                PageRow(state: state)
                HStack(spacing: 0) {
                    // The setup library is the song's; the sound pages have the whole width.
                    if !state.page.isSoundPage {
                        LibrarySidebar(model: model, state: state)
                            .frame(width: 232)
                            .background(Theme.sidebar)
                            .overlay(alignment: .trailing) {
                                HStack(spacing: 0) {
                                    Rectangle().fill(Color(hex: 0x24272B)).frame(width: 1)
                                    Rectangle().fill(Color.black).frame(width: 1)
                                }
                            }
                    }
                    detail
                }
            case .wavestationSR:
                WavestationPageRow(state: state)
                HStack(spacing: 0) {
                    // The Multiset setups are the Multi page's; the Library page has the whole width.
                    if state.wavestationTab == .multi {
                        WavestationLibrarySidebar(link: link, state: state)
                            .frame(width: 232)
                            .background(Theme.sidebar)
                            .overlay(alignment: .trailing) {
                                HStack(spacing: 0) {
                                    Rectangle().fill(Color(hex: 0x24272B)).frame(width: 1)
                                    Rectangle().fill(Color.black).frame(width: 1)
                                }
                            }
                        WavestationPage(link: link, state: state)
                    } else {
                        WavestationLibraryPage(link: link)
                    }
                }
            }
        }
        .background(Theme.window)
        .preferredColorScheme(.dark)
        .background(WindowConfigurator())
        .ignoresSafeArea(.container, edges: .top) // the chrome bar runs under the (hidden) title bar
        .frame(minWidth: 820, minHeight: 560)
        .confirmationDialog(dialogTitle, isPresented: Binding(get: { state.pendingDiscard != nil }, set: { if !$0 { state.pendingDiscard = nil } }),
                            titleVisibility: .visible) {
            Button(dialogButton, role: .destructive) {
                switch state.pendingDiscard {
                case .refresh: Task { await model.refresh() }
                case let .song(n): model.selectSong(n)
                case .newSetup: model.newSetup()
                case .wavestationRefresh: Task { await link.refresh() }
                case let .multiset(n): Task { await link.selectMultiset(n) }
                case let .leaveProgram(page):
                    // The page being left is still showing; stop its editor, then go.
                    let leaving = state.page
                    Task { if leaving == .program { await model.programEditor.close() } else { await model.combinationEditor.close() } }
                    state.page = page
                case nil: break
                }
                state.pendingDiscard = nil
            }
            Button("Cancel", role: .cancel) { state.pendingDiscard = nil }
        } message: {
            Text(dialogMessage)
        }
        .sheet(isPresented: $state.showTiming) { TimingView(model: model) }
        .sheet(isPresented: $state.showMIDISetup) { MIDISetupView(model: model, link: link) }
        .task { await model.start() }
        // The song pages want Sequencer mode. Page changes do this in `onChange`; this covers the ways in without one: the app opening
        // on the Mixer or Effects page, the synth connecting after that, and coming back from the Wavestation.
        .task(id: SongModeCheck(connected: model.isConnected, onSongPage: !state.page.isSoundPage,
                                showing01W: state.shownSynth(wavestationEnabled: link.isEnabled) == .korg01WFD)) {
            guard model.isConnected, !state.page.isSoundPage, state.shownSynth(wavestationEnabled: link.isEnabled) == .korg01WFD else { return }
            await model.switchToSequencer()
        }
        .task { await link.start() }
        .onAppear { model.undoManager = undoManager }
        // The SR is not polled on a timer (that disturbs its MIDI clock); it is checked once when its page is shown.
        // Leaving an editor page stops the editor; unwritten edits are asked about first (page changes go through AppState.go).
        .onChange(of: state.page) { old, new in
            // Only the editor of the page just left is stopped (the page now shown may already be opening its own). The Mixer and
            // Effects pages are the song's, so they put the synth in Sequencer mode; the Library and the editors leave it as it is.
            Task {
                if old == .program { await model.programEditor.close() }
                else if old == .combination { await model.combinationEditor.close() }
                if !new.isSoundPage { await model.switchToSequencer() }
            }
        }
        .onAppear {
            state.hasUnwrittenEdits = { [weak state, model] in
                state?.page == .program ? model.programEditor.isDirty : model.combinationEditor.isDirty
            }
        }
        .onChange(of: state.activeSynth) { _, synth in
            if synth == .wavestationSR { Task { await link.checkConnection() } }
        }
    }


    /// The page next to the sidebar: messages, the page switch, then the Mixer or Effects page (with
    /// the MIDI monitor below when it is open).
    private var detail: some View {
        VStack(spacing: 0) {
            MessageLineHost(model: model, state: state)

            // With the monitor open the page and the monitor share the height and can be resized.
            if state.showMonitor && developerMenu {
                VSplitView {
                    page.frame(minHeight: 240)
                    MonitorView(model: model, state: state).frame(minHeight: 120, idealHeight: 220)
                }
            } else {
                page
            }
        }
    }

    private var page: some View {
        Group {
            switch state.page {
            case .mixer: MixerView(model: model)
            case .effects: FXPanelView(model: model)
            case .library:
                LibraryPage(model: model) { kind, slot in
                    // Ask the editor for the slot first, then show its page, which opens it.
                    if kind == .program { model.programEditor.requestOpen(slot: slot) } else { model.combinationEditor.requestOpen(slot: slot) }
                    state.go(to: kind == .program ? .program : .combination)
                }
            case .program: ProgramPage(model: model)
            case .combination: CombinationPage(model: model)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var isNewSetup: Bool {
        if case .newSetup = state.pendingDiscard { true } else { false }
    }

    private var isLeavingProgram: Bool {
        if case .leaveProgram = state.pendingDiscard { true } else { false }
    }

    private var dialogTitle: String { isNewSetup ? "Discard Unsaved Settings?" : (isLeavingProgram ? "Discard Unwritten Edits?" : "Discard Unsent Changes?") }
    private var dialogButton: String { isNewSetup ? "Start New Setup" : (isLeavingProgram ? "Discard and Leave" : "Discard Changes") }
    private var dialogMessage: String {
        isNewSetup ? "Your current settings aren't saved. Starting a new setup replaces them with the defaults."
            : isLeavingProgram ? "The sound has edits that are not written to a slot. Leaving the page discards them and puts the sound back as it was."
            : "These changes aren't on the synth yet. Continuing replaces them with what the synth holds."
    }
}

/// When any of these changes, the song pages check the synth's mode (see `ContentView`).
private struct SongModeCheck: Hashable {
    var connected: Bool
    var onSongPage: Bool
    var showing01W: Bool
}

/// The 16 strips, scrolling sideways. The strips stretch to fill the height when there is plenty,
/// and when there is not (a short window, or the monitor open) the page scrolls up and down
/// instead of clipping the top of the strips.
struct MixerView: View {
    let model: SynthModel

    private static let gap: CGFloat = 6
    private static let bayPadding: CGFloat = 10
    private static let pageMargin: CGFloat = 16
    static let narrowest: CGFloat = 66
    static let widest: CGFloat = 104

    /// The strip width for a page `available` points wide: the 16 strips share it, 66–104 pt. Below
    /// 66 pt each, the bay scrolls sideways instead of squeezing them further.
    static func stripWidth(forPageWidth available: CGFloat) -> CGFloat {
        let inner = available - 2 * pageMargin - 2 * bayPadding - 15 * gap
        return min(max(inner / 16, narrowest), widest)
    }

    var body: some View {
        GeometryReader { geometry in
            let width = Self.stripWidth(forPageWidth: geometry.size.width)
            ScrollView([.horizontal, .vertical]) {
                HStack(alignment: .top, spacing: Self.gap) {
                    ForEach(model.tracks) { track in
                        TrackStripView(track: track, model: model, width: width)
                    }
                }
                .padding(Self.bayPadding)
                .frame(minHeight: geometry.size.height - Self.pageMargin, alignment: .top)
                .background(Theme.recess, in: RoundedRectangle(cornerRadius: Theme.Radius.panel))
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.panel).stroke(Color.black, lineWidth: 1))
                .padding(.horizontal, Self.pageMargin)
                .padding(.bottom, Self.pageMargin)
            }
        }
    }
}

#if DEBUG
#Preview("Window: Mixer (mixer.png)", traits: .fixedLayout(width: 1440, height: 900)) {
    ContentView(model: SynthModel.preview(), state: AppState(page: .mixer))
}

#Preview("Window: Effects (effects.png)", traits: .fixedLayout(width: 1440, height: 900)) {
    ContentView(model: SynthModel.preview(), state: AppState(page: .effects))
}

#Preview("Window: MIDI monitor open", traits: .fixedLayout(width: 1440, height: 980)) {
    ContentView(model: SynthModel.preview(), state: AppState(page: .mixer, showMonitor: true))
}

#Preview("Window: Wavestation SR (empty Multi page)", traits: .fixedLayout(width: 1440, height: 900)) {
    ContentView(model: SynthModel.preview(), link: .inert(status: .connected(channel: 1), enabled: true),
                state: AppState(page: .mixer, activeSynth: .wavestationSR))
}

#Preview("Window: Not connected", traits: .fixedLayout(width: 1440, height: 900)) {
    ContentView(model: SynthModel.preview(.disconnected), state: AppState(page: .mixer))
}

#Preview("Window: Unsent changes", traits: .fixedLayout(width: 1440, height: 900)) {
    ContentView(model: SynthModel.preview(.unsentChanges), state: AppState(page: .mixer))
}

#Preview("Window: Send failed", traits: .fixedLayout(width: 1440, height: 900)) {
    ContentView(model: SynthModel.preview(.sendFailed), state: AppState(page: .mixer))
}

#Preview("Window: Narrowest size", traits: .fixedLayout(width: 820, height: 560)) {
    ContentView(model: SynthModel.preview(), state: AppState(page: .mixer))
}

#Preview("Mixer page", traits: .fixedLayout(width: 1208, height: 780)) {
    MixerView(model: SynthModel.preview()).background(Theme.window)
}
#endif
