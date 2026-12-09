// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

/// The studio hardware look: the design tokens in one place. A colour,
/// radius or font is changed here and nowhere else (`accent` is deliberately one token).
enum Theme {
    // MARK: Colour

    /// Window and page background.
    static let window = Color(hex: 0x121315)
    /// Toolbar.
    static let chrome = Color(hex: 0x1A1C1F)
    /// Setup library, and inset wells such as knob groups.
    static let sidebar = Color(hex: 0x17191B)
    /// Strips, effect units, popovers.
    static let panel = Color(hex: 0x1C1E21)
    static let panelEdgeTop = Color(hex: 0x34383E)
    static let panelEdge = Color(hex: 0x2A2D32)
    /// Sunken areas: strip bay, tab well, message line. `recessDeep` is the darker end of the range.
    static let recess = Color(hex: 0x0F1012)
    static let recessDeep = Color(hex: 0x0B0C0D)
    /// Unlit buttons.
    static let control = Color(hex: 0x2A2D32)
    /// Arrow buttons and small secondary buttons, with `controlSmallEdge` as their border.
    static let controlSmall = Color(hex: 0x26292D)
    static let controlSmallEdge = Color(hex: 0x34383E)
    /// LCD background.
    static let lcd = Color(hex: 0x120D05)
    /// LCD text, lit buttons, fader level line, knob arcs, Send Setup.
    static let accent = Color(hex: 0xFFA62B)
    /// Second line of an LCD (program name, mode).
    static let lcdDim = Color(hex: 0xC98F3C)
    /// Main text, and `textValue` for numeric readouts.
    static let text = Color(hex: 0xD7DADE)
    static let textValue = Color(hex: 0xE6E8EB)
    /// Engraved labels (CH, STATUS, section titles).
    static let label = Color(hex: 0x8D929A)
    /// Fader scale numbers, disabled text.
    static let scale = Color(hex: 0x6F747C)
    /// Text on a lit accent button.
    static let onLit = Color(hex: 0x1A1205)
    /// Lit mute button.
    static let mute = Color(hex: 0xFF5A4F)
    /// Colours used in the mockup but not named in the token table.
    static let well = Color(hex: 0x0D0E10)       // knob well, level readout, song display surround
    static let slot = Color(hex: 0x08090A)       // fader slot
    static let textSoft = Color(hex: 0xC9CCD1)   // pan label, status value
    static let buttonText = Color(hex: 0xB6BAC1) // arrow glyphs, settings button text

    // MARK: Sync-state LEDs

    static let ledSynced = Color(hex: 0x3DDC84)
    static let ledLive = Color(hex: 0x4AA3FF)
    static let ledPending = Color(hex: 0xFFB020)
    static let ledConflict = Color(hex: 0xFF5A4F)
    static let ledUnknown = Color(hex: 0x6B7078)

    // MARK: Shape and spacing

    enum Radius {
        /// Buttons and LCDs.
        static let button: CGFloat = 3
        /// Toolbar controls.
        static let toolbar: CGFloat = 4
        /// Strips and panels.
        static let panel: CGFloat = 6
        /// Popovers.
        static let popover: CGFloat = 8
    }

    /// The spacing steps: 4, 6, 8, 10, 12, 14, 16 pt. Strip gap 6 pt inside a bay with 10 pt padding.
    enum Space {
        static let xs: CGFloat = 4
        static let s: CGFloat = 6
        static let m: CGFloat = 8
        static let l: CGFloat = 10
        static let xl: CGFloat = 12
        static let xxl: CGFloat = 14
        static let xxxl: CGFloat = 16
    }

    // MARK: Type

    /// Barlow Condensed for labels and text, IBM Plex Mono for LCD and numeric readouts. Both are
    /// bundled (`App/Fonts`); a weight that isn't bundled maps to the nearest one.
    enum Fonts {
        static func condensed(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font {
            FontRegistry.registerBundledFonts()
            return .custom(condensedName(weight), fixedSize: size)
        }

        static func mono(_ size: CGFloat, _ weight: Font.Weight = .medium) -> Font {
            FontRegistry.registerBundledFonts()
            return .custom(monoName(weight), fixedSize: size)
        }

        /// PostScript name of the Barlow Condensed file for `weight`.
        static func condensedName(_ weight: Font.Weight) -> String {
            switch weight {
            case .ultraLight, .thin, .light, .regular: "BarlowCondensed-Regular"
            case .medium: "BarlowCondensed-Medium"
            case .semibold: "BarlowCondensed-SemiBold"
            default: "BarlowCondensed-Bold"
            }
        }

        /// PostScript name of the IBM Plex Mono file for `weight`.
        static func monoName(_ weight: Font.Weight) -> String {
            switch weight {
            case .ultraLight, .thin, .light, .regular: "IBMPlexMono-Regular"
            case .medium: "IBMPlexMono-Medium"
            default: "IBMPlexMono-SemiBold"
            }
        }
    }
}

extension Color {
    /// `Color(hex: 0x1C1E21)`, sRGB.
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double(hex >> 16 & 0xFF) / 255,
                  green: Double(hex >> 8 & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: opacity)
    }
}

extension View {
    /// An engraved label: Barlow Condensed, upper case, tracked, in the `label` colour (CH, STATUS, section titles).
    func engraved(_ size: CGFloat = 10, weight: Font.Weight = .semibold, tracking: CGFloat = 1.2) -> some View {
        font(Theme.Fonts.condensed(size, weight))
            .tracking(tracking)
            .textCase(.uppercase)
            .foregroundStyle(Theme.label)
    }

    /// A numeric readout: IBM Plex Mono in the `textValue` colour.
    func readout(_ size: CGFloat = 13, weight: Font.Weight = .semibold) -> some View {
        font(Theme.Fonts.mono(size, weight))
            .foregroundStyle(Theme.textValue)
    }
}

#if DEBUG
/// Every token, and both fonts at the sizes the design uses, for checking against the design.
struct ThemeSwatches: View {
    private let colours: [(String, Color)] = [
        ("window", Theme.window), ("chrome", Theme.chrome), ("sidebar", Theme.sidebar), ("panel", Theme.panel),
        ("panelEdgeTop", Theme.panelEdgeTop), ("panelEdge", Theme.panelEdge), ("recess", Theme.recess),
        ("recessDeep", Theme.recessDeep), ("control", Theme.control), ("controlSmall", Theme.controlSmall),
        ("lcd", Theme.lcd), ("accent", Theme.accent), ("lcdDim", Theme.lcdDim), ("text", Theme.text),
        ("textValue", Theme.textValue), ("label", Theme.label), ("scale", Theme.scale), ("onLit", Theme.onLit),
        ("mute", Theme.mute), ("well", Theme.well), ("slot", Theme.slot), ("textSoft", Theme.textSoft),
        ("ledSynced", Theme.ledSynced), ("ledLive", Theme.ledLive), ("ledPending", Theme.ledPending),
        ("ledConflict", Theme.ledConflict), ("ledUnknown", Theme.ledUnknown),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xxxl) {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(104), spacing: Theme.Space.m), count: 6), spacing: Theme.Space.m) {
                ForEach(colours, id: \.0) { name, colour in
                    VStack(spacing: 3) {
                        RoundedRectangle(cornerRadius: Theme.Radius.button)
                            .fill(colour)
                            .frame(height: 34)
                            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.button).stroke(Theme.panelEdge, lineWidth: 1))
                        Text(name).engraved(9, tracking: 0.6)
                    }
                }
            }
            VStack(alignment: .leading, spacing: Theme.Space.s) {
                Text("Engraved label · CH STATUS PAN BUS").engraved(10)
                Text("Button text FX M SEND SETUP").font(Theme.Fonts.condensed(14, .bold)).tracking(1.4).foregroundStyle(Theme.text)
                Text("Setup name, sentence case 13 to 15 pt").font(Theme.Fonts.condensed(15, .medium)).foregroundStyle(Theme.text)
                Text("03  B09  Sync Lead  +12 ST  127").font(Theme.Fonts.mono(15, .semibold)).foregroundStyle(Theme.accent)
                Text("0 dB   4.9 s   -10").readout(12, weight: .medium)
            }
            .padding(Theme.Space.xl)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: Theme.Radius.panel))
        }
        .padding(Theme.Space.xxxl)
        .frame(width: 700, alignment: .leading)
        .background(Theme.window)
    }
}

#Preview("Theme tokens") {
    ThemeSwatches()
}
#endif
