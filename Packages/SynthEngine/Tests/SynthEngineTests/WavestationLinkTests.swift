// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import MIDITransport
import MIDITransportTestSupport
import Testing
@testable import SynthEngine

private func uniqueName(_ prefix: String) -> String { "\(prefix) \(UUID().uuidString.prefix(6))" }

/// A System Setup request (`0E`) on `channel`, and a short stand-in for the SR's answer to it.
private func systemSetupRequest(channel: Int) -> [UInt8] { [0xF0, 0x42, 0x30 | UInt8(channel - 1), 0x28, 0x0E, 0xF7] }
private func reply(channel: Int) -> [UInt8] { [0xF0, 0x42, 0x30 | UInt8(channel - 1), 0x28, 0x51, 0x00, 0x00, 0xF7] }

/// A pretend SR that answers System Setup requests only on `channel`.
private func fakeSR(onChannel channel: Int) -> FakeMIDIDevice {
    FakeMIDIDevice(name: uniqueName("Fake SR")) { $0 == systemSetupRequest(channel: channel) ? [reply(channel: channel)] : [] }
}

private func freshDefaults() -> UserDefaults {
    let suite = "WavestationLinkTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defaults.removePersistentDomain(forName: suite)
    return defaults
}

@MainActor
struct WavestationLinkTests {
    private func link(_ defaults: UserDefaults = freshDefaults()) -> WavestationLink {
        WavestationLink(defaults: defaults, probeTimeout: .milliseconds(600), readIdleTimeout: .milliseconds(200), sysExBytesPerSecond: 1_000_000)
    }

    private func connect(_ link: WavestationLink, to fake: FakeMIDIDevice) async throws {
        let (destination, source) = try await fake.ports()
        await link.setEnabled(true)
        await link.selectOutput(PortChoice(uniqueID: destination.uniqueID, name: destination.name))
        await link.selectInput(PortChoice(uniqueID: source.uniqueID, name: source.name))
    }

    @Test func staysOffUntilItIsSwitchedOn() async {
        let link = link()
        await link.reconnect()
        #expect(link.status == .disabled)
        #expect(!link.isEnabled)
    }

    @Test func showsIdleWhenOnWithNoOutput() async {
        let link = link()
        await link.setEnabled(true)
        #expect(link.status == .idle)
    }

    @Test func connectsWhenTheSRAnswersOnTheFixedChannel() async throws {
        let fake = fakeSR(onChannel: 1)
        let link = link()
        await link.prepare()
        try await connect(link, to: fake)

        #expect(link.status == .connected(channel: 1))
        #expect(fake.received.contains(systemSetupRequest(channel: 1)))
    }

    @Test func reportsNoReplyOnTheWrongChannel() async throws {
        let fake = fakeSR(onChannel: 5)
        let link = link()
        await link.prepare()
        try await connect(link, to: fake)

        #expect(link.status == .noReply(channel: 1))
    }

    @Test func detectFindsTheChannelAndKeepsIt() async throws {
        let fake = fakeSR(onChannel: 5)
        let defaults = freshDefaults()
        let link = link(defaults)
        await link.prepare()
        try await connect(link, to: fake)

        await link.detectChannel()

        #expect(link.status == .connected(channel: 5))
        #expect(link.detectMessage == "Found on channel 5.")
        #expect(SynthProfileStore.load(from: defaults)[.wavestationSR].fixedChannel == 5)
    }

    @Test func detectSaysSoWhenNothingAnswers() async throws {
        let fake = FakeMIDIDevice(name: uniqueName("Silent SR"))
        let link = WavestationLink(defaults: freshDefaults(), probeTimeout: .milliseconds(40), readIdleTimeout: .milliseconds(100), sysExBytesPerSecond: 1_000_000)
        await link.prepare()
        try await connect(link, to: fake)

        await link.detectChannel()

        #expect(link.status == .noReply(channel: nil))
        #expect(link.detectMessage?.hasPrefix("No answer") == true)
    }

    @Test func reportsAMissingPort() async {
        let link = link()
        await link.prepare()
        await link.setEnabled(true)
        await link.selectOutput(PortChoice(uniqueID: 999_999, name: "Not plugged in"))
        #expect(link.status == .portMissing("Not plugged in"))
    }

    @Test func switchingOffDropsTheConnection() async throws {
        let fake = fakeSR(onChannel: 1)
        let link = link()
        await link.prepare()
        try await connect(link, to: fake)
        await link.setEnabled(false)
        #expect(link.status == .disabled)
    }

    // MARK: Checking on demand

    /// A fake SR that can be made silent and brought back, counting the System Setup requests it gets.
    private final class SwitchableSR: @unchecked Sendable {
        private let lock = NSLock()
        private var answering = true
        private var requests = 0
        func set(_ on: Bool) { lock.withLock { answering = on } }
        var systemSetupRequests: Int { lock.withLock { requests } }
        func respond(_ request: [UInt8]) -> [[UInt8]] {
            lock.withLock {
                guard request == systemSetupRequest(channel: 1) else { return [] }
                requests += 1
                return answering ? [reply(channel: 1)] : []
            }
        }
    }

    private func switchable() -> (SwitchableSR, FakeMIDIDevice) {
        let sr = SwitchableSR()
        return (sr, FakeMIDIDevice(name: uniqueName("Switchable SR")) { sr.respond($0) })
    }

    @Test func theSRIsNotPolledOnATimer() async throws {
        let (sr, fake) = switchable()
        defer { withExtendedLifetime(fake) {} }
        let link = link()
        await link.prepare()
        try await connect(link, to: fake)
        let afterConnecting = sr.systemSetupRequests

        try await Task.sleep(for: .seconds(1.5)) // far longer than the old 200 ms test interval
        #expect(sr.systemSetupRequests == afterConnecting)
    }

    @Test func checkingAnAnsweringSRSendsOneRequestAndKeepsItConnected() async throws {
        let (sr, fake) = switchable()
        defer { withExtendedLifetime(fake) {} }
        let link = link()
        await link.prepare()
        try await connect(link, to: fake)
        let before = sr.systemSetupRequests

        await link.checkConnection()

        #expect(sr.systemSetupRequests == before + 1)
        #expect(link.status == .connected(channel: 1))
    }

    @Test func aSilentSRIsAskedTwiceThenMarkedAsNotAnswering() async throws {
        let (sr, fake) = switchable()
        defer { withExtendedLifetime(fake) {} }
        let link = link()
        await link.prepare()
        try await connect(link, to: fake)
        sr.set(false)
        let before = sr.systemSetupRequests

        await link.checkConnection()

        #expect(sr.systemSetupRequests == before + 2)
        #expect(link.status == .noReply(channel: 1))
    }

    @Test func anSRThatComesBackIsConnectedAgain() async throws {
        let (sr, fake) = switchable()
        defer { withExtendedLifetime(fake) {} }
        let link = link()
        await link.prepare()
        try await connect(link, to: fake)
        sr.set(false)
        await link.checkConnection()
        #expect(link.status == .noReply(channel: 1))

        sr.set(true)
        await link.checkConnection()
        #expect(link.status == .connected(channel: 1))
    }

    @Test func checkingASwitchedOffSRDoesNothing() async {
        let link = link()
        await link.checkConnection()
        #expect(link.status == .disabled)
    }

    // MARK: One connect per change

    /// A fake SR that takes `delay` seconds to answer System Setup, so a connect stays in progress long enough for a
    /// "ports changed" notification to land in the middle of it, as CoreMIDI sends when the app opens its own ports.
    private func slowSR(delay: TimeInterval, count: Counter) -> FakeMIDIDevice {
        let holder = DeviceHolder()
        let fake = FakeMIDIDevice(name: uniqueName("Slow SR")) { request in
            guard request == systemSetupRequest(channel: 1) else { return [] }
            count.increment()
            // Answer later from another queue: sleeping here would stall CoreMIDI's callback thread, and with it other
            // tests' fake devices running at the same time.
            if delay <= 0 { return [reply(channel: 1)] }
            DispatchQueue.global().asyncAfter(deadline: .now() + delay) { holder.device?.send(reply(channel: 1)) }
            return []
        }
        holder.device = fake
        return fake
    }

    private final class DeviceHolder: @unchecked Sendable {
        weak var device: FakeMIDIDevice?
    }

    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        func increment() { lock.withLock { value += 1 } }
        var count: Int { lock.withLock { value } }
    }

    @Test func aPortsChangedNoticeDuringAConnectDoesNotStartASecondConnect() async throws {
        let count = Counter()
        let fake = slowSR(delay: 0.9, count: count)
        defer { withExtendedLifetime(fake) {} }
        // A long probe timeout, so the slow answer counts as an answer.
        let link = WavestationLink(defaults: freshDefaults(), probeTimeout: .seconds(3), readIdleTimeout: .milliseconds(200),
                                   sysExBytesPerSecond: 1_000_000)
        await link.prepare()
        let (destination, source) = try await fake.ports()
        await link.setEnabled(true)
        // The fake's ports share no device, so choosing the output cannot find the input itself: choose the input first
        // (nothing to connect to yet), so choosing the output is the one and only connect.
        await link.selectInput(PortChoice(uniqueID: source.uniqueID, name: source.name))

        let connecting = Task { await link.selectOutput(PortChoice(uniqueID: destination.uniqueID, name: destination.name)) }
        try await Task.sleep(for: .milliseconds(100))
        #expect(link.status == .connecting)
        link.portsChanged() // the notice arrives mid-connect; its 300 ms debounce ends while still connecting
        await connecting.value
        try await Task.sleep(for: .milliseconds(700)) // long enough for any second connect to have sent its request

        #expect(link.status == .connected(channel: 1), "status \(link.status)")
        #expect(count.count == 1, "one connect should send one System Setup request, not \(count.count)")
    }

    @Test func aPortsChangedNoticeAfterAnUnpluggedInterfaceStillReconnects() async throws {
        let count = Counter()
        var fake: FakeMIDIDevice? = slowSR(delay: 0, count: count)
        let link = link()
        await link.prepare()
        let (destination, source) = try await fake!.ports()
        await link.setEnabled(true)
        await link.selectInput(PortChoice(uniqueID: source.uniqueID, name: source.name))
        await link.selectOutput(PortChoice(uniqueID: destination.uniqueID, name: destination.name))
        #expect(link.status == .connected(channel: 1))

        // The SR's interface goes away: its ports disappear, and the notice must lead to a visible problem, not be ignored.
        fake = nil
        // The fake's ports are removed on another queue, so the notice that CoreMIDI would send can arrive before they are
        // gone; send it again until the link has reacted (it must, within a few seconds).
        for _ in 0 ..< 8 where link.status == .connected(channel: 1) {
            try await Task.sleep(for: .milliseconds(300))
            link.portsChanged()
            try await Task.sleep(for: .milliseconds(700))
        }
        #expect(link.status != .connected(channel: 1))
    }
}
