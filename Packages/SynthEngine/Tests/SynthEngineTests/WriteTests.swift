// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Korg01WProtocol
import MIDITransport
import MIDITransportTestSupport
import Testing
@testable import SynthEngine

private let realReply: [UInt8] = [0xF0, 0x7E, 0x00, 0x06, 0x02, 0x42, 0x2B, 0x00, 0x00, 0x00, 0x1F, 0x00, 0x01, 0x00, 0xF7]

/// A fake 01/W that keeps the song dump it is sent and hands it back on request, like the real
/// one is meant to. Knobs let a test make it misbehave.
final class StoringSynth: @unchecked Sendable {
    private let lock = NSLock()
    private(set) var stored: [UInt8]
    private(set) var writes = 0
    var rejectWrites = false
    var ignoreWrites = false
    var ignoreDumpRequests = false
    /// After a write, ignore this many dump requests before answering again (a synth slow to respond).
    var skipReadsAfterWrite = 0
    private var readsToSkip = 0
    /// Applied to the unpacked data of a written dump before it is "stored", to simulate a synth
    /// that changes bytes by itself.
    var tamper: (@Sendable (inout SequenceDump) -> Void)?

    init(stored: [UInt8]) { self.stored = stored }

    func respond(_ message: [UInt8]) -> [[UInt8]] {
        lock.lock()
        defer { lock.unlock() }
        if message == DeviceInquiry.request() { return [realReply] }
        if message == KorgSysEx.allSequenceDumpRequest(globalChannel: 0) {
            if readsToSkip > 0 {
                readsToSkip -= 1
                return []
            }
            return ignoreDumpRequests ? [] : [stored]
        }
        if message.count > 100, message.starts(with: [0xF0, 0x42, 0x30, 0x2B, 0x48]) {
            writes += 1
            readsToSkip = skipReadsAfterWrite
            if ignoreWrites { return [] }
            if rejectWrites { return [[0xF0, 0x42, 0x30, 0x2B, 0x24, 0xF7]] }
            if var dump = try? SequenceDump(parsing: message) {
                tamper?(&dump)
                stored = dump.encoded()
            }
            return [[0xF0, 0x42, 0x30, 0x2B, 0x23, 0xF7]]
        }
        return []
    }
}

private func makeSynth(_ synth: StoringSynth) -> FakeMIDIDevice {
    FakeMIDIDevice(name: "Store \(UUID().uuidString.prefix(6))") { synth.respond($0) }
}

private func connectedEngine(_ fake: FakeMIDIDevice, idle: Duration = .seconds(3)) async throws -> SynthEngine {
    let engine = SynthEngine(dumpIdleTimeout: idle, sysExGap: .milliseconds(5), sysExBytesPerSecond: 400_000)
    await engine.start()
    let (destination, source) = try await fake.ports()
    _ = await engine.connect(output: PortSelection(destination), input: PortSelection(source))
    return engine
}

final class ByteBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: [UInt8]?
    func set(_ bytes: [UInt8]) { lock.lock(); value = bytes; lock.unlock() }
    var bytes: [UInt8]? { lock.lock(); defer { lock.unlock() }; return value }
}

struct WriteTests {
    @Test func aWriteIsReadBackAndVerified() async throws {
        let original = try loadFixtureBytes("empty-song.syx")
        let synth = StoringSynth(stored: original)
        let fake = makeSynth(synth)
        defer { withExtendedLifetime(fake) {} }
        let engine = try await connectedEngine(fake)
        let backup = ByteBox()

        let outcome = await engine.writeSong(backup: { backup.set($0) }) { dump in
            var track = try #require(dump.song(0)).tracks[0]
            track.program = 7
            track.level = 60
            try dump.setTrack(track, track: 0, song: 0)
        }

        guard case let .verified(readBack) = outcome else {
            Issue.record("expected verified, got \(outcome)")
            return
        }
        #expect(readBack.song(0)?.tracks[0].program == 7 && readBack.song(0)?.tracks[0].level == 60)
        #expect(backup.bytes == original, "the backup is the dump as the synth held it before the write")
        #expect(synth.writes == 1)
        #expect(try SequenceDump(parsing: synth.stored).song(0)?.tracks[0].program == 7)
    }

    @Test func writingBackExactlyWhatWasReadChangesNothing() async throws {
        let original = try loadFixtureBytes("song-dump.syx")
        let synth = StoringSynth(stored: original)
        let fake = makeSynth(synth)
        defer { withExtendedLifetime(fake) {} }
        let engine = try await connectedEngine(fake)

        let outcome = await engine.writeSong(backup: { _ in }) { _ in }
        guard case .verified = outcome else {
            Issue.record("expected verified, got \(outcome)")
            return
        }
        #expect(synth.stored == original) // the canary: a no-op write is the identity
    }

    @Test func aSynthThatChangesBytesItselfIsReportedWithTheOffsets() async throws {
        let synth = StoringSynth(stored: try loadFixtureBytes("empty-song.syx"))
        synth.tamper = { $0.data[2920] ^= 0x01 } // a track data address
        let fake = makeSynth(synth)
        defer { withExtendedLifetime(fake) {} }
        let engine = try await connectedEngine(fake)

        let outcome = await engine.writeSong(backup: { _ in }) { _ in }
        guard case let .mismatch(offsets, _) = outcome else {
            Issue.record("expected mismatch, got \(outcome)")
            return
        }
        #expect(offsets == [2920])
        #expect(SequenceDump.describe(offset: 2920) == "track data address")
    }

    @Test func aRefusedWriteLeavesTheSynthAlone() async throws {
        let original = try loadFixtureBytes("empty-song.syx")
        let synth = StoringSynth(stored: original)
        synth.rejectWrites = true
        let fake = makeSynth(synth)
        defer { withExtendedLifetime(fake) {} }
        let engine = try await connectedEngine(fake)
        let outcome = await engine.writeSong(backup: { _ in }) { dump in
            var track = try #require(dump.song(0)).tracks[0]
            track.level = 1
            try dump.setTrack(track, track: 0, song: 0)
        }
        #expect(outcome == .rejected)
        #expect(synth.stored == original)
    }

    @Test func noAcknowledgementIsReported() async throws {
        let synth = StoringSynth(stored: try loadFixtureBytes("empty-song.syx"))
        synth.ignoreWrites = true
        let fake = makeSynth(synth)
        defer { withExtendedLifetime(fake) {} }
        let engine = try await connectedEngine(fake, idle: .milliseconds(300))
        #expect(await engine.writeSong(backup: { _ in }) { _ in } == .noAcknowledgement)
    }

    @Test func nothingIsWrittenWhenTheSynthCannotBeReadFirst() async throws {
        let synth = StoringSynth(stored: try loadFixtureBytes("empty-song.syx"))
        synth.ignoreDumpRequests = true
        let fake = makeSynth(synth)
        defer { withExtendedLifetime(fake) {} }
        let engine = try await connectedEngine(fake, idle: .milliseconds(300))
        let backup = ByteBox()
        let outcome = await engine.writeSong(backup: { backup.set($0) }) { _ in }
        #expect(outcome == .couldNotReadFirst(.noReply))
        #expect(synth.writes == 0 && backup.bytes == nil)
    }

    @Test func aChangeThatCannotBeEncodedWritesNothing() async throws {
        let original = try loadFixtureBytes("empty-song.syx")
        let synth = StoringSynth(stored: original)
        let fake = makeSynth(synth)
        defer { withExtendedLifetime(fake) {} }
        let engine = try await connectedEngine(fake)
        let outcome = await engine.writeSong(backup: { _ in }) { dump in
            var track = try #require(dump.song(0)).tracks[0]
            track.level = 500
            try dump.setTrack(track, track: 0, song: 0)
        }
        guard case .invalid = outcome else {
            Issue.record("expected invalid, got \(outcome)")
            return
        }
        #expect(synth.writes == 0 && synth.stored == original)
    }

    @Test func notConnectedWritesNothing() async {
        let engine = SynthEngine()
        await engine.start()
        #expect(await engine.writeSong(backup: { _ in }) { _ in } == .notConnected)
    }

    @Test func liveSendsWaitUntilTheWriteIsFinished() async throws {
        let synth = StoringSynth(stored: try loadFixtureBytes("empty-song.syx"))
        let fake = makeSynth(synth)
        defer { withExtendedLifetime(fake) {} }
        // A slower wire so the write takes a measurable time (about 0.2 s per dump).
        let engine = SynthEngine(sysExGap: .milliseconds(5), sysExBytesPerSecond: 20_000)
        await engine.start()
        let (destination, source) = try await fake.ports()
        _ = await engine.connect(output: PortSelection(destination), input: PortSelection(source))

        async let outcome = engine.writeSong(backup: { _ in }) { _ in }
        try await Task.sleep(for: .milliseconds(100))
        engine.submit(.controller(channel: 0, number: Controller.volume), [.volume(channel: 0, 42)], startedAt: uptimeNanoseconds())
        let result = await outcome
        guard case .verified = result else {
            Issue.record("expected verified, got \(result)")
            return
        }
        try await Task.sleep(for: .milliseconds(200))
        let received = fake.received
        let change = try #require(received.firstIndex(of: [0xB0, 0x07, 42]))
        let lastDumpRequest = try #require(received.lastIndex(of: KorgSysEx.allSequenceDumpRequest(globalChannel: 0)))
        #expect(change > lastDumpRequest, "a fader move went out in the middle of a write")
    }
}

/// Regression for a stuck "Sending the setup…": a synth that never acknowledges, on a link that
/// also carries constant background traffic, used to be waited on for ever.
struct NeverWaitForEverTests {
    private func elapsed(_ start: ContinuousClock.Instant) -> Double {
        let d = ContinuousClock.now - start
        return Double(d.components.seconds) + Double(d.components.attoseconds) / 1e18
    }

    @Test func steadyActiveSensingDoesNotKeepAWriteWaiting() async throws {
        let synth = StoringSynth(stored: try loadFixtureBytes("empty-song.syx"))
        synth.ignoreWrites = true // reads work, but the write is never acknowledged
        let fake = makeSynth(synth)
        defer { withExtendedLifetime(fake) {} }
        let engine = try await connectedEngine(fake, idle: .milliseconds(600))

        let noise = Task { while !Task.isCancelled { fake.send([0xFE]); try? await Task.sleep(for: .milliseconds(30)) } }
        defer { noise.cancel() }

        let start = ContinuousClock.now
        let outcome = await engine.writeSong(backup: { _ in }) { _ in }
        #expect(outcome == .noAcknowledgement)
        #expect(elapsed(start) < 6, "it must give up soon after the reply goes quiet, not wait on the noise")
    }

    @Test func aHardLimitEndsAWaitEvenWhileSysExKeepsArriving() async throws {
        let synth = StoringSynth(stored: try loadFixtureBytes("empty-song.syx"))
        synth.ignoreWrites = true
        let fake = makeSynth(synth)
        defer { withExtendedLifetime(fake) {} }
        let engine = SynthEngine(dumpIdleTimeout: .seconds(30), sysExGap: .milliseconds(5), sysExBytesPerSecond: 400_000,
                                 exchangeTimeLimit: .seconds(2))
        await engine.start()
        let (destination, source) = try await fake.ports()
        _ = await engine.connect(output: PortSelection(destination), input: PortSelection(source))

        // Someone else's SysEx keeps arriving, so the reply never looks idle.
        let chatter = Task { while !Task.isCancelled { fake.send([0xF0, 0x7D, 0x01, 0xF7]); try? await Task.sleep(for: .milliseconds(30)) } }
        defer { chatter.cancel() }

        let start = ContinuousClock.now
        let outcome = await engine.writeSong(backup: { _ in }) { _ in }
        #expect(outcome == .noAcknowledgement)
        #expect(elapsed(start) < 8, "the overall limit (2 s) must end it")
    }
}

@MainActor
struct StopWaitingTests {
    @Test func stopWaitingFreesTheAppDuringASend() async throws {
        let synth = StoringSynth(stored: try loadFixtureBytes("song-dump.syx"))
        synth.ignoreWrites = true
        let fake = FakeMIDIDevice(name: "Stop \(UUID().uuidString.prefix(6))") { synth.respond($0) }
        defer { withExtendedLifetime(fake) {} }
        let engine = SynthEngine(inquiryTimeout: .milliseconds(200), dumpIdleTimeout: .seconds(30), healthInterval: .seconds(60),
                                 sysExGap: .milliseconds(5), sysExBytesPerSecond: 400_000)
        let model = SynthModel(engine: engine, defaults: UserDefaults(suiteName: "Stop-\(UUID().uuidString)")!,
                               library: SetupLibrary(folder: URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("stop-\(UUID().uuidString)")))
        await model.attach()
        let (destination, source) = try await fake.ports()
        await model.selectOutput(PortChoice(uniqueID: destination.uniqueID, name: destination.name))
        await model.selectInput(PortChoice(uniqueID: source.uniqueID, name: source.name))

        let sending = Task { await model.sendSetup() }
        try await Task.sleep(for: .milliseconds(700))
        #expect(model.writeStatus == .writing, "it is waiting for an acknowledgement that never comes")

        await model.cancelWrite()
        await sending.value
        #expect(model.writeStatus == .failed("Stopped waiting for the synth. The setup may not have been sent."))
        #expect(model.canSendSetup, "the app is usable again")
    }
}


struct SlowToAnswerAfterAWriteTests {
    @Test func theCheckIsRetriedBeforeGivingUp() async throws {
        let original = try loadFixtureBytes("empty-song.syx")
        let synth = StoringSynth(stored: original)
        synth.skipReadsAfterWrite = 2 // the first two checks get no answer; the third does
        let fake = makeSynth(synth)
        defer { withExtendedLifetime(fake) {} }
        let engine = try await connectedEngine(fake, idle: .milliseconds(400))

        let outcome = await engine.writeSong(backup: { _ in }) { dump in
            var track = try #require(dump.song(0)).tracks[0]
            track.level = 33
            try dump.setTrack(track, track: 0, song: 0)
        }
        guard case let .verified(readBack) = outcome else {
            Issue.record("expected verified after retries, got \(outcome)")
            return
        }
        #expect(readBack.song(0)?.tracks[0].level == 33)
    }

    @Test func aSynthThatNeverAnswersTheCheckIsReportedAsUnchecked() async throws {
        let synth = StoringSynth(stored: try loadFixtureBytes("empty-song.syx"))
        synth.skipReadsAfterWrite = 99
        let fake = makeSynth(synth)
        defer { withExtendedLifetime(fake) {} }
        let engine = try await connectedEngine(fake, idle: .milliseconds(300))
        #expect(await engine.writeSong(backup: { _ in }) { _ in } == .noReadBack)
        #expect(synth.writes == 1, "the write itself was acknowledged and is not repeated")
    }
}

