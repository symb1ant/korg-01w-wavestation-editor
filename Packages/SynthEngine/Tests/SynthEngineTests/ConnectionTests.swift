// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Korg01WProtocol
import MIDITransport
import MIDITransportTestSupport
import Testing
@testable import SynthEngine

/// The real reply captured from the developer's 01/W FD (Fixtures/device-inquiry.syx).
private let realReply: [UInt8] = [0xF0, 0x7E, 0x00, 0x06, 0x02, 0x42, 0x2B, 0x00, 0x00, 0x00, 0x1F, 0x00, 0x01, 0x00, 0xF7]

private func uniqueName(_ prefix: String) -> String { "\(prefix) \(UUID().uuidString.prefix(6))" }

struct ConnectionTests {
    private func selections(for fake: FakeMIDIDevice) async throws -> (PortSelection, PortSelection) {
        let (destination, source) = try await fake.ports()
        return (PortSelection(destination), PortSelection(source))
    }

    @Test func detectsA01WFDAndReadsTheGlobalChannel() async throws {
        let fake = FakeMIDIDevice(name: uniqueName("Fake 01W")) { $0 == DeviceInquiry.request() ? [realReply] : [] }
        let (out, inp) = try await selections(for: fake)
        let engine = SynthEngine()
        await engine.start()

        let status = await engine.connect(output: out, input: inp)
        #expect(status == .connected(DeviceInfo(modelName: "01/W FD", globalChannel: 1)))

        // And a fader move reaches the device through real CoreMIDI.
        engine.submit(.controller(channel: 0, number: Controller.volume), [.volume(channel: 0, 80)], startedAt: uptimeNanoseconds())
        try await Task.sleep(for: .milliseconds(300))
        #expect(fake.received == [DeviceInquiry.request(), [0xB0, 0x07, 80]])
    }

    @Test func reportsNoReplyWhenNothingAnswers() async throws {
        let fake = FakeMIDIDevice(name: uniqueName("Silent"))
        let (out, inp) = try await selections(for: fake)
        let engine = SynthEngine(inquiryTimeout: .milliseconds(300))
        await engine.start()
        #expect(await engine.connect(output: out, input: inp) == .noReply)
    }

    @Test func reportsADifferentDevice() async throws {
        var other = realReply
        other[5] = 0x41 // another manufacturer
        let fake = FakeMIDIDevice(name: uniqueName("Other")) { [other] in $0 == DeviceInquiry.request() ? [other] : [] }
        let (out, inp) = try await selections(for: fake)
        let engine = SynthEngine()
        await engine.start()
        guard case .unexpectedDevice = await engine.connect(output: out, input: inp) else {
            Issue.record("expected .unexpectedDevice")
            return
        }
    }

    @Test func reportsAMissingPort() async {
        let engine = SynthEngine()
        await engine.start()
        let status = await engine.connect(output: PortSelection(uniqueID: 123_456, name: "Not plugged in"), input: nil)
        #expect(status == .portMissing("Not plugged in"))
        #expect(await engine.connect(output: nil, input: nil) == .idle)
    }

    @Test func latencyProbeMeasuresARoundTripThroughThru() async throws {
        let fake = FakeMIDIDevice(name: uniqueName("Fake THRU")) { [$0] }
        defer { withExtendedLifetime(fake) {} }
        let (out, inp) = try await selections(for: fake)
        let engine = SynthEngine(inquiryTimeout: .milliseconds(100))
        await engine.start()
        // The ports open, but a THRU only echoes the inquiry back, so nobody "answers" it.
        let status = await engine.connect(output: out, input: inp)
        #expect(status == .noReply, "connect returned \(status)")

        let result = await engine.runLatencyProbe(channel: 1, volume: 100, count: 30)
        #expect(result.samples == 30 && result.lost == 0)
        #expect(result.minMillis > 0 && result.averageMillis < 50)
        #expect(fake.received.last == [0xB0, 0x07, 100]) // ends on the original volume
    }

    /// Regression: with more pings than fit in one 100 ms timeout window, stale timeouts from
    /// early pings must not expire later pings that happen to carry the same bytes.
    @Test func longProbeLosesNothingWhenEveryEchoArrives() async throws {
        let fake = FakeMIDIDevice(name: uniqueName("Long THRU")) { [$0] }
        defer { withExtendedLifetime(fake) {} }
        let (out, inp) = try await selections(for: fake)
        // A short timeout makes stale timers fire in the middle of the run. Not shorter than 20 ms: on a
        // busy machine (a CI runner) a real echo can take longer than 5 ms and would count as lost.
        let engine = SynthEngine(inquiryTimeout: .milliseconds(100), probeTimeout: .milliseconds(20))
        await engine.start()
        _ = await engine.connect(output: out, input: inp)
        let result = await engine.runLatencyProbe(channel: 1, volume: 100, count: 400)
        #expect(result.samples == 400 && result.lost == 0, "samples \(result.samples), lost \(result.lost)")
    }

    @Test func probeCountsLostEchoes() async throws {
        let fake = FakeMIDIDevice(name: uniqueName("No THRU")) // records, never echoes
        defer { withExtendedLifetime(fake) {} }
        let (out, inp) = try await selections(for: fake)
        let engine = SynthEngine(inquiryTimeout: .milliseconds(100))
        await engine.start()
        #expect(await engine.connect(output: out, input: inp) == .noReply) // ports opened
        let result = await engine.runLatencyProbe(channel: 1, volume: 100, count: 3)
        #expect(result.samples == 0 && result.lost == 3)
        try await Task.sleep(for: .milliseconds(100)) // let the final restore message arrive
        #expect(fake.received.count == 1 + 3 + 1, "got \(fake.received)") // inquiry, three pings, restore
    }
}
