// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Korg01WProtocol
import MIDITransport

/// Sends one batch of already-encoded MIDI messages to the synth. A protocol (like a C#
/// interface) so the scheduler can be tested without CoreMIDI.
public protocol MIDISending: Sendable {
    func send(_ messages: [[UInt8]]) throws
}

struct CoreMIDISender: MIDISending {
    let session: MIDISession
    let destination: MIDIPort

    func send(_ messages: [[UInt8]]) throws {
        try session.sendChannelMessages(messages, to: destination)
    }
}

/// Identifies one control for rate limiting: a new value replaces an older unsent one.
public enum ControlKey: Hashable, Sendable {
    case controller(channel: Int, number: UInt8)
    case program(channel: Int)
}

public enum RefreshOutcome: Equatable, Sendable {
    /// The synth's stored song data.
    case updated(SequenceDump)
    /// Nothing arrived. The 01/W ignores SysEx while its own sequencer is playing or recording.
    case noReply
    /// The synth answered with an error (`24`) or a format error (`26`).
    case synthError
    case notConnected
}

/// The result of `captureSysEx`.
public enum RawCaptureOutcome: Equatable, Sendable {
    case captured([UInt8])
    /// Nothing arrived. The 01/W ignores SysEx while its own sequencer is playing or recording.
    case noReply
    /// The synth answered with an error (`24`, often the wrong mode or memory protect) or a format error (`26`).
    case synthError
    case notConnected
}

/// The result of `sendDump`.
public enum LoadOutcome: Equatable, Sendable {
    case loaded
    /// `24`: refused, most often because memory is protected (Global page, Protect).
    case rejected
    case formatError
    case noReply
    case notConnected
}

/// The result of `writeSlot`.
public enum SlotWriteOutcome: Equatable, Sendable {
    case written
    /// The edit buffer would not take the dump (`24`).
    case dumpRejected
    /// `22`: the synth would not store it, most often because memory is protected.
    case writeError
    case formatError
    case noReply
    case notConnected
}

public enum ProgramReadOutcome: Equatable, Sendable {
    /// The synth's 200 programs.
    case updated(ProgramDump)
    /// Nothing arrived. The 01/W ignores SysEx while its own sequencer is playing or recording.
    case noReply
    /// The synth answered with an error (`24`) or a format error (`26`).
    case synthError
    case notConnected
}

/// The result of writing a song setup to the synth.
public enum WriteOutcome: Equatable, Sendable {
    /// Written, acknowledged with `23`, and the dump read back matched what was sent.
    case verified(readBack: SequenceDump)
    /// Acknowledged, but the read-back differs. `offsets` are the differing unpacked offsets.
    case mismatch(offsets: [Int], readBack: SequenceDump)
    /// The synth answered `24`, for example because its memory is protected.
    case rejected
    /// The synth answered `26`: it could not parse what was sent.
    case formatError
    /// The dump was sent but no acknowledgement arrived.
    case noAcknowledgement
    /// Acknowledged, but the follow-up dump request got no reply.
    case noReadBack
    /// The dump could not be read before writing, so nothing was written.
    case couldNotReadFirst(RefreshOutcome)
    /// The change could not be applied to the dump (a value out of range). Nothing was written.
    case invalid(String)
    case notConnected
}

enum SysExReply: Sendable {
    case inquiry(DeviceInquiryReply)
    case korg(KorgMessage)
}

/// Owns the MIDI connection and every send. The UI hands it changes through `submit`, which
/// never waits. A `ControlScheduler` decides what goes out and when; SysEx exchanges (dump,
/// mode) take turns and hold live sends while they run, so nothing is sent into a dump.
///
/// An `actor` is a class whose state is accessed one caller at a time, so no locks are needed.
public actor SynthEngine {
    public enum Event: Sendable, Equatable {
        /// MIDI devices were added, removed or changed.
        case portsChanged
        /// A control change or program change from the synth that is not an echo of our own.
        case external(ChannelMessage)
        /// These controls have just gone out to the synth.
        case sent(Set<ControlKey>)
        /// The mode reported by the latest Mode Request (nil if the byte is not a known mode).
        case mode(SynthMode?)
        /// The synth started or stopped answering Mode Requests.
        case health(online: Bool)
        /// A Program or Combination Parameter dump (`40`, `49`) nobody asked for: it was changed on the synth's panel.
        case editBuffer([UInt8])
    }

    struct Command: Sendable {
        var key: ControlKey
        var messages: [[UInt8]]
        var startedAt: UInt64
        var priority: SendPriority
    }

    /// Recent MIDI traffic in and out, for the monitor. Thread-safe, so a view can read it directly.
    public nonisolated let monitor = MIDIMonitorBuffer()

    private let commands: AsyncStream<Command>
    private let commandSink: AsyncStream<Command>.Continuation
    private let inquiryTimeout: Duration
    private let probeTimeout: Duration
    private let dumpIdleTimeout: Duration
    private let healthInterval: Duration
    private let sysExGap: Duration
    private let exchangeTimeLimit: Duration
    private let sysExBytesPerSecond: Double

    private var session: MIDISession?
    private var startupError: String?
    private var sender: (any MIDISending)?
    private var destination: MIDIPort?
    private var connectedEndpoints: (destination: UInt32, source: UInt32)?
    private var lastStatus: ConnectionStatus = .idle
    private var globalChannel: UInt8 = 0
    private var eventHandler: (@Sendable (Event) -> Void)?

    private var scheduler: ControlScheduler
    private var holdCount = 0
    private var wakeTask: Task<Void, Never>?
    private var wakeAt: ContinuousClock.Instant?
    private var counters = SendStats()
    private var latency = LatencyWindow()
    private var sentKeys: Set<ControlKey> = []
    private var sentFlushTask: Task<Void, Never>?

    /// Messages we sent recently, so their echo (a MIDI THRU loop) is not mistaken for the synth
    /// reporting a change. Each entry expires after `echoWindow`.
    private var recentSends: [[UInt8]: [ContinuousClock.Instant]] = [:]
    private let echoWindow: Duration = .milliseconds(250)

    private var exclusiveBusy = false
    private var exclusiveWaiters: [CheckedContinuation<Void, Never>] = []
    private var waiter: (id: Int, accepts: @Sendable (SysExReply) -> Bool, continuation: CheckedContinuation<SysExReply?, Never>)?
    private var waiterSerial = 0

    private var online = true
    private var missedPolls = 0
    private var healthTask: Task<Void, Never>?
    private var lastDumpBytes: [UInt8]?
    private var lastProgramBytes: [UInt8]?
    /// The raw bytes of the latest message received for each function code this app does not decode (`.other`).
    private var lastUndecoded: [UInt8: [UInt8]] = [:]
    private var lastModeBytes: [UInt8]?

    /// The ping currently waiting for its echo. `id` ties a timeout to its own ping, so a late
    /// timeout from an earlier ping can never expire a newer one that carries the same bytes.
    private var probeWaiter: (id: Int, expected: [UInt8], sentAt: UInt64, continuation: CheckedContinuation<UInt64?, Never>)?
    private var probeSerial = 0

    /// `bytesPerSecond` is the total across all controls (a DIN cable carries about 3,125);
    /// `burstBytes` is how much can go out at once after a quiet spell.
    public init(minimumInterval: Duration = .milliseconds(10),
                inquiryTimeout: Duration = .seconds(1),
                probeTimeout: Duration = .milliseconds(100),
                bytesPerSecond: Double = 2_500,
                burstBytes: Double = 64,
                dumpIdleTimeout: Duration = .seconds(3),
                healthInterval: Duration = .seconds(3),
                sysExGap: Duration = .milliseconds(20),
                sysExBytesPerSecond: Double = 3_125,
                exchangeTimeLimit: Duration = .seconds(120)) {
        self.exchangeTimeLimit = exchangeTimeLimit
        self.sysExBytesPerSecond = sysExBytesPerSecond
        self.inquiryTimeout = inquiryTimeout
        self.probeTimeout = probeTimeout
        self.dumpIdleTimeout = dumpIdleTimeout
        self.healthInterval = healthInterval
        self.sysExGap = sysExGap
        scheduler = ControlScheduler(minimumInterval: minimumInterval, bytesPerSecond: bytesPerSecond, burstBytes: burstBytes)
        (commands, commandSink) = AsyncStream.makeStream(of: Command.self)
    }

    /// Opens CoreMIDI, starts draining submitted changes and starts the mode poll. Call once.
    public func start() {
        do {
            let session = try MIDISession(sysExBytesPerSecond: sysExBytesPerSecond)
            session.setMonitor(monitor)
            session.setReceiveHandler { [weak self] bytes, arrivedAt in
                guard let self else { return }
                Task { await self.received(bytes, arrivedAt: arrivedAt) }
            }
            session.setSetupChangedHandler { [weak self] in
                guard let self else { return }
                Task { await self.emit(.portsChanged) }
            }
            self.session = session
        } catch {
            startupError = "\(error)"
        }
        Task { [commands] in
            for await command in commands { self.handle(command) }
        }
        healthTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: healthInterval)
                await self.pollHealth()
            }
        }
    }

    public func setEventHandler(_ handler: @escaping @Sendable (Event) -> Void) {
        eventHandler = handler
    }

    /// Queue a change. Safe to call from any thread and returns immediately, so a fader drag
    /// never waits on MIDI. `startedAt` is `uptimeNanoseconds()` taken when the user acted.
    public nonisolated func submit(_ key: ControlKey, _ messages: [ChannelMessage], startedAt: UInt64,
                                   priority: SendPriority = .live) {
        commandSink.yield(Command(key: key, messages: messages.map(\.bytes), startedAt: startedAt, priority: priority))
    }

    public func stats() -> SendStats {
        var stats = counters
        stats.coalesced = scheduler.coalesced
        latency.apply(to: &stats)
        return stats
    }

    /// The raw bytes of the latest dump and Mode Data received, for saving as fixtures.
    public func lastCapture() -> (dump: [UInt8]?, mode: [UInt8]?) {
        (lastDumpBytes, lastModeBytes)
    }

    /// Bytes of the SysEx message now arriving that have been received so far (0 if none), for a
    /// progress display while a long dump comes in.
    public func receiveProgress() -> Int {
        session?.pendingSysExBytes ?? 0
    }

    /// Stops waiting for the reply to the current exchange (the synth may still be sending; what
    /// arrives is ignored). The waiting call returns as if nothing had come back.
    public func abandonExchange() {
        waiter?.continuation.resume(returning: nil)
        waiter = nil
    }

    /// The raw bytes of the latest program data received, for saving as a fixture.
    public func lastProgramCapture() -> [UInt8]? {
        lastProgramBytes
    }

    /// Replaces the output, for tests.
    func setSender(_ sender: (any MIDISending)?) {
        self.sender = sender
    }

    // MARK: Scheduler

    private func handle(_ command: Command) {
        let now = ContinuousClock.now
        scheduler.submit(command.key, command.messages, startedAt: command.startedAt, priority: command.priority, now: now)
        pump(now)
    }

    /// Sends whatever the scheduler allows right now, then sets a wake-up for the rest.
    private func pump(_ now: ContinuousClock.Instant) {
        guard holdCount == 0 else { return }
        for dispatch in scheduler.dequeue(now: now) {
            guard transmit(dispatch.item) else { continue }
            if dispatch.waited == .zero {
                counters.immediate += 1
                latency.add(nanos: uptimeNanoseconds() &- dispatch.item.startedAt)
            } else {
                counters.delayed += 1
            }
            sentKeys.insert(dispatch.item.key)
        }
        scheduleWake(now)
        if !sentKeys.isEmpty, sentFlushTask == nil {
            sentFlushTask = Task {
                try? await Task.sleep(for: .milliseconds(30))
                self.emitSentKeys()
            }
        }
    }

    private func scheduleWake(_ now: ContinuousClock.Instant) {
        guard let wake = scheduler.nextWake(now: now) else {
            wakeTask?.cancel()
            wakeTask = nil
            wakeAt = nil
            return
        }
        if wakeTask != nil, let existing = wakeAt, existing <= wake { return }
        wakeTask?.cancel()
        wakeAt = wake
        wakeTask = Task {
            try? await Task.sleep(until: wake, clock: .continuous)
            guard !Task.isCancelled else { return }
            self.wakeFired()
        }
    }

    private func wakeFired() {
        wakeTask = nil
        wakeAt = nil
        pump(.now)
    }

    private func emitSentKeys() {
        sentFlushTask = nil
        let keys = sentKeys
        sentKeys = []
        if !keys.isEmpty { emit(.sent(keys)) }
    }

    /// Sends now. Returns false when nothing was sent.
    private func transmit(_ item: ControlScheduler.Item) -> Bool {
        guard let sender else {
            counters.dropped += 1
            return false
        }
        do {
            try sender.send(item.messages)
            item.messages.forEach(noteSent)
            return true
        } catch {
            counters.failed += 1
            return false
        }
    }

    // MARK: Echo suppression

    private func noteSent(_ bytes: [UInt8]) {
        let now = ContinuousClock.now
        var times = (recentSends[bytes] ?? []).filter { $0 > now }
        times.append(now + echoWindow)
        recentSends[bytes] = times
        if recentSends.count > 512 { recentSends = recentSends.filter { $0.value.contains { $0 > now } } }
    }

    /// True (and used up) if `bytes` matches something we sent within the last `echoWindow`.
    private func consumeEcho(_ bytes: [UInt8]) -> Bool {
        let now = ContinuousClock.now
        guard var times = recentSends[bytes]?.filter({ $0 > now }), !times.isEmpty else {
            recentSends[bytes] = nil
            return false
        }
        times.removeFirst()
        recentSends[bytes] = times.isEmpty ? nil : times
        return true
    }

    // MARK: Exclusive SysEx operations

    /// Runs `body` alone: other SysEx exchanges wait their turn and live sends are held until it
    /// is done, then a short gap passes before sending resumes (the synth needs a moment).
    private func withExclusive<T>(_ body: () async -> T) async -> T {
        while exclusiveBusy {
            await withCheckedContinuation { exclusiveWaiters.append($0) }
        }
        exclusiveBusy = true
        holdCount += 1
        let result = await body()
        try? await Task.sleep(for: sysExGap)
        holdCount -= 1
        exclusiveBusy = false
        if !exclusiveWaiters.isEmpty { exclusiveWaiters.removeFirst().resume() }
        pump(.now)
        return result
    }

    /// Sends `request` and waits for a reply that `accepts` returns true for. Gives up when
    /// nothing has arrived on the input for `idleTimeout` (so a long dump keeps it alive).
    private func exchange(_ request: [UInt8], idleTimeout: Duration,
                          accepts: @escaping @Sendable (SysExReply) -> Bool) async -> SysExReply? {
        // A long request is still going out onto the wire; the clock starts when it has finished.
        let wireTime = Double(request.count) / sysExBytesPerSecond
        guard let session, let destination else { return nil }
        waiter?.continuation.resume(returning: nil) // a newer exchange supersedes an older one
        waiterSerial += 1
        let id = waiterSerial
        let sentAt = uptimeNanoseconds()
        return await withCheckedContinuation { continuation in
            waiter = (id, accepts, continuation)
            try? session.send(request, to: destination)
            Task { await self.watch(id, startedAt: sentAt, since: sentAt + UInt64(wireTime * 1_000_000_000), idleTimeout: idleTimeout) }
        }
    }

    /// Ends the wait for `id` when the reply has gone quiet for `idleTimeout`, or, whatever is
    /// arriving, once `exchangeTimeLimit` has passed since the request. Nothing can wait for ever.
    private func watch(_ id: Int, startedAt: UInt64, since sentAt: UInt64, idleTimeout: Duration) async {
        func nanoseconds(_ d: Duration) -> UInt64 {
            UInt64(d.components.seconds) * 1_000_000_000 + UInt64(d.components.attoseconds / 1_000_000_000)
        }
        let idleLimit = nanoseconds(idleTimeout)
        let totalLimit = nanoseconds(exchangeTimeLimit)
        while waiter?.id == id {
            try? await Task.sleep(for: .milliseconds(50))
            guard waiter?.id == id else { return }
            // `sentAt` can be in the future (the request is still going out on the wire), so the
            // idle time must not go below zero.
            let last = max(sentAt, session?.lastActivityNanos ?? 0)
            let now = uptimeNanoseconds()
            if (now > last && now - last > idleLimit) || (now > startedAt && now - startedAt > totalLimit) {
                waiter?.continuation.resume(returning: nil)
                waiter = nil
            }
        }
    }

    private func emit(_ event: Event) {
        eventHandler?(event)
    }

    // MARK: Connection

    /// Opens the chosen ports and sends a Device Inquiry to see whether a 01/W FD answers.
    /// The output is required; with no input given, the input on the same device is used.
    public func connect(output: PortSelection?, input: PortSelection?) async -> ConnectionStatus {
        lastStatus = .connecting
        let status = await openAndInquire(output: output, input: input)
        lastStatus = status
        missedPolls = 0
        if !online {
            online = true
            emit(.health(online: true))
        }
        return status
    }

    /// After a hot-plug event: reconnects if the chosen ports moved or the link was down.
    /// Returns nil when the current connection is still good.
    public func reconnectIfNeeded(output: PortSelection?, input: PortSelection?) async -> ConnectionStatus? {
        if case .connected = lastStatus, let output, let connectedEndpoints,
           let destination = MIDIPorts.find(uniqueID: output.uniqueID, name: output.name, in: MIDIPorts.destinations()),
           destination.endpoint == connectedEndpoints.destination {
            return nil
        }
        return await connect(output: output, input: input)
    }

    private func openAndInquire(output: PortSelection?, input: PortSelection?) async -> ConnectionStatus {
        guard let session else { return .failed(startupError ?? "CoreMIDI is not running") }
        session.stopListening()
        sender = nil
        destination = nil
        connectedEndpoints = nil
        guard let output else { return .idle }

        guard let found = MIDIPorts.find(uniqueID: output.uniqueID, name: output.name, in: MIDIPorts.destinations()) else {
            return .portMissing(output.name)
        }
        let sources = MIDIPorts.sources()
        let source: MIDIPort? = if let input {
            MIDIPorts.find(uniqueID: input.uniqueID, name: input.name, in: sources)
        } else {
            MIDIPorts.matchingSource(for: found)
        }
        guard let source else { return .portMissing(input?.name ?? "input for \(output.name)") }

        do {
            try session.listen(to: source)
        } catch {
            return .failed("\(error)")
        }
        sender = CoreMIDISender(session: session, destination: found)
        destination = found
        connectedEndpoints = (found.endpoint, source.endpoint)

        let reply = await exchange(DeviceInquiry.request(), idleTimeout: inquiryTimeout) {
            if case .inquiry = $0 { true } else { false }
        }
        guard case let .inquiry(inquiry)? = reply else { return .noReply }
        guard inquiry.manufacturer == [0x42], inquiry.member.first == 0x00 else {
            return .unexpectedDevice(inquiry.unverifiedModelName ?? "manufacturer \(inquiry.manufacturer.map { String(format: "%02X", $0) }.joined())")
        }
        globalChannel = inquiry.channel < 0x10 ? inquiry.channel : 0
        let channel = inquiry.channel < 0x10 ? Int(inquiry.channel) + 1 : nil
        return .connected(DeviceInfo(modelName: "01/W FD", globalChannel: channel))
    }

    // MARK: Refresh, mode and health

    /// Reads the synth's stored song data (All Sequence Data dump). Live sends are held while
    /// it runs. About 1.3 s for an empty sequencer, much longer if there is sequence data.
    public func refreshFromSynth() async -> RefreshOutcome {
        guard case .connected = lastStatus else { return .notConnected }
        return await withExclusive { await readDump() }
    }

    /// One dump request and reply. Call inside `withExclusive`.
    private func readDump() async -> RefreshOutcome {
        let request = KorgSysEx.allSequenceDumpRequest(globalChannel: globalChannel)
        let reply = await exchange(request, idleTimeout: dumpIdleTimeout) {
            guard case let .korg(message) = $0 else { return false }
            switch message {
            case .sequenceDump, .loadError, .formatError: return true
            default: return false
            }
        }
        switch reply {
        case let .korg(.sequenceDump(dump))?: return .updated(dump)
        case .korg?: return .synthError
        default: return .noReply
        }
    }

    /// Writes a change to the synth's song data and checks it landed.
    ///
    /// Steps, all with live sends held: read the dump as it is now (so nothing the synth holds is
    /// lost, and unmodelled bytes are kept), hand those bytes to `backup`, apply `patch`, send the
    /// result, wait for the acknowledgement, read the dump back and compare it with what was sent.
    /// If the first read fails or `patch` throws, nothing is written.
    public func writeSong(backup: @Sendable ([UInt8]) -> Void,
                          patch: @Sendable (inout SequenceDump) throws -> Void) async -> WriteOutcome {
        guard case .connected = lastStatus else { return .notConnected }
        return await withExclusive {
            let current: SequenceDump
            switch await readDump() {
            case let .updated(dump): current = dump
            case let other: return .couldNotReadFirst(other)
            }
            backup(current.encoded())

            var patched = current
            do {
                try patch(&patched)
            } catch {
                if let problem = error as? SysExError, case let .valueOutOfRange(detail) = problem {
                    return .invalid("a value is out of range (\(detail)).")
                }
                return .invalid("the setup couldn't be built.")
            }

            let reply = await exchange(patched.encoded(), idleTimeout: dumpIdleTimeout) {
                guard case let .korg(message) = $0 else { return false }
                return message == .loadCompleted || message == .loadError || message == .formatError
            }
            switch reply {
            case .korg(.loadCompleted)?: break
            case .korg(.loadError)?: return .rejected
            case .korg(.formatError)?: return .formatError
            default: return .noAcknowledgement
            }

            // The synth has confirmed the write. Reading it back is the paranoid check, and right after
            // a load the synth can be slow to answer (more so on a busy link), so ask up to three times
            // before giving up: straight away, after a third of a second, and after a second.
            var readBack: SequenceDump?
            for pause in [sysExGap, Duration.milliseconds(300), Duration.seconds(1)] {
                try? await Task.sleep(for: pause)
                if case let .updated(dump) = await readDump() {
                    readBack = dump
                    break
                }
            }
            guard let readBack else { return .noReadBack }
            return readBack == patched
                ? .verified(readBack: readBack)
                : .mismatch(offsets: readBack.differingOffsets(from: patched), readBack: readBack)
        }
    }

    /// Reads all 200 programs (All Program Parameter dump, about 39 KB, about 13 s on a DIN
    /// cable). Live sends are held for the whole time. The wait only ends early if the synth goes
    /// quiet for a few seconds, not after a fixed total.
    public func readProgramData() async -> ProgramReadOutcome {
        guard case .connected = lastStatus else { return .notConnected }
        let request = KorgSysEx.allProgramDumpRequest(globalChannel: globalChannel)
        let reply = await withExclusive {
            await exchange(request, idleTimeout: dumpIdleTimeout) {
                guard case let .korg(message) = $0 else { return false }
                switch message {
                case .programDump, .loadError, .formatError: return true
                default: return false
                }
            }
        }
        switch reply {
        case let .korg(.programDump(dump))?: return .updated(dump)
        case .korg?: return .synthError
        default: return .noReply
        }
    }

    /// Sends `request` and keeps the whole reply as raw bytes, for a function code the app does not decode (`4D`, `51`,
    /// `52`, `50`, `40`, `49`). Live sends are held for as long as it takes; the wait ends early only if the synth goes
    /// quiet for a few seconds. The caller says which mode the synth must be in.
    public func captureSysEx(request: [UInt8], replyFunction: UInt8) async -> RawCaptureOutcome {
        guard case .connected = lastStatus else { return .notConnected }
        let reply = await withExclusive {
            lastUndecoded[replyFunction] = nil
            return await exchange(request, idleTimeout: dumpIdleTimeout) {
                guard case let .korg(message) = $0 else { return false }
                switch message {
                case let .other(function): return function == replyFunction
                case .loadError, .formatError: return true
                default: return false
                }
            }
        }
        switch reply {
        case let .korg(.other(function))? where function == replyFunction:
            if let bytes = lastUndecoded[function] { return .captured(bytes) }
            return .noReply
        case .korg?: return .synthError
        default: return .noReply
        }
    }

    /// Sends a whole dump to the synth and waits for it to say it has loaded it (`23`), or refused it (`24`, for example
    /// memory protected). Live sends are held. `loadTime` is how long the synth may stay silent while it loads.
    public func sendDump(_ bytes: [UInt8], loadTime: Duration = .seconds(30)) async -> LoadOutcome {
        guard case .connected = lastStatus else { return .notConnected }
        return await withExclusive { await loadAcknowledged(bytes, loadTime: loadTime) }
    }

    private func loadAcknowledged(_ bytes: [UInt8], loadTime: Duration) async -> LoadOutcome {
        let reply = await exchange(bytes, idleTimeout: loadTime) {
            guard case let .korg(message) = $0 else { return false }
            return message == .loadCompleted || message == .loadError || message == .formatError
        }
        switch reply {
        case .korg(.loadCompleted)?: return .loaded
        case .korg(.loadError)?: return .rejected
        case .korg(.formatError)?: return .formatError
        default: return .noReply
        }
    }

    /// Stores one program or combination: sends its dump into the edit buffer (wait for `23`), then the write request
    /// (wait for `21` Write Completed or `22` Write Error). The synth must already be in the matching mode.
    public func writeSlot(dump: [UInt8], writeRequest: [UInt8]) async -> SlotWriteOutcome {
        guard case .connected = lastStatus else { return .notConnected }
        return await withExclusive {
            switch await loadAcknowledged(dump, loadTime: dumpIdleTimeout) {
            case .loaded: break
            case .rejected: return .dumpRejected
            case .formatError: return .formatError
            case .noReply, .notConnected: return .noReply
            }
            try? await Task.sleep(for: sysExGap)
            let reply = await exchange(writeRequest, idleTimeout: dumpIdleTimeout) {
                guard case let .korg(message) = $0 else { return false }
                return message == .writeCompleted || message == .writeError || message == .loadError || message == .formatError
            }
            switch reply {
            case .korg(.writeCompleted)?: return .written
            case .korg(.writeError)?, .korg(.loadError)?: return .writeError
            case .korg(.formatError)?: return .formatError
            default: return .noReply
            }
        }
    }

    /// The global channel (0–15) the requests are addressed to.
    var requestChannel: UInt8 { globalChannel }

    /// Asks the synth to change mode. Returns true when it acknowledges with `23`.
    public func switchMode(to mode: SynthMode) async -> Bool {
        guard case .connected = lastStatus else { return false }
        // The synth refuses a change to the mode it is already in, so ask first.
        if await currentMode() == mode { return true }
        let request = KorgSysEx.modeChange(globalChannel: globalChannel, to: mode)
        let reply = await withExclusive {
            await exchange(request, idleTimeout: inquiryTimeout) {
                guard case let .korg(message) = $0 else { return false }
                return message == .loadCompleted || message == .loadError
            }
        }
        await pollHealth()
        if case .korg(.loadCompleted)? = reply { return true }
        return false
    }

    /// Asks the synth which mode it is in right now (Mode Request `12` → `42`), or nil if it does not answer.
    public func currentMode() async -> SynthMode? {
        guard case .connected = lastStatus else { return nil }
        let request = KorgSysEx.modeRequest(globalChannel: globalChannel)
        let reply = await withExclusive {
            await exchange(request, idleTimeout: inquiryTimeout) {
                if case .korg(.modeData) = $0 { true } else { false }
            }
        }
        if case let .korg(.modeData(data))? = reply { return data.mode }
        return nil
    }

    /// One Mode Request. Two misses in a row mark the synth offline; the next answer brings it back.
    func pollHealth() async {
        guard case .connected = lastStatus, !exclusiveBusy else { return }
        let request = KorgSysEx.modeRequest(globalChannel: globalChannel)
        let reply = await withExclusive {
            await exchange(request, idleTimeout: inquiryTimeout) {
                if case .korg(.modeData) = $0 { true } else { false }
            }
        }
        if case let .korg(.modeData(data))? = reply {
            missedPolls = 0
            if !online {
                online = true
                emit(.health(online: true))
            }
            emit(.mode(data.mode))
        } else {
            missedPolls += 1
            if missedPolls >= 2, online {
                online = false
                emit(.health(online: false))
            }
        }
    }

    // MARK: Receiving

    private func received(_ bytes: [UInt8], arrivedAt: UInt64) {
        if bytes.first == 0xF0 {
            receivedSysEx(bytes)
            return
        }
        // An echo only counts if it arrived after the ping was sent; anything earlier is a
        // straggler from a previous ping.
        if let waiter = probeWaiter, waiter.expected == bytes, arrivedAt >= waiter.sentAt {
            probeWaiter = nil
            waiter.continuation.resume(returning: arrivedAt)
            return
        }
        guard let message = ChannelMessage(parsing: bytes), !consumeEcho(bytes) else { return }
        emit(.external(message))
    }

    private func receivedSysEx(_ bytes: [UInt8]) {
        let reply: SysExReply?
        if let inquiry = try? DeviceInquiryReply(parsing: bytes) {
            reply = .inquiry(inquiry)
        } else if let message = try? KorgMessage(parsing: bytes) {
            reply = .korg(message)
            switch message {
            case .sequenceDump: lastDumpBytes = bytes
            case .programDump: lastProgramBytes = bytes
            case .modeData: lastModeBytes = bytes
            case let .other(function): lastUndecoded[function] = bytes
            default: break
            }
        } else {
            reply = nil
        }
        if let reply, let current = waiter, current.accepts(reply) {
            waiter = nil
            current.continuation.resume(returning: reply)
        } else if case let .korg(.other(function))? = reply, function == 0x40 || function == 0x49 {
            emit(.editBuffer(bytes))
        }
    }

    // MARK: Latency probe

    /// Round-trip timing: sends CC7 values on `channel` (1–16) one at a time and times each
    /// echo. The echo only arrives if the synth's MIDI THRU is cabled back to the input.
    /// Volume alternates between `volume` and one step away, and ends back on `volume`.
    public func runLatencyProbe(channel: Int, volume: Int, count: Int = 200) async -> ProbeResult {
        guard let sender else { return ProbeResult(lost: count) }
        return await withExclusive { await probe(sender: sender, channel: channel, volume: volume, count: count) }
    }

    private func probe(sender: any MIDISending, channel: Int, volume: Int, count: Int) async -> ProbeResult {
        let wire = max(0, min(15, channel - 1))
        let other = volume >= 127 ? 126 : volume + 1
        var roundTrips: [UInt64] = []
        var lost = 0
        let timeout = probeTimeout

        for i in 0 ..< count {
            let bytes = ChannelMessage.volume(channel: wire, i.isMultiple(of: 2) ? other : volume).bytes
            probeSerial += 1
            let id = probeSerial
            let sentAt = uptimeNanoseconds()
            noteSent(bytes) // so a late echo is not taken for a change made on the synth
            let arrival: UInt64? = await withCheckedContinuation { continuation in
                probeWaiter = (id, bytes, sentAt, continuation)
                do { try sender.send([bytes]) } catch { /* the timeout below counts it as lost */ }
                Task {
                    try? await Task.sleep(for: timeout)
                    self.expireProbe(id)
                }
            }
            if let arrival { roundTrips.append(arrival - sentAt) } else { lost += 1 }
        }
        let restore = ChannelMessage.volume(channel: wire, volume).bytes
        noteSent(restore)
        try? sender.send([restore])

        var result = ProbeResult(samples: roundTrips.count, lost: lost)
        if !roundTrips.isEmpty {
            let sorted = roundTrips.sorted()
            let millis = { (ns: UInt64) in Double(ns) / 1_000_000 }
            result.minMillis = millis(sorted.first!)
            result.maxMillis = millis(sorted.last!)
            result.averageMillis = Double(roundTrips.reduce(0, +)) / Double(roundTrips.count) / 1_000_000
            result.p99Millis = millis(sorted[min(sorted.count - 1, Int((Double(sorted.count) * 0.99).rounded(.up)) - 1)])
        }
        return result
    }

    private func expireProbe(_ id: Int) {
        guard let waiter = probeWaiter, waiter.id == id else { return }
        probeWaiter = nil
        waiter.continuation.resume(returning: nil)
    }
}
