// SPDX-License-Identifier: GPL-3.0-or-later
/// Counters and timing for what the scheduler has sent.
public struct SendStats: Equatable, Sendable {
    /// Sends that went out immediately because the control had been quiet for the minimum interval.
    public var immediate = 0
    /// Sends that were held back and went out at the end of the interval (latest value only).
    public var delayed = 0
    /// Values replaced by a newer one before they were sent.
    public var coalesced = 0
    /// Values discarded because no output was connected.
    public var dropped = 0
    public var failed = 0
    /// Timing of immediate sends only, from the UI event to CoreMIDI accepting the message, over
    /// the last 200 samples. Delayed sends wait on purpose, so they would hide the real latency.
    public var sampleCount = 0
    public var averageMicros = 0.0
    public var p99Micros = 0.0
    public var maxMicros = 0.0
}

struct LatencyWindow {
    private var samples: [UInt64] = []
    private var next = 0
    private let capacity = 200

    mutating func add(nanos: UInt64) {
        if samples.count < capacity {
            samples.append(nanos)
        } else {
            samples[next] = nanos
            next = (next + 1) % capacity
        }
    }

    func apply(to stats: inout SendStats) {
        stats.sampleCount = samples.count
        guard !samples.isEmpty else { return }
        let sorted = samples.sorted()
        stats.averageMicros = Double(samples.reduce(0, +)) / Double(samples.count) / 1000
        stats.p99Micros = Double(sorted[min(sorted.count - 1, Int((Double(sorted.count) * 0.99).rounded(.up)) - 1)]) / 1000
        stats.maxMicros = Double(sorted.last!) / 1000
    }
}

/// Result of the round-trip latency probe (needs the synth's MIDI THRU cabled back to the input).
public struct ProbeResult: Equatable, Sendable {
    public var samples = 0
    public var lost = 0
    public var minMillis = 0.0
    public var averageMillis = 0.0
    public var p99Millis = 0.0
    public var maxMillis = 0.0
}
