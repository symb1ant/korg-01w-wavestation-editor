// SPDX-License-Identifier: GPL-3.0-or-later
/// Sound names by bank and program, for the Wavestation strips: what a part's stored bank and program number mean, as
/// words. A part's stored bank and program index the SR's banks of 50 directly (checked against captures on 2026-10-31),
/// so a name is `names(bank:)[program]`.
///
/// The names ship with the app (`WavestationROMNames.swift`, made from captures of the developer's SR by
/// `Tools/make-rom-names.py`): every bank except the card slot. They are the factory sounds; a RAM bank the SR has had
/// edited would not match, and the app never reads names from the SR.
public enum PerformanceNames {
    public static let namesPerBank = 50

    /// The name of one sound, or nil for a bank with no names (the card slot) or a program outside 0 to 49.
    public static func name(bank: Int, program: Int) -> String? {
        guard (0 ..< namesPerBank).contains(program) else { return nil }
        return names(bank: bank)?[program]
    }

    /// All 50 names of a bank, or nil if the app has none (the card slot).
    public static func names(bank: Int) -> [String]? { factory[bank] }
}
