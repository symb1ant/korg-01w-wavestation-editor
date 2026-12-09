// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Observation
import SynthEngine

/// What a menu or toolbar action would throw away, so it can ask first.
enum DiscardAction: Identifiable {
    case refresh
    case song(Int)
    case newSetup
    /// The Wavestation's: read the SR again, or select another Multiset, either of which replaces the strips.
    case wavestationRefresh
    case multiset(Int)
    /// Leaving the Program or Combination page with edits that are not written to a slot.
    case leaveProgram(Page)
    var id: String {
        switch self {
        case .refresh: "refresh"
        case .newSetup: "new-setup"
        case let .song(n): "song-\(n)"
        case .wavestationRefresh: "ws-refresh"
        case let .multiset(n): "multiset-\(n)"
        case let .leaveProgram(page): "leave-program-\(page.rawValue)"
        }
    }
}

enum Page: String, CaseIterable, Identifiable {
    case mixer = "Mixer"
    case effects = "Effects"
    /// What the synth stores in memory: back up, restore and (01/W) rearrange it. Called Data, as the Korg LCDs call a data dump.
    case library = "Data"
    case program = "Program"
    case combination = "Combination"
    var id: String { rawValue }

    /// The song pages are about the 01/W's sequencer: the song, its tracks and song effects, sent as a setup. The sound pages
    /// are about the voices stored in the synth (programs and combinations) and have nothing to do with the song.
    var isEditorPage: Bool { self == .program || self == .combination }
    var isSoundPage: Bool { self == .library || self == .program || self == .combination }
    static let songPages: [Page] = [.mixer, .effects]
    static let soundPages: [Page] = [.library, .program, .combination]
}

/// The Wavestation tab's two pages: the Multi mode strips and the librarian.
enum WavestationTab: String, CaseIterable, Identifiable {
    case multi = "Multi"
    /// Back up and restore what the SR stores (called Data, as on the 01/W tab).
    case library = "Data"
    var id: String { rawValue }
}

/// Window state that belongs to the app, not the synth: which page is showing, which panels are
/// open, and one-shot requests from the menu bar to views. The synth state lives in `SynthModel`.
@MainActor
@Observable
final class AppState {
    var page: Page {
        didSet { UserDefaults.standard.set(page.rawValue, forKey: "page") }
    }
    var wavestationTab: WavestationTab {
        didSet { UserDefaults.standard.set(wavestationTab.rawValue, forKey: "wavestationTab") }
    }
    /// The synth the user last chose to look at. Saved, so the window reopens on it. Use `shownSynth`
    /// to know what is actually on screen.
    var activeSynth: SynthKind {
        didSet { UserDefaults.standard.set(activeSynth.rawValue, forKey: "activeSynth") }
    }
    var showMonitor = false
    var showTiming = false
    /// The MIDI Setup sheet, with a card for each synth.
    var showMIDISetup = false
    var pendingDiscard: DiscardAction?
    /// Set by the window: whether the editor page being shown has edits that are not written.
    var hasUnwrittenEdits: () -> Bool = { false }

    /// Changes page, unless an editor page has unwritten edits: then the page stays and the window asks first. Every page change by
    /// the user goes through here, so the page being left is never replaced before the answer (the new page would start opening).
    func go(to new: Page) {
        guard new != page else { return }
        if page.isEditorPage, hasUnwrittenEdits() {
            pendingDiscard = .leaveProgram(new)
            return
        }
        page = new
    }
    /// Set by the menu command; the sidebar shows its name prompt and clears it.
    var saveAsNewRequested = false

    /// The synth the window shows: the chosen one, unless the Wavestation has been switched off, in which
    /// case the 01/W (the choice is kept for when it is switched back on).
    func shownSynth(wavestationEnabled: Bool) -> SynthKind {
        activeSynth == .wavestationSR && !wavestationEnabled ? .korg01WFD : activeSynth
    }

    /// A page saved under its old name, "Library", is the Data page now.
    private static func renamed(_ saved: String) -> String { saved == "Library" ? "Data" : saved }

    init(page: Page? = nil, showMonitor: Bool = false, activeSynth: SynthKind? = nil, wavestationTab: WavestationTab? = nil) {
        self.wavestationTab = wavestationTab ?? UserDefaults.standard.string(forKey: "wavestationTab").map(Self.renamed).flatMap(WavestationTab.init(rawValue:)) ?? .multi
        self.activeSynth = activeSynth ?? UserDefaults.standard.string(forKey: "activeSynth").flatMap(SynthKind.init(rawValue:)) ?? .korg01WFD
        self.page = page ?? UserDefaults.standard.string(forKey: "page").map(Self.renamed).flatMap(Page.init(rawValue:)) ?? .mixer
        self.showMonitor = showMonitor
    }
}
