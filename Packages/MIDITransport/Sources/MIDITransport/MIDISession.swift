// SPDX-License-Identifier: GPL-3.0-or-later
import CoreMIDI
import Foundation

public struct MIDITransportError: Error, CustomStringConvertible {
    public let operation: String
    public let status: OSStatus
    public var description: String { "\(operation) failed (CoreMIDI OSStatus \(status))" }

    public init(operation: String, status: OSStatus) {
        self.operation = operation
        self.status = status
    }
}

/// CoreMIDI objects must not be disposed on a thread that is inside one of their own callbacks:
/// the last reference to an owner can be dropped on CoreMIDI's delivery thread, and disposing an
/// endpoint or client from there deadlocks with another thread disposing at the same time. So
/// disposal always goes through this one background queue.
public enum MIDIDisposal {
    public static let queue = DispatchQueue(label: "Korg01WEditor.MIDIDisposal", qos: .utility)
}

/// Monotonic nanoseconds, the same clock on every thread. Used to time sends and receives.
public func uptimeNanoseconds() -> UInt64 { clock_gettime_nsec_np(CLOCK_UPTIME_RAW) }

/// One CoreMIDI client with an input and an output port. Sends raw MIDI (SysEx or channel
/// messages) and reports what arrives. Pacing, priorities and reconnect policy live above this,
/// in SynthEngine.
///
/// `@unchecked Sendable` tells the compiler "I guarantee thread-safety myself": here, the
/// lock below protects the state that CoreMIDI's callback thread touches.
public final class MIDISession: @unchecked Sendable {
    public typealias ReceiveHandler = @Sendable (_ bytes: [UInt8], _ arrivedAtNanos: UInt64) -> Void

    private var client = MIDIClientRef()
    private var inputPort = MIDIPortRef()
    private var outputPort = MIDIPortRef()
    private var connectedSources: [MIDIEndpointRef] = []
    /// How fast SysEx is paced onto the wire: 3,125 bytes/s is a DIN cable (31.25 kbaud, 10 bits
    /// per byte). Tests over virtual ports raise it to run faster.
    public let sysExBytesPerSecond: Double

    private let lock = NSLock()
    private var assembler = UMPAssembler()
    private var sysExReceived: [[UInt8]] = []
    private var receiveHandler: ReceiveHandler?
    private var lastActivity: UInt64 = 0
    private var setupChangedHandler: (@Sendable () -> Void)?
    private var monitor: MIDIMonitorBuffer?

    public init(sysExBytesPerSecond: Double = 3_125) throws {
        self.sysExBytesPerSecond = sysExBytesPerSecond
        try check(
            MIDIClientCreateWithBlock("Korg01WEditor" as CFString, &client) { [weak self] notification in
                if notification.pointee.messageID == .msgSetupChanged { self?.notifySetupChanged() }
            },
            "MIDIClientCreate"
        )
        try check(MIDIOutputPortCreate(client, "Out" as CFString, &outputPort), "MIDIOutputPortCreate")
        try check(
            MIDIInputPortCreateWithProtocol(client, "In" as CFString, ._1_0, &inputPort) { [weak self] list, _ in
                self?.handle(list)
            },
            "MIDIInputPortCreateWithProtocol"
        )
    }

    deinit {
        let client = client
        MIDIDisposal.queue.async { MIDIClientDispose(client) }
    }

    /// Called on a CoreMIDI thread for every complete message received (SysEx and channel
    /// messages), with the arrival time from `uptimeNanoseconds()`.
    public func setReceiveHandler(_ handler: ReceiveHandler?) {
        lock.lock()
        receiveHandler = handler
        lock.unlock()
    }

    /// Everything sent and received, system messages included, is recorded here for a monitor.
    public func setMonitor(_ buffer: MIDIMonitorBuffer?) {
        lock.lock()
        monitor = buffer
        lock.unlock()
    }

    /// Called on a CoreMIDI thread when devices are added, removed or changed (hot-plug).
    public func setSetupChangedHandler(_ handler: (@Sendable () -> Void)?) {
        lock.lock()
        setupChangedHandler = handler
        lock.unlock()
    }

    /// Start receiving from `source`.
    public func listen(to source: MIDIPort) throws {
        try check(MIDIPortConnectSource(inputPort, source.endpoint, nil), "MIDIPortConnectSource")
        connectedSources.append(source.endpoint)
    }

    /// Stop receiving from everything previously passed to `listen`.
    public func stopListening() {
        for endpoint in connectedSources { MIDIPortDisconnectSource(inputPort, endpoint) }
        connectedSources = []
    }

    /// Send one SysEx message (`F0 … F7`) to `destination` as a single packet list.
    /// Long messages are split into packets; pacing a long dump so the receiver keeps up is the caller's job.
    public func send(_ message: [UInt8], to destination: MIDIPort) throws {
        recordSent(message)
        try send(words: SysExUMP.words(for: message), to: destination)
    }

    /// Send channel messages (2–3 bytes each) to `destination` in one packet list.
    public func sendChannelMessages(_ messages: [[UInt8]], to destination: MIDIPort) throws {
        let words = try messages.map { bytes in
            guard let word = ChannelUMP.word(for: bytes) else {
                throw MIDITransportError(operation: "not a channel message: \(bytes)", status: -1)
            }
            return word
        }
        messages.forEach(recordSent)
        try send(words: words, to: destination)
    }

    /// When SysEx data last arrived (`uptimeNanoseconds()`), including the middle of a long
    /// SysEx that has not completed yet. Other MIDI does not count. Lets a caller wait on a dump without a fixed total timeout.
    public var lastActivityNanos: UInt64 {
        lock.lock()
        defer { lock.unlock() }
        return lastActivity
    }

    /// How many bytes of the SysEx message now arriving have been received (0 if none is arriving).
    public var pendingSysExBytes: Int {
        lock.lock()
        defer { lock.unlock() }
        return assembler.pendingByteCount
    }

    /// SysEx messages received since the last call (channel messages are not kept here).
    public func takeMessages() -> [[UInt8]] {
        lock.lock()
        defer { lock.unlock() }
        defer { sysExReceived = [] }
        return sysExReceived
    }

    private func send(words: [UInt32], to destination: MIDIPort) throws {
        // Channel messages go as one list with a packet per message, so receivers see them as
        // separate events. Long SysEx goes as a series of lists of at most 62 words (CoreMIDI
        // caps a packet at 64 words), each holding whole 2-word SysEx packets, and each stamped
        // with the time the previous one would have finished on a 31.25 kbaud DIN cable. Sent
        // back to back, CoreMIDI merged the lists and dropped the overflow.
        let isChannel = words.allSatisfy { $0 >> 28 == 0x2 }
        let chunkSize = isChannel ? 1 : 62
        let chunks = stride(from: 0, to: words.count, by: chunkSize).map { Array(words[$0 ..< min($0 + chunkSize, words.count)]) }
        let groups = isChannel ? [chunks] : chunks.map { [$0] }
        let start = mach_absolute_time()
        var offsetNanos: UInt64 = 0
        for group in groups {
            let capacity = 256 + group.reduce(0) { $0 + $1.count } * 4 + group.count * 16
            let timestamp = isChannel ? 0 : start + Self.hostTicks(forNanoseconds: offsetNanos)
            let status: OSStatus = withUnsafeTemporaryAllocation(byteCount: capacity, alignment: 4) { raw in
                let list = raw.baseAddress!.bindMemory(to: MIDIEventList.self, capacity: 1)
                var packet = MIDIEventListInit(list, ._1_0)
                for chunk in group { packet = MIDIEventListAdd(list, capacity, packet, timestamp, chunk.count, chunk) }
                return MIDISendEventList(outputPort, destination.endpoint, list)
            }
            try check(status, "MIDISendEventList")
            if !isChannel { offsetNanos += Self.wireNanoseconds(forSysExWords: group[0], bytesPerSecond: sysExBytesPerSecond) }
        }
    }

    /// Time the wire needs for the SysEx data bytes in these UMP words.
    static func wireNanoseconds(forSysExWords words: [UInt32], bytesPerSecond: Double) -> UInt64 {
        var bytes = 0
        var i = 0
        while i + 1 < words.count {
            bytes += Int(words[i] >> 16 & 0xF)
            i += 2
        }
        return UInt64(Double(bytes) / bytesPerSecond * 1_000_000_000)
    }

    static func hostTicks(forNanoseconds nanos: UInt64) -> UInt64 {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return nanos * UInt64(info.denom) / UInt64(info.numer)
    }

    private func handle(_ list: UnsafePointer<MIDIEventList>) {
        let arrived = uptimeNanoseconds()
        var words: [UInt32] = []
        for packet in list.unsafeSequence() {
            // `words` is a fixed-size C array, imported as a 64-element tuple; only `wordCount` are valid.
            let count = Int(packet.pointee.wordCount)
            withUnsafeBytes(of: packet.pointee.words) { raw in
                words.append(contentsOf: raw.bindMemory(to: UInt32.self).prefix(count))
            }
        }
        lock.lock()
        // Only SysEx counts as the reply "still arriving": a steady stream of clock or active
        // sensing must not keep a wait alive for ever.
        if UMPAssembler.containsSysEx(words) { lastActivity = arrived }
        let messages = assembler.feed(words)
        sysExReceived.append(contentsOf: messages.filter { $0.first == 0xF0 })
        let handler = receiveHandler
        let monitor = monitor
        lock.unlock()
        for message in messages {
            monitor?.record(message, direction: .received, at: arrived)
            // System messages (clock, active sensing) are for the monitor only.
            if let status = message.first, status < 0xF1 { handler?(message, arrived) }
        }
    }

    private func recordSent(_ message: [UInt8]) {
        lock.lock()
        let monitor = monitor
        lock.unlock()
        monitor?.record(message, direction: .sent)
    }

    private func notifySetupChanged() {
        lock.lock()
        let handler = setupChangedHandler
        lock.unlock()
        handler?()
    }

    private func check(_ status: OSStatus, _ operation: String) throws {
        if status != noErr { throw MIDITransportError(operation: operation, status: status) }
    }
}
