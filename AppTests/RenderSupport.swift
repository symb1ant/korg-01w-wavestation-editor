// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import SwiftUI
import Testing

/// Renders SwiftUI views to PNG files in `build/screens` (git-ignored) for the redesign's
/// side-by-side checks against the design's reference screens. Developer aid: used only by the gated
/// render tests, which are skipped unless `TEST_RUNNER_KORG_SCREENSHOTS=1` is set.
@MainActor
enum RenderSupport {
    nonisolated static var enabled: Bool { ProcessInfo.processInfo.environment["KORG_SCREENSHOTS"] != nil }

    static var outputFolder: URL {
        var url = URL(fileURLWithPath: #filePath)
        url.deleteLastPathComponent()
        url.deleteLastPathComponent()
        return url.appendingPathComponent("build/screens", isDirectory: true)
    }

    /// Renders `view` at its natural size (or `size` if given) at 2×, the scale of the reference images.
    /// Only draws plain SwiftUI (shapes, text, images); system controls such as `Menu` and `Picker`
    /// need `renderWindow` instead.
    @discardableResult
    static func render<V: View>(_ view: V, size: CGSize? = nil, name: String) throws -> URL {
        try FileManager.default.createDirectory(at: outputFolder, withIntermediateDirectories: true)
        let content: AnyView = size.map { AnyView(view.frame(width: $0.width, height: $0.height)) } ?? AnyView(view)
        let renderer = ImageRenderer(content: content.environment(\.colorScheme, .dark))
        renderer.scale = 2
        guard let image = renderer.nsImage,
              let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:])
        else { throw CocoaError(.fileWriteUnknown) }
        let url = outputFolder.appendingPathComponent("\(name).png")
        try png.write(to: url)
        return url
    }

    /// Renders `view` inside a real (off-screen) window, so system controls (`Menu`, `Picker`,
    /// toolbars) draw as they do in the app. Waits a moment for layout. 2×, content only.
    @discardableResult
    static func renderWindow<V: View>(_ view: V, size: CGSize, name: String) async throws -> URL {
        try FileManager.default.createDirectory(at: outputFolder, withIntermediateDirectories: true)
        let host = NSHostingController(rootView: view.environment(\.colorScheme, .dark).preferredColorScheme(.dark))
        let window = NSWindow(contentViewController: host)
        window.styleMask = [.borderless]
        window.appearance = NSAppearance(named: .darkAqua)
        window.setContentSize(NSSize(width: size.width, height: size.height))
        window.makeKeyAndOrderFront(nil)
        try await Task.sleep(for: .seconds(1))
        guard let content = window.contentView else { throw CocoaError(.fileWriteUnknown) }
        let rep = try #require(content.bitmapImageRepForCachingDisplay(in: content.bounds))
        content.cacheDisplay(in: content.bounds, to: rep)
        let png = try #require(rep.representation(using: .png, properties: [:]))
        let url = outputFolder.appendingPathComponent("\(name).png")
        try png.write(to: url)
        window.close()
        return url
    }

    /// Renders `view` in a normal titled window and captures the whole window, title bar and traffic
    /// lights included (the redesign's top bar sits in the title bar area), at 2×.
    @discardableResult
    static func renderFullWindow<V: View>(_ view: V, size: CGSize, name: String) async throws -> URL {
        try FileManager.default.createDirectory(at: outputFolder, withIntermediateDirectories: true)
        let host = NSHostingController(rootView: view)
        let window = NSWindow(contentViewController: host)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.title = "01/W FD & Wavestation SR Editor"
        window.setContentSize(NSSize(width: size.width, height: size.height))
        window.makeKeyAndOrderFront(nil)
        try await Task.sleep(for: .seconds(1.5))
        guard let frameView = window.contentView?.superview else { throw CocoaError(.fileWriteUnknown) }
        let rep = try #require(frameView.bitmapImageRepForCachingDisplay(in: frameView.bounds))
        frameView.cacheDisplay(in: frameView.bounds, to: rep)
        let png = try #require(rep.representation(using: .png, properties: [:]))
        let url = outputFolder.appendingPathComponent("\(name).png")
        try png.write(to: url)
        window.close()
        return url
    }
}
