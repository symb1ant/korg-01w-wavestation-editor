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
        try await Task.sleep(for: .milliseconds(150))
        #expect(sender.batches == [[[0xB0, 0x07, 100]]])
        let stats = await engine.stats()
        #expect(stats.immediate == 1 && stats.sampleCount == 1)
    }

    @Test func burstIsCoalescedAndEndsOnTheLatestValue() async throws {
        let (engine, sender) = await makeEngine()
        for v in 1 ... 20 { engine.submit(key, volume(v), startedAt: uptimeNanoseconds()) }
        try await Task.sleep(for: .milliseconds(250))
        // One immediate send, then one at the end of the interval carrying the final value.
        #expect(sender.batches == [[[0xB0, 0x07, 1]], [[0xB0, 0x07, 20]]])
        let stats = await engine.stats()
        #expect(stats.immediate == 1 && stats.delayed == 1 && stats.coalesced == 18)
    }

    @Test func differentControlsDoNotHoldEachOtherUp() async throws {
        let (engine, sender) = await makeEngine()
        engine.submit(key, volume(10), startedAt: uptimeNanoseconds())
        engine.submit(.controller(channel: 0, number: Controller.pan), [.pan(channel: 0, 30)], startedAt: uptimeNanoseconds())
        engine.submit(.controller(channel: 1, number: Controller.volume), volume(50, channel: 1), startedAt: uptimeNanoseconds())
        try await Task.sleep(for: .milliseconds(150))
        #expect(sender.batches.count == 3)
    }

    @Test func quietControlSendsImmediatelyAgain() async throws {
        let (engine, sender) = await makeEngine(interval: .milliseconds(30))
        engine.submit(key, volume(10), startedAt: uptimeNanoseconds())
        try await Task.sleep(for: .milliseconds(600)) // far longer than the interval, even on a busy machine
        engine.submit(key, volume(20), startedAt: uptimeNanoseconds())
        try await Task.sleep(for: .milliseconds(300))
        #expect(sender.batches == [[[0xB0, 0x07, 10]], [[0xB0, 0x07, 20]]])
        #expect(await engine.stats().immediate == 2)
    }

    @Test func programSelectGoesOutAsOneOrderedBatch() async throws {
        let (engine, sender) = await makeEngine()
        engine.submit(.program(channel: 4), ProgramSelect(dumpProgram: 109).messages(channel: 4), startedAt: uptimeNanoseconds())
        try await Task.sleep(for: .milliseconds(150))
        #expect(sender.batches == [[[0xB4, 0x00, 0x00], [0xB4, 0x20, 0x01], [0xC4, 0x09]]])
    }

    @Test func dropsAndCountsWhenNothingIsConnected() async throws {
        let engine = SynthEngine(minimumInterval: .milliseconds(60))
        await engine.start()
        engine.submit(key, volume(10), startedAt: uptimeNanoseconds())
        try await Task.sleep(for: .milliseconds(150))
        let stats = await engine.stats()
        #expect(stats.dropped == 1 && stats.immediate == 0)
    }
}
