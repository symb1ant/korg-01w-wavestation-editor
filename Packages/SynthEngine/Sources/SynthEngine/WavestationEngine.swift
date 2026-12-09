// SPDX-License-Identifier: GPL-3.0-or-later
import CoreMIDI
import Foundation
import Korg01WProtocol
import MIDITransport
import WavestationProtocol

/// One channel of the active Multiset as the SR holds it in stored memory.
public struct WavestationPart: Codable, Equatable, Sendable, Identifiable {
    /// MIDI channel 1–16; in a Multiset, part N listens on channel N.
    public var channel: Int
    /// 1 = on, 0 = off in the captures (other values are unverified).
    public var enable: Int
    /// The stored bank number. What each number means is **unverified**.
    public var bank: Int
    /// The stored program number within the bank.
    public var program: Int
    /// 0–127.
    public var level: Int
    /// The stored output/pan value, 0 to at least 15. Its meaning is **unverified**.
    public var output: Int

    public var id: Int { channel }
}

/// What a Multi Mode Setup read returned: the stored Multiset the SR is using.
public struct WavestationSnapshot: Equatable, Sendable {
    /// 0–31, from System Setup; nil if the SR did not answer that request.
    public var multisetNumber: Int?
    public var name: String
    public var parts: [WavestationPart]
    /// The whole `62` dump, kept so a later write can patch it instead of building one.
    let dump: MultiModeDump
    /// The SR's mode from the same System Setup reply; nil if that reply did not come.
    public var mode: WavestationMode?
}

/// What a health check learned: the SR answered, and (if the `51` reply was readable) its mode.
struct WavestationCheck: Equatable, Sendable {
    var mode: WavestationMode?
}

enum WavestationReadOutcome: Equatable, Sendable {
    case read(WavestationSnapshot)
    case noReply
    /// Something arrived but could not be used (bad checksum, wrong size).
    case badData(String)
    case notConnected
}

/// How a Send Setup ended. Everything but `.written` means the stored Multiset may not hold what was asked.
enum WavestationWriteOutcome: Equatable, Sendable {
    /// Acknowledged, and a re-read shows exactly what was sent.
    case written(WavestationSnapshot)
    /// Acknowledged, but the check could not confirm it (no answer, or the re-read differs).
    case writtenUnchecked(String)
    /// Stopped before sending anything; the string says why.
    case refused(String)
    /// The SR answered `24` (Data Load Error): it did not take the dump.
    case rejected
    /// Nothing came back after the dump.
    case noAcknowledgement
    case notConnected
}

/// How a backup read ended.
enum WavestationFetchOutcome: Equatable, Sendable {
    case fetched(WavestationBackup)
    /// Stopped or incomplete; the string says which request had no (complete) answer.
    case failed(String)
    case notConnected
}

/// How a restore ended. Only `.restored` means a read-back showed the SR holds exactly what was sent.
enum WavestationRestoreOutcome: Equatable, Sendable {
    /// Every message acknowledged, and the SR read back identical. `safety` is the automatic backup of what was replaced.
    case restored
    /// Acknowledged, but the read-back could not confirm it; the string says why.
    case restoredUnchecked(String)
    /// Stopped before sending anything; the string says why.
    case refused(String)
    /// The SR answered `24` (Data Load Error) to message number `index` (from 0), probably Memory Protect.
    case rejected(index: Int)
    /// No `23` or `24` after message `index`.
    case noAcknowledgement(index: Int)
    case notConnected
}

/// Owns the Wavestation SR's MIDI session and every send to it. The UI hands live changes to `submit`,
/// which never waits; the `ControlScheduler` (shared with the 01/W engine) paces them. SysEx exchanges
/// (the health probe, reading the Multiset) take turns and hold live sends while they run.
///
/// An `actor` is a class whose members run one at a time (like a C# object guarded by a lock that the
/// compiler checks for you); callers `await` each call.
actor WavestationEngine {
    enum OpenResult: Equatable {
        case opened
        case portMissing(String)
        case failed(String)
    }

    private struct Command: Sendable {
        var key: ControlKey
        var messages: [[UInt8]]
        var priority: SendPriority
    }

    private let sysExBytesPerSecond: Double
    private let sysExGap: Duration
    /// Waits before each try at reading the SR back after a write: the first soon, the later ones longer.
    private let recheckPauses: [Duration]
    private var session: MIDISession?
    private var destination: MIDIPort?
    private var openedEndpoints: (destination: MIDIEndpointRef, source: MIDIEndpointRef)?
    private var startupError: String?

    private var scheduler: ControlScheduler
    private let commands: AsyncStream<Command>
    private let commandSink: AsyncStream<Command>.Continuation
    private var holdCount = 0
    private var wakeTask: Task<Void, Never>?
    private var wakeAt: ContinuousClock.Instant?
    private var exclusiveBusy = false
    private var abandoned = false
    private var exclusiveWaiters: [CheckedContinuation<Void, Never>] = []
    private var sentCount = 0
    private var droppedCount = 0

    /// - Parameter bytesPerSecond: the budget shared by all live controls. The SR has its own DIN-speed
    ///   interface, so the 01/W's figure (2,500) applies.
    init(sysExBytesPerSecond: Double = 3_125, minimumInterval: Duration = .milliseconds(10),
         bytesPerSecond: Double = 2_500, burstBytes: Double = 64, sysExGap: Duration = .milliseconds(20),
         recheckPauses: [Duration] = [.milliseconds(300), .seconds(2), .seconds(5)]) {
        self.sysExBytesPerSecond = sysExBytesPerSecond
        self.sysExGap = sysExGap
        self.recheckPauses = recheckPauses
        scheduler = ControlScheduler(minimumInterval: minimumInterval, bytesPerSecond: bytesPerSecond, burstBytes: burstBytes)
        (commands, commandSink) = AsyncStream.makeStream(of: Command.self)
    }

    /// Creates the CoreMIDI client and starts draining live changes. `setupChanged` runs on a CoreMIDI
    /// thread when any device is plugged or unplugged.
    func start(setupChanged: @escaping @Sendable () -> Void) {
        guard session == nil else { return }
        do {
            let new = try MIDISession(sysExBytesPerSecond: sysExBytesPerSecond)
            new.setSetupChangedHandler(setupChanged)
            session = new
        } catch {
            startupError = "\(error)"
        }
        Task { [commands] in
            for await command in commands { self.handle(command) }
        }
    }

    // MARK: Ports

    /// Opens the chosen ports. With no input given, the input on the same device is used.
    func open(output: PortSelection?, input: PortSelection?) -> OpenResult {
        guard let session else { return .failed(startupError ?? "CoreMIDI is not running") }
        session.stopListening()
        destination = nil
        openedEndpoints = nil
        guard let output else { return .failed("No output chosen") }

        guard let found = MIDIPorts.find(uniqueID: output.uniqueID, name: output.name, in: MIDIPorts.destinations()) else {
            return .portMissing(output.name)
        }
        let source: MIDIPort? = if let input {
            MIDIPorts.find(uniqueID: input.uniqueID, name: input.name, in: MIDIPorts.sources())
        } else {
            MIDIPorts.matchingSource(for: found)
        }
        guard let source else { return .portMissing(input?.name ?? "input for \(output.name)") }
        do {
            try session.listen(to: source)
        } catch {
            return .failed("\(error)")
        }
        destination = found
        openedEndpoints = (found.endpoint, source.endpoint)
        return .opened
    }

    /// Whether the ports opened earlier are still the ones CoreMIDI now lists for `output`.
    func isStillOpen(for output: PortSelection?) -> Bool {
        guard let output, let openedEndpoints,
              let now = MIDIPorts.find(uniqueID: output.uniqueID, name: output.name, in: MIDIPorts.destinations())
        else { return false }
        return now.endpoint == openedEndpoints.destination
    }

    func close() {
        session?.stopListening()
        destination = nil
        openedEndpoints = nil
    }

    // MARK: Live sends

    /// Queues a change. Safe to call from any thread and returns immediately, so a fader drag never waits
    /// on MIDI. A newer value for the same key replaces an older unsent one.
    nonisolated func submit(_ key: ControlKey, _ messages: [ChannelMessage], priority: SendPriority = .live) {
        commandSink.yield(Command(key: key, messages: messages.map(\.bytes), priority: priority))
    }

    /// How many live messages have gone out and how many were dropped for lack of a port, for tests and the status line.
    func sendCounts() -> (sent: Int, dropped: Int) { (sentCount, droppedCount) }

    private func handle(_ command: Command) {
        let now = ContinuousClock.now
        scheduler.submit(command.key, command.messages, startedAt: uptimeNanoseconds(), priority: command.priority, now: now)
        pump(now)
    }

    private func pump(_ now: ContinuousClock.Instant) {
        guard holdCount == 0 else { return }
        for dispatch in scheduler.dequeue(now: now) {
            guard let session, let destination else {
                droppedCount += 1
                continue
            }
            do {
                try session.sendChannelMessages(dispatch.item.messages, to: destination)
                sentCount += 1
            } catch {
                droppedCount += 1
            }
        }
        scheduleWake(now)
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

    // MARK: SysEx exchanges

    /// Runs `body` alone: other exchanges wait their turn and live sends are held until it is done,
    /// then a short gap passes before sending resumes.
    private func withExclusive<T>(_ body: () async -> T) async -> T {
        while exclusiveBusy {
            await withCheckedContinuation { exclusiveWaiters.append($0) }
        }
        exclusiveBusy = true
        abandoned = false
        holdCount += 1
        let result = await body()
        try? await Task.sleep(for: sysExGap)
        holdCount -= 1
        exclusiveBusy = false
        if !exclusiveWaiters.isEmpty { exclusiveWaiters.removeFirst().resume() }
        pump(.now)
        return result
    }

    /// Sends `request` and gathers the SysEx messages that come back until `isComplete` says there are
    /// enough, or nothing has arrived for `idle`, or `limit` has passed. Call inside `withExclusive`.
    private func collect(_ request: [UInt8], idle: Duration, limit: Duration,
                         isComplete: ([[UInt8]]) -> Bool) async -> [[UInt8]] {
        guard let session, let destination else { return [] }
        _ = session.takeMessages()
        let sentAt = uptimeNanoseconds()
        do { try session.send(request, to: destination) } catch { return [] }
        // A long request is still going out onto the wire; the idle clock starts when it has finished.
        let onWire = sentAt + UInt64(Double(request.count) / sysExBytesPerSecond * 1_000_000_000)
        let idleNanos = Self.nanoseconds(idle)
        let limitNanos = Self.nanoseconds(limit)
        var got: [[UInt8]] = []
        while true {
            try? await Task.sleep(for: .milliseconds(20))
            got += session.takeMessages()
            if isComplete(got) || abandoned { return got }
            let now = uptimeNanoseconds()
            if now - sentAt > limitNanos { return got }
            let last = max(onWire, session.lastActivityNanos)
            if now > last, now - last > idleNanos { return got }
        }
    }

    private static func nanoseconds(_ d: Duration) -> UInt64 {
        UInt64(d.components.seconds) * 1_000_000_000 + UInt64(d.components.attoseconds / 1_000_000_000)
    }

    /// Asks for System Setup on `channel` (1–16) and returns whether the SR answered on that channel.
    func probe(channel: Int, timeout: Duration) async -> Bool {
        await check(channel: channel, timeout: timeout) != nil
    }

    /// The same request, returning the SR's mode as well: nil when it did not answer, and a nil mode
    /// when it answered without a readable `51`. (`WavestationMode??` would say the same, less clearly.)
    func check(channel: Int, timeout: Duration) async -> WavestationCheck? {
        await withExclusive { await probeLocked(channel: channel, timeout: timeout) }
    }

    /// Tries each channel in turn and returns the first one the SR answers on.
    func detectChannel(timeout: Duration) async -> Int? {
        await withExclusive {
            for channel in 1 ... 16 where await probeLocked(channel: channel, timeout: timeout) != nil { return channel }
            return nil
        }
    }

    private func probeLocked(channel: Int, timeout: Duration) async -> WavestationCheck? {
        let replies = await collect(WavestationRequest.systemSetup(channel: channel), idle: timeout, limit: timeout) {
            $0.contains { Self.isWavestationReply($0, channel: channel) }
        }
        guard replies.contains(where: { Self.isWavestationReply($0, channel: channel) }) else { return nil }
        // The SR sends three messages; let the rest arrive so they are not mistaken for the next probe's answer.
        try? await Task.sleep(for: .milliseconds(300))
        let late = session?.takeMessages() ?? []
        let mode = (replies + late).lazy.compactMap { try? SystemSetupDump(parsing: $0).mode }.first
        return WavestationCheck(mode: mode)
    }

    /// `F0 42 3n 28 …` with `n` the channel minus 1: Korg, the Wavestation's format code.
    nonisolated static func isWavestationReply(_ message: [UInt8], channel: Int) -> Bool {
        message.count > 5 && message[0] == 0xF0 && message[1] == 0x42 && message[2] == 0x30 | UInt8(channel - 1) && message[3] == 0x28
    }

    // MARK: Reading the Multiset

    /// Reads the SR's stored Multisets (`06`: the reply is `55`, `5E`, `62`, in that order) and which one
    /// is current (`0E`). Live sends are held while it runs. A request is not answered with `23`/`24`, so
    /// the end of the reply is the `62` message, or silence.
    func readMultiset(channel: Int, idle: Duration = .milliseconds(1500), limit: Duration = .seconds(30)) async -> WavestationReadOutcome {
        guard session != nil, destination != nil else { return .notConnected }
        return await withExclusive { await readLocked(channel: channel, idle: idle, limit: limit) }
    }

    /// `readMultiset` without taking the exclusive turn: call inside `withExclusive`.
    private func readLocked(channel: Int, idle: Duration, limit: Duration) async -> WavestationReadOutcome {
        let replies = await collect(WavestationRequest.multiModeSetup(channel: channel), idle: idle, limit: limit) { messages in
            messages.contains { $0.count > 4 && $0[4] == WavestationMessage.multiModeSetupSR }
        }
        let dumps = replies.filter { $0.count > 4 && $0[4] == WavestationMessage.multiModeSetupSR }
        guard let bytes = dumps.last else { return .noReply }
        let dump: MultiModeDump
        do { dump = try MultiModeDump(parsing: bytes) } catch { return .badData("\(error)") }

        // Which Multiset is current is the first byte of System Setup.
        try? await Task.sleep(for: sysExGap)
        let system = await collect(WavestationRequest.systemSetup(channel: channel), idle: idle, limit: .seconds(10)) { messages in
            messages.contains { $0.count > 4 && $0[4] == WavestationMessage.systemSetupSR }
        }
        let current = system.lazy.compactMap { try? SystemSetupDump(parsing: $0).currentMultiset }.first
        let mode = system.lazy.compactMap { try? SystemSetupDump(parsing: $0).mode }.first
        let index = current.flatMap { (0 ..< 32).contains($0) ? $0 : nil }

        do {
            let multiset = try dump.multiset(index ?? 0)
            let outputs = try dump.outputs(index ?? 0) ?? []
            let parts = multiset.parts.enumerated().map { i, part in
                WavestationPart(channel: i + 1, enable: Int(part.enable), bank: Int(part.bank), program: Int(part.program),
                                level: Int(part.level), output: outputs.indices.contains(i) ? Int(outputs[i]) : 0)
            }
            return .read(WavestationSnapshot(multisetNumber: index, name: try dump.name(index ?? 0) ?? "", parts: parts, dump: dump, mode: mode))
        } catch {
            return .badData("\(error)")
        }
    }

    // MARK: Writing a Multiset

    /// Writes `parts` into Multiset `number` (0–31, the one the SR is on) with a Multi dump, and checks it.
    ///
    /// Safe by construction, in this order:
    /// 1. Reads the SR afresh. If it is not on Multiset `number` now (someone used the panel), or the read
    ///    fails, nothing is sent: the dump to patch is the SR's own current one, never a stale copy.
    /// 2. Hands that dump to `backup`; if it cannot be saved, nothing is sent.
    /// 3. Patches only Multiset `number`'s 16 parts (and their output/pan) into that dump and sends the `62`
    ///    alone. The SR writes the Multiset at its own position in the dump (checked on the SR, 2026-10-31).
    /// 4. Waits for `23` (Data Load Completed) or `24` (error), then reads the SR again and compares it with
    ///    what was sent.
    /// Live sends are held throughout.
    func writeMultiset(channel: Int, number: Int, parts: [WavestationPart], backup: @Sendable ([UInt8]) -> Bool,
                       idle: Duration = .milliseconds(1500), limit: Duration = .seconds(30)) async -> WavestationWriteOutcome {
        guard session != nil, destination != nil else { return .notConnected }
        return await withExclusive {
            guard case let .read(fresh) = await readLocked(channel: channel, idle: idle, limit: limit) else {
                return .refused("The SR didn't send its Multisets, so nothing was written. Check it isn't busy.")
            }
            guard fresh.multisetNumber == number else {
                return .refused("The SR is on Multiset \(fresh.multisetNumber.map(String.init) ?? "?") now, not \(number). Refresh first; nothing was written.")
            }
            let expected: MultiModeDump
            do { expected = try fresh.dump.patched(with: parts, multiset: number) } catch {
                return .refused("The setup doesn't fit the SR's fields (\(error)). Nothing was written.")
            }
            guard backup(fresh.dump.encoded()) else {
                return .refused("Couldn't save a backup of the SR's Multisets, so nothing was written.")
            }

            try? await Task.sleep(for: sysExGap)
            let isAnswer: ([[UInt8]]) -> Bool = { $0.contains { $0.count > 4 && ($0[4] == 0x23 || $0[4] == 0x24) } }
            let answers = await collect(expected.encoded(), idle: idle, limit: limit, isComplete: isAnswer)
            let codes = answers.compactMap { $0.count > 4 ? $0[4] : nil }
            if codes.contains(0x24) { return .rejected }
            guard codes.contains(0x23) else { return .noAcknowledgement }

            // The SR keeps showing (and probably playing) the old data of a Multiset written while it is selected,
            // until another Multiset is selected and it is selected again (hardware, 2026-10-31: the edit page
            // showed a stale name until Multiset 30, then 31, was chosen). So do that: a neighbour, then back.
            let neighbour = number == 31 ? 30 : number + 1
            for target in [neighbour, number] {
                guard let select = try? WavestationRequest.selectMultiset(target, channel: channel) else { break }
                try? await Task.sleep(for: sysExGap)
                _ = await collect(select, idle: .milliseconds(250), limit: .seconds(1)) { _ in false }
            }

            // Writing the Multiset the SR has selected can keep it from answering for a moment (seen on the SR,
            // 2026-10-31: the reply to the check never came). So the check is tried again after short pauses.
            var check = WavestationReadOutcome.noReply
            for pause in recheckPauses {
                try? await Task.sleep(for: pause)
                check = await readLocked(channel: channel, idle: idle, limit: limit)
                if case .read = check { break }
            }
            switch check {
            case let .read(after):
                if after.dump == expected { return .written(after) }
                let differing = zip(after.dump.data, expected.data).filter { $0 != $1 }.count
                return .writtenUnchecked("The SR took the dump, but a re-read differs from what was sent (\(differing) bytes). Choose Refresh to see what it holds.")
            case .noReply, .notConnected:
                return .writtenUnchecked("The SR took the dump, but didn't answer when it was checked. Choose Refresh to see what it holds.")
            case let .badData(detail):
                return .writtenUnchecked("The SR took the dump, but its re-read could not be used (\(detail)). Choose Refresh to see what it holds.")
            }
        }
    }

    // MARK: Selecting a Multiset

    /// Selects Multiset `number` (0 to 31) on the SR (`5B` for 0 to 15, `63` for 16 to 31). The SR answers nothing, so this
    /// waits a moment and reports whether it could be sent.
    func selectMultiset(_ number: Int, channel: Int) async -> Bool {
        guard session != nil, destination != nil, let message = try? WavestationRequest.selectMultiset(number, channel: channel) else { return false }
        return await withExclusive {
            _ = await collect(message, idle: .milliseconds(250), limit: .seconds(1)) { _ in false }
            return true
        }
    }

    // MARK: Backing up and restoring

    /// Gives up waiting for the reply now arriving. The SR cannot be told to stop, so it keeps sending, but nothing waits on it.
    func abandonExchange() { abandoned = true }

    /// Sends each request in turn and gathers its replies (a request is complete when every function in `expected` has
    /// arrived, or the SR has been quiet for `idle`). Live sends are held throughout.
    func fetchBackup(_ requests: [WavestationBackup.Request], channel: Int, idle: Duration = .seconds(5), limit: Duration = .seconds(300),
                     progress: @Sendable (String) -> Void) async -> WavestationFetchOutcome {
        guard session != nil, destination != nil else { return .notConnected }
        return await withExclusive { await fetchLocked(requests, channel: channel, idle: idle, limit: limit, progress: progress) }
    }

    private func fetchLocked(_ requests: [WavestationBackup.Request], channel: Int, idle: Duration, limit: Duration,
                             progress: @Sendable (String) -> Void) async -> WavestationFetchOutcome {
        var kept: [[UInt8]] = []
        for (index, request) in requests.enumerated() {
            progress("Reading \(index + 1) of \(requests.count) from the SR")
            let have: ([[UInt8]]) -> Bool = { messages in
                request.expected.allSatisfy { function in
                    messages.contains { Self.isWavestationReply($0, channel: channel) && $0[4] == function }
                }
            }
            let got = await collect(request.bytes, idle: idle, limit: limit, isComplete: have)
            if abandoned { return .failed("Stopped waiting.") }
            guard have(got) else {
                let missing = request.expected.filter { function in !got.contains { Self.isWavestationReply($0, channel: channel) && $0[4] == function } }
                let names = missing.map { String($0, radix: 16, uppercase: true) }.joined(separator: ", ")
                return .failed("The SR did not send everything asked for (missing \(names)). Check it is on, in Multi or Performance mode and not busy.")
            }
            kept += got.filter { Self.isWavestationReply($0, channel: channel) && request.expected.contains($0[4]) }
            try? await Task.sleep(for: sysExGap)
        }
        do { return .fetched(try WavestationBackup(messages: kept)) } catch {
            return .failed("The SR sent data that did not check out (\(error)).")
        }
    }

    /// Puts `backup` back on the SR, in the order it was captured:
    /// 1. Addresses it to `channel` and reads the same parts from the SR; if they cannot be read or `saveSafety` cannot
    ///    save them, nothing is sent.
    /// 2. Sends the messages one at a time, waiting for `23` (loaded) or `24` (error) after each, and stops at the first
    ///    `24` or silence.
    /// 3. Reads the parts again and compares them byte for byte with what was sent.
    func restoreBackup(_ backup: WavestationBackup, channel: Int, saveSafety: @Sendable (WavestationBackup) -> Bool,
                       idle: Duration = .seconds(5), progress: @Sendable (String) -> Void) async -> WavestationRestoreOutcome {
        guard session != nil, destination != nil else { return .notConnected }
        let outgoing: WavestationBackup
        do { outgoing = try backup.readdressed(toChannel: channel) } catch { return .refused("The file could not be addressed to the SR (\(error)).") }
        let requests = outgoing.requests(channel: channel)
        return await withExclusive {
            progress("Backing up what the SR holds now")
            switch await fetchLocked(requests, channel: channel, idle: idle, limit: .seconds(300), progress: progress) {
            case let .fetched(current):
                guard saveSafety(current) else { return .refused("Couldn't save a backup of what the SR holds now, so nothing was sent.") }
            case let .failed(why):
                return .refused("Nothing was sent, because what the SR holds now could not be backed up first. \(why)")
            case .notConnected:
                return .notConnected
            }

            let isAnswer: ([[UInt8]]) -> Bool = { $0.contains { $0.count > 4 && ($0[4] == 0x23 || $0[4] == 0x24) } }
            for (index, message) in outgoing.messages.enumerated() {
                progress("Sending \(index + 1) of \(outgoing.messages.count) to the SR")
                try? await Task.sleep(for: sysExGap)
                let wire = Double(message.bytes.count) / sysExBytesPerSecond
                let answers = await collect(message.bytes, idle: idle, limit: .seconds(wire + 60), isComplete: isAnswer)
                let codes = answers.compactMap { $0.count > 4 ? $0[4] : nil }
                if codes.contains(0x24) { return .rejected(index: index) }
                if !codes.contains(0x23) { return .noAcknowledgement(index: index) }
                if abandoned { return .restoredUnchecked("Stopped waiting before the read-back.") }
            }

            progress("Reading back to check")
            try? await Task.sleep(for: .seconds(1))
            switch await fetchLocked(requests, channel: channel, idle: idle, limit: .seconds(300), progress: progress) {
            case let .fetched(after):
                let differing = outgoing.differences(from: after)
                return differing.isEmpty ? .restored
                    : .restoredUnchecked("The SR took the data, but a read-back differs from the file in: \(differing.joined(separator: ", ")).")
            case let .failed(why):
                return .restoredUnchecked("The SR took the data, but it could not be read back to check. \(why)")
            case .notConnected:
                return .notConnected
            }
        }
    }
}
