// SPDX-License-Identifier: GPL-3.0-or-later
import CoreMIDI
import Foundation
import MIDITransport

/// A fake MIDI device built from CoreMIDI virtual ports, for tests that need a real CoreMIDI
/// round trip without hardware. It records every message it receives and sends back whatever
/// `respond` returns for each one (return `[message]` to behave like a MIDI THRU).
/// Needs the CoreMIDI server, so it is for local test runs only.
public final class FakeMIDIDevice: @unchecked Sendable {
    public let name: String
    private var client = MIDIClientRef()
    private var destination = MIDIEndpointRef()
    private var source = MIDIEndpointRef()
    private let lock = NSLock()
    private var assembler = UMPAssembler()
    private var log: [[UInt8]] = []
    private let respond: @Sendable ([UInt8]) -> [[UInt8]]
    /// Output happens here, in order, so pacing a long message never blocks a CoreMIDI callback
    /// (which would stall every other MIDI client in the process).
    private let outbox = DispatchQueue(label: "FakeMIDIDevice.outbox")
    /// Seconds between the packets of a long message. 0.003 is fast; about 0.06 matches a DIN cable.
    public var chunkDelay: TimeInterval = 0.003

    public init(name: String, respond: @escaping @Sendable ([UInt8]) -> [[UInt8]] = { _ in [] }) {
        self.name = name
        self.respond = respond
        MIDIClientCreate("FakeMIDIDevice" as CFString, nil, nil, &client)
        MIDISourceCreateWithProtocol(client, "\(name) Out" as CFString, ._1_0, &source)
        MIDIDestinationCreateWithProtocol(client, "\(name) In" as CFString, ._1_0, &destination) { [weak self] list, _ in
            self?.handle(list)
        }
    }

    deinit {
        // Never dispose on the thread that happens to drop the last reference: that can be CoreMIDI's
        // own delivery thread, which deadlocks (see `MIDIDisposal`).
        let (source, destination, client) = (source, destination, client)
        MIDIDisposal.queue.async {
            MIDIEndpointDispose(source)
            MIDIEndpointDispose(destination)
            MIDIClientDispose(client)
        }
    }

    /// Everything the device has received so far.
    public var received: [[UInt8]] {
        lock.lock()
        defer { lock.unlock() }
        return log
    }

    /// Waits briefly for CoreMIDI to publish the virtual ports, then returns the port the app
    /// would send to and the one it would listen on.
    public func ports() async throws -> (destination: MIDIPort, source: MIDIPort) {
        for _ in 0 ..< 40 {
            if let d = MIDIPorts.destinations().first(where: { $0.name.contains(name) }),
               let s = MIDIPorts.sources().first(where: { $0.name.contains(name) }) {
                return (d, s)
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw MIDITransportError(operation: "fake device ports did not appear", status: -1)
    }

    private func handle(_ list: UnsafePointer<MIDIEventList>) {
        var words: [UInt32] = []
        for packet in list.unsafeSequence() {
            let count = Int(packet.pointee.wordCount)
            withUnsafeBytes(of: packet.pointee.words) { words.append(contentsOf: $0.bindMemory(to: UInt32.self).prefix(count)) }
        }
        lock.lock()
        let messages = assembler.feed(words)
        log.append(contentsOf: messages)
        lock.unlock()

        for message in messages {
            for reply in respond(message) { send(reply) }
        }
    }

    /// Sends `message` (SysEx or a channel message) out of the device's source, as the synth would.
    /// Returns at once; the message goes out in order on the device's own queue.
    public func send(_ message: [UInt8]) {
        outbox.async { [source, chunkDelay] in
            let words = message.first == 0xF0 ? SysExUMP.words(for: message)
                : (ChannelUMP.word(for: message) ?? ChannelUMP.systemWord(for: message)).map { [$0] } ?? []
            guard !words.isEmpty else { return }
            // CoreMIDI packets hold at most 64 words, so long SysEx goes out as several lists.
            let chunkSize = message.first == 0xF0 ? 62 : 1
            for start in stride(from: 0, to: words.count, by: chunkSize) {
                // Back-to-back lists get merged by CoreMIDI and the overflow is dropped, so space them out.
                if start > 0 { Thread.sleep(forTimeInterval: chunkDelay) }
                let chunk = Array(words[start ..< min(start + chunkSize, words.count)])
                withUnsafeTemporaryAllocation(byteCount: 512, alignment: 4) { raw in
                    let out = raw.baseAddress!.bindMemory(to: MIDIEventList.self, capacity: 1)
                    let packet = MIDIEventListInit(out, ._1_0)
                    _ = MIDIEventListAdd(out, 512, packet, 0, chunk.count, chunk)
                    MIDIReceivedEventList(source, out)
                }
            }
        }
    }
}
