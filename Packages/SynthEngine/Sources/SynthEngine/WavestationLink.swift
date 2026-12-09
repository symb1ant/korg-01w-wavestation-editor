// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Korg01WProtocol
import MIDITransport
import Observation
import WavestationProtocol

/// Where the Wavestation SR connection stands, for the light and the text beside it.
public enum WavestationStatus: Equatable, Sendable {
    /// Switched off in MIDI Setup.
    case disabled
    /// Switched on, but no output chosen.
    case idle
    case connecting
    case connected(channel: Int)
    /// Ports are open but the SR did not answer on this channel.
    case noReply(channel: Int?)
    case portMissing(String)
    case failed(String)
}

public enum WavestationRefreshStatus: Equatable, Sendable {
    case idle
    case refreshing
    case done
    case failed(String)
}

/// Where a Send Setup stands, for the message beside the Multiset readout.
public enum WavestationWriteStatus: Equatable, Sendable {
    case idle
    case sending
    /// Written, and a re-read matched.
    case done(String)
    /// Written but not confirmed, or not written: the text says which and why.
    case unchecked(String)
    case failed(String)
}

/// The controls on a Wavestation strip that the app can change live.
public enum WavestationField: Hashable, Sendable {
    case level, program, pan
}

/// The Wavestation SR's side of the window: its saved settings, its ports, whether it answers, and the
/// active Multiset's 16 parts. It owns its own CoreMIDI session (through `WavestationEngine`), so nothing
/// it does can disturb the 01/W's. Edits are heard at once through live MIDI (CC7, CC10, Program Change)
/// and are **not** stored on the SR until Send Setup writes them.
@MainActor
@Observable
public final class WavestationLink {
    public private(set) var profile: SynthProfile
    public private(set) var outputs: [PortChoice] = []
    public private(set) var inputs: [PortChoice] = []
    public private(set) var status: WavestationStatus
    public private(set) var isDetecting = false
    /// What the last Detect found, for the MIDI Setup card.
    public private(set) var detectMessage: String?

    /// The 16 parts as the window shows them: what the SR stored at the last Refresh, with live edits on top.
    public private(set) var parts: [WavestationPart] = (1 ... 16).map {
        WavestationPart(channel: $0, enable: 1, bank: 0, program: 0, level: 127, output: 0)
    }
    /// What the SR held at the last Refresh; nil before the first one.
    public private(set) var stored: [WavestationPart]?
    /// The current Multiset, 0–31 as the panel numbers them, and its name.
    public private(set) var multisetNumber: Int?
    public private(set) var multisetName: String?
    public private(set) var refreshStatus: WavestationRefreshStatus = .idle
    public internal(set) var writeStatus: WavestationWriteStatus = .idle
    /// The SR's mode at the last Refresh or health check; nil until one has read it.
    public private(set) var mode: WavestationMode?
    /// The last pan sent live to each channel (CC10, 0–127). The stored output/pan value is a different
    /// kind of number (0–15, meaning unverified), so the two are not compared.
    public private(set) var livePans: [Int?] = Array(repeating: nil, count: 16)

    /// The saved Multiset setups, loaded by `reloadLibrary()`.
    public internal(set) var savedSetups: [MultisetSetup] = []
    /// Library files that could not be read; they are left alone.
    public internal(set) var libraryProblems: [String] = []
    /// The setup last saved or loaded, which the strips are compared with for "edited".
    public internal(set) var currentSetupID: UUID?
    /// Your own names for the 16 parts, saved with a setup. The SR has no field for them.
    public internal(set) var labels: [String] = Array(repeating: "", count: 16)
    /// The 32 Multisets' names from the last read (empty before one), for the Multiset list.
    public internal(set) var multisetNames: [String] = []
    @ObservationIgnored var setupBaseline: [WavestationPart]?
    @ObservationIgnored var labelsBaseline: [String]?
    /// The `62` dump the stored Multiset was read from, kept to patch when a setup is saved or exported.
    @ObservationIgnored var storedDump: [UInt8]?
    @ObservationIgnored let library: MultisetLibrary

    @ObservationIgnored private let engine: WavestationEngine
    /// Backs up and restores everything the SR stores, under `Library/WavestationSR` in the app's folder.
    @ObservationIgnored public let librarian: WavestationLibrarian
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let probeTimeout: Duration
    @ObservationIgnored private let readIdleTimeout: Duration
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var portsChangedTask: Task<Void, Never>?
    @ObservationIgnored private var portsChangedWhileConnecting = false
    @ObservationIgnored fileprivate var isPreview = false

    /// - Parameters:
    ///   - probeTimeout: how long to wait for the SR to answer one request.
    ///   - readIdleTimeout: how long a Multiset read waits in silence before giving up.
    ///   - backupIdleTimeout: the same for the library's backups and restores, whose dumps are large and slow.
    public init(defaults: UserDefaults = .standard, probeTimeout: Duration = .seconds(1.5),
                readIdleTimeout: Duration = .milliseconds(1500),
                sysExBytesPerSecond: Double = 3_125, backupIdleTimeout: Duration = .seconds(5),
                libraryFolder: URL = SetupLibrary.defaultFolder) {
        library = MultisetLibrary(folder: libraryFolder)
        let profile = SynthProfileStore.load(from: defaults)[.wavestationSR]
        self.profile = profile
        self.defaults = defaults
        self.probeTimeout = probeTimeout
        self.readIdleTimeout = readIdleTimeout
        engine = WavestationEngine(sysExBytesPerSecond: sysExBytesPerSecond)
        status = Self.initialStatus(for: profile)
        let box = LinkBox()
        librarian = WavestationLibrarian(
            engine: engine, folder: libraryFolder.appendingPathComponent("Library/WavestationSR", isDirectory: true), idle: backupIdleTimeout,
            channel: { box.link?.globalChannel },
            unavailable: {
                guard let link = box.link else { return "Not available." }
                if link.isPreview { return "Not available in a preview." }
                if !link.isConnected { return "Connect to the Wavestation SR first." }
                if link.refreshStatus == .refreshing || link.writeStatus == .sending { return "Wait for the current exchange to finish." }
                return nil
            })
        box.link = self
    }

    public var isEnabled: Bool { profile.isEnabled }

    /// Whether the SR is monitored in mono (see `SynthProfile.isMono`).
    public var isMono: Bool { profile.isMono }

    /// True when the SR is known to be in a mode where Multi controls do nothing. An unread or unfamiliar
    /// mode does not count, so a surprise never locks the page.
    public var isInPerformanceMode: Bool { mode == .performance }
    public var isConnected: Bool {
        if case .connected = status { true } else { false }
    }

    /// The channel in use, once connected.
    public var globalChannel: Int? {
        if case let .connected(channel) = status { channel } else { nil }
    }

    public var selectedOutputIsMissing: Bool {
        profile.output.map { sel in !outputs.contains { $0.uniqueID == sel.uniqueID || $0.name == sel.name } } ?? false
    }

    public var selectedInputIsMissing: Bool {
        profile.input.map { sel in !inputs.contains { $0.uniqueID == sel.uniqueID || $0.name == sel.name } } ?? false
    }

    /// Opens CoreMIDI and connects if the synth is switched on. Run it from the window's `.task`.
    ///
    /// There is no timer: the app never checks on the SR by itself. A System Setup request makes the SR send three SysEx
    /// messages, and sent every few seconds that audibly disturbs its MIDI clock. The SR is checked only when something
    /// happens: on connecting, on a Refresh or Send Setup (which read it anyway), when a setting changes (that reconnects),
    /// and when you switch to its page (`checkConnection`).
    public func start() async {
        reloadLibrary()
        await prepare()
        await reconnect()
    }

    /// Opens CoreMIDI and lists the ports, without connecting.
    func prepare() async {
        guard !isPreview else { return }
        await engine.start { [weak self] in
            Task { @MainActor in self?.portsChanged() }
        }
        refreshPorts()
    }

    // MARK: Settings

    public func refreshPorts() {
        guard !isPreview else { return }
        outputs = MIDIPorts.destinations().map { PortChoice(uniqueID: $0.uniqueID, name: $0.name) }
        inputs = MIDIPorts.sources().map { PortChoice(uniqueID: $0.uniqueID, name: $0.name) }
    }

    /// Choosing an output also chooses the input on the same device, as with a real interface.
    public func selectOutput(_ choice: PortChoice?) async {
        guard !isPreview else { return }
        var input = profile.input
        if let choice {
            if let destination = MIDIPorts.find(uniqueID: choice.uniqueID, name: choice.name, in: MIDIPorts.destinations()),
               let source = MIDIPorts.matchingSource(for: destination) {
                input = PortSelection(source)
            }
        } else {
            input = nil
        }
        change { profile in
            profile.output = choice.map { PortSelection(uniqueID: $0.uniqueID, name: $0.name) }
            profile.input = input
        }
        await reconnect()
    }

    public func selectInput(_ choice: PortChoice?) async {
        guard !isPreview else { return }
        change { $0.input = choice.map { PortSelection(uniqueID: $0.uniqueID, name: $0.name) } }
        await reconnect()
    }

    public func setEnabled(_ enabled: Bool) async {
        guard !isPreview, enabled != profile.isEnabled else { return }
        change { $0.isEnabled = enabled }
        await reconnect()
    }

    /// Fixes the global channel (1–16).
    public func setFixedChannel(_ channel: Int) async {
        guard !isPreview else { return }
        let clamped = min(max(channel, 1), 16)
        guard profile.globalChannel != .fixed(clamped) else { return }
        change { $0.globalChannel = .fixed(clamped) }
        detectMessage = nil
        await reconnect()
    }

    /// Asks the SR on each channel in turn, keeps the first that answers, and says what happened.
    public func detectChannel() async {
        guard !isPreview, profile.isEnabled, !isDetecting else { return }
        guard await open() else { return }
        isDetecting = true
        generation += 1
        let mine = generation
        status = .connecting
        detectMessage = "Asking on channels 1 to 16…"
        let found = await engine.detectChannel(timeout: probeTimeout)
        isDetecting = false
        guard mine == generation else { return }
        if let found {
            change { $0.globalChannel = .fixed(found) }
            detectMessage = "Found on channel \(found)."
            status = .connected(channel: found)
            await refresh()
        } else {
            detectMessage = "No answer on any channel. Check the cables and the SR's MIDI settings."
            status = .noReply(channel: nil)
        }
    }

    // MARK: Reading and live control

    /// Reads the SR's stored Multiset and shows it, replacing any live edits on screen. The SR itself
    /// keeps sounding whatever was sent live until it is changed on the panel or reloaded.
    public func refresh() async {
        guard !isPreview, let channel = globalChannel, refreshStatus != .refreshing, !librarian.isBusy else { return }
        refreshStatus = .refreshing
        switch await engine.readMultiset(channel: channel, idle: readIdleTimeout) {
        case let .read(snapshot):
            parts = snapshot.parts
            stored = snapshot.parts
            multisetNumber = snapshot.multisetNumber
            multisetName = snapshot.name
            storedDump = snapshot.dump.encoded()
            multisetNames = Self.names(in: snapshot.dump)
            if let read = snapshot.mode { mode = read }
            livePans = Array(repeating: nil, count: 16)
            refreshStatus = .done
            panAllLeft()
        case .noReply:
            refreshStatus = .failed("The SR didn't send its Multisets. Check the cables and that it isn't busy.")
        case let .badData(detail):
            refreshStatus = .failed("The SR's reply could not be used (\(detail)).")
        case .notConnected:
            refreshStatus = .failed("Not connected to the Wavestation SR.")
        }
    }

    /// Turns the mono setting on or off. Turning it on pans every channel hard left at once (CC10 = 0); turning it
    /// off leaves the pans where they are, because what they were before is not known.
    public func setMono(_ on: Bool) {
        guard profile.isMono != on else { return }
        change { $0.isMono = on }
        if on { panAllLeft() }
    }

    /// Pan 0 on all 16 channels, live. A pan sent live is not stored, so this runs again whenever the SR's
    /// state may have been reloaded (after a Refresh and after a Send Setup).
    private func panAllLeft() {
        guard isMono else { return }
        for channel in 1 ... 16 {
            livePans[channel - 1] = 0
            sendLive(.controller(channel: channel - 1, number: Controller.pan), [.pan(channel: channel - 1, 0)])
        }
    }

    /// Whether Send Setup can run now, and if not, why (for the button's tooltip).
    public var sendSetupDisabledReason: String? {
        if isPreview { return "Not available in a preview." }
        if !isConnected { return "Connect to the Wavestation SR first." }
        if isInPerformanceMode { return "Switch the SR to Multi mode first." }
        if refreshStatus == .refreshing || writeStatus == .sending || librarian.isBusy { return "Wait for the current exchange to finish." }
        if refreshStatus != .done || multisetNumber == nil { return "Choose Refresh first, so the app knows which Multiset the SR is on." }
        return nil
    }

    /// Writes the strips into the Multiset the SR is on, with a Multi dump: saves a backup of the SR's
    /// Multisets first, sends only that Multiset's 16 parts, and re-reads to check. Replaces what the SR
    /// stores for that Multiset (the backup is in `Backups/WavestationSR`).
    public func sendSetup() async {
        guard sendSetupDisabledReason == nil, let channel = globalChannel, let number = multisetNumber else { return }
        writeStatus = .sending
        let library = library
        let outcome = await engine.writeMultiset(channel: channel, number: number, parts: parts) { library.saveBackup($0) }
        switch outcome {
        case let .written(snapshot):
            stored = snapshot.parts
            storedDump = snapshot.dump.encoded()
            multisetNames = Self.names(in: snapshot.dump)
            multisetName = snapshot.name
            writeStatus = .done("Setup sent and checked.")
            panAllLeft()
        case let .writtenUnchecked(message): writeStatus = .unchecked(message)
        case let .refused(message): writeStatus = .failed(message)
        case .rejected: writeStatus = .failed("The SR refused the dump (a load error). Nothing was changed; your backup is in the library folder.")
        case .noAcknowledgement: writeStatus = .failed("The SR didn't answer the dump. Choose Refresh to see what it holds.")
        case .notConnected: writeStatus = .failed("Not connected to the Wavestation SR.")
        }
    }

    /// Sets a part's level (0–127) and sends it live as CC7.
    public func setLevel(_ value: Int, channel: Int) {
        guard (1 ... 16).contains(channel) else { return }
        let level = min(max(value, 0), 127)
        parts[channel - 1].level = level
        sendLive(.controller(channel: channel - 1, number: Controller.volume), [.volume(channel: channel - 1, level)])
    }

    /// Sends a pan position (0–127, 64 centre) live as CC10. The SR obeys CC10 in Multi mode only.
    public func setPan(_ value: Int, channel: Int) {
        guard (1 ... 16).contains(channel), !isMono else { return } // in mono the pan is held hard left
        let pan = min(max(value, 0), 127)
        livePans[channel - 1] = pan
        sendLive(.controller(channel: channel - 1, number: Controller.pan), [.pan(channel: channel - 1, pan)])
    }

    /// Changes a part's program number (0–127) live with a Program Change, in whatever bank the part is
    /// already in. Bank Select (CC32 0–5, pairs such as RAM1/RAM2) is not sent: how a stored bank number
    /// maps onto it is **unverified**.
    public func setProgram(_ value: Int, channel: Int) {
        guard (1 ... 16).contains(channel) else { return }
        let program = min(max(value, 0), WavestationBanks.performancesPerBank - 1)
        parts[channel - 1].program = program
        sendSound(channel: channel)
    }

    /// Chooses a sound: a bank (0 to 11) and a program (0 to 49) together, sent live as one Bank Select and Program Change. This
    /// is what the strip's sound menu does.
    public func setSound(bank: Int, program: Int, channel: Int) {
        guard (1 ... 16).contains(channel), WavestationBanks.isKnown(bank) else { return }
        parts[channel - 1].bank = bank
        parts[channel - 1].program = min(max(program, 0), WavestationBanks.performancesPerBank - 1)
        sendSound(channel: channel)
    }

    /// Sets a part's bank (0 to 11) and sends it live, keeping the program number. A part's stored bank and program are
    /// one sound, so this sends Bank Select and the Program Change together.
    public func setBank(_ value: Int, channel: Int) {
        guard (1 ... 16).contains(channel), WavestationBanks.isKnown(value) else { return }
        parts[channel - 1].bank = value
        sendSound(channel: channel)
    }

    /// Bank Select and Program Change for the part's current bank and program. A bank outside the twelve known cannot be
    /// reached by Bank Select, so nothing is sent for it.
    private func sendSound(channel: Int) {
        let part = parts[channel - 1]
        guard WavestationBanks.isKnown(part.bank) else { return }
        sendLive(.program(channel: channel - 1),
                 WavestationBanks.selection(bank: part.bank, program: part.program, channel: channel - 1), priority: .nearLive)
    }

    /// How far a strip's value can be trusted. Before a Refresh nothing is known; after one a value is
    /// `synced` while it matches what the SR stored, and `live` once changed (heard, but not stored).
    /// A pan has no stored twin to compare with, so it is `live` once sent and `unknown` until then.
    public func state(of field: WavestationField, channel: Int) -> FieldState {
        guard (1 ... 16).contains(channel), let stored else { return .unknown }
        let now = parts[channel - 1], before = stored[channel - 1]
        switch field {
        case .level: return now.level == before.level ? .synced : .live
        case .program: return now.program == before.program && now.bank == before.bank ? .synced : .live
        case .pan: return livePans[channel - 1] == nil ? .unknown : .live
        }
    }

    private func sendLive(_ key: ControlKey, _ messages: [ChannelMessage], priority: SendPriority = .live) {
        guard !isPreview, isConnected else { return }
        engine.submit(key, messages, priority: priority)
    }

    // MARK: Connecting

    public func reconnect() async {
        await connect()
        // Ports changed while that was running: if the SR's output is not the one now open, connect once more.
        while portsChangedWhileConnecting {
            portsChangedWhileConnecting = false
            guard profile.isEnabled, profile.output != nil, status != .connecting else { return }
            if await engine.isStillOpen(for: profile.output) { return }
            await connect()
        }
    }

    private func connect() async {
        guard !isPreview else { return }
        generation += 1
        let mine = generation
        guard profile.isEnabled else {
            await engine.close()
            status = .disabled
            return
        }
        guard profile.output != nil else {
            await engine.close()
            status = .idle
            return
        }
        status = .connecting
        guard await open() else { return }
        let channel: Int
        if let fixed = profile.fixedChannel {
            channel = fixed
        } else {
            guard let found = await engine.detectChannel(timeout: probeTimeout) else {
                if mine == generation { status = .noReply(channel: nil) }
                return
            }
            channel = found
        }
        let answered = await engine.probe(channel: channel, timeout: probeTimeout)
        guard mine == generation else { return }
        status = answered ? .connected(channel: channel) : .noReply(channel: channel)
        if answered { await refresh() }
    }

    /// Opens the ports, setting `status` and returning false if they would not open.
    private func open() async -> Bool {
        switch await engine.open(output: profile.output, input: profile.input) {
        case .opened: return true
        case let .portMissing(name): status = .portMissing(name)
        case let .failed(message): status = .failed(message)
        }
        return false
    }

    /// After a plug or unplug: waits for CoreMIDI's burst of notifications to settle, then reconnects only if this synth's own
    /// ports moved. Another device coming or going leaves it alone. CoreMIDI says the set of devices changed (also when this app opens or closes its own ports). Reconnects only if the SR's
    /// output is no longer the one that is open. A change that arrives while a connect is already running is noted and checked
    /// once that connect ends, instead of starting a second connect on top of it (which threw the first one's answer away
    /// and sent every request twice).
    func portsChanged() {
        portsChangedTask?.cancel()
        portsChangedTask = Task {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            refreshPorts()
            guard profile.isEnabled, profile.output != nil else { return }
            if status == .connecting { portsChangedWhileConnecting = true; return }
            if await engine.isStillOpen(for: profile.output) { return }
            await reconnect()
        }
    }

    /// Checks that the SR still answers, once, when asked: the page was just shown, for example. Sends one System Setup request
    /// (and one more if the first gets no answer, so a busy moment is not taken for a missing synth). An answer shows the SR
    /// as connected and updates its mode; if it had been marked as not answering, the Multiset is read again. No answer to
    /// both marks it as not answering. Does nothing while another exchange is running, or if the synth is off or has no ports.
    public func checkConnection() async {
        guard !isPreview, profile.isEnabled, !isDetecting, refreshStatus != .refreshing, writeStatus != .sending else { return }
        let channel: Int
        let wasConnected: Bool
        switch status {
        case let .connected(c): channel = c; wasConnected = true
        case let .noReply(c?): channel = c; wasConnected = false
        case .portMissing, .failed, .idle, .connecting, .disabled, .noReply(nil):
            await reconnect() // not connected at all: try the whole connection again
            return
        }
        let mine = generation
        var answer = await engine.check(channel: channel, timeout: probeTimeout)
        if answer == nil { answer = await engine.check(channel: channel, timeout: probeTimeout) }
        guard mine == generation else { return }
        if let answer {
            if let read = answer.mode { mode = read }
            status = .connected(channel: channel)
            if !wasConnected { await refresh() }
        } else {
            status = .noReply(channel: channel)
        }
    }

    private func change(_ edit: (inout SynthProfile) -> Void) {
        profile = SynthProfileStore.update(.wavestationSR, in: defaults, edit)
    }

    private static func initialStatus(for profile: SynthProfile) -> WavestationStatus {
        if !profile.isEnabled { .disabled } else if profile.output == nil { .idle } else { .connecting }
    }
}

extension WavestationLink {
    /// Sets the mode shown, for previews and tests only (a real link reads it from the SR).
    public func setModeForPreview(_ mode: WavestationMode?) { self.mode = mode }

    /// A link that never opens CoreMIDI, for SwiftUI previews, render tests and windows built without a
    /// Wavestation. It starts switched off, so the window looks as it did with the 01/W alone.
    public static func inert(status: WavestationStatus = .disabled, enabled: Bool = false, sampleMultiset: Bool = false,
                               outputs: [PortChoice] = [PortChoice(uniqueID: 21, name: "USB MIDI Interface")]) -> WavestationLink {
        let suite = "WavestationLink.preview.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defaults.removePersistentDomain(forName: suite)
        // A folder of its own, so a preview or test never reads or writes the developer's library.
        let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("WavestationLink.preview.\(UUID().uuidString)")
        let link = WavestationLink(defaults: defaults, libraryFolder: folder)
        link.isPreview = true
        link.profile.isEnabled = enabled
        link.profile.output = outputs.first.map { PortSelection(uniqueID: $0.uniqueID, name: $0.name) }
        link.profile.input = link.profile.output
        link.outputs = outputs
        link.inputs = outputs
        link.status = status
        if sampleMultiset {
            let sample = (1 ... 16).map { WavestationPart(channel: $0, enable: $0 <= 12 ? 1 : 0, bank: 1 + $0 % 2, program: 3 * $0, level: 127 - 5 * $0, output: 0) }
            link.parts = sample
            link.stored = sample
            link.labels = (0 ..< 16).map { ["Lead", "Pad", "Bass", "Keys", "Strings", "Drums"].indices.contains($0) ? ["Lead", "Pad", "Bass", "Keys", "Strings", "Drums"][$0] : "" }
            link.multisetNumber = 3
            link.multisetName = "Studio Stack"
            link.refreshStatus = .done
            link.mode = .multi
        }
        return link
    }
}

// MARK: Saved setups

public enum WavestationSetupError: Error, Equatable, CustomStringConvertible {
    /// There is nothing to save yet: the SR's Multiset has not been read.
    case notRead
    /// The imported file holds no Multi Mode Setup SR Expanded (`62`) message.
    case noMultisetDump
    case invalid(String)

    public var description: String {
        switch self {
        case .notRead: "Read the SR's Multiset first (Refresh), so the setup has its dump to build on."
        case .noMultisetDump: "The file has no Wavestation Multiset dump (a 62 message)."
        case let .invalid(detail): "The setup could not be used (\(detail))."
        }
    }
}

extension WavestationLink {
    /// Whether the strips differ from the setup last saved or loaded.
    public var setupIsModified: Bool {
        guard let baseline = setupBaseline else { return false }
        return parts != baseline || labels != (labelsBaseline ?? labels)
    }

    /// The longest label kept: it has to stay readable on a strip, and it is shown on one line.
    public static let labelLimit = 24

    /// Names a part ("Strings", "Bass") for the strip and the saved setup. Kept in the library only: the SR has no field
    /// for it, so nothing is sent. The text is cut to `labelLimit` as it is typed; spaces are left alone so a name of two words
    /// can be typed, and `trimLabel` drops the ends once the editing is over.
    public func setLabel(_ text: String, channel: Int) {
        guard (1 ... 16).contains(channel) else { return }
        let limited = String(text.prefix(Self.labelLimit))
        guard labels[channel - 1] != limited else { return }
        labels[channel - 1] = limited
    }

    /// Drops leading and trailing spaces from a label (called when its editing ends).
    public func trimLabel(channel: Int) {
        guard (1 ... 16).contains(channel) else { return }
        setLabel(labels[channel - 1].trimmingCharacters(in: .whitespacesAndNewlines), channel: channel)
    }

    public var currentSetupName: String {
        savedSetups.first { $0.id == currentSetupID }?.name ?? multisetName?.trimmingCharacters(in: .whitespaces) ?? "Multiset"
    }

    public func reloadLibrary() {
        let listing = library.list()
        savedSetups = listing.setups
        libraryProblems = listing.problems
        if let id = currentSetupID, !listing.setups.contains(where: { $0.id == id }) { currentSetupID = nil; setupBaseline = nil; labelsBaseline = nil }
    }

    /// The strips as they are now, as a setup built on the dump the SR sent. Not saved.
    private func makeSetup(name: String) throws -> MultisetSetup {
        guard let storedDump, let multisetNumber else { throw WavestationSetupError.notRead }
        return MultisetSetup(name: name, multisetNumber: multisetNumber, multisetName: multisetName ?? "", parts: parts,
                             labels: labels, templateDump: Data(storedDump))
    }

    /// Saves the strips as a new setup and makes it the current one. Sends nothing.
    @discardableResult
    public func saveAsNewSetup(name: String) throws -> MultisetSetup {
        let setup = try makeSetup(name: name)
        try library.save(setup)
        currentSetupID = setup.id
        setupBaseline = setup.parts
        labelsBaseline = setup.labels
        reloadLibrary()
        return setup
    }

    /// Saves the strips into the current setup, keeping its name and identity.
    public func saveChanges() throws {
        guard let id = currentSetupID else { return }
        var setup = try library.load(id: id)
        setup.parts = parts
        setup.labels = labels
        setup.modifiedAt = Setup.wholeSeconds(Date())
        try library.save(setup)
        setupBaseline = setup.parts
        labelsBaseline = setup.labels
        reloadLibrary()
    }

    /// Puts a setup's values on the strips. Nothing is sent to the SR: the strips show "not sent" for
    /// whatever differs from what the SR holds, and Send Setup (the next step) would write it.
    public func loadSetup(_ setup: MultisetSetup) {
        parts = setup.parts
        labels = setup.labels
        currentSetupID = setup.id
        setupBaseline = setup.parts
        labelsBaseline = setup.labels
        livePans = Array(repeating: nil, count: 16)
    }

    public func renameSetup(_ id: UUID, to name: String) throws {
        try library.rename(id: id, to: name)
        reloadLibrary()
    }

    @discardableResult
    public func duplicateSetup(_ setup: MultisetSetup) throws -> MultisetSetup {
        let copy = try library.duplicate(setup)
        reloadLibrary()
        return copy
    }

    public func deleteSetup(_ id: UUID) throws {
        try library.delete(id: id)
        if currentSetupID == id { currentSetupID = nil; setupBaseline = nil; labelsBaseline = nil }
        reloadLibrary()
    }

    /// The setup patched into its own dump, as `.syx` bytes (the `62` message alone; whether the SR takes
    /// it back on its own is untested).
    public func exportSyx(of setup: MultisetSetup) throws -> Data {
        do { return Data(try setup.exportedDump().encoded()) } catch { throw WavestationSetupError.invalid("\(error)") }
    }

    /// Makes a setup from a `.syx` file holding a `62` dump, reading the part values of the Multiset the
    /// SR currently has (or Multiset 0 before a Refresh). Saves it; does not load it.
    @discardableResult
    public func importSyx(_ data: Data, name: String) throws -> MultisetSetup {
        let messages = WavestationMessage.split([UInt8](data))
        guard let bytes = messages.first(where: { $0.count > 4 && $0[4] == WavestationMessage.multiModeSetupSR }) else {
            throw WavestationSetupError.noMultisetDump
        }
        do {
            let dump = try MultiModeDump(parsing: bytes)
            let index = multisetNumber ?? 0
            let multiset = try dump.multiset(index)
            let outputs = try dump.outputs(index) ?? []
            let imported = multiset.parts.enumerated().map { i, p in
                WavestationPart(channel: i + 1, enable: Int(p.enable), bank: Int(p.bank), program: Int(p.program), level: Int(p.level),
                                output: outputs.indices.contains(i) ? Int(outputs[i]) : 0)
            }
            let setup = MultisetSetup(name: name, multisetNumber: index, multisetName: try dump.name(index) ?? "", parts: imported,
                                      templateDump: Data(bytes))
            try library.save(setup)
            reloadLibrary()
            return setup
        } catch let error as WavestationSetupError {
            throw error
        } catch {
            throw WavestationSetupError.invalid("\(error)")
        }
    }
}

// MARK: Performance names

extension WavestationLink {
    /// The name of the sound a part stores (its bank and program), or nil for the card slot.
    public func soundName(bank: Int, program: Int) -> String? { PerformanceNames.name(bank: bank, program: program) }
}

// MARK: Multiset selection and messages

extension WavestationLink {
    /// The 32 names in a `62` dump, trimmed ("Multiset    31" stays as the SR spells it, without the padding).
    static func names(in dump: MultiModeDump) -> [String] {
        (0 ..< 32).map { index in
            ((try? dump.name(index)) ?? nil)?.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{A0}"))) ?? ""
        }
    }

    /// Whether the strips differ from what the SR holds (a level, pan or sound changed live and not sent): choosing another
    /// Multiset or reading the SR again would throw those changes away, so the window asks first.
    public var hasUnsentChanges: Bool {
        guard let stored else { return false }
        return parts != stored
    }

    /// Why Refresh is unavailable, or nil. For the button's tooltip, as on the 01/W.
    public var refreshDisabledReason: String? {
        if isPreview { return "Not available in a preview." }
        if !isConnected { return "Connect to the Wavestation SR first." }
        if refreshStatus == .refreshing || writeStatus == .sending { return "Wait for the current exchange to finish." }
        return nil
    }

    /// Selects Multiset `number` (0 to 31) on the SR and reads it. This changes the SR's own selection, so what plays on
    /// its channels changes too.
    public func selectMultiset(_ number: Int) async {
        guard !isPreview, let channel = globalChannel, isConnected, (0 ... 31).contains(number), !isInPerformanceMode,
              refreshStatus != .refreshing, writeStatus != .sending else { return }
        guard await engine.selectMultiset(number, channel: channel) else { return }
        try? await Task.sleep(for: .milliseconds(300)) // let the SR switch before asking which one it is on
        await refresh()
    }

    /// Clears a failed Refresh message. (A finished Refresh has no message, and its status is what lets Send Setup run.)
    public func dismissRefreshStatus() {
        if case .failed = refreshStatus { refreshStatus = .idle }
    }

    /// Clears the Send Setup message.
    public func dismissWriteStatus() {
        if writeStatus != .sending { writeStatus = .idle }
    }
}

/// Lets the librarian, built while the link is still being set up, reach the link afterwards.
@MainActor
private final class LinkBox {
    weak var link: WavestationLink?
}
