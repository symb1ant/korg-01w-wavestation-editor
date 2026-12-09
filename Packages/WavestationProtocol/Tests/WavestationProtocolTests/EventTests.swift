// SPDX-License-Identifier: GPL-3.0-or-later
import Testing
@testable import WavestationProtocol

struct EventTests {
    @Test func panelMultisetSelectsDecode() throws {
        for n in 1 ... 3 {
            let bytes = try loadWavestation("listen-20261029-163106-1-\(n)-5B.syx")
            #expect(try WavestationEvent(parsing: bytes) == .multisetSelected(n))
        }
    }

    @Test func panelParameterChangesDecodeAndEncodeBackToTheSameBytes() throws {
        // The panel's first parameter change was number 266 (the current effect) with value +2; then MULTISET_PROG_NUM 34 stepped +5, +6, ...
        let effect = try loadWavestation("listen-20261029-163106-1-4-41.syx")
        #expect(try WavestationEvent(parsing: effect) == .parameterChange(ParameterChange(number: 266, value: 2)))
        let program = try loadWavestation("listen-20261029-163106-1-5-41.syx")
        #expect(try WavestationEvent(parsing: program) == .parameterChange(ParameterChange(number: 34, value: 5)))

        let execute = try loadWavestation("listen-20261029-163106-1-7-43.syx")
        guard case let .parameterChange(change) = try WavestationEvent(parsing: execute) else {
            Issue.record("expected a parameter change")
            return
        }
        #expect(change.number == ParameterChange.Number.executeWrite && change.intValue == 1 && change.isExecuteAction)

        for name in ["listen-20261029-163106-1-4-41", "listen-20261029-163106-1-5-41", "listen-20261029-163106-1-7-43", "listen-20261029-163142-1-1-41"] {
            let bytes = try loadWavestation("\(name).syx")
            guard case let .parameterChange(c) = try WavestationEvent(parsing: bytes) else { continue }
            #expect(try c.encoded(channel: 1) == bytes, "\(name)")
        }
    }

    @Test func parameterNumbersPickTheRightFunctionAndSplitInto7BitBytes() throws {
        #expect(try ParameterChange(number: 379, value: 0).encoded(channel: 1)[4] == 0x41)
        #expect(try ParameterChange(number: 380, value: 0).encoded(channel: 1)[4] == 0x42)
        #expect(try ParameterChange(number: 407, value: 0).encoded(channel: 1)[4] == 0x43)
        #expect(try ParameterChange(number: 266, value: 0).encoded(channel: 1)[5 ... 6] == [0x0A, 0x02])
    }

    @Test func valuesAreSignedDecimalText() throws {
        #expect(try ParameterChange(number: 32, value: 77).encoded(channel: 1) == [0xF0, 0x42, 0x30, 0x28, 0x41, 0x20, 0x00, 0x2B, 0x37, 0x37, 0x00, 0xF7])
        #expect(ParameterChange(number: 433, value: -1).text == "-1")
        #expect(ParameterChange(number: 433, text: "-1").intValue == -1)
    }

    @Test func aSpaceInATextValueIsSentAs7F() throws {
        let bytes = try ParameterChange(number: ParameterChange.Number.multisetName, text: "ABC DEF").encoded(channel: 1)
        #expect(Array(bytes[7 ... 13]) == [0x41, 0x42, 0x43, 0x7F, 0x44, 0x45, 0x46])
        guard case let .parameterChange(back) = try WavestationEvent(parsing: bytes) else { return }
        #expect(back.text == "ABC DEF")
    }

    @Test func executeActionsAreFlagged() {
        #expect(ParameterChange(number: 466, value: 1).isExecuteAction)
        #expect(ParameterChange(number: 471, value: 1).isExecuteAction)
        #expect(!ParameterChange(number: 34, value: 1).isExecuteAction)
        #expect(!ParameterChange(number: 433, value: 1).isExecuteAction)
    }

    @Test func acknowledgementsAndOtherMessagesDecode() throws {
        func event(_ function: UInt8) throws -> WavestationEvent { try WavestationEvent(parsing: [0xF0, 0x42, 0x30, 0x28, function, 0xF7]) }
        #expect(try event(0x23) == .dataLoadCompleted)
        #expect(try event(0x24) == .dataLoadError)
        #expect(try event(0x21) == .writeCompleted)
        #expect(try event(0x22) == .writeError)
        #expect(try event(0x7A) == .other(function: 0x7A))
        #expect(throws: WavestationError.badFraming) { try WavestationEvent(parsing: [0xF0, 0x41, 0x30, 0x28, 0x23, 0xF7]) }
        #expect(throws: WavestationError.badIndex) { try WavestationEvent(parsing: [0xF0, 0x42, 0x30, 0x28, 0x5B, 0x20, 0xF7]) }
    }

    @Test func dumpsDecodeAsDataEvents() throws {
        let bytes = try loadWavestation("run1-3-62.syx")
        guard case let .data(message) = try WavestationEvent(parsing: bytes) else {
            Issue.record("expected data")
            return
        }
        #expect(message.function == 0x62 && message.channel == 1)
    }
}
