// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Korg01WProtocol
import MIDITransport
import MIDITransportTestSupport
import Testing
@testable import SynthEngine

private let realReply: [UInt8] = [0xF0, 0x7E, 0x00, 0x06, 0x02, 0x42, 0x2B, 0x00, 0x00, 0x00, 0x1F, 0x00, 0x01, 0x00, 0xF7]
private let programRequest = KorgSysEx.allProgramDumpRequest(globalChannel: 0)

/// Synthetic: 200 programs with a recognisable pattern. Not a capture.
private func syntheticProgramDump() -> [UInt8] {
    let data = (0 ..< ProgramDump.expectedLength).map { UInt8(truncatingIfNeeded: $0 &* 13 &+ $0 / 172) }
    return ProgramDump(globalChannel: 0, headerByte5: 0, data: data).encoded()
}

/// A fake synth that answers the inquiry and the song-data request the app makes on connecting, and
/// replies to the program-data request with `reply`.
private func answering(_ reply: [[UInt8]]) -> FakeMIDIDevice {
    let songDump = (try? loadFixtureBytes("song-dump.syx")) ?? []
    return FakeMIDIDevice(name: "Prog \(UUID().uuidString.prefix(6))") { message in
        if message == DeviceInquiry.request() { return [realReply] }
        if message == KorgSysEx.allSequenceDumpRequest(globalChannel: 0) { return [songDump] }
        if message == programRequest { return reply }
        return []
    }
}

private func connect(_ engine: SynthEngine, to fake: FakeMIDIDevice) async throws {
    let (destination, source) = try await fake.ports()
    _ = await engine.connect(output: PortSelection(destination), input: PortSelection(source))
}

struct ProgramReadEngineTests {
    @Test func readsAllTheProgramsAndKeepsTheRawBytes() async throws {
        let dump = syntheticProgramDump()
        let fake = answering([dump])
        defer { withExtendedLifetime(fake) {} }
        let engine = SynthEngine(dumpIdleTimeout: .seconds(5))
        await engine.start()
        #expect(await engine.readProgramData() == .notConnected)
        try await connect(engine, to: fake)

        guard case let .updated(parsed) = await engine.readProgramData() else {
            Issue.record("expected the program data")
            return
        }
        #expect(parsed.hasExpectedLength && parsed.encoded() == dump)
        #expect(await engine.lastProgramCapture() == dump)
        #expect(fake.received.contains(programRequest))
    }

    @Test func reportsSilenceAndRefusal() async throws {
        let silent = answering([])
        defer { withExtendedLifetime(silent) {} }
        let engine = SynthEngine(dumpIdleTimeout: .milliseconds(300))
        await engine.start()
        try await connect(engine, to: silent)
        #expect(await engine.readProgramData() == .noReply)

        let refusing = answering([[0xF0, 0x42, 0x30, 0x2B, 0x24, 0xF7]])
        defer { withExtendedLifetime(refusing) {} }
        let engine2 = SynthEngine()
        await engine2.start()
        try await connect(engine2, to: refusing)
        #expect(await engine2.readProgramData() == .synthError)
    }

    @Test func liveSendsWaitWhileTheProgramsAreBeingRead() async throws {
        let fake = answering([]) // the dump is sent by hand below
        defer { withExtendedLifetime(fake) {} }
        let engine = SynthEngine(dumpIdleTimeout: .seconds(5), sysExGap: .milliseconds(5))
        await engine.start()
        try await connect(engine, to: fake)

        async let outcome = engine.readProgramData()
        try await Task.sleep(for: .milliseconds(150))
        engine.submit(.controller(channel: 0, number: Controller.volume), [.volume(channel: 0, 44)], startedAt: uptimeNanoseconds())
        try await Task.sleep(for: .milliseconds(150))
        #expect(!fake.received.contains([0xB0, 0x07, 44]), "a fader move went out in the middle of the read")

        fake.send(syntheticProgramDump())
        guard case .updated = await outcome else {
            Issue.record("expected the program data")
            return
        }
        try await Task.sleep(for: .milliseconds(250))
        #expect(fake.received.contains([0xB0, 0x07, 44]), "the held change goes out afterwards")
    }
}

@MainActor
struct ProgramReadModelTests {
    private func makeModel(_ fake: FakeMIDIDevice, idle: Duration = .seconds(5)) async throws -> SynthModel {
        let engine = SynthEngine(inquiryTimeout: .milliseconds(200), dumpIdleTimeout: idle, healthInterval: .seconds(30), sysExGap: .milliseconds(5))
        let model = SynthModel(engine: engine, defaults: UserDefaults(suiteName: "PR-\(UUID().uuidString)")!,
                               library: SetupLibrary(folder: URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("pr-\(UUID().uuidString)")))
        await model.attach()
        let (destination, source) = try await fake.ports()
        await model.selectOutput(PortChoice(uniqueID: destination.uniqueID, name: destination.name))
        await model.selectInput(PortChoice(uniqueID: source.uniqueID, name: source.name))
        return model
    }

    @Test func cannotReadWhenNotConnected() {
        let model = SynthModel(engine: SynthEngine(), defaults: UserDefaults(suiteName: "PR-\(UUID().uuidString)")!,
                               library: SetupLibrary(folder: URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("pr-\(UUID().uuidString)")))
        #expect(!model.canReadProgramData && model.programReadStatus == .idle)
    }

    @Test func succeedsAndExplainsWhyOtherButtonsWaitMeanwhile() async throws {
        let fake = answering([]) // the dump is sent by hand below
        defer { withExtendedLifetime(fake) {} }
        let model = try await makeModel(fake)
        #expect(model.canReadProgramData && model.sendSetupDisabledReason == nil)

        let reading = Task { await model.readProgramData() }
        try await Task.sleep(for: .milliseconds(200))
        #expect(model.programReadStatus == .reading)
        #expect(model.sendSetupDisabledReason == "The synth's program data is being read.")
        #expect(model.refreshDisabledReason == "The synth's program data is being read.")
        #expect(!model.canReadProgramData, "a second read cannot start")

        fake.send(syntheticProgramDump())
        #expect(await reading.value)
        #expect(model.programReadStatus == .done)
        #expect(await model.lastProgramCapture() == syntheticProgramDump())
        #expect(model.sendSetupDisabledReason == nil)

        model.dismissProgramReadStatus()
        #expect(model.programReadStatus == .idle)
    }

    @Test func failureSaysWhatToCheck() async throws {
        let fake = answering([])
        defer { withExtendedLifetime(fake) {} }
        let model = try await makeModel(fake, idle: .milliseconds(300))
        #expect(await model.readProgramData() == false)
        guard case let .failed(message) = model.programReadStatus else {
            Issue.record("expected failed, got \(model.programReadStatus)")
            return
        }
        #expect(message == "The synth didn't respond. Make sure its own sequencer isn't playing or recording.")
    }
}

@MainActor
struct ProgramNamesTests {
    private func folder() -> URL {
        URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("names-\(UUID().uuidString)", isDirectory: true)
    }

    private func makeModel(_ fake: FakeMIDIDevice?, folder: URL, suite: String) async throws -> SynthModel {
        let engine = SynthEngine(inquiryTimeout: .milliseconds(200), dumpIdleTimeout: .seconds(5), healthInterval: .seconds(30),
                                 sysExGap: .milliseconds(5))
        let model = SynthModel(engine: engine, defaults: UserDefaults(suiteName: suite)!, library: SetupLibrary(folder: folder))
        if let fake {
            await model.attach()
            let (destination, source) = try await fake.ports()
            await model.selectOutput(PortChoice(uniqueID: destination.uniqueID, name: destination.name))
            await model.selectInput(PortChoice(uniqueID: source.uniqueID, name: source.name))
        }
        return model
    }

    @Test func readsTheNamesFromTheRealCaptureAndKeepsThemForNextTime() async throws {
        let real = try loadFixtureBytes("program-data.syx")
        let fake = answering([real])
        defer { withExtendedLifetime(fake) {} }
        let dir = folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let model = try await makeModel(fake, folder: dir, suite: "Names-\(UUID().uuidString)")
        #expect(model.programName(0) == nil && model.shouldOfferProgramNames)

        #expect(await model.readProgramNames())
        #expect(model.programReadStatus == .done)
        #expect(model.programNames?.count == 200)
        #expect(model.programName(0) == "Ephemerals" && model.programName(2) == "Orchbrass")
        #expect(model.programName(100) == "DreamWeave" && model.programName(199) == "Steam")
        #expect(model.programName(200) == nil && model.programName(-1) == nil)
        #expect(!model.shouldOfferProgramNames, "no need to offer once the names are known")

        // A fresh session starts with the names, without reading the synth again.
        let nextSession = try await makeModel(nil, folder: dir, suite: "Names-\(UUID().uuidString)")
        #expect(nextSession.programName(1) == "16' Piano" && nextSession.programName(101) == "8' Piano")
    }

    @Test func theOfferIsMadeOnceAndRemembered() async throws {
        let fake = answering([])
        defer { withExtendedLifetime(fake) {} }
        let dir = folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let suite = "Offer-\(UUID().uuidString)"
        let model = try await makeModel(fake, folder: dir, suite: suite)
        #expect(model.shouldOfferProgramNames)
        model.dismissProgramNamesOffer()
        #expect(!model.shouldOfferProgramNames)

        let nextSession = try await makeModel(fake, folder: dir, suite: suite)
        #expect(nextSession.programNamesOfferDismissed && !nextSession.shouldOfferProgramNames)
    }

    @Test func aReplyOfTheWrongSizeIsRefused() async throws {
        let short = ProgramDump(globalChannel: 0, headerByte5: 0, data: [UInt8](repeating: 0x41, count: 172 * 100)).encoded()
        let fake = answering([short])
        defer { withExtendedLifetime(fake) {} }
        let dir = folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let model = try await makeModel(fake, folder: dir, suite: "Short-\(UUID().uuidString)")
        #expect(await model.readProgramNames() == false)
        #expect(model.programReadStatus == .failed("The synth sent program data of an unexpected size."))
        #expect(model.programNames == nil, "a bad read must not replace or create the names")
    }
}

struct ProgramNameCacheTests {
    private func cache() -> (ProgramNameCache, URL) {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("cache-\(UUID().uuidString)", isDirectory: true)
        return (ProgramNameCache(folder: dir), dir)
    }

    private let names = (0 ..< 200).map { "Program \($0)" }

    @Test func savesAndLoadsAndMissingIsJustEmpty() throws {
        let (cache, dir) = cache()
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(cache.load() == nil)
        let catalogue = ProgramCatalogue(names: names)
        try cache.save(catalogue)
        #expect(cache.load() == catalogue)
    }

    @Test func damagedWrongSizedOrNewerFilesAreIgnored() throws {
        let (cache, dir) = cache()
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        try "not json".write(to: cache.file, atomically: true, encoding: .utf8)
        #expect(cache.load() == nil)

        try cache.save(ProgramCatalogue(names: ["only", "two"]))
        #expect(cache.load() == nil, "the wrong number of names is not trusted")

        var newer = ProgramCatalogue(names: names)
        newer.schemaVersion = 99
        try cache.save(newer)
        #expect(cache.load() == nil)
        #expect(FileManager.default.fileExists(atPath: cache.file.path), "a file it can't use is left alone, not deleted")
    }
}

@MainActor
struct ProgramReadProgressTests {
    private func makeModel(_ fake: FakeMIDIDevice) async throws -> SynthModel {
        let engine = SynthEngine(inquiryTimeout: .milliseconds(200), dumpIdleTimeout: .seconds(5), healthInterval: .seconds(30), sysExGap: .milliseconds(5))
        let model = SynthModel(engine: engine, defaults: UserDefaults(suiteName: "Prg-\(UUID().uuidString)")!,
                               library: SetupLibrary(folder: URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("prg-\(UUID().uuidString)")))
        await model.attach()
        let (destination, source) = try await fake.ports()
        await model.selectOutput(PortChoice(uniqueID: destination.uniqueID, name: destination.name))
        await model.selectInput(PortChoice(uniqueID: source.uniqueID, name: source.name))
        return model
    }

    @Test func progressRisesWhileTheDataArrivesAndStopWaitingFreesTheApp() async throws {
        let real = try loadFixtureBytes("program-data.syx")
        let fake = answering([real])
        fake.chunkDelay = 0.03 // about 6 seconds for the whole dump
        defer { withExtendedLifetime(fake) {} }
        let model = try await makeModel(fake)

        let reading = Task { await model.readProgramNames() }
        try await Task.sleep(for: .milliseconds(2000))
        #expect(model.programReadStatus == .reading)
        let midway = model.programReadProgress
        #expect(midway > 2_000 && midway < SynthModel.programDataSize, "bytes received so far: \(midway)")
        #expect(!model.canSendSetup)

        await model.cancelProgramRead()
        #expect(await reading.value == false)
        #expect(model.programReadStatus == .failed("Stopped waiting for the synth."))
        #expect(model.programNames == nil, "a read that was given up on must not leave partial names")
        #expect(model.programReadProgress == 0 && model.canReadProgramData, "the app is usable again")
    }

    @Test func importsNamesFromAFileYouAlreadyHave() async throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("imp-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let defaults = UserDefaults(suiteName: "Imp-\(UUID().uuidString)")!
        let model = SynthModel(engine: SynthEngine(), defaults: defaults, library: SetupLibrary(folder: dir))

        model.importProgramNamesFile(Data(try loadFixtureBytes("program-data.syx")))
        #expect(model.programReadStatus == .idle)
        #expect(model.programName(0) == "Ephemerals" && model.programName(199) == "Steam")
        // Kept for next time.
        #expect(SynthModel(engine: SynthEngine(), defaults: defaults, library: SetupLibrary(folder: dir)).programName(2) == "Orchbrass")
    }

    @Test func aFileThatIsNotAProgramDumpIsRefusedAndChangesNothing() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("imp-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let model = SynthModel(engine: SynthEngine(), defaults: UserDefaults(suiteName: "Imp-\(UUID().uuidString)")!, library: SetupLibrary(folder: dir))
        let shortDump = ProgramDump(globalChannel: 0, headerByte5: 0, data: [UInt8](repeating: 0x41, count: 172 * 3)).encoded()
        for bad in [try loadFixtureBytes("song-dump.syx"), shortDump, [1, 2, 3]] {
            model.importProgramNamesFile(Data(bad))
            #expect(model.programReadStatus == .failed("That file isn't a complete program dump from a 01/W."))
            #expect(model.programNames == nil)
            model.dismissProgramReadStatus()
        }
    }
}
