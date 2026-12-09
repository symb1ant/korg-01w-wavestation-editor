// SPDX-License-Identifier: GPL-3.0-or-later
import Korg01WProtocol

/// The Wavestation SR's twelve sound banks and how MIDI reaches them. A part's stored bank number (0 to 11, the number the
/// Multi dump and the performance dumps use) is, in order, RAM1, RAM2, ROM11, CARD, RAM3, ROM4 to ROM10. Bank Select
/// LSB (CC32, value 0 to 5) picks a PAIR of banks, which is the stored number divided by 2 (RAM1/RAM2, ROM11/CARD,
/// RAM3/ROM4, ROM5/ROM6, ROM7/ROM8, ROM9/ROM10), and a Program Change then picks one of the pair's 100 performances:
/// 0 to 49 in the first bank and 50 to 99 in the second. Confirmed on the SR's PERFORM screen with ten pairs
/// (2026-11-01); a Program Change above 99 shows the last performance of the pair.
public enum WavestationBanks {
    public static let count = 12
    public static let performancesPerBank = 50

    public static let labels = ["RAM1", "RAM2", "ROM11", "CARD", "RAM3", "ROM4", "ROM5", "ROM6", "ROM7", "ROM8", "ROM9", "ROM10"]

    /// The banks the app offers, in the order the SR's BANK button cycles them: RAM1 to RAM3, then ROM4 to ROM11. This is the
    /// order a person expects in a list; `labels` is the stored numbering, which is a different order. The card slot (3) is
    /// left out: there is no card to choose from. A Multiset that stores it still shows its label.
    public static let displayOrder = [0, 1, 4, 5, 6, 7, 8, 9, 10, 11, 2]

    /// "ROM11", or "B13" for a number outside 0 to 11 (nothing in the captures, but a dump can hold any byte).
    public static func label(_ bank: Int) -> String {
        labels.indices.contains(bank) ? labels[bank] : "B\(bank)"
    }

    public static func isKnown(_ bank: Int) -> Bool { labels.indices.contains(bank) }

    /// The messages that select `program` (0 to 49) in `bank` on a channel (0 to 15): Bank Select MSB 0, Bank Select LSB, then
    /// the Program Change, which takes effect with the bank.
    public static func selection(bank: Int, program: Int, channel: Int) -> [ChannelMessage] {
        let channel = UInt8(truncatingIfNeeded: channel)
        let program = min(max(program, 0), performancesPerBank - 1)
        let change = (bank % 2) * performancesPerBank + program
        return [
            .controlChange(channel: channel, controller: 0, value: 0),
            .controlChange(channel: channel, controller: 32, value: UInt8(bank / 2)),
            .programChange(channel: channel, program: UInt8(change)),
        ]
    }
}
