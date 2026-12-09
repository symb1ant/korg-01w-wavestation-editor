// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Korg01WProtocol
import MIDITransport
import MIDITransportTestSupport
import Testing
@testable import SynthEngine

@MainActor
struct ModelTests {
    private func makeModel() async -> (SynthModel, RecordingSender) {
        let engine = SynthEngine(minimumInterval: .milliseconds(5))
        await engine.start()
        let sender = RecordingSender()
        await engine.setSender(sender)
        let defaults = UserDefaults(suiteName: "ModelTests-\(UUID().uuidString)")!
        return (SynthModel(engine: engine, defaults: defaults), sender)
    }

    @Test func startsFromTheFixtureDefaults() async {
        let (model, _) = await makeModel()
        #expect(model.tracks.count == 16)
        #expect(model.tracks[0].programLabel == "B09" && model.tracks[1].programLabel == "A01")
        #expect(model.tracks.allSatisfy { $0.volume == 127 && $0.pan == 64 })
        #expect(model.tracks.map(\.channel) == Array(1 ... 16))
    }

    @Test func editUpdatesTheModelAtOnceAndSendsOnTheTrackChannel() async throws {
        let (model, sender) = await makeModel()
        model.setVolume(100, forTrack: 3)
        #expect(model.tracks[2].volume == 100) // no waiting for MIDI
        model.setPan(10, forTrack: 16)
        try await Task.sleep(for: .milliseconds(150))
        #expect(sender.batches == [[[0xB2, 0x07, 100]], [[0xBF, 0x0A, 10]]])
    }

    @Test func programChangeSendsBankSelectThenProgram() async throws {
        let (model, sender) = await makeModel()
        model.setProgram(105, forTrack: 1)
        try await Task.sleep(for: .milliseconds(150))
        #expect(model.tracks[0].programLabel == "B05")
        #expect(sender.batches == [[[0xB0, 0x00, 0x00], [0xB0, 0x20, 0x01], [0xC0, 0x05]]])
    }

    @Test func channelStepperOnlyChangesAddressing() async throws {
        let (model, sender) = await makeModel()
        model.setChannel(9, forTrack: 1)
        try await Task.sleep(for: .milliseconds(150))
        #expect(sender.batches.isEmpty) // nothing is sent to the synth
        model.setVolume(64, forTrack: 1)
        try await Task.sleep(for: .milliseconds(150))
        #expect(sender.batches == [[[0xB8, 0x07, 64]]]) // channel 9 on the wire
    }

    @Test func valuesAreClamped() async {
        let (model, _) = await makeModel()
        model.setVolume(500, forTrack: 1)
        model.setPan(-4, forTrack: 1)
        model.setProgram(999, forTrack: 1)
        model.setChannel(0, forTrack: 1)
        #expect(model.tracks[0].volume == 127 && model.tracks[0].pan == 0)
        #expect(model.tracks[0].program == 199 && model.tracks[0].channel == 1)
    }
}

@MainActor
struct DisabledReasonTests {
    @Test func buttonsExplainWhyTheyAreDisabled() async throws {
        let model = SynthModel(engine: SynthEngine(), defaults: UserDefaults(suiteName: "Reasons-\(UUID().uuidString)")!,
                               library: SetupLibrary(folder: URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("r-\(UUID().uuidString)")))
        #expect(model.sendSetupDisabledReason == "Connect to the synth first.")
        #expect(model.refreshDisabledReason == "Connect to the synth first.")
        #expect(!model.canSendSetup)
    }

    @Test func noReasonOnceConnectedAndRead() async throws {
        let rig = try await makeRigForReasons()
        defer { withExtendedLifetime(rig.fake) {} }
        #expect(rig.model.sendSetupDisabledReason == nil && rig.model.refreshDisabledReason == nil && rig.model.canSendSetup)
    }

    @MainActor
    private func makeRigForReasons() async throws -> (model: SynthModel, fake: FakeMIDIDevice) {
        let synth = StoringSynth(stored: try loadFixtureBytes("song-dump.syx"))
        let fake = FakeMIDIDevice(name: "Reasons \(UUID().uuidString.prefix(6))") { synth.respond($0) }
        let engine = SynthEngine(inquiryTimeout: .milliseconds(150), healthInterval: .seconds(30), sysExGap: .milliseconds(5),
                                 sysExBytesPerSecond: 400_000)
        let model = SynthModel(engine: engine, defaults: UserDefaults(suiteName: "Reasons-\(UUID().uuidString)")!,
                               library: SetupLibrary(folder: URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("r-\(UUID().uuidString)")))
        await model.attach()
        let (destination, source) = try await fake.ports()
        await model.selectOutput(PortChoice(uniqueID: destination.uniqueID, name: destination.name))
        await model.selectInput(PortChoice(uniqueID: source.uniqueID, name: source.name))
        return (model, fake)
    }
}
