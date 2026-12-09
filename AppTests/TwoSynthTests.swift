// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import SwiftUI
import Testing
@testable import Korg01WEditor
import SynthEngine
import WavestationProtocol

@MainActor
struct TwoSynthTests {
    @Test func theWindowStaysOnThe01WWhileTheWavestationIsOff() {
        let state = AppState(page: .mixer, activeSynth: .wavestationSR)
        #expect(state.shownSynth(wavestationEnabled: false) == .korg01WFD)
        #expect(state.shownSynth(wavestationEnabled: true) == .wavestationSR)
        // The choice itself is kept for when the Wavestation is switched back on.
        #expect(state.activeSynth == .wavestationSR)
    }

    @Test func wavestationStatusTextNamesTheChannelItAskedOn() {
        let noReply = ConnectionDisplay.make(wavestation: .noReply(channel: 1), interfaceName: "usb midi")
        #expect(noReply.title == "No reply on global channel 1")
        #expect(noReply.subtitle == "USB MIDI")

        let connected = ConnectionDisplay.make(wavestation: .connected(channel: 3), interfaceName: "usb midi")
        #expect(connected.title == "Wavestation SR")
        #expect(connected.subtitle == "USB MIDI · GLOBAL CH 3")

        #expect(ConnectionDisplay.make(wavestation: .noReply(channel: nil), interfaceName: nil).title == "No reply on any channel")
        #expect(ConnectionDisplay.make(wavestation: .disabled, interfaceName: nil).led == .unknown)
    }

    @Test func eachStateHasItsOwnLight() {
        let connected = ConnectionDisplay.make(wavestation: .connected(channel: 1), interfaceName: nil).led
        let waiting = ConnectionDisplay.make(wavestation: .noReply(channel: 1), interfaceName: nil).led
        let broken = ConnectionDisplay.make(wavestation: .portMissing("x"), interfaceName: nil).led
        #expect(Set([connected.color.description, waiting.color.description, broken.color.description]).count == 3)
    }

    @Test func everyWindowLaysOutWithTheWavestationShownAndHidden() {
        let cases: [(WavestationLink, SynthKind)] = [
            (.inert(), .korg01WFD),
            (.inert(status: .connected(channel: 1), enabled: true), .korg01WFD),
            (.inert(status: .connected(channel: 1), enabled: true), .wavestationSR),
            (.inert(status: .noReply(channel: 1), enabled: true), .wavestationSR),
            (.inert(status: .connected(channel: 1), enabled: true, sampleMultiset: true), .wavestationSR),
        ]
        for (link, synth) in cases {
          for tab in WavestationTab.allCases {
            let host = NSHostingView(rootView: ContentView(model: SynthModel.preview(), link: link,
                                                           state: AppState(page: .mixer, activeSynth: synth, wavestationTab: tab)))
            host.frame = NSRect(x: 0, y: 0, width: 1100, height: 720)
            host.layoutSubtreeIfNeeded()
            #expect(host.fittingSize.width > 0)
          }
        }
    }

    @Test func theWavestationTabsAreMultiAndLibraryAndTheChoiceIsKept() {
        #expect(WavestationTab.allCases.map(\.rawValue) == ["Multi", "Data"])
        UserDefaults.standard.removeObject(forKey: "wavestationTab")
        let state = AppState(page: .mixer, activeSynth: .wavestationSR)
        #expect(state.wavestationTab == .multi)
        state.wavestationTab = .library
        #expect(AppState(page: .mixer, activeSynth: .wavestationSR).wavestationTab == .library)
        // A choice saved before the page was renamed still opens it.
        UserDefaults.standard.set("Library", forKey: "wavestationTab")
        #expect(AppState(page: .mixer, activeSynth: .wavestationSR).wavestationTab == .library)
        UserDefaults.standard.removeObject(forKey: "wavestationTab")
    }

    @Test func theWavestationPageTitlesItsMultisetAsThePanelDoes() {
        #expect(WavestationPage.title(number: 3, name: "Studio Stack  ") == "MULTISET 3 · STUDIO STACK")
        #expect(WavestationPage.title(number: 0, name: "Multiset    \u{A0}0 ") == "MULTISET 0 · MULTISET    \u{A0}0")
        #expect(WavestationPage.title(number: nil, name: nil) == "MULTISET —")
        #expect(WavestationStripView.enableText(0) == "OFF")
        #expect(WavestationStripView.enableText(1) == "ON")
        #expect(WavestationStripView.enableText(127) == "PLAY 127") // the SR's own screen showed 127 as PLAY: 2, not ON
        #expect(WavestationPage.modeName(.multi) == "MULTI MODE")
        #expect(WavestationPage.modeName(.performance) == "PERFORMANCE MODE")
        #expect(WavestationPage.modeName(.other(7)) == "MODE 7")
    }

    @Test func midiSetupLaysOut() {
        for link in [WavestationLink.inert(), .inert(status: .connected(channel: 1), enabled: true)] {
            let host = NSHostingView(rootView: MIDISetupView(model: SynthModel.preview(), link: link))
            host.frame = NSRect(x: 0, y: 0, width: 520, height: 520)
            host.layoutSubtreeIfNeeded()
            #expect(host.fittingSize.height > 100)
        }
    }

    @Test func theSynthShortcutsAreOptionCommandOneAndTwo() {
        #expect(AppShortcut.show01W.display == "⌥⌘1")
        #expect(AppShortcut.showWavestation.display == "⌥⌘2")
        #expect(AppShortcut.shortcut(for: .wavestationSR) == .showWavestation)
    }
}
