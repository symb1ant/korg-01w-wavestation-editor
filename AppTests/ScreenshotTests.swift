// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import Foundation
import SwiftUI
import Korg01WProtocol
import MIDITransport
import SynthEngine
import Testing
@testable import Korg01WEditor
@testable import SynthEngine

/// Developer aid, skipped unless `TEST_RUNNER_KORG_SCREENSHOTS=1` is set: renders the real window,
/// title bar and toolbar included, to `build/screens/*.png` (git-ignored) so layout can be looked at.
@MainActor
struct ScreenshotTests {
    private static var outputFolder: URL {
        var url = URL(fileURLWithPath: #filePath)
        url.deleteLastPathComponent()
        url.deleteLastPathComponent()
        return url.appendingPathComponent("build/screens", isDirectory: true)
    }

    private func shotState(page: Page, name: String) -> AppState {
        let state = AppState(page: page)
        state.showMonitor = name.hasPrefix("monitor")
        return state
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["KORG_SCREENSHOTS"] != nil))
    func captureWavestationLibraryPage() async throws {
        let link = WavestationLink.inert(status: .connected(channel: 1), enabled: true, sampleMultiset: true)
        try FileManager.default.createDirectory(at: link.librarian.folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: link.librarian.folder) }
        for (stamp, parts, size) in [("20261108-141502", "everything", 212_000), ("20261107-093011", "ram1-multisets", 71_000), ("20261101-180544", "scales", 297)] {
            let url = link.librarian.folder.appendingPathComponent("\(stamp)-\(parts).syx")
            try Data(count: size).write(to: url)
            let list = parts.split(separator: "-").map { "\"\($0)\"" }.joined(separator: ",")
            try Data("{\"parts\":[\(list)]}".utf8).write(to: url.deletingPathExtension().appendingPathExtension("json"))
        }
        try await RenderSupport.renderWindow(
            ContentView(model: SynthModel.preview(.connected), link: link,
                        state: AppState(page: .mixer, activeSynth: .wavestationSR, wavestationTab: .library)).frame(width: 1208, height: 780),
            size: CGSize(width: 1208, height: 780), name: "wavestation-library")
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["KORG_SCREENSHOTS"] != nil))
    func captureProgramPage() async throws {
        var root = URL(fileURLWithPath: #filePath)
        root.deleteLastPathComponent()
        root.deleteLastPathComponent()
        let bytes = [UInt8](try Data(contentsOf: root.appendingPathComponent("Fixtures/program-edit-buffer.syx")))
        for tab in ["Oscillators", "Pitch", "Filter", "Amplifier", "Controllers", "Effects"] {
            UserDefaults.standard.set(tab, forKey: "programTab")
            let model = SynthModel.preview(.connected)
            model.programEditor.installPreview(try ProgramParameterDump(parsing: bytes).data, slot: 0)
            try await RenderSupport.renderWindow(ContentView(model: model, state: AppState(page: .program)).frame(width: 1208, height: 900),
                                                 size: CGSize(width: 1208, height: 900), name: "program-\(tab.lowercased())")
        }
        UserDefaults.standard.removeObject(forKey: "programTab")
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["KORG_SCREENSHOTS"] != nil))
    func captureCombinationPage() async throws {
        var root = URL(fileURLWithPath: #filePath)
        root.deleteLastPathComponent()
        root.deleteLastPathComponent()
        let bytes = [UInt8](try Data(contentsOf: root.appendingPathComponent("Fixtures/combination-edit-buffer.syx")))
        for tab in ["Timbres", "Effects"] {
            UserDefaults.standard.set(tab, forKey: "combinationTab")
            let model = SynthModel.preview(.connected)
            model.combinationEditor.installPreview(try CombinationDump(parsing: bytes).data, slot: 0)
            try await RenderSupport.renderWindow(ContentView(model: model, state: AppState(page: .combination)).frame(width: 1208, height: 900),
                                                 size: CGSize(width: 1208, height: 900), name: "combination-\(tab.lowercased())")
        }
        UserDefaults.standard.removeObject(forKey: "combinationTab")
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["KORG_SCREENSHOTS"] != nil))
    func captureBusyBanner() async throws {
        let view = VStack(spacing: 12) {
            BusyBanner(title: "Reading programs from the synth", detail: "9,320 bytes received", onStop: {})
            BusyBanner(title: "Reading the program from the synth.")
        }
        .padding(16).frame(width: 800).background(Theme.window)
        try await RenderSupport.renderWindow(view, size: CGSize(width: 800, height: 200), name: "busy")
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["KORG_SCREENSHOTS"] != nil))
    func captureLibraryPage() async throws {
        let model = SynthModel.preview(.connected)
        var root = URL(fileURLWithPath: #filePath)
        root.deleteLastPathComponent()
        root.deleteLastPathComponent()
        let bytes = [UInt8](try Data(contentsOf: root.appendingPathComponent("Fixtures/program-data.syx")))
        model.librarian.programs.installPreview(bytes, pendingSlots: [3, 4, 17])
        try await RenderSupport.renderWindow(ContentView(model: model, state: AppState(page: .library)).frame(width: 1208, height: 900),
                                             size: CGSize(width: 1208, height: 900), name: "library")
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["KORG_SCREENSHOTS"] != nil))
    func captureMainWindow() async throws {
        try FileManager.default.createDirectory(at: Self.outputFolder, withIntermediateDirectories: true)
        let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("shots-\(UUID().uuidString)")
        let engine = SynthEngine()
        let model = SynthModel(engine: engine, defaults: UserDefaults(suiteName: "shots-\(UUID().uuidString)")!,
                               library: SetupLibrary(folder: folder))
        // Your real program names, from the Fixtures capture.
        var root = URL(fileURLWithPath: #filePath)
        root.deleteLastPathComponent()
        root.deleteLastPathComponent()
        if let bytes = try? Data(contentsOf: root.appendingPathComponent("Fixtures/program-data.syx")),
           let dump = try? ProgramDump(parsing: [UInt8](bytes)) {
            model.programNames = dump.names
        }
        // Two effects with named parameters, so the Effects page has something to show.
        model.setEffectType(slot: 1, 1)
        model.setEffectType(slot: 2, 21)
        // A few strips with the pan moved, to see the label and marker follow the slider.
        model.setPan(0, forTrack: 1)
        model.setPan(25, forTrack: 2)
        model.setPan(102, forTrack: 4)
        model.setFXSend(false, forTrack: 3) // one strip with its effect send off
        // A realistic conversation for the monitor.
        let dumpHead: [UInt8] = [0xF0, 0x42, 0x30, 0x2B, 0x48, 0x00, 0x00, 0x00]
        let conversation: [([UInt8], MIDIMonitorEvent.Direction, Int)] = [
            ([0xF0, 0x7E, 0x7F, 0x06, 0x01, 0xF7], .sent, 15),
            ([0xF0, 0x7E, 0x00, 0x06, 0x02, 0x42, 0x2B, 0x00, 0x00, 0x00, 0x1F, 0x00, 0x01, 0x00, 0xF7], .received, 15),
            ([0xF0, 0x42, 0x30, 0x2B, 0x18, 0x00, 0xF7], .sent, 7),
            (dumpHead, .received, 3966),
            ([0xF0, 0x42, 0x30, 0x2B, 0x12, 0xF7], .sent, 6),
            ([0xF0, 0x42, 0x30, 0x2B, 0x42, 0x06, 0x00, 0x00, 0x00, 0xF7], .received, 10),
            ([0xB0, 0x07, 100], .sent, 3), ([0xB0, 0x0A, 38], .sent, 3), ([0xB2, 0x07, 90], .sent, 3),
            ([0xB0, 0x00, 0x00], .sent, 3), ([0xB0, 0x20, 0x01], .sent, 3), ([0xC0, 0x09], .sent, 2),
            ([0xB0, 0x07, 100], .received, 3), ([0xF8], .received, 1),
            ([0xF0, 0x42, 0x30, 0x2B, 0x23, 0xF7], .received, 6),
        ]
        for (bytes, direction, length) in conversation {
            engine.monitor.record(length > bytes.count ? bytes : bytes, direction: direction)
        }
        var cases: [(String, Double, Double, Page, Bool)] = [
            ("mixer-820x560", 820, 560, .mixer, false),
            ("mixer-1100x760", 1100, 760, .mixer, false),
            ("mixer-1400x900", 1400, 900, .mixer, false),
            ("effects-820x560", 820, 560, .effects, false),
            ("effects-1400x900", 1400, 900, .effects, false),
            ("banners-820x560", 820, 560, .mixer, true),
        ]
        cases.append(("banners-1400x900", 1400, 900, .mixer, true))
        cases.append(("reading-1100x760", 1100, 760, .mixer, false))
        cases.append(("monitor-1100x760", 1100, 760, .mixer, false))
        cases.append(("monitor-820x560", 820, 560, .mixer, false))
        for (name, width, height, page, withBanners) in cases {
            model.programReadStatus = name.hasPrefix("reading") ? .reading : .idle
            model.programReadProgress = name.hasPrefix("reading") ? 14_320 : 0
            if withBanners {
                // The worst case above the strips: restore offer, write result and a refresh error together.
                model.restoreOffer = Setup(name: "Gig", songIndex: 0, tracks: (1 ... 16).map { TrackSetup.defaults(track: $0) },
                                           effects: .factoryDefault, templateDump: Data())
                model.writeStatus = .mismatch(["song 0 track 1 program", "song 0 track 2 program"])
                model.refreshStatus = .failed("No reply. The 01/W ignores SysEx while its own sequencer is playing or recording.")
            } else {
                model.restoreOffer = nil
                model.writeStatus = .idle
                model.refreshStatus = .idle
            }
            let host = NSHostingController(rootView: ContentView(model: model, state: shotState(page: page, name: name)))
            let window = NSWindow(contentViewController: host)
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.title = "Korg01WEditor"
            window.setContentSize(NSSize(width: width, height: height))
            window.makeKeyAndOrderFront(nil)
            try await Task.sleep(for: .seconds(1.5))

            guard let frameView = window.contentView?.superview else { continue }
            let rep = try #require(frameView.bitmapImageRepForCachingDisplay(in: frameView.bounds))
            frameView.cacheDisplay(in: frameView.bounds, to: rep)
            let png = try #require(rep.representation(using: .png, properties: [:]))
            try png.write(to: Self.outputFolder.appendingPathComponent("\(name).png"))
            print("SHOT \(name) window=\(window.frame.size) content=\(window.contentLayoutRect.size)")
            window.close()
        }
    }
}
