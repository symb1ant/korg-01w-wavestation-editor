// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Testing
@testable import SynthEngine

private func freshDefaults() -> UserDefaults {
    let suite = "SynthProfileTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defaults.removePersistentDomain(forName: suite)
    return defaults
}

struct SynthProfileTests {
    @Test func startsWithTheOldPortsInTheO1WProfile() {
        let defaults = freshDefaults()
        defaults.set("Scarlett 16i6 USB", forKey: "output.name")
        defaults.set(1_234, forKey: "output.uniqueID")
        defaults.set("Scarlett 16i6 USB", forKey: "input.name")

        let profiles = SynthProfileStore.load(from: defaults)

        #expect(profiles[.korg01WFD].output == PortSelection(uniqueID: 1_234, name: "Scarlett 16i6 USB"))
        #expect(profiles[.korg01WFD].input == PortSelection(uniqueID: nil, name: "Scarlett 16i6 USB"))
        #expect(profiles[.korg01WFD].globalChannel == .auto)
        #expect(profiles[.korg01WFD].isEnabled)
    }

    @Test func theWavestationStartsSwitchedOffOnChannelOne() {
        let profile = SynthProfileStore.load(from: freshDefaults())[.wavestationSR]
        #expect(!profile.isEnabled)
        #expect(profile.globalChannel == .fixed(1))
        #expect(profile.output == nil)
    }

    @Test func migratesOnceAndThenTheNewKeyWins() {
        let defaults = freshDefaults()
        defaults.set("Old", forKey: "output.name")
        _ = SynthProfileStore.load(from: defaults)
        defaults.set("Changed later", forKey: "output.name") // an old key no longer matters
        #expect(SynthProfileStore.load(from: defaults)[.korg01WFD].output?.name == "Old")
    }

    @Test func settingsSurviveARelaunch() {
        let defaults = freshDefaults()
        SynthProfileStore.update(.wavestationSR, in: defaults) {
            $0.isEnabled = true
            $0.output = PortSelection(uniqueID: 7, name: "USB MIDI Interface")
            $0.globalChannel = .fixed(5)
        }
        let again = SynthProfileStore.load(from: defaults)[.wavestationSR]
        #expect(again.isEnabled)
        #expect(again.output?.name == "USB MIDI Interface")
        #expect(again.fixedChannel == 5)
    }

    @Test func changingOneSynthLeavesTheOtherAlone() {
        let defaults = freshDefaults()
        SynthProfileStore.update(.korg01WFD, in: defaults) { $0.output = PortSelection(uniqueID: 1, name: "A") }
        SynthProfileStore.update(.wavestationSR, in: defaults) { $0.output = PortSelection(uniqueID: 2, name: "B") }
        let profiles = SynthProfileStore.load(from: defaults)
        #expect(profiles[.korg01WFD].output?.name == "A")
        #expect(profiles[.wavestationSR].output?.name == "B")
    }

    @Test func anUnreadableSavedValueFallsBackToTheStandardProfiles() {
        let defaults = freshDefaults()
        defaults.set(Data("not json".utf8), forKey: SynthProfileStore.key)
        #expect(SynthProfileStore.load(from: defaults) == SynthProfiles())
    }

    @Test func aFixedChannelIsKeptInRange() {
        #expect(SynthProfile(kind: .wavestationSR, globalChannel: .fixed(40), isEnabled: true).fixedChannel == 16)
        #expect(SynthProfile(kind: .wavestationSR, globalChannel: .fixed(0), isEnabled: true).fixedChannel == 1)
        #expect(SynthProfile(kind: .korg01WFD, globalChannel: .auto, isEnabled: true).fixedChannel == nil)
    }

    @Test func onlyEnabledSynthsAreListed() {
        var profiles = SynthProfiles()
        #expect(profiles.enabledKinds == [.korg01WFD])
        profiles[.wavestationSR].isEnabled = true
        #expect(profiles.enabledKinds == [.korg01WFD, .wavestationSR])
    }
}

struct MonoProfileTests {
    @Test func aProfileSavedBeforeMonoExistedLoadsAsStereo() throws {
        // What the first version wrote: no isMono key.
        let old = Data(#"{"kind":"wavestationSR","globalChannel":{"fixed":{"_0":1}},"isEnabled":true}"#.utf8)
        let profile = try JSONDecoder().decode(SynthProfile.self, from: old)
        #expect(profile.isMono == false)
        #expect(profile.isEnabled)
    }

    @Test func monoSurvivesASaveAndLoad() throws {
        var profile = SynthProfile.standard(for: .wavestationSR)
        profile.isMono = true
        let back = try JSONDecoder().decode(SynthProfile.self, from: JSONEncoder().encode(profile))
        #expect(back == profile)
        #expect(back.isMono)
    }
}
