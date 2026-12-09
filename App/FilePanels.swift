// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import Foundation
import UniformTypeIdentifiers

/// Save and open dialogs for `.syx` files.
@MainActor
enum FilePanels {
    private static var syxType: UTType { UTType(filenameExtension: "syx") ?? .data }

    /// Asks where to save `data`; returns whether it was written.
    @discardableResult
    static func saveSyx(_ data: Data, suggestedName: String, message: String) -> Bool {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = suggestedName
        panel.allowedContentTypes = [syxType]
        panel.message = message
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        return (try? data.write(to: url, options: .atomic)) != nil
    }

    static func openSyx() -> Data? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [syxType]
        panel.allowsMultipleSelection = false
        panel.message = "Choose a .syx file saved from the synth"
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return try? Data(contentsOf: url)
    }
}
