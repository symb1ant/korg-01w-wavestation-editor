// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Korg01WProtocol
import MIDITransport
import MIDITransportTestSupport
import Testing
@testable import SynthEngine

private let realReply: [UInt8] = [0xF0, 0x7E, 0x00, 0x06, 0x02, 0x42, 0x2B, 0x00, 0x00, 0x00, 0x1F, 0x00, 0x01, 0x00, 0xF7]
private let loaded: [UInt8] = [0xF0, 0x42, 0x30, 0x2B, 0x23, 0xF7]

/// Synthetic replies with the right framing and size. Not captures.
private func dump(_ function: UInt8, header: [UInt8], size: Int) -> [UInt8] {
    [0xF0, 0x42, 0x30, 0x2B, function] + header + SevenBitPacking.pack((0 ..< size).map { UInt8(truncatingIfNeeded: $0 &* 7) }) + [0xF7]
}

private func fakeSynth(extra: @escaping @Sendable ([UInt8]) -> [[UInt8]]) -> FakeMIDIDevice {
    let song = (try? loadFixtureBytes("song-dump.syx")) ?? []
    return FakeMIDIDevice(name: "Cap \(UUID().uuidString.prefix(6))") { message in
        if message == DeviceInquiry.request() { return [realReply] }
        if message == KorgSysEx.allSequenceDumpRequest(globalChannel: 0) { return [song] }
        if message.count > 5, message[4] == 0x4E { return [loaded] }
        return extra(message)
    }
}

private func connect(_ engine: SynthEngine, to fake: FakeMIDIDevice) async throws {
    let (destination, source) = try await fake.ports()
    _ = await engine.connect(output: PortSelection(destination), input: PortSelection(source))
}

struct CaptureRequestTests {
    @Test func requestsFollowTheManual() {
        #expect(KorgSysEx.globalDumpRequest(globalChannel: 0) == [0xF0, 0x42, 0x30, 0x2B, 0x0E, 0x00, 0xF7])
        #expect(KorgSysEx.drumsDumpRequest(globalChannel: 0) == [0xF0, 0x42, 0x30, 0x2B, 0x0D, 0x00, 0xF7])
        #expect(KorgSysEx.allDataDumpRequest(globalChannel: 2) == [0xF0, 0x42, 0x32, 0x2B, 0x0F, 0x00, 0xF7])
        #expect(KorgSysEx.allCombinationDumpRequest(globalChannel: 0) == [0xF0, 0x42, 0x30, 0x2B, 0x1D, 0x00, 0xF7])
        #expect(KorgSysEx.programParameterDumpRequest(globalChannel: 0) == [0xF0, 0x42, 0x30, 0x2B, 0x10, 0xF7])
        #expect(KorgSysEx.combinationParameterDumpRequest(globalChannel: 0) == [0xF0, 0x42, 0x30, 0x2B, 0x19, 0xF7])
    }
}

struct CaptureEngineTests {
    @Test func keepsTheRawReplyAndReportsSilenceAndRefusal() async throws {
        let reply = dump(0x51, header: [0x00], size: 21)
        let fake = fakeSynth { $0 == KorgSysEx.globalDumpRequest(globalChannel: 0) ? [reply] : [] }
        defer { withExtendedLifetime(fake) {} }
        let engine = SynthEngine(dumpIdleTimeout: .milliseconds(400))
        await engine.start()
        #expect(await engine.captureSysEx(request: [], replyFunction: 0x51) == .notConnected)
        try await connect(engine, to: fake)
        #expect(await engine.captureSysEx(request: KorgSysEx.globalDumpRequest(globalChannel: 0), replyFunction: 0x51) == .captured(reply))
        #expect(await engine.captureSysEx(request: KorgSysEx.drumsDumpRequest(globalChannel: 0), replyFunction: 0x52) == .noReply)

        let refusing = fakeSynth { _ in [[0xF0, 0x42, 0x30, 0x2B, 0x24, 0xF7]] }
        defer { withExtendedLifetime(refusing) {} }
        let engine2 = SynthEngine(dumpIdleTimeout: .milliseconds(400))
        await engine2.start()
        try await connect(engine2, to: refusing)
        #expect(await engine2.captureSysEx(request: KorgSysEx.drumsDumpRequest(globalChannel: 0), replyFunction: 0x52) == .synthError)
    }
}

@MainActor
struct CaptureRunnerTests {
    private func makeModel(_ fake: FakeMIDIDevice) async throws -> SynthModel {
        let engine = SynthEngine(inquiryTimeout: .milliseconds(200), dumpIdleTimeout: .milliseconds(500), healthInterval: .seconds(30), sysExGap: .milliseconds(5))
        let model = SynthModel(engine: engine, defaults: UserDefaults(suiteName: "CAP-\(UUID().uuidString)")!,
                               library: SetupLibrary(folder: URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("cap-\(UUID().uuidString)")))
        await model.attach()
        let (destination, source) = try await fake.ports()
        await model.selectOutput(PortChoice(uniqueID: destination.uniqueID, name: destination.name))
        await model.selectInput(PortChoice(uniqueID: source.uniqueID, name: source.name))
        return model
    }

    @Test func savesAGlobalCaptureAndChecksItsSize() async throws {
        let reply = dump(0x51, header: [0x00], size: 21)
        let fake = fakeSynth { $0 == KorgSysEx.globalDumpRequest(globalChannel: 0) ? [reply] : [] }
        defer { withExtendedLifetime(fake) {} }
        let model = try await makeModel(fake)
        await model.captures.run(.global)
        let entry = try #require(model.captures.log.first)
        #expect(entry.succeeded)
        #expect(entry.text.contains("unpacks to 21 bytes, as the manual says"))
        #expect(try Data(contentsOf: #require(entry.file)) == Data(reply))
    }

    @Test func editBufferCaptureChangesModeAndRestoresIt() async throws {
        let reply = dump(0x40, header: [], size: 172)
        let fake = fakeSynth { $0 == KorgSysEx.programParameterDumpRequest(globalChannel: 0) ? [reply] : [] }
        defer { withExtendedLifetime(fake) {} }
        let model = try await makeModel(fake)
        await model.captures.run(.programEditBuffer)
        let entry = try #require(model.captures.log.first)
        #expect(entry.succeeded)
        #expect(entry.text.contains("IDENTICAL"))
        let modes = fake.received.filter { $0.count > 5 && $0[4] == 0x4E }.map { $0[5] }
        #expect(modes == [SynthMode.program.rawValue, SynthMode.sequencer.rawValue])
        let saved = try FileManager.default.contentsOfDirectory(atPath: model.captures.folder.path)
        #expect(saved.contains { $0.hasSuffix("song-before-program-edit-buffer-40.syx") })
    }

    @Test func doesNotChangeModeIfTheSongCannotBeReadFirst() async throws {
        let fake = FakeMIDIDevice(name: "Cap \(UUID().uuidString.prefix(6))") { $0 == DeviceInquiry.request() ? [realReply] : [] }
        defer { withExtendedLifetime(fake) {} }
        let model = try await makeModel(fake)
        await model.captures.run(.combinationEditBuffer)
        #expect(model.captures.log.first?.succeeded == false)
        #expect(!fake.received.contains { $0.count > 5 && $0[4] == 0x4E })
    }
}
