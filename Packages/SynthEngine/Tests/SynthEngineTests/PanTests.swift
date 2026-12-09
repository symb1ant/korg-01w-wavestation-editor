// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Korg01WProtocol
import MIDITransport
import MIDITransportTestSupport
import Testing
@testable import SynthEngine

@MainActor
private struct PanRig {
    let model: SynthModel
    let fake: FakeMIDIDevice
    let synth: StoringSynth
    let folder: URL
    func cleanUp() { try? FileManager.default.removeItem(at: folder) }
}

@MainActor
private func makePanRig(stored: [UInt8]? = nil) async throws -> PanRig {
    let synth = StoringSynth(stored: try stored ?? loadFixtureBytes("song-dump.syx"))
    let fake = FakeMIDIDevice(name: "Pan \(UUID().uuidString.prefix(6))") { synth.respond($0) }
    let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("Korg01W-\(UUID().uuidString)", isDirectory: true)
    let engine = SynthEngine(inquiryTimeout: .milliseconds(150), healthInterval: .seconds(30), sysExGap: .milliseconds(5),
                             sysExBytesPerSecond: 400_000)
    let model = SynthModel(engine: engine, defaults: UserDefaults(suiteName: "Pan-\(UUID().uuidString)")!,
                           library: SetupLibrary(folder: folder))
    await model.attach()
    let (destination, source) = try await fake.ports()
    await model.selectOutput(PortChoice(uniqueID: destination.uniqueID, name: destination.name))
    await model.selectInput(PortChoice(uniqueID: source.uniqueID, name: source.name))
    return PanRig(model: model, fake: fake, synth: synth, folder: folder)
}

struct PanMappingTests {
    @Test func sliderAndPositionMapBothWays() {
        // Centre and both ends, the parts that do not depend on the unverified linear assumption.
        #expect(Track.panPosition(forLivePan: 0) == 0)
        #expect(Track.panPosition(forLivePan: 64) == 5 && Track.panPosition(forLivePan: 63) == 5)
        #expect(Track.panPosition(forLivePan: 127) == 10)
        #expect(Track.panPosition(forLivePan: -5) == 0 && Track.panPosition(forLivePan: 500) == 10)

        #expect(Track.livePan(forPosition: 0) == 0 && Track.livePan(forPosition: 5) == 64 && Track.livePan(forPosition: 10) == 127)
        #expect((11 ... 15).allSatisfy { Track.livePan(forPosition: $0) == nil }, "special routings have no slider position")
        #expect(Track.livePan(forPosition: -1) == nil)
    }

    @Test func everyPositionSurvivesTheRoundTrip() {
        for position in 0 ... 10 {
            let slider = try! #require(Track.livePan(forPosition: position))
            #expect(Track.panPosition(forLivePan: slider) == position, "position \(position) via slider \(slider)")
        }
    }
}

@MainActor
struct PanBehaviourTests {
    @Test func theSliderMovesTheStoredPositionAndItsLabel() async throws {
        let rig = try await makePanRig()
        defer { rig.cleanUp(); withExtendedLifetime(rig.fake) {} }
        let model = rig.model
        #expect(model.tracks[3].panPositionLabel == "C" && model.tracks[3].state(of: .panPosition) == .synced)

        model.setPan(0, forTrack: 4)
        #expect(model.tracks[3].panPositionLabel == "L5")
        #expect(model.tracks[3].state(of: .panPosition) == .live)
        model.setPan(127, forTrack: 4)
        #expect(model.tracks[3].panPositionLabel == "R5")
        model.setPan(64, forTrack: 4)
        #expect(model.tracks[3].panPositionLabel == "C" && model.tracks[3].state(of: .panPosition) == .synced)
    }

    @Test func sendSetupWritesThePanYouSetAndDoesNotResetIt() async throws {
        let rig = try await makePanRig()
        defer { rig.cleanUp(); withExtendedLifetime(rig.fake) {} }
        let model = rig.model

        model.setPan(0, forTrack: 4)
        model.setPan(127, forTrack: 5)
        try await Task.sleep(for: .milliseconds(150))
        await model.sendSetup()
        guard case .verified = model.writeStatus else {
            Issue.record("expected verified, got \(model.writeStatus)")
            return
        }

        let song = try #require(try SequenceDump(parsing: rig.synth.stored).song(0))
        #expect(song.tracks[3].pan.rawValue == 0 && song.tracks[4].pan.rawValue == 10, "the stored pan is the one that was set")
        #expect(model.tracks[3].pan == 0 && model.tracks[4].pan == 127, "the slider must not snap back to centre")
        #expect(model.tracks[3].panPositionLabel == "L5" && model.tracks[3].state(of: .panPosition) == .synced)
        #expect(!model.hasUnsentChanges)
    }

    @Test func pickingAPositionMovesTheSliderAndAuditions() async throws {
        let rig = try await makePanRig()
        defer { rig.cleanUp(); withExtendedLifetime(rig.fake) {} }
        rig.model.setPanPosition(2, forTrack: 6)
        try await Task.sleep(for: .milliseconds(200))
        #expect(rig.model.tracks[5].pan == 25 && rig.model.tracks[5].panPositionLabel == "L3")
        #expect(rig.fake.received.contains([0xB5, 0x0A, 25]), "the position is sent live so it can be heard")
    }

    @Test func specialRoutingsLeaveTheSliderAloneAndSendNothingLive() async throws {
        let rig = try await makePanRig()
        defer { rig.cleanUp(); withExtendedLifetime(rig.fake) {} }
        rig.model.setPan(30, forTrack: 7)
        try await Task.sleep(for: .milliseconds(150))
        let before = rig.fake.received.count
        rig.model.setPanPosition(12, forTrack: 7) // C+D
        try await Task.sleep(for: .milliseconds(150))
        #expect(rig.model.tracks[6].panPositionLabel == "Bus C+D" && rig.model.tracks[6].pan == 30)
        #expect(rig.fake.received.count == before, "no live pan message for a routing that has no slider position")

        await rig.model.sendSetup()
        let song = try #require(try SequenceDump(parsing: rig.synth.stored).song(0))
        #expect(song.tracks[6].pan.rawValue == 12)
        #expect(rig.model.tracks[6].pan == 30, "the slider stays put for a special routing")
    }

    @Test func aRefreshPutsTheSliderWhereTheSongHasIt() async throws {
        var dump = try SequenceDump(parsing: loadFixtureBytes("song-dump.syx"))
        var track = try #require(dump.song(0)).tracks[5]
        track.pan = StoredPan(rawValue: 2)
        try dump.setTrack(track, track: 5, song: 0)
        let rig = try await makePanRig(stored: dump.encoded())
        defer { rig.cleanUp(); withExtendedLifetime(rig.fake) {} }

        #expect(rig.model.tracks[5].pan == 25 && rig.model.tracks[5].panPositionLabel == "L3")
        #expect(rig.model.tracks[5].state(of: .panPosition) == .synced)
    }

    @Test func aPanChangeReportedByTheSynthMovesTheSlider() async throws {
        let rig = try await makePanRig()
        defer { rig.cleanUp(); withExtendedLifetime(rig.fake) {} }
        rig.fake.send([0xB2, 0x0A, 127]) // track 3 (channel 3), hard to one side
        try await Task.sleep(for: .milliseconds(250))
        #expect(rig.model.tracks[2].pan == 127 && rig.model.tracks[2].panPositionLabel == "R5")
    }

    @Test func undoPutsTheSliderAndPositionBack() async throws {
        let rig = try await makePanRig()
        defer { rig.cleanUp(); withExtendedLifetime(rig.fake) {} }
        let manager = UndoManager()
        manager.groupsByEvent = false
        rig.model.undoManager = manager

        manager.beginUndoGrouping()
        rig.model.setPan(0, forTrack: 8)
        manager.endUndoGrouping()
        #expect(rig.model.tracks[7].panPositionLabel == "L5")

        manager.undo()
        try await Task.sleep(for: .milliseconds(200))
        #expect(rig.model.tracks[7].panPositionLabel == "C" && rig.model.tracks[7].pan == 64)
        #expect(rig.fake.received.contains([0xB7, 0x0A, 64]), "undo sends the old pan to the synth")
    }
}

@MainActor
struct MonoModeTests {
    private func pansSent(_ rig: PanRig, value: UInt8) -> Set<UInt8> {
        Set(rig.fake.received.filter { $0.count == 3 && $0[0] & 0xF0 == 0xB0 && $0[1] == 0x0A && $0[2] == value }.map { $0[0] & 0x0F })
    }

    @Test func switchingMonoOnPansEveryTrackHardLeft() async throws {
        let rig = try await makePanRig()
        defer { rig.cleanUp(); withExtendedLifetime(rig.fake) {} }

        rig.model.setMono(true)
        try await Task.sleep(for: .milliseconds(600)) // 16 messages at the scheduler's pace

        let channels = Set(rig.model.tracks.map { UInt8($0.addressChannel - 1) })
        #expect(pansSent(rig, value: 0) == channels)
        #expect(rig.model.isMono)
    }

    @Test func inMonoThePanKnobDoesNothingAndTheStoredPanIsUntouched() async throws {
        let rig = try await makePanRig()
        defer { rig.cleanUp(); withExtendedLifetime(rig.fake) {} }
        rig.model.setMono(true)
        try await Task.sleep(for: .milliseconds(600))
        let before = rig.fake.received.count
        let position = rig.model.tracks[3].panPosition

        rig.model.setPan(100, forTrack: 4)
        try await Task.sleep(for: .milliseconds(150))

        #expect(rig.fake.received.count == before)
        #expect(rig.model.tracks[3].panPosition == position && !rig.model.hasUnsentChanges)
    }

    @Test func aStoredPanChosenInTrackSettingsIsWrittenButHeardHardLeft() async throws {
        let rig = try await makePanRig()
        defer { rig.cleanUp(); withExtendedLifetime(rig.fake) {} }
        rig.model.setMono(true)
        try await Task.sleep(for: .milliseconds(600))

        rig.model.setPanPosition(2, forTrack: 6) // L3: slider value 25
        try await Task.sleep(for: .milliseconds(200))
        #expect(!rig.fake.received.contains([0xB5, 0x0A, 25]), "mono must not send the audible pan")

        await rig.model.sendSetup()
        try await Task.sleep(for: .milliseconds(600))
        let song = try #require(try SequenceDump(parsing: rig.synth.stored).song(0))
        #expect(song.tracks[5].pan.rawValue == 2, "what Send Setup stores is the pan chosen, not hard left")
        #expect(!rig.fake.received.contains([0xB5, 0x0A, 25]), "and after the send it is still held left")
        #expect(pansSent(rig, value: 0).contains(5))
    }

    @Test func aRefreshInMonoPansLeftAgain() async throws {
        let rig = try await makePanRig()
        defer { rig.cleanUp(); withExtendedLifetime(rig.fake) {} }
        rig.model.setMono(true)
        try await Task.sleep(for: .milliseconds(600))
        let before = rig.fake.received.count

        await rig.model.refresh()
        try await Task.sleep(for: .milliseconds(600))

        let after = rig.fake.received.dropFirst(before).filter { $0.first.map { $0 & 0xF0 == 0xB0 } == true && $0.count == 3 && $0[1] == 0x0A && $0[2] == 0 }
        #expect(after.count == rig.model.tracks.count)
    }

    @Test func switchingMonoOffSendsNothingAndFreesTheKnobs() async throws {
        let rig = try await makePanRig()
        defer { rig.cleanUp(); withExtendedLifetime(rig.fake) {} }
        rig.model.setMono(true)
        try await Task.sleep(for: .milliseconds(600))
        let before = rig.fake.received.count

        rig.model.setMono(false)
        try await Task.sleep(for: .milliseconds(200))
        #expect(rig.fake.received.count == before)

        rig.model.setPan(100, forTrack: 4)
        try await Task.sleep(for: .milliseconds(200))
        #expect(rig.fake.received.contains([0xB3, 0x0A, 100]))
    }

    @Test func monoIsSavedWithTheProfileAndTheSRsSettingsAreUntouched() {
        let suite = "MonoModeTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = SynthModel(engine: SynthEngine(), defaults: defaults)
        #expect(!model.isMono)

        model.setMono(true)

        let saved = SynthProfileStore.load(from: defaults)
        #expect(saved[.korg01WFD].isMono)
        #expect(!saved[.wavestationSR].isMono)
        #expect(SynthModel(engine: SynthEngine(), defaults: defaults).isMono, "a new session starts in mono")
    }
}
