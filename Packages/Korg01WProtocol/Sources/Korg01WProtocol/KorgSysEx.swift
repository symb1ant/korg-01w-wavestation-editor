// SPDX-License-Identifier: GPL-3.0-or-later
/// The 01/W's operating modes (Mode Data / Mode Change, manual NOTE 11).
public enum SynthMode: UInt8, CaseIterable, Sendable {
    case combination = 0
    case editCombination = 1
    case program = 2
    case editProgram = 3
    case global = 4
    case sequencer = 6
    case disk = 8

    public var name: String {
        switch self {
        case .combination: "Combination"
        case .editCombination: "Edit Combination"
        case .program: "Program"
        case .editProgram: "Edit Program"
        case .global: "Global"
        case .sequencer: "Sequencer"
        case .disk: "Disk"
        }
    }
}

/// Requests and mode messages for the 01/W series (`F0 42 3n 2B <function> … F7`).
/// `globalChannel` is 0–15 (channel 1 is 0), read from the Device Inquiry reply.
public enum KorgSysEx {
    static func header(_ globalChannel: UInt8, _ function: UInt8) -> [UInt8] {
        [0xF0, 0x42, 0x30 | globalChannel & 0x0F, 0x2B, function]
    }

    /// All Sequence Data dump request (`18`), manual (8). The synth answers with `48`, or `24`.
    public static func allSequenceDumpRequest(globalChannel: UInt8) -> [UInt8] {
        header(globalChannel, 0x18) + [0x00, 0xF7]
    }

    /// All Program Parameter dump request (`1C`), manual (5). The synth answers with `4C`, or `24`.
    public static func allProgramDumpRequest(globalChannel: UInt8) -> [UInt8] {
        header(globalChannel, 0x1C) + [0x00, 0xF7]
    }

    /// Program Parameter dump request (`10`), manual (2): the program now in the edit buffer. Received in Program and
    /// Edit Program mode. The synth answers with `40`, or `24`. **Unverified:** the message has no `00` byte before
    /// the EOX, unlike the "All" requests (read from the manual's scan).
    public static func programParameterDumpRequest(globalChannel: UInt8) -> [UInt8] {
        header(globalChannel, 0x10) + [0xF7]
    }

    /// Combination Parameter dump request (`19`), manual (6): the combination now in the edit buffer. Received in
    /// Combination and Edit Combination mode. The synth answers with `49`, or `24`. **Unverified**, as `10` above.
    public static func combinationParameterDumpRequest(globalChannel: UInt8) -> [UInt8] {
        header(globalChannel, 0x19) + [0xF7]
    }

    /// All Combination Parameter dump request (`1D`), manual (7). The synth answers with `4D` (about 9.4 s), or `24`.
    public static func allCombinationDumpRequest(globalChannel: UInt8) -> [UInt8] {
        header(globalChannel, 0x1D) + [0x00, 0xF7]
    }

    /// Global Data dump request (`0E`), manual (9). The synth answers with `51`, or `24`.
    public static func globalDumpRequest(globalChannel: UInt8) -> [UInt8] {
        header(globalChannel, 0x0E) + [0x00, 0xF7]
    }

    /// Drums Data dump request (`0D`), manual (10). The synth answers with `52` (about 0.6 s), or `24`.
    public static func drumsDumpRequest(globalChannel: UInt8) -> [UInt8] {
        header(globalChannel, 0x0D) + [0x00, 0xF7]
    }

    /// All Data dump request (`0F`), manual (11): global, drums, combinations, programs and sequences in one message.
    /// The synth answers with `50` (24 to 94 s), or `24`.
    public static func allDataDumpRequest(globalChannel: UInt8) -> [UInt8] {
        header(globalChannel, 0x0F) + [0x00, 0xF7]
    }

    /// Program Write Request (`11`), manual (12): stores the program in the edit buffer into slot `index` (0–99 bank A,
    /// 100–199 bank B). Received in Program and Edit Program mode. The synth answers `21` or `22`. **Unverified:** that
    /// the bank byte is 0 for A and 1 for B (NOTE 1 was not read; the tests of this app only use the fake device).
    public static func programWriteRequest(globalChannel: UInt8, index: Int) throws -> [UInt8] {
        guard (0 ..< 200).contains(index) else { throw SysExError.badIndex }
        return header(globalChannel, 0x11) + [UInt8(index / 100), UInt8(index % 100), 0xF7]
    }

    /// Combination Write Request (`1A`), manual (13): as `11`, for the combination in the edit buffer. Received in
    /// Combination and Edit Combination mode. **Unverified**, as `11`.
    public static func combinationWriteRequest(globalChannel: UInt8, index: Int) throws -> [UInt8] {
        guard (0 ..< 200).contains(index) else { throw SysExError.badIndex }
        return header(globalChannel, 0x1A) + [UInt8(index / 100), UInt8(index % 100), 0xF7]
    }

    /// Mode Request (`12`), manual (1). The synth answers with Mode Data (`42`).
    public static func modeRequest(globalChannel: UInt8) -> [UInt8] {
        header(globalChannel, 0x12) + [0xF7]
    }

    /// Mode Change (`4E`), manual (22). The synth answers with `23` or `24`.
    public static func modeChange(globalChannel: UInt8, to mode: SynthMode) -> [UInt8] {
        header(globalChannel, 0x4E) + [mode.rawValue, 0x00, 0xF7]
    }
}

/// Mode Data (`42`): the current mode and card status. `Fixtures/mode-data.syx` (Sequencer mode,
/// no cards) confirms the 10-byte layout. Only the mode byte is decoded; the card and PCM bytes
/// are kept raw, and what they hold with a card fitted is **unverified**.
public struct ModeData: Equatable, Sendable {
    public var rawMode: UInt8
    public var mode: SynthMode?
    public var cardVariation: UInt8
    public var pcmMemoryStatus: UInt8
}

/// A decoded message from the synth.
public enum KorgMessage: Equatable, Sendable {
    case modeData(ModeData)
    case sequenceDump(SequenceDump)
    case programDump(ProgramDump)
    /// `23`: data load completed.
    case loadCompleted
    /// `24`: data load error (for example memory protected).
    case loadError
    /// `26`: the synth could not parse what it was sent.
    case formatError
    case writeCompleted
    case writeError
    /// A valid 01/W message with a function code this app does not decode.
    case other(function: UInt8)

    /// Throws for anything that is not a well-framed 01/W message.
    public init(parsing message: [UInt8]) throws {
        guard message.count >= 6 else { throw SysExError.tooShort }
        guard message.first == 0xF0, message.last == 0xF7, message[1] == 0x42,
              message[2] & 0xF0 == 0x30, message[3] == 0x2B
        else { throw SysExError.badFraming }
        switch message[4] {
        case 0x48: self = .sequenceDump(try SequenceDump(parsing: message))
        case 0x4C: self = .programDump(try ProgramDump(parsing: message))
        case 0x42:
            // F0 42 3n 2B 42 <mode> 00 <card> <pcm> F7 per the manual. Only the mode byte is relied
            // on, so a reply of a different length is still understood (the layout is unverified).
            guard message.count >= 7 else { throw SysExError.badFraming }
            let card = message.count > 8 ? message[7] : 0
            let pcm = message.count > 9 ? message[8] : 0
            self = .modeData(ModeData(rawMode: message[5], mode: SynthMode(rawValue: message[5]),
                                      cardVariation: card, pcmMemoryStatus: pcm))
        case 0x23: self = .loadCompleted
        case 0x24: self = .loadError
        case 0x26: self = .formatError
        case 0x21: self = .writeCompleted
        case 0x22: self = .writeError
        default: self = .other(function: message[4])
        }
    }
}
