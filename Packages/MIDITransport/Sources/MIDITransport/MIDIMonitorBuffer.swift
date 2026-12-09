// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// One message that passed through the session, for a monitor to show.
public struct MIDIMonitorEvent: Sendable, Equatable {
    public enum Direction: Sendable { case sent, received }

    /// Increases by one for every event and is never reused, so a view can ask for "events after N".
    public let id: Int
    /// When it happened, from `uptimeNanoseconds()`.
    public let time: UInt64
    public let direction: Direction
    /// The message bytes, cut to `MIDIMonitorBuffer.storedBytes` for long SysEx.
    public let bytes: [UInt8]
    /// The message's full size, which is more than `bytes.count` when it was cut.
    public let length: Int

    public var isTruncated: Bool { length > bytes.count }

    public init(id: Int, time: UInt64, direction: Direction, bytes: [UInt8], length: Int) {
        self.id = id
        self.time = time
        self.direction = direction
        self.bytes = bytes
        self.length = length
    }
}

/// A fixed-size log of recent MIDI traffic. Thread-safe: the CoreMIDI thread and the engine both
/// write to it, and a view reads it. It keeps the newest `capacity` events and never grows beyond
/// that, so a fader flood cannot use up memory.
public final class MIDIMonitorBuffer: @unchecked Sendable {
    /// Long SysEx is stored cut to this many bytes; the full length is kept separately.
    public static let storedBytes = 96

    private let lock = NSLock()
    private let capacity: Int
    private var events: [MIDIMonitorEvent] = []
    private var nextID = 0

    public init(capacity: Int = 4000) {
        self.capacity = max(capacity, 1)
        events.reserveCapacity(self.capacity + self.capacity / 4)
    }

    public func record(_ bytes: [UInt8], direction: MIDIMonitorEvent.Direction, at time: UInt64 = uptimeNanoseconds()) {
        let stored = bytes.count > Self.storedBytes ? Array(bytes.prefix(Self.storedBytes)) : bytes
        lock.lock()
        events.append(MIDIMonitorEvent(id: nextID, time: time, direction: direction, bytes: stored, length: bytes.count))
        nextID += 1
        // Drop the oldest in a chunk now and then, rather than on every append.
        if events.count > capacity + capacity / 4 { events.removeFirst(events.count - capacity) }
        lock.unlock()
    }

    /// The newest events, oldest first (at most `capacity`).
    public func snapshot() -> [MIDIMonitorEvent] {
        lock.lock()
        defer { lock.unlock() }
        return events.count > capacity ? Array(events.suffix(capacity)) : events
    }

    /// Empties the log. Ids keep counting up.
    public func clear() {
        lock.lock()
        events.removeAll(keepingCapacity: true)
        lock.unlock()
    }
}
