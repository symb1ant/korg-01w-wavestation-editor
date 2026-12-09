// SPDX-License-Identifier: GPL-3.0-or-later
/// Anything the SR sends, sorted by kind.
public enum WavestationEvent: Equatable, Sendable {
    /// A dump (`55`, `5E`, `62`, `51`, `5C`, `61`, `4D`), checksum already checked.
    case data(WavestationMessage)
    /// `23`: a data message the SR received was loaded.
    case dataLoadCompleted
    /// `24`: a data message the SR received was refused.
    case dataLoadError
    /// `21` and `22`: Write Complete and Write Error. A parameter-driven write did not send `21` in the captures.
    case writeCompleted
    case writeError
    /// `5B n` or `63 n`: the Multiset changed (from the panel, or the SR echoing a select), 0 to 31.
    case multisetSelected(Int)
    case parameterChange(ParameterChange)
    /// Anything else with a Wavestation header.
    case other(function: UInt8)

    public init(parsing bytes: [UInt8]) throws {
        guard bytes.count >= 6 else { throw WavestationError.tooShort }
        guard bytes[0] == 0xF0, bytes[1] == 0x42, bytes[2] & 0xF0 == 0x30, bytes[3] == 0x28, bytes[bytes.count - 1] == 0xF7 else {
            throw WavestationError.badFraming
        }
        let function = bytes[4]
        switch function {
        case _ where WavestationMessage.dataFunctions.contains(function): self = try .data(WavestationMessage(parsing: bytes))
        case 0x23: self = .dataLoadCompleted
        case 0x24: self = .dataLoadError
        case 0x21: self = .writeCompleted
        case 0x22: self = .writeError
        case 0x5B, 0x63:
            guard bytes.count == 7, bytes[5] < 32 else { throw WavestationError.badIndex }
            self = .multisetSelected(Int(bytes[5]))
        case 0x41, 0x42, 0x43:
            guard let change = ParameterChange(parsing: bytes) else { throw WavestationError.badFraming }
            self = .parameterChange(change)
        default: self = .other(function: function)
        }
    }
}
