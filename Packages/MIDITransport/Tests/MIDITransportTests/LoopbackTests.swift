// SPDX-License-Identifier: GPL-3.0-or-later
import CoreMIDI
import Foundation
import Korg01WProtocol
import MIDITransportTestSupport
import Testing
@testable import MIDITransport

/// A synthetic 01/W reply (arbitrary family/revision bytes, not Korg's).
private let fakeReply: [UInt8] = [0xF0, 0x7E, 0x00, 0x06, 0x02, 0x42, 0x11, 0x22, 0x00, 0x00, 1, 2, 3, 4, 0xF7]

struct LoopbackTests {
    @Test func deviceInquiryRoundTripThroughCoreMIDI() async throws {
        let fake = FakeMIDIDevice(name: "Fake 01W \(UUID().uuidString.prefix(6))") { message in
            message == DeviceInquiry.request() ? [fakeReply] : []
        }
        let (destination, source) = try await fake.ports()

        let session = try MIDISession()
        try session.listen(to: source)
        try session.send(DeviceInquiry.request(), to: destination)
        try await Task.sleep(for: .milliseconds(500))

        #expect(fake.received == [DeviceInquiry.request()])
        let messages = session.takeMessages()
        #expect(messages.count == 1)
        let reply = try DeviceInquiryReply(parsing: try #require(messages.first))
        #expect(reply.manufacturer == [0x42])
        #expect(reply.unverifiedModelName == "01/W FD")
    }

    @Test func channelMessagesArriveAsSeparateMessagesAndEchoBack() async throws {
        // Echo everything, like a MIDI THRU jack.
        let fake = FakeMIDIDevice(name: "Fake THRU \(UUID().uuidString.prefix(6))") { [$0] }
        let (destination, source) = try await fake.ports()

        let session = try MIDISession()
        let echoes = EchoLog()
        session.setReceiveHandler { bytes, _ in echoes.add(bytes) }
        try session.listen(to: source)

        let program = ProgramSelect(dumpProgram: 109).messages(channel: 0).map(\.bytes)
        try session.sendChannelMessages(program, to: destination)
        try session.sendChannelMessages([ChannelMessage.volume(channel: 2, 99).bytes], to: destination)
        try await Task.sleep(for: .milliseconds(500))

        let expected = program + [[0xB2, 0x07, 99]]
        #expect(fake.received == expected)
        #expect(echoes.messages == expected)
    }

    @Test func rejectsNonChannelBytes() throws {
        let session = try MIDISession()
        let port = MIDIPort(index: 0, name: "x", uniqueID: 0, endpoint: 0, entity: 0)
        #expect(throws: MIDITransportError.self) {
            try session.sendChannelMessages([[0xF0, 0x01, 0xF7]], to: port)
        }
    }
}

final class EchoLog: @unchecked Sendable {
    private let lock = NSLock()
    private var log: [[UInt8]] = []
    func add(_ bytes: [UInt8]) { lock.lock(); log.append(bytes); lock.unlock() }
    var messages: [[UInt8]] { lock.lock(); defer { lock.unlock() }; return log }
}

struct LongSysExTests {
    /// A dump-sized message must survive being split into CoreMIDI packets in both directions.
    @Test func aFourKilobyteSysExSurvivesBothDirections() async throws {
        let message: [UInt8] = [0xF0, 0x42, 0x30, 0x2B, 0x48] + (0 ..< 3960).map { UInt8($0 % 128) } + [0xF7]
        let fake = FakeMIDIDevice(name: "Long \(UUID().uuidString.prefix(6))") { $0 == message ? [message] : [] }
        defer { withExtendedLifetime(fake) {} }
        let (destination, source) = try await fake.ports()

        let session = try MIDISession()
        try session.listen(to: source)
        try session.send(message, to: destination)
        try await Task.sleep(for: .milliseconds(2500)) // the send is paced at DIN speed (about 1.3 s)

        let got = fake.received
        #expect(got == [message], "fake got \(got.count) messages, sizes \(got.map(\.count)), first diff at \(zip(got.first ?? [], message).enumerated().first { $0.element.0 != $0.element.1 }?.offset ?? -1)")
        let back = session.takeMessages()
        #expect(back == [message], "session got sizes \(back.map(\.count))")
    }
}
