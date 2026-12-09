// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import SwiftUI
import Testing
@testable import Korg01WEditor
import SynthEngine
import WavestationProtocol

struct MultisetDisplayTextTests {
    @Test func theLinesMirrorTheSongDisplays() {
        let text = MultisetDisplayText.make(number: 3, name: "Studio Stack", mode: .multi, setupName: "Live Rig", isSaved: true, isModified: false)
        #expect(text.multisetLine == "MULTISET 3")
        #expect(text.nameLine == "STUDIO STACK")
        #expect(text.modeLine == "MULTI MODE")
        #expect(text.setupLine == "LIVE RIG")
    }

    @Test func aSetupIsMarkedEditedOrNotSaved() {
        #expect(MultisetDisplayText.make(number: 3, name: "x", mode: .multi, setupName: "Live Rig", isSaved: true, isModified: true).setupLine == "LIVE RIG · EDITED")
        #expect(MultisetDisplayText.make(number: 3, name: "x", mode: .multi, setupName: "Untitled setup", isSaved: false, isModified: false).setupLine == "UNTITLED SETUP · NOT SAVED")
    }

    @Test func missingThingsShowDashesAndUnknown() {
        let text = MultisetDisplayText.make(number: nil, name: nil, mode: nil, setupName: "Untitled setup", isSaved: false, isModified: false)
        #expect(text.multisetLine == "MULTISET —")
        #expect(text.nameLine == "—")
        #expect(text.modeLine == "MODE UNKNOWN")
    }

    @Test func theSRsPaddedNameIsTrimmed() {
        // "Multiset    31 " as the SR spells a factory name, with its no-break space.
        #expect(MultisetDisplayText.make(number: 31, name: "Multiset\u{A0}  31 ", mode: .multi, setupName: "s", isSaved: true, isModified: false).nameLine == "MULTISET\u{A0}  31")
        #expect(MultisetDisplayText.make(number: 1, name: "   ", mode: .multi, setupName: "s", isSaved: true, isModified: false).nameLine == "—")
    }
}

struct WavestationMessageQueueTests {
    private func ids(_ snapshot: WavestationMessageSnapshot) -> [String] { WavestationMessageQueue.messages(for: snapshot).map(\.id) }

    @Test func aConnectedSRThatHasBeenReadHasNothingToSay() {
        #expect(ids(WavestationMessageSnapshot()).isEmpty)
    }

    @Test func noInterfacePromptsForOne() {
        let messages = WavestationMessageQueue.messages(for: WavestationMessageSnapshot(status: .idle, refresh: .idle))
        #expect(messages.first?.text == "Choose your MIDI interface to get started.")
        #expect(messages.first?.actions.first?.action == .choosePorts)
    }

    @Test func aSilentSRIsAnError() {
        let messages = WavestationMessageQueue.messages(for: WavestationMessageSnapshot(status: .noReply(channel: 1), refresh: .idle))
        #expect(messages.first?.severity == .error)
        #expect(messages.first?.text.contains("global channel 1") == true)
    }

    @Test func aMissingPortAndAFailureOfferMIDISetup() {
        #expect(WavestationMessageQueue.messages(for: .init(status: .portMissing("USB MIDI Interface"), refresh: .idle)).first?.actions.first?.action == .choosePorts)
        #expect(WavestationMessageQueue.messages(for: .init(status: .failed("no luck"), refresh: .idle)).first?.text == "MIDI error: no luck")
    }

    @Test func performanceModeIsAWarning() {
        let messages = WavestationMessageQueue.messages(for: .init(mode: .performance))
        #expect(messages.map(\.id) == ["mode"])
        #expect(messages.first?.severity == .warning)
    }

    @Test func aFailedRefreshCanBeDismissedAndAnUnreadSRGetsAHint() {
        let failed = WavestationMessageQueue.messages(for: .init(refresh: .failed("The SR didn't send its Multisets.")))
        #expect(failed.first?.actions.first?.action == .dismissRefresh)
        #expect(WavestationMessageQueue.messages(for: .init(refresh: .idle)).first?.severity == .hint)
        #expect(WavestationMessageQueue.messages(for: .init(refresh: .refreshing)).first?.severity == .progress)
    }

    @Test func aSendShowsItsProgressAndItsResult() {
        #expect(WavestationMessageQueue.messages(for: .init(write: .sending)).first?.severity == .progress)
        let done = WavestationMessageQueue.messages(for: .init(write: .done("Setup sent and checked.")))
        #expect(done.first?.severity == .success && done.first?.fades == true)
        #expect(WavestationMessageQueue.messages(for: .init(write: .unchecked("not confirmed"))).first?.severity == .warning)
        let failed = WavestationMessageQueue.messages(for: .init(write: .failed("refused")))
        #expect(failed.first?.severity == .error && failed.first?.actions.first?.action == .dismissWrite)
    }

    @Test func theMostImportantMessageComesFirst() {
        let messages = WavestationMessageQueue.messages(for: .init(status: .noReply(channel: 1), refresh: .failed("x"), write: .done("ok")))
        #expect(messages.map(\.severity) == [.error, .error, .success])
    }
}

@MainActor
struct WavestationPageParityTests {
    @Test func theSRTabDrawsTheSameFurnitureAsTheMixer() {
        // Both tabs are built from the same pieces; this just draws the SR's page in each state to catch a crash.
        let states: [(WavestationStatus, Bool)] = [(.connected(channel: 1), true), (.noReply(channel: 1), false), (.idle, false), (.portMissing("x"), false)]
        for (status, sample) in states {
            let link = WavestationLink.inert(status: status, enabled: true, sampleMultiset: sample)
            let host = NSHostingView(rootView: WavestationPage(link: link, state: AppState(page: .mixer)).frame(width: 1200, height: 780))
            host.frame = NSRect(x: 0, y: 0, width: 1200, height: 780)
            host.layoutSubtreeIfNeeded()
            #expect(host.fittingSize.width > 0)
        }
    }
}
