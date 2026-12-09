// SPDX-License-Identifier: GPL-3.0-or-later
/// How urgently a change must reach the synth. Live controls (faders) go before near-live ones
/// (program changes); SysEx batches are handled separately by the engine.
public enum SendPriority: Int, Comparable, Sendable {
    case live = 0
    case nearLive = 1

    public static func < (a: SendPriority, b: SendPriority) -> Bool { a.rawValue < b.rawValue }
}

/// Decides what to send and when. Pure: time is passed in, so tests can step it by hand.
///
/// Rules:
/// - Each control sends at most once per `minimumInterval`; a newer value replaces an older
///   unsent one (coalescing), so the last value always lands.
/// - All controls together share a byte budget (`bytesPerSecond`, with a short burst allowance)
///   so 16 faders at once cannot saturate the 31.25 kbaud DIN cable (about 3,125 bytes/s).
/// - When the budget is short, higher priority goes first, then the oldest request.
struct ControlScheduler {
    struct Item: Sendable {
        var key: ControlKey
        var messages: [[UInt8]]
        var startedAt: UInt64
        var priority: SendPriority
        var submittedAt: ContinuousClock.Instant
        var sequence: Int

        var cost: Double { Double(messages.reduce(0) { $0 + $1.count }) }
    }

    struct Dispatch {
        var item: Item
        /// Zero when it went out in the same tick it was submitted.
        var waited: Duration
    }

    let minimumInterval: Duration
    let bytesPerSecond: Double
    let burstBytes: Double

    private var pending: [ControlKey: Item] = [:]
    private var lastSent: [ControlKey: ContinuousClock.Instant] = [:]
    private var tokens: Double
    private var lastRefill: ContinuousClock.Instant?
    private var nextSequence = 0
    private(set) var coalesced = 0

    init(minimumInterval: Duration, bytesPerSecond: Double, burstBytes: Double) {
        self.minimumInterval = minimumInterval
        self.bytesPerSecond = bytesPerSecond
        self.burstBytes = burstBytes
        tokens = burstBytes
    }

    var hasPending: Bool { !pending.isEmpty }

    mutating func submit(_ key: ControlKey, _ messages: [[UInt8]], startedAt: UInt64,
                         priority: SendPriority, now: ContinuousClock.Instant) {
        if var existing = pending[key] {
            // Replace the value but keep the original age and place in the queue.
            existing.messages = messages
            existing.startedAt = startedAt
            existing.priority = priority
            pending[key] = existing
            coalesced += 1
        } else {
            pending[key] = Item(key: key, messages: messages, startedAt: startedAt, priority: priority,
                                submittedAt: now, sequence: nextSequence)
            nextSequence += 1
        }
    }

    /// Everything that may go out now, in the order to send it.
    mutating func dequeue(now: ContinuousClock.Instant) -> [Dispatch] {
        refill(now)
        var out: [Dispatch] = []
        for item in eligible(now) {
            guard tokens >= item.cost else { break } // keep priority order: don't let a later item jump ahead
            tokens -= item.cost
            lastSent[item.key] = now
            pending.removeValue(forKey: item.key)
            out.append(Dispatch(item: item, waited: now - item.submittedAt))
        }
        return out
    }

    /// The next moment worth calling `dequeue` again, or nil when nothing is waiting.
    func nextWake(now: ContinuousClock.Instant) -> ContinuousClock.Instant? {
        guard !pending.isEmpty else { return nil }
        if let head = eligible(now).first {
            // The head is ready but unaffordable: wait for the budget to refill enough.
            let deficit = max(0, head.cost - tokens)
            return now + .seconds(deficit / bytesPerSecond)
        }
        return pending.keys.compactMap { lastSent[$0].map { $0 + minimumInterval } }.min()
    }

    private func eligible(_ now: ContinuousClock.Instant) -> [Item] {
        pending.values
            .filter { item in lastSent[item.key].map { now - $0 >= minimumInterval } ?? true }
            .sorted { ($0.priority, $0.sequence) < ($1.priority, $1.sequence) }
    }

    private mutating func refill(_ now: ContinuousClock.Instant) {
        if let last = lastRefill {
            let elapsed = now - last
            let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
            tokens = min(burstBytes, tokens + seconds * bytesPerSecond)
        }
        lastRefill = now
    }
}
