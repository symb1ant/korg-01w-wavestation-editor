// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Korg01WProtocol
import MIDITransport
import MIDITransportTestSupport
import Testing
@testable import SynthEngine

private let realReply: [UInt8] = [0xF0, 0x7E, 0x00, 0x06, 0x02, 0x42, 0x2B, 0x00, 0x00, 0x00, 0x1F, 0x00, 0x01, 0x00, 0xF7]
private let modeDataSequencer: [UInt8] = [0xF0, 0x42, 0x30, 0x2B, 0x42, 0x06, 0x00, 0x00, 0x00, 0xF7]

/// The fixture with distinct values patched in, as if set up on the synth. Synthetic: it exercises
/// the model, it is not a capture.
private func patchedDump() throws -> [UInt8] {
    var dump = try SequenceDump(parsing: loadFixtureBytes("empty-song.syx"))
    dump.data[77 + 0 * 11] = 7 // T1 program A07
    dump.data[77 + 1 * 11] = 142 // T2 program B42
    dump.data[2] = 4 // T3 channel 5 (header)
    dump.data[77 + 2 * 11 + 10] = 4 // T3 channel 5 (track block)
    dump.data[77 + 3 * 11 + 1] = 60 // T4 level 60
    dump.data[16 + 4] = 0b111 // T5 BOTH + muted
    dump.data[77 + 5 * 11 + 4] = 2 // T6 pan A8:B2
    return dump.encoded()
}

@MainActor
private struct Rig {
    let model: SynthModel
    let fake: FakeMIDIDevice
    let engine: SynthEngine
}

@MainActor
private func makeRig(answering: Switch = Switch(true), healthInterval: Duration = .seconds(3)) async throws -> Rig {
    let dump = try patchedDump()
    let request = KorgSysEx.allSequenceDumpRequest(globalChannel: 0)
    let fake = FakeMIDIDevice(name: "Rig \(UUID().uuidString.prefix(6))") { message in
        guard answering.isOn else { return [] }
        if message == DeviceInquiry.request() { return [realReply] }
        if message == KorgSysEx.modeRequest(globalChannel: 0) { return [modeDataSequencer] }
        if message == request { return [dump] }
        return []
    }
    let engine = SynthEngine(inquiryTimeout: .milliseconds(150), healthInterval: healthInterval)
    let model = SynthModel(engine: engine, defaults: UserDefaults(suiteName: "Rig-\(UUID().uuidString)")!)
    await model.attach()
    let (destination, source) = try await fake.ports()
    await model.selectOutput(PortChoice(uniqueID: destination.uniqueID, name: destination.name))
    await model.selectInput(PortChoice(uniqueID: source.uniqueID, name: source.name))
    return Rig(model: model, fake: fake, engine: engine)
}

@MainActor
struct SyncModelTests {
    @Test func startsUnknownThenRefreshShowsTheSynthsStoredValues() async throws {
        let fresh = SynthModel(engine: SynthEngine(), defaults: UserDefaults(suiteName: "Fresh-\(UUID().uuidString)")!)
        #expect(fresh.tracks.allSatisfy { $0.state(of: .volume) == .unknown && $0.state(of: .program) == .unknown })

        let rig = try await makeRig()
        defer { withExtendedLifetime(rig.fake) {} }
        let model = rig.model
        #expect(model.status == .connected(DeviceInfo(modelName: "01/W FD", globalChannel: 1)))
        #expect(model.refreshStatus == .done) // refreshed automatically on connect
        #expect(model.songName == "New Song")

        #expect(model.tracks[0].programLabel == "A07" && model.tracks[0].state(of: .program) == .synced)
        #expect(model.tracks[1].programLabel == "B42")
        #expect(model.tracks[2].channel == 5 && model.tracks[2].state(of: .channel) == .synced)
        #expect(model.tracks[3].volume == 60 && model.tracks[3].state(of: .volume) == .synced)
        #expect(model.tracks[4].stored?.statusLabel == "BOTH" && model.tracks[4].stored?.muted == true)
        #expect(model.tracks[5].stored?.panLabel == "L3")
        #expect(model.tracks[0].state(of: .pan) == .unknown) // live pan has nothing to compare with
    }

    @Test func aLiveEditIsPendingThenLiveAndARefreshDiscardsIt() async throws {
        let rig = try await makeRig()
        defer { withExtendedLifetime(rig.fake) {} }
        let model = rig.model

        model.setVolume(100, forTrack: 4)
        #expect(model.tracks[3].state(of: .volume) == .pending)
        try await Task.sleep(for: .milliseconds(250))
        #expect(model.tracks[3].state(of: .volume) == .live)
        #expect(rig.fake.received.contains([0xB3, 0x07, 100]))

        await model.refresh()
        #expect(model.tracks[3].volume == 60 && model.tracks[3].state(of: .volume) == .synced)
    }

    @Test func dragBackToTheStoredValueIsSyncedAgain() async throws {
        let rig = try await makeRig()
        defer { withExtendedLifetime(rig.fake) {} }
        let model = rig.model
        model.setVolume(100, forTrack: 4)
        try await Task.sleep(for: .milliseconds(150))
        model.setVolume(60, forTrack: 4)
        try await Task.sleep(for: .milliseconds(150))
        #expect(model.tracks[3].state(of: .volume) == .synced)
    }

    @Test func aChangeFromTheSynthShowsAsLive() async throws {
        let rig = try await makeRig()
        defer { withExtendedLifetime(rig.fake) {} }
        rig.fake.send([0xB0, 0x07, 33])
        try await Task.sleep(for: .milliseconds(200))
        #expect(rig.model.tracks[0].volume == 33 && rig.model.tracks[0].state(of: .volume) == .live)
    }

    @Test func aDifferentSongShowsItsOwnStoredValues() async throws {
        let rig = try await makeRig()
        defer { withExtendedLifetime(rig.fake) {} }
        let expected = try SequenceDump(parsing: loadFixtureBytes("empty-song.syx")).song(1)
        rig.model.selectSong(1)
        #expect(rig.model.songIndex == 1)
        #expect(rig.model.tracks[0].program == expected?.tracks[0].program)
        rig.model.selectSong(0)
        #expect(rig.model.tracks[0].programLabel == "A07")
    }

    @Test func goesUnknownWhenOfflineAndRefreshesWhenBack() async throws {
        let answering = Switch(true)
        let rig = try await makeRig(answering: answering, healthInterval: .milliseconds(100))
        defer { withExtendedLifetime(rig.fake) {} }
        let model = rig.model
        try await Task.sleep(for: .milliseconds(400))
        #expect(model.mode == .sequencer && model.isOnline)

        answering.isOn = false
        try await Task.sleep(for: .milliseconds(1000))
        #expect(!model.isOnline)
        #expect(model.tracks.allSatisfy { $0.state(of: .volume) == .unknown && $0.stored == nil })

        answering.isOn = true
        try await Task.sleep(for: .milliseconds(1200))
        #expect(model.isOnline)
        #expect(model.tracks[3].state(of: .volume) == .synced && model.tracks[3].volume == 60)
    }

    @Test func aReportedChangeDuringAnUnsentEditIsAConflictUntilOursGoesOut() {
        let model = SynthModel(engine: SynthEngine(), defaults: UserDefaults(suiteName: "Conflict-\(UUID().uuidString)")!)
        model.setVolume(100, forTrack: 1)
        model.apply(.external(.controlChange(channel: 0, controller: 7, value: 20)))
        #expect(model.tracks[0].volume == 100) // our edit stays
        #expect(model.tracks[0].state(of: .volume) == .conflict)

        model.apply(.sent([.controller(channel: 0, number: Controller.volume)]))
        #expect(model.tracks[0].state(of: .volume) == .live)
    }

    @Test func aChannelChangeShowsAsNotYetWritten() async throws {
        let rig = try await makeRig()
        defer { withExtendedLifetime(rig.fake) {} }
        rig.model.setChannel(9, forTrack: 3)
        // The track is really on channel 5; 9 is what Send setup would write.
        #expect(rig.model.tracks[2].state(of: .channel) == .live)
        #expect(rig.model.tracks[2].addressChannel == 5)
    }
}
