// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import MIDITransport
import MIDITransportTestSupport
import Testing
import WavestationProtocol
@testable import SynthEngine

private func uniqueName(_ prefix: String) -> String { "\(prefix) \(UUID().uuidString.prefix(6))" }

private func fixture(_ name: String, file: String = #filePath) throws -> [UInt8] {
    // .../Packages/SynthEngine/Tests/SynthEngineTests/<this file> -> repo root is 5 levels up.
    var url = URL(fileURLWithPath: file)
    for _ in 0 ..< 5 { url.deleteLastPathComponent() }
    return try readFixture(url.appendingPathComponent("Fixtures/wavestation/\(name)"))
}

private func freshDefaults() -> UserDefaults {
    let suite = "WavestationLiveTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defaults.removePersistentDomain(forName: suite)
    return defaults
}

/// A pretend SR that replays the real captures (`Fixtures/wavestation/run1-*` and `system-setup-*`).
/// With `answersMulti` false it answers System Setup but never sends its Multisets.
private func fixtureSR(answersMulti: Bool = true, inPerformanceMode: Bool = false) throws -> FakeMIDIDevice {
    let multi = try ["run1-1-55.syx", "run1-2-5E.syx", "run1-3-62.syx"].map { try fixture($0) }
    let systemNames = inPerformanceMode
        ? ["raw-20261031-095251-1-1-51.syx", "raw-20261031-095251-1-2-5C.syx", "raw-20261031-095251-1-3-61.syx"]
        : ["system-setup-1-51.syx", "system-setup-2-5C.syx", "system-setup-3-61.syx"]
    let system = try systemNames.map { try fixture($0) }
    return FakeMIDIDevice(name: uniqueName("Fixture SR")) { request in
        if request == WavestationRequest.systemSetup(channel: 1) { return system }
        if request == WavestationRequest.multiModeSetup(channel: 1), answersMulti { return multi }
        return []
    }
}

/// Choosing the output and then the input each reconnects, and each reconnect reads the SR. A read that lands
/// after a test's first edit would put the stored values back over it, so wait until the reads have finished.
@MainActor
private func settle(_ link: WavestationLink) async {
    for _ in 0 ..< 30 where link.refreshStatus != .done {
        try? await Task.sleep(for: .milliseconds(50))
    }
    try? await Task.sleep(for: .milliseconds(700))
}

@MainActor
struct WavestationLiveTests {
    private func connectedLink(to fake: FakeMIDIDevice, readIdle: Duration = .milliseconds(500),
                               libraryFolder: URL = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("WavestationLiveTests-\(UUID().uuidString)")) async throws -> WavestationLink {
        let link = WavestationLink(defaults: freshDefaults(), probeTimeout: .milliseconds(600), readIdleTimeout: readIdle, sysExBytesPerSecond: 1_000_000, libraryFolder: libraryFolder)
        await link.prepare()
        let (destination, source) = try await fake.ports()
        await link.setEnabled(true)
        await link.selectOutput(PortChoice(uniqueID: destination.uniqueID, name: destination.name))
        await link.selectInput(PortChoice(uniqueID: source.uniqueID, name: source.name))
        await settle(link)
        withExtendedLifetime(fake) {} // the fake's ports disappear when it is freed, so keep it past the wait
        return link
    }

    /// The messages the fake received that are not SysEx.
    private func liveMessages(_ fake: FakeMIDIDevice) -> [[UInt8]] { fake.received.filter { $0.first != 0xF0 } }

    @Test func savingAndLoadingASetupSendsNothing() async throws {
        let fake = try fixtureSR()
        let link = try await connectedLink(to: fake)
        defer { withExtendedLifetime(fake) {} }
        let sysExBefore = fake.received.count

        let saved = try link.saveAsNewSetup(name: "Mine")
        #expect(link.currentSetupID == saved.id)
        #expect(!link.setupIsModified)
        #expect(link.savedSetups.map(\.name) == ["Mine"])
        #expect(saved.parts == link.parts)

        // Edit a strip, then load the setup back: the strips return, and the SR is told nothing.
        let original = link.parts[2].level
        link.setLevel(10, channel: 3)
        #expect(link.setupIsModified)
        link.loadSetup(saved)
        #expect(link.parts[2].level == original)
        #expect(!link.setupIsModified)
        try await Task.sleep(for: .milliseconds(150))
        #expect(fake.received.dropFirst(sysExBefore).allSatisfy { $0.first != 0xF0 }) // only the live CC7 from the edit, no SysEx
    }

    @Test func aLoadedSetupShowsAsNotSentWhereItDiffersFromTheSR() async throws {
        let fake = try fixtureSR()
        let link = try await connectedLink(to: fake)
        defer { withExtendedLifetime(fake) {} }
        var setup = try link.saveAsNewSetup(name: "Base")
        setup.parts[0].level = (setup.parts[0].level + 20) % 128
        link.loadSetup(setup)
        #expect(link.state(of: .level, channel: 1) == .live)
        #expect(link.state(of: .level, channel: 2) == .synced)
    }

    @Test func savingBeforeARefreshExplainsWhy() async throws {
        let link = WavestationLink.inert(status: .connected(channel: 1), enabled: true)
        #expect(throws: WavestationSetupError.notRead) { try link.saveAsNewSetup(name: "x") }
    }

    @Test func exportAndImportRoundTrip() async throws {
        let fake = try fixtureSR()
        let link = try await connectedLink(to: fake)
        defer { withExtendedLifetime(fake) {} }
        let saved = try link.saveAsNewSetup(name: "Mine")
        let bytes = try link.exportSyx(of: saved)
        // Unchanged, the export is the dump the SR sent.
        #expect([UInt8](bytes) == [UInt8](saved.templateDump))

        let imported = try link.importSyx(bytes, name: "Imported")
        #expect(imported.parts == saved.parts)
        #expect(link.savedSetups.count == 2)
        #expect(throws: WavestationSetupError.noMultisetDump) { try link.importSyx(Data([0xF0, 0x42, 0x30, 0x28, 0x51, 0xF7]), name: "x") }
    }

    @Test func monoPansEveryChannelHardLeftAndIgnoresPanChanges() async throws {
        let fake = try fixtureSR()
        let link = try await connectedLink(to: fake)
        defer { withExtendedLifetime(fake) {} }
        let before = liveMessages(fake).count

        link.setMono(true)
        #expect(link.isMono)
        try await Task.sleep(for: .milliseconds(500)) // 16 controllers at the scheduler's pace
        let sent = liveMessages(fake).dropFirst(before)
        #expect(sent.count == 16)
        for channel in 0 ..< 16 { #expect(sent.contains([UInt8(0xB0 + channel), 10, 0]), "channel \(channel + 1)") }

        // A pan change from the strip does nothing while mono is on.
        let count = liveMessages(fake).count
        link.setPan(100, channel: 3)
        try await Task.sleep(for: .milliseconds(150))
        #expect(liveMessages(fake).count == count)
        #expect(link.livePans[2] == 0)

        // Mono is saved with the profile.
        #expect(link.profile.isMono)
    }

    @Test func monoPansLeftAgainAfterARefreshAndAfterASend() async throws {
        let fake = try fixtureSR()
        let link = try await connectedLink(to: fake)
        defer { withExtendedLifetime(fake) {} }
        link.setMono(true)
        try await Task.sleep(for: .milliseconds(500))
        let afterOn = liveMessages(fake).count

        await link.refresh()
        try await Task.sleep(for: .milliseconds(500))
        #expect(liveMessages(fake).count == afterOn + 16)
    }

    @Test func turningMonoOffSendsNothingAndFreesThePanKnobs() async throws {
        let fake = try fixtureSR()
        let link = try await connectedLink(to: fake)
        defer { withExtendedLifetime(fake) {} }
        link.setMono(true)
        try await Task.sleep(for: .milliseconds(500))
        let count = liveMessages(fake).count
        link.setMono(false)
        link.setPan(100, channel: 3)
        try await Task.sleep(for: .milliseconds(200))
        #expect(liveMessages(fake).count == count + 1) // only the pan just set
        #expect(!link.profile.isMono)
    }

    @Test func aLabelIsKeptTrimmedAndLimitedAndSendsNothing() async throws {
        let fake = try fixtureSR()
        let link = try await connectedLink(to: fake)
        defer { withExtendedLifetime(fake) {} }
        let before = fake.received.count

        link.setLabel("  Strings  ", channel: 3)
        #expect(link.labels[2] == "  Strings  ") // not trimmed while typing, so "Bass drum" can be typed
        link.trimLabel(channel: 3)
        link.setLabel(String(repeating: "x", count: 60), channel: 4)
        link.setLabel("nope", channel: 17) // not a channel: ignored

        #expect(link.labels[2] == "Strings")
        #expect(link.labels[3].count == WavestationLink.labelLimit)
        #expect(link.labels.filter { !$0.isEmpty }.count == 2)
        try await Task.sleep(for: .milliseconds(200))
        #expect(fake.received.count == before) // labels are app-side only
    }

    @Test func editingALabelMakesTheLoadedSetupEditedAndSavingKeepsIt() async throws {
        let fake = try fixtureSR()
        let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("LabelTests-\(UUID().uuidString)")
        let link = try await connectedLink(to: fake, libraryFolder: folder)
        defer { withExtendedLifetime(fake) {}; try? FileManager.default.removeItem(at: folder) }

        let saved = try link.saveAsNewSetup(name: "Labelled")
        #expect(!link.setupIsModified)

        link.setLabel("Bass", channel: 1)
        #expect(link.setupIsModified) // only a label changed, the strips are as stored

        try link.saveChanges()
        #expect(!link.setupIsModified)
        #expect(try link.library.load(id: saved.id).labels[0] == "Bass")

        // Loading brings the labels back, and changing one again is an edit.
        link.setLabel("Pad", channel: 1)
        link.loadSetup(try link.library.load(id: saved.id))
        #expect(link.labels[0] == "Bass")
        #expect(!link.setupIsModified)
    }

    @Test func theModeIsReadOnConnect() async throws {
        let multi = try fixtureSR()
        let inMulti = try await connectedLink(to: multi)
        defer { withExtendedLifetime(multi) {} }
        if inMulti.mode == nil { await inMulti.refresh() }
        #expect(inMulti.mode == .multi)
        #expect(!inMulti.isInPerformanceMode)

        let perf = try fixtureSR(inPerformanceMode: true)
        let inPerf = try await connectedLink(to: perf)
        defer { withExtendedLifetime(perf) {} }
        // Connecting reads twice at once (choosing the output and the input each reconnect), and under load the
        // read that ends up skipped can be the one that carries the mode, so read once more if it is missing.
        if inPerf.mode == nil { await inPerf.refresh() }
        #expect(inPerf.mode == .performance)
        #expect(inPerf.isInPerformanceMode)
    }

    @Test func connectingReadsTheCurrentMultiset() async throws {
        let fake = try fixtureSR()
        let link = try await connectedLink(to: fake)
        defer { withExtendedLifetime(fake) {} } // the fake's ports disappear when it is freed

        #expect(link.status == .connected(channel: 1))
        #expect(link.refreshStatus == .done)
        // The System Setup capture says the current Multiset was 2 (counting from 0).
        #expect(link.multisetNumber == 2)
        let dump = try MultiModeDump(parsing: fixture("run1-3-62.syx"))
        let expected = try dump.multiset(2).parts
        #expect(link.parts.map(\.program) == expected.map { Int($0.program) })
        #expect(link.parts.map(\.level) == expected.map { Int($0.level) })
        #expect(link.parts.map(\.channel) == Array(1 ... 16))
        #expect(link.multisetName == (try dump.name(2)))
        #expect(link.stored == link.parts)
    }

    @Test func aFaderMoveGoesOutAsCC7OnThatChannel() async throws {
        let fake = try fixtureSR()
        let link = try await connectedLink(to: fake)

        link.setLevel(90, channel: 3)
        try await Task.sleep(for: .milliseconds(300))

        #expect(liveMessages(fake) == [[0xB2, 0x07, 90]])
        #expect(link.parts[2].level == 90)
    }

    @Test func aBurstOfMovesEndsOnTheLastValue() async throws {
        let fake = try fixtureSR()
        let link = try await connectedLink(to: fake)

        for value in 1 ... 40 { link.setLevel(value, channel: 1) }
        try await Task.sleep(for: .milliseconds(500))

        let sent = liveMessages(fake)
        #expect(sent.last == [0xB0, 0x07, 40])
        #expect(sent.count < 40) // coalesced
    }

    @Test func panAndProgramGoOutAsCC10AndProgramChange() async throws {
        let fake = try fixtureSR()
        let link = try await connectedLink(to: fake)

        link.setPan(100, channel: 2)
        link.setProgram(7, channel: 1)
        try await Task.sleep(for: .milliseconds(400))

        let sent = liveMessages(fake)
        #expect(sent.contains([0xB1, 0x0A, 100]))
        // Channel 1 of the fixture Multiset is in bank 1 (RAM2), the second bank of the first pair: Bank Select LSB 0 and
        // Program Change 50 + 7.
        #expect(link.parts[0].bank == 1)
        #expect(sent.contains([0xB0, 0x00, 0]))
        #expect(sent.contains([0xB0, 0x20, 0]))
        #expect(sent.contains([0xC0, 57]))
        #expect(link.parts[0].program == 7)
    }

    @Test func changingTheBankSendsBankSelectAndKeepsTheProgram() async throws {
        let fake = try fixtureSR()
        let link = try await connectedLink(to: fake)
        defer { withExtendedLifetime(fake) {} }
        let program = link.parts[3].program
        let before = liveMessages(fake).count

        #expect(link.parts[3].bank != 5)
        link.setBank(5, channel: 4) // ROM4, the second bank of the pair RAM3/ROM4
        try await Task.sleep(for: .milliseconds(400))

        let sent = Array(liveMessages(fake).dropFirst(before))
        #expect(sent == [[0xB3, 0x00, 0], [0xB3, 0x20, 2], [0xC3, UInt8(50 + program)]])
        #expect(link.parts[3].bank == 5 && link.parts[3].program == program)
        #expect(link.state(of: .program, channel: 4) == .live)

        link.setBank(99, channel: 4) // not a bank: ignored
        #expect(link.parts[3].bank == 5)
    }

    @Test func choosingASoundSetsTheBankAndProgramTogetherInOneSelection() async throws {
        let fake = try fixtureSR()
        let link = try await connectedLink(to: fake)
        defer { withExtendedLifetime(fake) {} }
        let before = liveMessages(fake).count

        link.setSound(bank: 6, program: 12, channel: 3) // ROM5:12: the first bank of the pair ROM5/ROM6
        try await Task.sleep(for: .milliseconds(400))

        #expect(Array(liveMessages(fake).dropFirst(before)) == [[0xB2, 0x00, 0], [0xB2, 0x20, 3], [0xC2, 12]])
        #expect(link.parts[2].bank == 6 && link.parts[2].program == 12)
        link.setSound(bank: 40, program: 1, channel: 3) // not a bank: ignored
        #expect(link.parts[2].bank == 6 && link.parts[2].program == 12)
    }

    @Test func aProgramBeyondTheBanksFiftyIsClamped() async throws {
        let fake = try fixtureSR()
        let link = try await connectedLink(to: fake)
        defer { withExtendedLifetime(fake) {} }
        link.setProgram(120, channel: 2)
        #expect(link.parts[1].program == 49)
    }

    @Test func valuesAreClampedToMIDIRange() async throws {
        let fake = try fixtureSR()
        let link = try await connectedLink(to: fake)
        link.setLevel(500, channel: 1)
        link.setProgram(-4, channel: 2)
        try await Task.sleep(for: .milliseconds(300))
        #expect(link.parts[0].level == 127 && link.parts[1].program == 0)
        #expect(liveMessages(fake).contains([0xB0, 0x07, 127]))
    }

    @Test func statesFollowTheStoredValues() async throws {
        let fake = try fixtureSR()
        let link = try await connectedLink(to: fake)
        defer { withExtendedLifetime(fake) {} } // the fake's ports disappear when it is freed
        #expect(link.state(of: .level, channel: 1) == .synced)
        #expect(link.state(of: .pan, channel: 1) == .unknown)

        let original = link.parts[0].level
        link.setLevel(original == 10 ? 11 : 10, channel: 1)
        #expect(link.state(of: .level, channel: 1) == .live)
        #expect(link.state(of: .level, channel: 2) == .synced)
        link.setLevel(original, channel: 1)
        #expect(link.state(of: .level, channel: 1) == .synced)

        link.setPan(64, channel: 1)
        #expect(link.state(of: .pan, channel: 1) == .live)
    }

    @Test func refreshBringsBackWhatTheSRHolds() async throws {
        let fake = try fixtureSR()
        let link = try await connectedLink(to: fake)
        let original = link.parts[4].level
        await link.refresh()
        link.setLevel(3, channel: 5)
        link.setPan(10, channel: 5)

        await link.refresh()

        #expect(link.parts[4].level == original)
        #expect(link.state(of: .pan, channel: 5) == .unknown)
        #expect(link.refreshStatus == .done)
    }

    @Test func nothingIsKnownBeforeTheFirstRefresh() {
        let link = WavestationLink(defaults: freshDefaults())
        #expect(link.state(of: .level, channel: 1) == .unknown)
        #expect(link.refreshStatus == .idle)
        #expect(link.multisetNumber == nil)
    }

    @Test func aSilentSRMakesRefreshFailWithAMessage() async throws {
        let fake = try fixtureSR(answersMulti: false)
        defer { withExtendedLifetime(fake) {} }
        let link = try await connectedLink(to: fake, readIdle: .milliseconds(150))
        #expect(link.status == .connected(channel: 1))
        guard case let .failed(message) = link.refreshStatus else {
            Issue.record("expected a failure, got \(link.refreshStatus)")
            return
        }
        #expect(message.contains("didn't send"))
        #expect(link.stored == nil)
    }

    @Test func controlsDoNothingWhileNotConnected() async throws {
        let fake = try fixtureSR()
        let link = WavestationLink(defaults: freshDefaults(), readIdleTimeout: .milliseconds(100))
        link.setLevel(50, channel: 1)
        try await Task.sleep(for: .milliseconds(150))
        #expect(liveMessages(fake).isEmpty)
    }
}
