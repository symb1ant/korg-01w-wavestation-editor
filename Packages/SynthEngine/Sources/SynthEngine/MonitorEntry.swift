// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Korg01WProtocol
import MIDITransport

public enum MonitorDirection: Sendable, Equatable {
    /// From the app to the synth.
    case sent
    /// From the synth to the app.
    case received
}

/// One line of the MIDI monitor: when, which way, what it is in plain English, and the raw bytes.
public struct MonitorEntry: Identifiable, Equatable, Sendable {
    public let id: Int
    public let time: Date
    public let direction: MonitorDirection
    /// For example "Volume 100, channel 3" or "Song data request".
    public let summary: String
    public let category: MessageCategory
    /// True for timing clock and active sensing.
    public let isNoise: Bool
    /// The bytes as hex ("B2 07 64"). Long messages show only their start; see `isTruncated`.
    public let hex: String
    /// The message's full size in bytes.
    public let byteCount: Int
    public let isTruncated: Bool

    /// Builds a row from a recorded event. `anchor` ties the event clock (`uptimeNanoseconds()`) to
    /// wall-clock time so the row can show a time of day.
    public static func make(from event: MIDIMonitorEvent, anchor: (date: Date, uptime: UInt64)) -> MonitorEntry {
        let described = MIDIDescriber.describe(event.bytes, length: event.length)
        let offset = Double(Int64(bitPattern: event.time &- anchor.uptime)) / 1_000_000_000
        return MonitorEntry(
            id: event.id, time: anchor.date.addingTimeInterval(offset),
            direction: event.direction == .sent ? .sent : .received,
            summary: described.summary, category: described.category, isNoise: described.isNoise,
            hex: MIDIDescriber.hex(event.bytes), byteCount: event.length, isTruncated: event.isTruncated
        )
    }

    /// "17:42:03.512".
    public var timeText: String { Self.formatter.string(from: time) }

    /// The hex line for the detail view, with a note when only the start is shown.
    public var hexText: String {
        isTruncated ? "\(hex) … (first \(hex.split(separator: " ").count) of \(byteCount) bytes)" : hex
    }

    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter
    }()
}

/// Which messages the monitor shows. Everything is shown except constant background traffic
/// (timing clock and active sensing), which would bury the rest.
public struct MonitorFilter: Equatable, Sendable {
    public var categories: Set<MessageCategory> = Set(MessageCategory.allCases)
    public var hideClockAndSensing = true

    public init() {}

    public func allows(_ entry: MonitorEntry) -> Bool {
        categories.contains(entry.category) && !(hideClockAndSensing && entry.isNoise)
    }

    public mutating func set(_ category: MessageCategory, shown: Bool) {
        if shown { categories.insert(category) } else { categories.remove(category) }
    }
}

public enum MonitorText {
    /// One line per entry for copying: "17:42:03.512  Sent  Volume 100, channel 3".
    public static func line(_ entry: MonitorEntry, includeBytes: Bool = false) -> String {
        let way = entry.direction == .sent ? "Sent    " : "Received"
        return "\(entry.timeText)  \(way)  \(entry.summary)" + (includeBytes ? "  [\(entry.hexText)]" : "")
    }

    public static func copyText(_ entries: [MonitorEntry], includeBytes: Bool = true) -> String {
        entries.map { line($0, includeBytes: includeBytes) }.joined(separator: "\n")
    }
}
