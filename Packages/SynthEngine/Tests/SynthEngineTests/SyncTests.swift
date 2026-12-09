// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Korg01WProtocol
import MIDITransport
import MIDITransportTestSupport
import Testing
@testable import SynthEngine

/// Fixtures are read in place from the repository root and never edited.
func loadFixtureBytes(_ name: String, file: String = #filePath) throws -> [UInt8] {
    var url = URL(fileURLWithPath: file)
    for _ in 0 ..< 5 { url.deleteLastPathComponent() }
    return try readFixture(url.appendingPathComponent("Fixtures/\(name)"))
}

final class EventLog: @unchecked Sendable {
    private let lock = NSLock()
    private var log: [SynthEngine.Event] = []
    func add(_ event: SynthEngine.Event) { lock.lock(); log.append(event); lock.unlock() }
    var events: [SynthEngine.Event] { lock.lock(); defer { lock.unlock() }; return log }
}

final class Switch: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Bool
    init(_ value: Bool) { self.value = value }
    var isOn: Bool {
        get { lock.lock(); defer { lock.unlock() }; return value }
        set { lock.lock(); value = newValue; lock.unlock() }
    }
}

private let realReply: [UInt8] = [0xF0, 0x7E, 0x00, 0x06, 0x02, 0x42, 0x2B, 0x00, 0x00, 0x00, 0x1F, 0x00, 0x01, 0x00, 0xF7]
/// Synthetic Mode Data (sequencer); the card and PCM bytes are arbitrary until a capture exists.
private let modeDataSequencer: [UInt8] = [0xF0, 0x42, 0x30, 0x2B, 0x42, 0x06, 0x00, 0x00, 0x00, 0xF7]
private let dumpRequest = KorgSysEx.allSequenceDumpRequest(globalChannel: 0)
private let modeRequest = KorgSysEx.modeRequest(globalChannel: 0)
private let toSequencer = KorgSysEx.modeChange(globalChannel: 0, to: .sequencer)

private func name(_ prefix: String) -> String { "\(prefix) \(UUID().uuidString.prefix(6))" }

/// A fake 01/W that answers inquiry, mode and dump requests like the real one.
private func fakeSynth(_ prefix: String, answering: Switch = Switch(true), modeChangeReply: UInt8 = 0x23) throws -> FakeMIDIDevice {
    let fixture = try loadFixtureBytes("empty-song.syx")
    return FakeMIDIDevice(name: name(prefix)) { message in
        guard answering.isOn else { return [] }
        if message == DeviceInquiry.request() { return [realReply] }
        if message == modeRequest { return [modeDataSequencer] }
        if message == dumpRequest { return [fixture] }
        if message == toSequencer { return [[0xF0, 0x42, 0x30, 0x2B, modeChangeReply, 0xF7]] }
        return []
    }
}

private func connect(_ engine: SynthEngine, to fake: FakeMIDIDevice) async throws -> ConnectionStatus {
    let (destination, source) = try await fake.ports()
    return await engine.connect(output: PortSelection(destination), input: PortSelection(source))
}

struct SyncTests {
    @Test func refreshReadsTheStoredSongDump() async throws {
        let fake = try fakeSynth("Refresh")
        defer { withExtendedLifetime(fake) {} }
        let engine = SynthEngine()
        await engine.start()
        #expect(await engine.refreshFromSynth() == .notConnected)
        #expect(try await connect(engine, to: fake) == .connected(DeviceInfo(modelName: "01/W FD", globalChannel: 1)))

        guard case let .updated(dump) = await engine.refreshFromSynth() else {
            Issue.record("expected the dump")
            return
        }
        #expect(dump.song(0)?.tracks[0].program == 109)
        #expect(await engine.lastCapture().dump == (try loadFixtureBytes("empty-song.syx")))
        #expect(fake.received.contains(dumpRequest))
    }

    @Test func refreshReportsNoReplyAndSynthErrors() async throws {
        let silent = FakeMIDIDevice(name: name("Quiet")) { $0 == DeviceInquiry.request() ? [realReply] : [] }
        defer { withExtendedLifetime(silent) {} }
        let engine = SynthEngine(dumpIdleTimeout: .milliseconds(300))
        await engine.start()
        _ = try await connect(engine, to: silent)
        #expect(await engine.refreshFromSynth() == .noReply)

        let erroring = FakeMIDIDevice(name: name("Error")) {
            $0 == DeviceInquiry.request() ? [realReply] : ($0 == dumpRequest ? [[0xF0, 0x42, 0x30, 0x2B, 0x24, 0xF7]] : [])
        }
        defer { withExtendedLifetime(erroring) {} }
        let engine2 = SynthEngine()
        await engine2.start()
        _ = try await connect(engine2, to: erroring)
        #expect(await engine2.refreshFromSynth() == .synthError)
    }

    @Test func liveSendsWaitWhileADumpIsInFlight() async throws {
        // This fake answers the inquiry but leaves the dump request unanswered until we say so.
        let fake = FakeMIDIDevice(name: name("Slow")) { $0 == DeviceInquiry.request() ? [realReply] : [] }
        defer { withExtendedLifetime(fake) {} }
        let engine = SynthEngine(sysExGap: .milliseconds(5))
        await engine.start()
        _ = try await connect(engine, to: fake)

        async let outcome = engine.refreshFromSynth()
        try await Task.sleep(for: .milliseconds(150))
        engine.submit(.controller(channel: 0, number: Controller.volume), [.volume(channel: 0, 55)], startedAt: uptimeNanoseconds())
        try await Task.sleep(for: .milliseconds(150))
        #expect(!fake.received.contains([0xB0, 0x07, 55]), "a fader move went out in the middle of a dump")

        fake.send(try loadFixtureBytes("empty-song.syx"))
        guard case .updated = await outcome else {
            Issue.record("expected the dump")
            return
        }
        try await Task.sleep(for: .milliseconds(200))
        let received = fake.received
        #expect(received.contains([0xB0, 0x07, 55]), "the held change should go out once the dump is done")
        if let request = received.firstIndex(of: dumpRequest), let change = received.firstIndex(of: [0xB0, 0x07, 55]) {
            #expect(request < change)
        }
    }

    @Test func modePollReportsTheMode() async throws {
        let fake = try fakeSynth("Mode")
        defer { withExtendedLifetime(fake) {} }
        let engine = SynthEngine(healthInterval: .milliseconds(100))
        let log = EventLog()
        await engine.start()
        await engine.setEventHandler { log.add($0) }
        _ = try await connect(engine, to: fake)
        try await Task.sleep(for: .milliseconds(600))
        #expect(log.events.contains(.mode(.sequencer)))
        #expect(!log.events.contains(.health(online: false)))
    }

    @Test func goesOfflineWhenTheSynthStopsAnsweringAndRecovers() async throws {
        let answering = Switch(true)
        let fake = try fakeSynth("Health", answering: answering)
        defer { withExtendedLifetime(fake) {} }
        let engine = SynthEngine(inquiryTimeout: .milliseconds(100), healthInterval: .milliseconds(100))
        let log = EventLog()
        await engine.start()
        await engine.setEventHandler { log.add($0) }
        _ = try await connect(engine, to: fake)

        answering.isOn = false
        try await Task.sleep(for: .milliseconds(900))
        #expect(log.events.contains(.health(online: false)))

        answering.isOn = true
        try await Task.sleep(for: .milliseconds(700))
        #expect(log.events.contains(.health(online: true)))
        #expect(log.events.last == .mode(.sequencer))
    }

    @Test func switchModeReportsTheSynthsAnswer() async throws {
        let ok = try fakeSynth("ModeOK")
        defer { withExtendedLifetime(ok) {} }
        let engine = SynthEngine()
        await engine.start()
        _ = try await connect(engine, to: ok)
        #expect(await engine.switchMode(to: .sequencer))

        let refusing = try fakeSynth("ModeNo", modeChangeReply: 0x24)
        defer { withExtendedLifetime(refusing) {} }
        let engine2 = SynthEngine()
        await engine2.start()
        _ = try await connect(engine2, to: refusing)
        #expect(await engine2.switchMode(to: .program) == false, "the fake reports Sequencer mode, so a change to Program is sent and refused")
        #expect(await engine2.switchMode(to: .sequencer), "a change to the mode it is already in needs no message")
    }

    @Test func ownEchoesAreIgnoredButOtherChangesAreReported() async throws {
        // A THRU-style device sends back everything it gets.
        let fake = FakeMIDIDevice(name: name("Echo")) { [$0] }
        defer { withExtendedLifetime(fake) {} }
        let engine = SynthEngine(inquiryTimeout: .milliseconds(150))
        let log = EventLog()
        await engine.start()
        await engine.setEventHandler { log.add($0) }
        _ = try await connect(engine, to: fake)

        let key = ControlKey.controller(channel: 0, number: Controller.volume)
        engine.submit(key, [.volume(channel: 0, 90)], startedAt: uptimeNanoseconds())
        engine.submit(.program(channel: 0), ProgramSelect(dumpProgram: 5).messages(channel: 0), startedAt: uptimeNanoseconds(), priority: .nearLive)
        try await Task.sleep(for: .milliseconds(300))
        let reportedAsExternal = log.events.contains { if case .external = $0 { true } else { false } }
        #expect(!reportedAsExternal, "our own echo was reported as a change")
        #expect(log.events.contains { if case let .sent(keys) = $0 { keys.contains(key) } else { false } })

        // Something we did not send: reported.
        fake.send([0xB0, 0x07, 33])
        try await Task.sleep(for: .milliseconds(200))
        #expect(log.events.contains(.external(.controlChange(channel: 0, controller: 7, value: 33))))
    }
}

/// Reads a capture, or skips the calling test when the file is not in this checkout (some captures, such as
/// factory and experiment dumps, are kept out of the public repository).
func readFixture(_ url: URL) throws -> [UInt8] {
    guard FileManager.default.fileExists(atPath: url.path) else {
        try Test.cancel("Fixture \(url.lastPathComponent) is not in this checkout")
    }
    return [UInt8](try Data(contentsOf: url))
}
