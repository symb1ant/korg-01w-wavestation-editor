// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import MIDITransportTestSupport
import Testing
@testable import MIDITransport

struct MonitorBufferTests {
    @Test func recordsInOrderWithRisingIds() {
        let buffer = MIDIMonitorBuffer(capacity: 10)
        buffer.record([0xB0, 7, 1], direction: .sent, at: 100)
        buffer.record([0xF8], direction: .received, at: 200)
        let events = buffer.snapshot()
        #expect(events.map(\.id) == [0, 1] && events.map(\.time) == [100, 200])
        #expect(events.map(\.direction) == [.sent, .received] && events[0].bytes == [0xB0, 7, 1] && !events[0].isTruncated)
    }

    @Test func keepsOnlyTheNewestAndNeverGrowsWithoutLimit() {
        let buffer = MIDIMonitorBuffer(capacity: 100)
        for i in 0 ..< 10_000 { buffer.record([0xB0, 7, UInt8(i % 128)], direction: .sent) }
        let events = buffer.snapshot()
        #expect(events.count == 100)
        #expect(events.last?.id == 9_999 && events.first?.id == 9_900)
    }

    @Test func longMessagesAreCutButKeepTheirLength() {
        let buffer = MIDIMonitorBuffer()
        let dump = [UInt8](repeating: 0x11, count: 4000)
        buffer.record(dump, direction: .received)
        let event = buffer.snapshot()[0]
        #expect(event.bytes.count == MIDIMonitorBuffer.storedBytes && event.length == 4000 && event.isTruncated)
    }

    @Test func clearEmptiesTheLogButIdsKeepCounting() {
        let buffer = MIDIMonitorBuffer()
        buffer.record([0xFA], direction: .received)
        buffer.clear()
        #expect(buffer.snapshot().isEmpty)
        buffer.record([0xFC], direction: .received)
        #expect(buffer.snapshot().map(\.id) == [1])
    }

    @Test func safeFromManyThreadsAtOnce() async {
        let buffer = MIDIMonitorBuffer(capacity: 500)
        await withTaskGroup(of: Void.self) { group in
            for t in 0 ..< 8 {
                group.addTask { for i in 0 ..< 2_000 { buffer.record([0xB0, UInt8(t), UInt8(i % 128)], direction: .received) } }
            }
            group.addTask { for _ in 0 ..< 200 { _ = buffer.snapshot() } }
        }
        #expect(buffer.snapshot().count == 500)
        #expect(buffer.snapshot().last?.id == 15_999)
    }
}

struct SessionMonitorTests {
    @Test func theSessionRecordsWhatItSendsAndWhatComesBack() async throws {
        // A THRU-style device sends everything back, and adds a clock tick of its own.
        let fake = FakeMIDIDevice(name: "Mon \(UUID().uuidString.prefix(6))") { message in
            message == [0xB0, 7, 99] ? [message, [0xF8]] : [message]
        }
        defer { withExtendedLifetime(fake) {} }
        let (destination, source) = try await fake.ports()

        let buffer = MIDIMonitorBuffer()
        let session = try MIDISession()
        session.setMonitor(buffer)
        let delivered = EchoLog()
        session.setReceiveHandler { bytes, _ in delivered.add(bytes) }
        try session.listen(to: source)

        try session.sendChannelMessages([[0xB0, 7, 99]], to: destination)
        try session.send([0xF0, 0x7E, 0x7F, 0x06, 0x01, 0xF7], to: destination)
        try await Task.sleep(for: .milliseconds(400))

        let events = buffer.snapshot()
        let sent = events.filter { $0.direction == .sent }.map(\.bytes)
        let received = events.filter { $0.direction == .received }.map(\.bytes)
        #expect(sent == [[0xB0, 7, 99], [0xF0, 0x7E, 0x7F, 0x06, 0x01, 0xF7]])
        #expect(received.contains([0xB0, 7, 99]) && received.contains([0xF8]) && received.contains([0xF0, 0x7E, 0x7F, 0x06, 0x01, 0xF7]))
        #expect(zip(events, events.dropFirst()).allSatisfy { $0.time <= $1.time }, "events are in time order")
        // The clock tick is shown by the monitor but is not passed on to the app's message handling.
        #expect(!delivered.messages.contains([0xF8]) && delivered.messages.contains([0xB0, 7, 99]))
    }
}

struct ActivityTests {
    @Test func onlySysExCountsAsTheReplyStillArriving() {
        let clock: UInt32 = 0x10F8_0000, sensing: UInt32 = 0x10FE_0000, controlChange: UInt32 = 0x20B0_0764
        #expect(!UMPAssembler.containsSysEx([clock, sensing, controlChange]))
        #expect(UMPAssembler.containsSysEx(SysExUMP.words(for: [0xF0, 0x42, 0x30, 0x2B, 0x23, 0xF7])))
        #expect(UMPAssembler.containsSysEx([clock] + SysExUMP.words(for: [0xF0, 1, 2, 0xF7]) + [controlChange]))
    }

    @Test func backgroundTrafficDoesNotCountAsActivityButSysExDoes() async throws {
        let fake = FakeMIDIDevice(name: "Act \(UUID().uuidString.prefix(6))")
        defer { withExtendedLifetime(fake) {} }
        let (_, source) = try await fake.ports()
        let session = try MIDISession()
        try session.listen(to: source)

        fake.send([0xF8])
        fake.send([0xFE])
        fake.send([0xB0, 7, 100])
        try await Task.sleep(for: .milliseconds(300))
        #expect(session.lastActivityNanos == 0, "clock, active sensing and a control change are not SysEx activity")

        fake.send([0xF0, 0x42, 0x30, 0x2B, 0x23, 0xF7])
        try await Task.sleep(for: .milliseconds(300))
        #expect(session.lastActivityNanos > 0)
    }
}
