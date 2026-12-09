// SPDX-License-Identifier: GPL-3.0-or-later
// ws-capture: list MIDI ports, send Wavestation SR SysEx requests, and save every reply as a .syx
// file in Fixtures/wavestation/.
//
// Run from the repo root:
//   swift run --package-path Packages/MIDITransport ws-capture --list
//   swift run --package-path Packages/MIDITransport ws-capture --out N [--in N] [--channel 2]
//       --request multi | system | perfs:BANK | select:N | raw:HEX | listen   (repeat --request for several)
//       [--idle SECONDS] [--first-reply SECONDS] [--force]
//
// Requests (Korg's MIDI implementation, in the owner's manual: Appendix 4, printed pp. 163-171):
//   multi     06  Multi Mode Setup Dump Request       (expect 55, 5E and 62)
//   system    0E  System Setup Dump Request           (reply codes not confirmed yet)
//   perfs:N   1D  All Performance Dump Request, bank N (0..11)   (expect 4D)
//   select:N  5B/63  Multi Mode Setup Select, Multiset N (1..32); waits 1 s for any reply
//   all       0F  All Data Dump Request (about 423 KB; the panel's ALL takes about 65 s, so pass --idle 10)
//   patches:N 1C  All Patch Dump Request, bank N (0..11)   (expect 4C)
//   waveseq:N 0C  Wave Sequence Dump Request, bank N (0..11)   (expect 54)
//   map       07  Performance Map Dump Request        (expect 5D, 5F and 60)
//   scales    08  Micro Tune Scales Dump Request      (expect 5A)
//   raw:HEX   send exactly these bytes, e.g. "raw:F0 42 31 28 5B 01 F7"; waits 1 s for any reply
//   listen        send nothing; record everything the SR sends until you press Enter
//
// The appendix sends 23 (Data Load Completed) and 24 (Data Load Error) after the SR *receives* a
// data message, not after a request, so a request is not answered with them. A request is
// finished when the reply has been quiet for --idle seconds. 23/24 are labelled if they do arrive.
import Foundation
import MIDITransport

// Line-buffered, so progress shows at once when the output is piped or logged.
setvbuf(stdout, nil, _IOLBF, 0)

func hex(_ bytes: [UInt8]) -> String {
    bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("error: \(message)\n".utf8))
    exit(1)
}

let usage = """
    Usage: ws-capture [--list] [--out N] [--in N] [--channel 1-16] [--idle S] [--first-reply S] [--force]
                      --request multi|system|perfs:BANK|patches:BANK|waveseq:BANK|all|map|scales|select:N|raw:HEX|live:HEX|listen [--request ...]
    select:N sends Multi Mode Setup Select for Multiset N (1-32). raw:HEX sends the bytes as given
    (quote it: "raw:F0 42 31 28 5B 01 F7"); it must start with F0 and end with F7.
    live:HEX sends channel messages, not SysEx, separated by semicolons: "live:B0 00 00; B0 20 01; C0 05".
    """

// MARK: Requests

enum Request {
    case multi
    case system
    case performances(bank: Int)
    case allData
    case patches(bank: Int)
    case waveSequences(bank: Int)
    case performanceMap
    case scales
    case select(multiset: Int)
    case raw([UInt8])
    /// Channel messages (2 or 3 bytes each), sent as they are and not waited on: Bank Select, Program Change, CC.
    case live([[UInt8]])
    case listen

    init?(_ text: String) {
        switch text {
        case "multi": self = .multi
        case "system": self = .system
        case "listen": self = .listen
        case "all": self = .allData
        case "map": self = .performanceMap
        case "scales": self = .scales
        default:
            for (prefix, make) in [("patches:", Request.patches), ("waveseq:", Request.waveSequences)] as [(String, (Int) -> Request)] where text.hasPrefix(prefix) {
                guard let bank = Int(text.dropFirst(prefix.count)), (0 ... 11).contains(bank) else { return nil }
                self = make(bank)
                return
            }
            if text.hasPrefix("select:") {
                guard let number = Int(text.dropFirst(7)), (1 ... 32).contains(number) else { return nil }
                self = .select(multiset: number)
                return
            }
            if text.hasPrefix("live:") {
                guard let messages = Request.parseLive(String(text.dropFirst(5))) else { return nil }
                self = .live(messages)
                return
            }
            if text.hasPrefix("raw:") {
                guard let bytes = Request.parseRaw(String(text.dropFirst(4))) else { return nil }
                self = .raw(bytes)
                return
            }
            guard text.hasPrefix("perfs:"), let bank = Int(text.dropFirst(6)), (0 ... 11).contains(bank) else { return nil }
            self = .performances(bank: bank)
        }
    }

    /// Channel messages in hex, separated by semicolons: "B0 00 00; B0 20 01; C0 05". Each is a status byte
    /// 80 to EF (not SysEx) followed by one or two data bytes below 80, as that status takes.
    static func parseLive(_ text: String) -> [[UInt8]]? {
        let groups = text.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !groups.isEmpty else { return nil }
        var messages: [[UInt8]] = []
        for group in groups {
            let digits = group.lowercased().replacingOccurrences(of: "0x", with: "").filter { $0 != " " && $0 != "," }
            guard digits.count % 2 == 0 else { return nil }
            var bytes: [UInt8] = []
            var index = digits.startIndex
            while index < digits.endIndex {
                let next = digits.index(index, offsetBy: 2)
                guard let byte = UInt8(digits[index ..< next], radix: 16) else { return nil }
                bytes.append(byte)
                index = next
            }
            guard let status = bytes.first, (0x80 ... 0xEF).contains(status) else { return nil }
            let dataBytes = (status & 0xF0) == 0xC0 || (status & 0xF0) == 0xD0 ? 1 : 2
            guard bytes.count == 1 + dataBytes, bytes.dropFirst().allSatisfy({ $0 < 0x80 }) else { return nil }
            messages.append(bytes)
        }
        return messages
    }

    /// Hex like "F0 42 31 28 5B 01 F7" (spaces or commas optional, "0x" allowed) into bytes, or nil if
    /// it is not hex, does not start with F0 and end with F7, or has a data byte above 7F inside.
    static func parseRaw(_ text: String) -> [UInt8]? {
        var digits = text.lowercased().replacingOccurrences(of: "0x", with: "")
        digits.removeAll { $0 == " " || $0 == "," }
        guard digits.count >= 4, digits.count % 2 == 0 else { return nil }
        var bytes: [UInt8] = []
        var index = digits.startIndex
        while index < digits.endIndex {
            let next = digits.index(index, offsetBy: 2)
            guard let byte = UInt8(digits[index ..< next], radix: 16) else { return nil }
            bytes.append(byte)
            index = next
        }
        guard bytes.first == 0xF0, bytes.last == 0xF7, bytes.dropFirst().dropLast().allSatisfy({ $0 < 0x80 }) else { return nil }
        return bytes
    }

    /// File-name stem, also the prefix a re-run is checked against.
    var label: String {
        switch self {
        case .multi: "multi-mode-setup"
        case .system: "system-setup"
        case let .performances(bank): "all-performances-bank\(bank)"
        case .allData: "all-data"
        case let .patches(bank): "all-patches-bank\(bank)"
        case let .waveSequences(bank): "wave-sequences-bank\(bank)"
        case .performanceMap: "performance-map"
        case .scales: "scales"
        case let .select(number): "select-\(number)"
        case .raw: "raw"
        case .live: "live"
        case .listen: "listen"
        }
    }

    var title: String {
        switch self {
        case .multi: "Multi Mode Setup Dump Request (06)"
        case .system: "System Setup Dump Request (0E)"
        case let .performances(bank): "All Performance Dump Request (1D), bank \(bank)"
        case .allData: "All Data Dump Request (0F)"
        case let .patches(bank): "All Patch Dump Request (1C), bank \(bank)"
        case let .waveSequences(bank): "Wave Sequence Dump Request (0C), bank \(bank)"
        case .performanceMap: "Performance Map Dump Request (07)"
        case .scales: "Micro Tune Scales Dump Request (08)"
        case let .select(number): "Multi Mode Setup Select (\(number <= 16 ? "5B" : "63")), Multiset \(number)"
        case .raw: "raw SysEx"
        case .live: "live channel messages"
        case .listen: "passive listen"
        }
    }

    /// The reply function codes the appendix leads us to expect; anything else is still saved.
    var expectedCodes: [UInt8] {
        switch self {
        case .multi: [0x55, 0x5E, 0x62]
        case .system: []
        case .performances: [0x4D]
        case .allData: [0x50]
        case .patches: [0x4C]
        case .waveSequences: [0x54]
        case .performanceMap: [0x5D, 0x5F, 0x60]
        case .scales: [0x5A]
        case .select, .raw, .live, .listen: []
        }
    }

    /// A reply is normal for these, so silence is not a problem; they wait only a second for one.
    var shortWait: Bool {
        switch self {
        case .select, .raw, .live: true
        default: false
        }
    }

    /// Uses the global channel (the header's `3n`). Raw messages are sent exactly as given.
    var needsChannel: Bool {
        switch self {
        case .raw, .live, .listen: false
        default: true
        }
    }

    /// The whole message to send, or nil for a passive listen. Bank numbers are plain 0..11
    /// bytes, not nibble data. Select sends the Multiset's true number, N-1: 5B for 0..15, 63 for
    /// 16..31. Whether 63 takes 16..31 or 0..15 is unverified (the appendix says "true number").
    func message(channel: Int) -> [UInt8]? {
        let header: [UInt8] = [0xF0, 0x42, 0x30 | UInt8(channel - 1), 0x28]
        switch self {
        case .multi: return header + [0x06, 0xF7]
        case .system: return header + [0x0E, 0xF7]
        case let .performances(bank): return header + [0x1D, UInt8(bank), 0xF7]
        case .allData: return header + [0x0F, 0xF7]
        case let .patches(bank): return header + [0x1C, UInt8(bank), 0xF7]
        case let .waveSequences(bank): return header + [0x0C, UInt8(bank), 0xF7]
        case .performanceMap: return header + [0x07, 0xF7]
        case .scales: return header + [0x08, 0xF7]
        case let .select(number): return header + [number <= 16 ? 0x5B : 0x63, UInt8(number - 1), 0xF7]
        case let .raw(bytes): return bytes
        case .live, .listen: return nil
        }
    }
}

let messageNames: [UInt8: String] = [
    0x06: "Multi Mode Setup Dump Request", 0x07: "Performance Map Dump Request", 0x08: "Micro Tune Scales Dump Request",
    0x0C: "Wave Sequence Dump Request", 0x0F: "All Data Dump Request", 0x1C: "All Patch Dump Request", 0x0E: "System Setup Dump Request",
    0x1D: "All Performance Dump Request", 0x21: "Write Complete", 0x22: "Write Error",
    0x23: "Data Load Completed", 0x24: "Data Load Error",
    0x40: "Single Patch Dump", 0x41: "Parameter Change", 0x42: "Parameter Change Expanded",
    0x43: "Parameter Change SR Expanded", 0x49: "Single Performance Dump", 0x4C: "All Patch Dump",
    0x4D: "All Performance Dump", 0x50: "All Data Dump", 0x51: "System Setup Dump",
    0x54: "All Wave Sequence Dump", 0x55: "Multi Mode Setup Dump", 0x5A: "Micro Tune Scale Dump",
    0x5B: "Multi Mode Setup Select", 0x5C: "System Setup Dump Expanded", 0x5D: "Performance Map Dump",
    0x5E: "Multi Mode Setup Dump Expanded", 0x5F: "Performance Map Dump Expanded",
    0x60: "Performance Map Dump SR Expanded", 0x61: "System Setup Dump SR Expanded",
    0x62: "Multi Mode Setup Dump SR Expanded", 0x63: "Multi Mode Setup Select SR Expanded",
]

// MARK: Arguments

var listOnly = false
var force = false
var outChoice: Int?
var inChoice: Int?
var channel: Int?
var idleSeconds = 2.0
var firstReplySeconds = 5.0
var firstReplyGiven = false
var requests: [Request] = []
var args = CommandLine.arguments.dropFirst()
while let arg = args.popFirst() {
    switch arg {
    case "--list": listOnly = true
    case "--force": force = true
    case "--out", "--in", "--channel":
        guard let value = args.popFirst(), let number = Int(value) else { fail("\(arg) needs a number") }
        switch arg {
        case "--out": outChoice = number
        case "--in": inChoice = number
        default:
            guard (1 ... 16).contains(number) else { fail("--channel must be 1 to 16") }
            channel = number
        }
    case "--idle", "--first-reply":
        guard let value = args.popFirst(), let seconds = Double(value), seconds > 0 else { fail("\(arg) needs a number of seconds") }
        if arg == "--idle" { idleSeconds = seconds } else { firstReplySeconds = seconds; firstReplyGiven = true }
    case "--request":
        guard let value = args.popFirst(), let request = Request(value) else {
            fail("--request needs multi, system, all, map, scales, perfs:BANK, patches:BANK or waveseq:BANK (0..11), select:N (1..32), raw:HEX (F0 … F7), live:HEX (channel messages, ; between them) or listen")
        }
        requests.append(request)
    default:
        fail("unknown argument \(arg)\n\(usage)")
    }
}

// MARK: Ports

let destinations = MIDIPorts.destinations()
let sources = MIDIPorts.sources()

print("Outputs (we send to these):")
destinations.forEach { print("  [\($0.index)] \($0.name)") }
print("Inputs (we listen on these):")
sources.forEach { print("  [\($0.index)] \($0.name)") }
if listOnly { exit(0) }

if requests.isEmpty { fail("nothing to do: pass --request multi|system|perfs:BANK|select:N|raw:HEX|listen, or --list\n\(usage)") }
if let at = requests.firstIndex(where: { if case .listen = $0 { true } else { false } }), at != requests.count - 1 {
    fail("listen waits for Enter, so it must be the last --request")
}

func ask(_ prompt: String) -> String? {
    print(prompt, terminator: " ")
    return readLine()?.trimmingCharacters(in: .whitespaces)
}

let sendsAnything = requests.contains { request in
    if case .live = request { return true } // channel messages are not SysEx, so `message` is nil, but they are sent
    return request.message(channel: 1) != nil
}
let needsChannel = requests.contains { $0.needsChannel && $0.message(channel: 1) != nil }
var destination: MIDIPort?
if sendsAnything {
    if destinations.isEmpty { fail("no MIDI outputs found. Is the interface connected?") }
    if outChoice == nil {
        guard let text = ask("\nOutput port to send to (number):"), let n = Int(text) else { fail("no output chosen") }
        outChoice = n
    }
    destination = destinations.first { $0.index == outChoice }
    if destination == nil { fail("no output numbered \(outChoice!)") }
}

var source: MIDIPort?
if let inChoice {
    source = sources.first { $0.index == inChoice }
    if source == nil { fail("no input numbered \(inChoice)") }
} else if let destination, let match = MIDIPorts.matchingSource(for: destination) {
    source = match
    print("Listening on the matching input [\(match.index)] \(match.name)")
} else {
    guard let text = ask("\nInput port to listen on (number):"), let n = Int(text),
          let chosen = sources.first(where: { $0.index == n })
    else { fail("no input chosen") }
    source = chosen
}

if channel == nil, needsChannel {
    guard let text = ask("Wavestation global channel 1-16 [2]:") else { fail("no channel chosen") }
    if text.isEmpty { channel = 2 } else if let n = Int(text), (1 ... 16).contains(n) { channel = n } else { fail("channel must be 1 to 16") }
}

// MARK: Output folder

let outputDirectory = "Fixtures/wavestation"
var isDirectory: ObjCBool = false
guard FileManager.default.fileExists(atPath: "Fixtures", isDirectory: &isDirectory), isDirectory.boolValue else {
    fail("no Fixtures/ folder here. Run this from the repository root.")
}
do {
    try FileManager.default.createDirectory(atPath: outputDirectory, withIntermediateDirectories: true)
} catch {
    fail("cannot create \(outputDirectory): \(error)")
}

/// A re-run must not overwrite an earlier capture, and finding that out after the synth has
/// already replied would waste the capture, so check before sending anything.
if !force {
    let existing = (try? FileManager.default.contentsOfDirectory(atPath: outputDirectory)) ?? []
    for request in requests {
        switch request {
        case .listen, .raw, .live: continue
        default: break
        }
        if let clash = existing.first(where: { $0.hasPrefix(request.label + "-") && $0.hasSuffix(".syx") }) {
            fail("\(outputDirectory)/\(clash) already exists from an earlier \(request.label) capture. Pass --force to replace it.")
        }
    }
}

// MARK: Receiving

/// SysEx collected on CoreMIDI's thread by the receive handler, and read back on the main thread.
final class Collector: @unchecked Sendable {
    private let lock = NSLock()
    private var messages: [[UInt8]] = []
    private var otherCount = 0
    private let started = uptimeNanoseconds()

    func add(_ message: [UInt8], at time: UInt64) {
        guard message.first == 0xF0 else {
            lock.lock(); otherCount += 1; lock.unlock()
            return
        }
        lock.lock()
        messages.append(message)
        lock.unlock()
        report(message, at: time)
    }

    func take() -> [[UInt8]] {
        lock.lock()
        defer { messages = []; lock.unlock() }
        return messages
    }

    var nonSysExCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return otherCount
    }

    private func report(_ message: [UInt8], at time: UInt64) {
        let seconds = Double(time &- started) / 1_000_000_000
        print(String(format: "  [%7.2fs] ", seconds) + describe(message))
    }
}

/// "function 55 (Multi Mode Setup Dump), 1234 bytes", or a note when it is not a Wavestation message.
func describe(_ message: [UInt8]) -> String {
    let length = "\(message.count) bytes"
    guard let code = functionCode(message) else {
        return "not a Wavestation message, \(length): \(hex(Array(message.prefix(12))))\(message.count > 12 ? " …" : "")"
    }
    let name = messageNames[code].map { " (\($0))" } ?? " (not in the appendix's list)"
    let terminated = message.last == 0xF7 ? "" : ", NOT terminated by F7"
    return "function \(String(format: "%02X", code))\(name), \(length)\(terminated)"
}

/// The function code of `F0 42 3n 28 <code> …`, or nil for anything else.
func functionCode(_ message: [UInt8]) -> UInt8? {
    guard message.count >= 6, message[0] == 0xF0, message[1] == 0x42, message[2] & 0xF0 == 0x30, message[3] == 0x28 else { return nil }
    return message[4]
}

// MARK: Saving

let stamp: String = {
    let formatter = DateFormatter()
    formatter.dateFormat = "yyyyMMdd-HHmmss"
    return formatter.string(from: Date())
}()

/// Saves each message as its own file, named `<label>-<n>-<code>.syx`. Returns how many were saved.
func save(_ messages: [[UInt8]], request: Request, order: Int) throws -> Int {
    var saved = 0
    for (i, message) in messages.enumerated() {
        let code = functionCode(message).map { String(format: "%02X", $0) } ?? "xx"
        let prefix: String
        switch request {
        case .listen, .raw: prefix = "\(request.label)-\(stamp)-\(order + 1)"
        default: prefix = request.label
        }
        let path = "\(outputDirectory)/\(prefix)-\(i + 1)-\(code).syx"
        try Data(message).write(to: URL(fileURLWithPath: path))
        print("  saved \(path)")
        saved += 1
    }
    return saved
}

// MARK: Run

do {
    let session = try MIDISession()
    let collector = Collector()
    session.setReceiveHandler { bytes, time in collector.add(bytes, at: time) }
    try session.listen(to: source!)
    var problems = false

    for (n, request) in requests.enumerated() {
        print("\n== \(request.title)")
        if case let .live(messages) = request {
            if n > 0 { Thread.sleep(forTimeInterval: 0.3) }
            print("Sending to [\(destination!.index)] \(destination!.name): " + messages.map { hex($0) }.joined(separator: "; "))
            try session.sendChannelMessages(messages, to: destination!)
            continue
        }
        guard let message = request.message(channel: channel ?? 1) else {
            // Passive listen: send nothing, record until Enter.
            _ = collector.take()
            print("Listening on [\(source!.index)] \(source!.name). On the SR, do what you want captured")
            print("(change Multisets, edit parameters, switch modes), then press Enter here to stop.")
            _ = readLine()
            let messages = collector.take()
            print("\nStopped. \(messages.count) SysEx message(s), \(collector.nonSysExCount) other MIDI message(s) ignored.")
            if messages.isEmpty { print("Nothing received."); problems = true }
            _ = try save(messages, request: request, order: n)
            continue
        }

        // Leave the synth a moment between requests, after the previous reply has finished.
        if n > 0 { Thread.sleep(forTimeInterval: 1) }
        _ = collector.take()
        print("Sending to [\(destination!.index)] \(destination!.name): \(hex(message))")
        try session.send(message, to: destination!)

        // The reply is done when SysEx has been quiet for `idleSeconds`. A long dump keeps
        // pushing lastActivity forward, so there is no fixed total timeout, only a first-reply one.
        // select and raw wait one second for a reply unless --first-reply was given (a big raw request can be slow to start).
        let wait = request.shortWait && !firstReplyGiven ? 1.0 : firstReplySeconds
        let sentAt = uptimeNanoseconds()
        while true {
            Thread.sleep(forTimeInterval: 0.1)
            let last = session.lastActivityNanos
            let now = uptimeNanoseconds()
            let heard = last >= sentAt
            let quiet = Double(now - (heard ? last : sentAt)) / 1_000_000_000
            if session.pendingSysExBytes > 0 { continue }
            if heard ? quiet >= idleSeconds : quiet >= wait { break }
        }

        let messages = collector.take()
        if messages.isEmpty, request.shortWait {
            print("  No SysEx reply within \(wait) seconds (none is expected for every message).")
            continue
        }
        if messages.isEmpty {
            print("  No SysEx reply within \(firstReplySeconds) seconds.")
            print("  Check: the global channel (SR Global mode), that the SR is not receiving from another source, the cable path, and that the chosen ports are the ones wired to the SR.")
            problems = true
            continue
        }
        let received = messages.compactMap(functionCode)
        let missing = request.expectedCodes.filter { !received.contains($0) }
        if !missing.isEmpty {
            print("  Expected function code(s) \(missing.map { String(format: "%02X", $0) }.joined(separator: ", ")) but did not receive them.")
            problems = true
        }
        if messages.contains(where: { $0.last != 0xF7 }) { problems = true }
        _ = try save(messages, request: request, order: n)
    }
    print(problems ? "\nDone, with problems (see above)." : "\nDone.")
    exit(problems ? 2 : 0)
} catch {
    fail("\(error)")
}
