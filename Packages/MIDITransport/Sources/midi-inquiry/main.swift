// SPDX-License-Identifier: GPL-3.0-or-later
// midi-inquiry: list MIDI ports, send a Device Inquiry, print and save the reply.
//
// Run from the repo root so the reply lands in Fixtures/:
//   swift run --package-path Packages/MIDITransport midi-inquiry [--list] [--out N] [--in N] [--force]
import Foundation
import Korg01WProtocol
import MIDITransport

func hex(_ bytes: [UInt8]) -> String {
    bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("error: \(message)\n".utf8))
    exit(1)
}

// MARK: Arguments

var listOnly = false
var force = false
var outChoice: Int?
var inChoice: Int?
var args = CommandLine.arguments.dropFirst()
while let arg = args.popFirst() {
    switch arg {
    case "--list": listOnly = true
    case "--force": force = true
    case "--out", "--in":
        guard let value = args.popFirst(), let number = Int(value) else { fail("\(arg) needs a port number") }
        if arg == "--out" { outChoice = number } else { inChoice = number }
    default:
        fail("unknown argument \(arg). Usage: midi-inquiry [--list] [--out N] [--in N] [--force]")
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

func ask(_ prompt: String) -> String? {
    print(prompt, terminator: " ")
    return readLine()?.trimmingCharacters(in: .whitespaces)
}

if destinations.isEmpty { fail("no MIDI outputs found. Is the interface connected?") }

if outChoice == nil {
    guard let text = ask("\nOutput port to send the inquiry to (number):"), let n = Int(text) else {
        fail("no output chosen")
    }
    outChoice = n
}
guard let destination = destinations.first(where: { $0.index == outChoice }) else {
    fail("no output numbered \(outChoice!)")
}

var source: MIDIPort?
if let inChoice {
    source = sources.first { $0.index == inChoice }
    if source == nil { fail("no input numbered \(inChoice)") }
} else if let match = MIDIPorts.matchingSource(for: destination) {
    source = match
    print("Listening on the matching input [\(match.index)] \(match.name)")
} else {
    guard let text = ask("No matching input found. Input port to listen on (number):"), let n = Int(text),
          let chosen = sources.first(where: { $0.index == n })
    else { fail("no input chosen") }
    source = chosen
}

// MARK: Send and wait

let outputPath = "Fixtures/device-inquiry.syx"
var isDirectory: ObjCBool = false
guard FileManager.default.fileExists(atPath: "Fixtures", isDirectory: &isDirectory), isDirectory.boolValue else {
    fail("no Fixtures/ folder here. Run this from the repository root.")
}
if FileManager.default.fileExists(atPath: outputPath), !force {
    fail("\(outputPath) already exists. Pass --force to replace it.")
}

do {
    let session = try MIDISession()
    try session.listen(to: source!)
    let request = DeviceInquiry.request()
    print("\nSending to [\(destination.index)] \(destination.name): \(hex(request))")
    try session.send(request, to: destination)
    print("Waiting 2 seconds...")
    Thread.sleep(forTimeInterval: 2)
    let messages = session.takeMessages()

    // MARK: Report

    if messages.isEmpty {
        print("\nNo SysEx reply received.")
        print("Check: MIDI cables (synth OUT to interface IN), the chosen ports, that the 01/W is not playing or recording, and its Global-mode Exclusive setting.")
        exit(2)
    }
    var saved = false
    for (i, message) in messages.enumerated() {
        print("\nMessage \(i + 1) (\(message.count) bytes)")
        print("  hex: \(hex(message))")
        guard let reply = try? DeviceInquiryReply(parsing: message) else {
            print("  not a Device Inquiry reply")
            continue
        }
        let channel = reply.channel < 0x10 ? "\(reply.channel + 1) (byte \(String(format: "%02X", reply.channel)))"
            : String(format: "byte %02X", reply.channel)
        print("  Device Inquiry reply")
        print("    channel:      \(channel)")
        print("    manufacturer: \(hex(reply.manufacturer))\(reply.manufacturer == [0x42] ? " (Korg)" : "")")
        print("    family:       \(hex(reply.family))")
        print("    member:       \(hex(reply.member))\(reply.unverifiedModelName.map { " (\($0), unverified)" } ?? "")")
        print("    revision:     \(hex(reply.revision))")
        if !saved {
            try Data(message).write(to: URL(fileURLWithPath: outputPath))
            print("  saved raw reply to \(outputPath)")
            saved = true
        }
    }
    if !saved {
        print("\nNo Device Inquiry reply among the messages, so nothing was saved.")
        exit(2)
    }
} catch {
    fail("\(error)")
}
