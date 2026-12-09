// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import SwiftUI
import Testing
@testable import Korg01WEditor

/// The design tokens and fonts.
@MainActor
struct ThemeTests {
    @Test func everyBundledFontResolvesByName() {
        #expect(FontRegistry.registerBundledFonts() == 0, "a font file failed to register")
        for name in FontRegistry.bundledNames {
            #expect(NSFont(name: name, size: 12) != nil, "\\(name) is not available")
        }
    }

    @Test func theFamiliesAreTheDesignedOnes() {
        FontRegistry.registerBundledFonts()
        #expect(NSFont(name: "BarlowCondensed-SemiBold", size: 12)?.familyName == "Barlow Condensed")
        #expect(NSFont(name: "IBMPlexMono-Medium", size: 12)?.familyName == "IBM Plex Mono")
    }

    @Test func everyWeightMapsToABundledFont() {
        let weights: [Font.Weight] = [.ultraLight, .thin, .light, .regular, .medium, .semibold, .bold, .heavy, .black]
        for weight in weights {
            #expect(FontRegistry.bundledNames.contains(Theme.Fonts.condensedName(weight)), "condensed \\(weight)")
            #expect(FontRegistry.bundledNames.contains(Theme.Fonts.monoName(weight)), "mono \\(weight)")
        }
    }

    @Test func tokensHaveTheSpecifiedValues() {
        #expect(rgb(Theme.accent) == [255, 166, 43])
        #expect(rgb(Theme.panel) == [28, 30, 33])
        #expect(rgb(Theme.lcd) == [18, 13, 5])
        #expect(rgb(Theme.ledSynced) == [61, 220, 132])
        #expect(rgb(Theme.mute) == [255, 90, 79])
    }

    /// The spec says `label` passes 4.5:1 on `panel`; the other text pairs the design relies on do too.
    @Test func textColoursReadOnTheirBackgrounds() {
        #expect(contrast(Theme.label, Theme.panel) >= 4.5)
        #expect(contrast(Theme.text, Theme.panel) >= 4.5)
        #expect(contrast(Theme.textValue, Theme.well) >= 4.5)
        #expect(contrast(Theme.accent, Theme.lcd) >= 4.5)
        #expect(contrast(Theme.lcdDim, Theme.lcd) >= 4.5)
        #expect(contrast(Theme.onLit, Theme.accent) >= 4.5)
        #expect(contrast(Theme.onLit, Theme.mute) >= 4.5)
    }

    @Test func hexInitialiserIsSRGB() {
        #expect(rgb(Color(hex: 0x000000)) == [0, 0, 0])
        #expect(rgb(Color(hex: 0xFFFFFF)) == [255, 255, 255])
    }

    // MARK: Helpers

    private func rgb(_ colour: Color) -> [Int] {
        let c = NSColor(colour).usingColorSpace(.sRGB) ?? .black
        return [Int((c.redComponent * 255).rounded()), Int((c.greenComponent * 255).rounded()), Int((c.blueComponent * 255).rounded())]
    }

    /// WCAG contrast ratio between two colours.
    private func contrast(_ a: Color, _ b: Color) -> Double {
        let (la, lb) = (luminance(a), luminance(b))
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    private func luminance(_ colour: Color) -> Double {
        let c = NSColor(colour).usingColorSpace(.sRGB) ?? .black
        func linear(_ v: CGFloat) -> Double {
            let s = Double(v)
            return s <= 0.03928 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(c.redComponent) + 0.7152 * linear(c.greenComponent) + 0.0722 * linear(c.blueComponent)
    }
}
