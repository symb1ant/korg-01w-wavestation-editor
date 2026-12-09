// SPDX-License-Identifier: GPL-3.0-or-later
import CoreText
import Foundation

/// Registers the fonts bundled in `App/Fonts/` (Barlow Condensed and IBM Plex Mono, see
/// `App/Fonts`) with Core Text for this process. `Theme.Fonts` calls it lazily, so the
/// app, SwiftUI previews and tests all get the fonts without any Info.plist setting.
enum FontRegistry {
    /// PostScript names of every bundled font file.
    static let bundledNames = [
        "BarlowCondensed-Regular", "BarlowCondensed-Medium", "BarlowCondensed-SemiBold", "BarlowCondensed-Bold",
        "IBMPlexMono-Regular", "IBMPlexMono-Medium", "IBMPlexMono-SemiBold",
    ]

    private final class BundleAnchor {}

    /// `static let` is initialised once, thread-safely, on first use (like a lazily created singleton
    /// in C#), so registering twice is impossible.
    private static let registration: Int = {
        let urls = Bundle(for: BundleAnchor.self).urls(forResourcesWithExtension: "ttf", subdirectory: nil) ?? []
        var failures = 0
        for url in urls {
            var error: Unmanaged<CFError>?
            // Already registered by something else counts as fine; only a real failure is counted.
            if !CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error) {
                let code = error.map { CFErrorGetCode($0.takeUnretainedValue()) } ?? 0
                if code != CFIndex(CTFontManagerError.alreadyRegistered.rawValue) { failures += 1 }
            }
        }
        return failures
    }()

    /// Registers the fonts (once). Returns how many files failed to register, normally 0.
    @discardableResult
    static func registerBundledFonts() -> Int { registration }
}
