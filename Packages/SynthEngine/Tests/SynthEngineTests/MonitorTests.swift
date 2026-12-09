// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Korg01WProtocol
import MIDITransport
import MIDITransportTestSupport
import Testing
@testable import SynthEngine

private let realReply: [UInt8] = [0xF0, 0x7E, 0x00, 0x06, 0x02, 0x42, 0x2B, 0x00, 0x00, 0x00, 0x1F, 0x00, 0x01, 0x00, 0xF7]

struct MonitorEntryTests {
    private let anchor = (date: Date(timeIntervalSince1970: 1_800_000_000), uptime: UInt64(5_000_000_000))

    private func event(_ bytes: [UInt8], _ direction: MIDIMonitorEvent.Direction = .sent, at time: UInt64 = 5_000_000_000,
                       length: Int? = nil) -> MIDIMonitorEvent {
        MIDIMonitorEvent(id: 1, time: time, direction: direction, bytes: bytes, length: length ?? bytes.count)
    }

    @Test func buildsAReadableRow() {
        let entry = MonitorEntry.make(from: event([0xB2, 7, 100], .sent, at: 5_250_000_000), anchor: anchor)
        #expect(entry.summary == "Volume 100, channel 3" && entry.direction == .sent && entry.category == .controller)
        #expect(entry.hex == "B2 07 64" && entry.byteCount == 3 && !entry.isTruncated)
        #expect(entry.time == anchor.date.addingTimeInterval(0.25), "the event clock is tied to the wall clock")
        #expect(entry.timeText.count == 12 && entry.timeText.contains(":") && entry.timeText.contains("."))
    }

    @Test func aLongMessageShowsItsFullSizeAndNotesTheCut() {
        let cut = [UInt8](repeating: 0, count: 4).enumerated().map { UInt8($0.offset) }
        let entry = MonitorEntry.make(from: event([0xF0, 0x42, 0x30, 0x2B, 0x48] + cut, .received, length: 3966), anchor: anchor)
        #expect(entry.summary == "Song data, 3966 bytes" && entry.direction == .received && entry.isTruncated && entry.byteCount == 3966)
        #expect(entry.hexText.hasSuffix("(first 9 of 3966 bytes)"))
    }

    @Test func theDefaultFilterHidesClockAndSensingOnly() {
        let filter = MonitorFilter()
        func shown(_ bytes: [UInt8]) -> Bool { filter.allows(MonitorEntry.make(from: event(bytes), anchor: anchor)) }
        #expect(!shown([0xF8]) && !shown([0xFE]), "background traffic is hidden")
        #expect(shown([0xB0, 7, 1]) && shown([0xC0, 1]) && shown([0x90, 60, 1]) && shown([0xF0, 0x42, 0xF7]) && shown([0xFA]))
    }

    @Test func categoriesAndNoiseCanBeToggled() {
        var filter = MonitorFilter()
        func shown(_ bytes: [UInt8]) -> Bool { filter.allows(MonitorEntry.make(from: event(bytes), anchor: anchor)) }

        filter.set(.controller, shown: false)
        #expect(!shown([0xB0, 7, 1]) && shown([0xC0, 1]))
        filter.set(.controller, shown: true)
        #expect(shown([0xB0, 7, 1]))

        filter.hideClockAndSensing = false
        #expect(shown([0xF8]) && shown([0xFE]))
        filter.set(.system, shown: false)
        #expect(!shown([0xF8]) && !shown([0xFA]))
    }

    @Test func copyTextIsOneLinePerRowWithOrWithoutBytes() {
        let a = MonitorEntry.make(from: event([0xB0, 10, 64], .sent), anchor: anchor)
        let b = MonitorEntry.make(from: event([0xF0, 0x7E, 0x00, 0x06, 0x02, 0x42, 0x2B, 0x00, 0x00, 0x00, 0x1F, 0x00, 0x01, 0x00, 0xF7], .received), anchor: anchor)
        let lines = MonitorText.copyText([a, b], includeBytes: false).split(separator: "\n").map(String.init)
        #expect(lines.count == 2)
        #expect(lines[0].hasSuffix("Sent      Pan 64, channel 1") && lines[1].hasSuffix("Received  Device inquiry reply: Korg 01/W FD, Global Channel 1"))
        #expect(MonitorText.copyText([a]).hasSuffix("[B0 0A 40]"))
    }
}

@MainActor
struct MonitorLogTests {
    @Test func theEngineLogsTheConversationInBothDirections() async throws {
        let fake = FakeMIDIDevice(name: "Log \(UUID().uuidString.prefix(6))") { $0 == DeviceInquiry.request() ? [realReply] : [] }
        defer { withExtendedLifetime(fake) {} }
        let engine = SynthEngine(inquiryTimeout: .milliseconds(300))
        let model = SynthModel(engine: engine, defaults: UserDefaults(suiteName: "Log-\(UUID().uuidString)")!,
                               library: SetupLibrary(folder: URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("l-\(UUID().uuidString)")))
        await model.attach()
        let (destination, source) = try await fake.ports()
        await model.selectOutput(PortChoice(uniqueID: destination.uniqueID, name: destination.name))
        await model.selectInput(PortChoice(uniqueID: source.uniqueID, name: source.name))

        model.setVolume(80, forTrack: 3)
        try await Task.sleep(for: .milliseconds(300))

        let rows = model.monitorEntries(filter: MonitorFilter())
        let sent = rows.filter { $0.direction == .sent }.map(\.summary)
        let received = rows.filter { $0.direction == .received }.map(\.summary)
        #expect(sent.contains("Device inquiry request") && sent.contains("Volume 80, channel 3"), "sent: \(sent)")
        #expect(received.contains("Device inquiry reply: Korg 01/W FD, Global Channel 1"), "received: \(received)")
        #expect(zip(rows, rows.dropFirst()).allSatisfy { $0.time <= $1.time && $0.id < $1.id })

        model.clearMonitor()
        #expect(model.monitorEntries(filter: MonitorFilter()).isEmpty)
    }

    @Test func aLimitKeepsTheNewestRows() async throws {
        let engine = SynthEngine()
        let model = SynthModel(engine: engine, defaults: UserDefaults(suiteName: "Lim-\(UUID().uuidString)")!,
                               library: SetupLibrary(folder: URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("m-\(UUID().uuidString)")))
        for i in 0 ..< 50 { engine.monitor.record([0xB0, 7, UInt8(i)], direction: .received) }
        let rows = model.monitorEntries(filter: MonitorFilter(), limit: 10)
        #expect(rows.count == 10 && rows.last?.summary == "Volume 49, channel 1" && rows.first?.summary == "Volume 40, channel 1")
    }
}
