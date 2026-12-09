// SPDX-License-Identifier: GPL-3.0-or-later
import Testing
@testable import SynthEngine

private let t0 = ContinuousClock.Instant.now
private func at(_ ms: Int) -> ContinuousClock.Instant { t0 + .milliseconds(ms) }
private func cc(_ channel: Int) -> ControlKey { .controller(channel: channel, number: 7) }
private func message(_ channel: Int, _ value: UInt8) -> [[UInt8]] { [[0xB0 | UInt8(channel), 7, value]] }

/// A scheduler with an effectively unlimited budget unless a test says otherwise.
private func scheduler(interval: Int = 10, rate: Double = 1_000_000, burst: Double = 1_000_000) -> ControlScheduler {
    ControlScheduler(minimumInterval: .milliseconds(interval), bytesPerSecond: rate, burstBytes: burst)
}

struct ControlSchedulerTests {
    @Test func firstChangeIsImmediate() {
        var s = scheduler()
        s.submit(cc(0), message(0, 1), startedAt: 0, priority: .live, now: at(0))
        let sent = s.dequeue(now: at(0))
        #expect(sent.count == 1 && sent[0].waited == .zero)
    }

    @Test func aControlSendsOncePerIntervalAndKeepsTheLatestValue() {
        var s = scheduler()
        s.submit(cc(0), message(0, 1), startedAt: 0, priority: .live, now: at(0))
        #expect(s.dequeue(now: at(0)).count == 1)
        for (i, v) in [2, 3, 4].enumerated() {
            s.submit(cc(0), message(0, UInt8(v)), startedAt: 0, priority: .live, now: at(1 + i))
            #expect(s.dequeue(now: at(1 + i)).isEmpty) // inside the interval
        }
        #expect(s.coalesced == 2)
        #expect(s.nextWake(now: at(3)) == at(10))
        let later = s.dequeue(now: at(10))
        #expect(later.map(\.item.messages) == [message(0, 4)])
        #expect(later[0].waited > .zero) // it waited, so it counts as delayed
    }

    @Test func controlsDoNotHoldEachOtherUpWhileTheBudgetLasts() {
        var s = scheduler()
        for ch in 0 ..< 4 { s.submit(cc(ch), message(ch, 9), startedAt: 0, priority: .live, now: at(0)) }
        #expect(s.dequeue(now: at(0)).count == 4)
    }

    @Test func totalBudgetLimitsHowMuchGoesOutAndRefillsOverTime() {
        // 300 bytes/s with room for one 3-byte message at a time: one message per 10 ms.
        var s = scheduler(rate: 300, burst: 3)
        for ch in 0 ..< 3 { s.submit(cc(ch), message(ch, 9), startedAt: 0, priority: .live, now: at(0)) }
        #expect(s.dequeue(now: at(0)).count == 1)
        #expect(s.nextWake(now: at(0)) == at(10))
        #expect(s.dequeue(now: at(5)).isEmpty)
        #expect(s.dequeue(now: at(10)).count == 1)
        #expect(s.dequeue(now: at(20)).count == 1)
        #expect(!s.hasPending)
    }

    @Test func liveGoesBeforeNearLiveWhenTheBudgetIsShort() {
        var s = scheduler(rate: 300, burst: 3)
        // The program change is older, but the faders have priority.
        s.submit(.program(channel: 0), [[0xC0, 5]], startedAt: 0, priority: .nearLive, now: at(0))
        s.submit(cc(1), message(1, 9), startedAt: 0, priority: .live, now: at(0))
        s.submit(cc(2), message(2, 9), startedAt: 0, priority: .live, now: at(0))
        var order: [ControlKey] = []
        for ms in stride(from: 0, through: 100, by: 10) { order += s.dequeue(now: at(ms)).map(\.item.key) }
        #expect(order == [cc(1), cc(2), .program(channel: 0)])
    }

    @Test func nothingWaitingMeansNoWake() {
        var s = scheduler()
        #expect(s.nextWake(now: at(0)) == nil)
        s.submit(cc(0), message(0, 1), startedAt: 0, priority: .live, now: at(0))
        _ = s.dequeue(now: at(0))
        #expect(s.nextWake(now: at(0)) == nil)
    }

    @Test func aSustainedFloodNeverExceedsTheBudget() {
        // 16 controls updating every 2 ms for one second against 2,500 bytes/s.
        var s = scheduler(interval: 1, rate: 2_500, burst: 64)
        var bytes = 0.0
        for ms in 0 ..< 1000 {
            if ms % 2 == 0 {
                for ch in 0 ..< 16 { s.submit(cc(ch), message(ch, UInt8(ms % 128)), startedAt: 0, priority: .live, now: at(ms)) }
            }
            bytes += s.dequeue(now: at(ms)).reduce(0) { $0 + $1.item.cost }
        }
        #expect(bytes <= 2_500 + 64)
        #expect(bytes >= 2_000) // and it does use most of what it is allowed
    }
}
