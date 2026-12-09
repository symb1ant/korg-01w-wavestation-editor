// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Korg01WProtocol
import MIDITransport
import Testing
@testable import SynthEngine

/// Records what the engine sends, in place of CoreMIDI.
final class RecordingSender: MIDISending, @unchecked Sendable {
    private let lock = NSLock()
    private var log: [[[UInt8]]] = []
    func send(_ messages: [[UInt8]]) throws {
        lock.lock()
        log.append(messages)
        lock.unlock()
    }
    var batches: [[[UInt8]]] { lock.lock(); defer { lock.unlock() }; return log }
}

/// Checks `condition` every 10 ms until it holds or `timeout` passes; returns whether it held.
/// Waiting for the result, rather than sleeping a fixed time, keeps these tests steady on a busy
/// machine (such as a CI runner) without making them slow on a quiet one.
func eventually(timeout: Duration = .seconds(3), _ condition: () async -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + timeout
    while ContinuousClock.now < deadline {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return await condition()
}

private func volume(_ value: Int, channel: Int = 0) -> [ChannelMessage] { [.volume(channel: channel, value)] }
private let key = ControlKey.controller(channel: 0, number: Controller.volume)

struct SchedulerTests {
    private func makeEngine(interval: Duration = .milliseconds(60)) async -> (SynthEngine, RecordingSender) {
        let engine = SynthEngine(minimumInterval: interval)
        await engine.start()
        let sender = RecordingSender()
        await engine.setSender(sender)
        return (engine, sender)
    }

    @Test func firstChangeGoesOutImmediately() async throws {
        let (engine, sender) = await makeEngine()
        engine.submit(key, volume(100), startedAt: uptimeNanoseconds())
        #expect(await eventually { !sender.batches.isEmpty })
        #expect(sender.batches == [[[0xB0, 0x07, 100]]])
        let stats = await engine.stats()
        #expect(stats.immediate == 1 && stats.sampleCount == 1)
    }

    @Test func burstIsCoalescedAndEndsOnTheLatestValue() async throws {
        // A long interval, so the whole burst always lands inside it, however slow the machine.
        let (engine, sender) = await makeEngine(interval: .milliseconds(500))
        for v in 1 ... 20 { engine.submit(key, volume(v), startedAt: uptimeNanoseconds()) }
        // One immediate send, then one at the end of the interval carrying the final value.
        #expect(await eventually { sender.batches.count >= 2 })
        try await Task.sleep(for: .milliseconds(100)) // nothing more may follow
        #expect(sender.batches == [[[0xB0, 0x07, 1]], [[0xB0, 0x07, 20]]])
        let stats = await engine.stats()
        #expect(stats.immediate == 1 && stats.delayed == 1 && stats.coalesced == 18)
    }

    @Test func differentControlsDoNotHoldEachOtherUp() async throws {
        let (engine, sender) = await makeEngine()
        engine.submit(key, volume(10), startedAt: uptimeNanoseconds())
        engine.submit(.controller(channel: 0, number: Controller.pan), [.pan(channel: 0, 30)], startedAt: uptimeNanoseconds())
        engine.submit(.controller(channel: 1, number: Controller.volume), volume(50, channel: 1), startedAt: uptimeNanoseconds())
        #expect(await eventually { sender.batches.count >= 3 })
        try await Task.sleep(for: .milliseconds(30)) // nothing more may follow
        #expect(sender.batches.count == 3)
    }

    @Test func quietControlSendsImmediatelyAgain() async throws {
        let (engine, sender) = await makeEngine(interval: .milliseconds(30))
        engine.submit(key, volume(10), startedAt: uptimeNanoseconds())
        try await Task.sleep(for: .milliseconds(600)) // far longer than the interval, even on a busy machine
        engine.submit(key, volume(20), startedAt: uptimeNanoseconds())
        #expect(await eventually { sender.batches.count >= 2 })
        #expect(sender.batches == [[[0xB0, 0x07, 10]], [[0xB0, 0x07, 20]]])
        #expect(await engine.stats().immediate == 2)
    }

    @Test func programSelectGoesOutAsOneOrderedBatch() async throws {
        let (engine, sender) = await makeEngine()
        engine.submit(.program(channel: 4), ProgramSelect(dumpProgram: 109).messages(channel: 4), startedAt: uptimeNanoseconds())
        #expect(await eventually { !sender.batches.isEmpty })
        #expect(sender.batches == [[[0xB4, 0x00, 0x00], [0xB4, 0x20, 0x01], [0xC4, 0x09]]])
    }

    @Test func dropsAndCountsWhenNothingIsConnected() async throws {
        let engine = SynthEngine(minimumInterval: .milliseconds(60))
        await engine.start()
        engine.submit(key, volume(10), startedAt: uptimeNanoseconds())
        #expect(await eventually { await engine.stats().dropped >= 1 })
        let stats = await engine.stats()
        #expect(stats.dropped == 1 && stats.immediate == 0)
    }
}
