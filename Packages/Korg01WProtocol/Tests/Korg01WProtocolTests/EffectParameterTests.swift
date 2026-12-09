// SPDX-License-Identifier: GPL-3.0-or-later
import Testing
@testable import Korg01WProtocol

/// The per-type effect parameter table (manual p. 208, *15-3). The expected values below are read
/// straight from the manual's table; none is checked against a capture yet.
struct EffectParameterTests {
    private func parameter(_ type: Int, _ name: String) throws -> EffectParameter {
        try #require(EffectParameterCatalog.layout(forType: type)?.parameters.first { $0.name == name })
    }

    // MARK: Every type

    @Test func everyTypeHasALayoutAndOffIsNone() {
        #expect(EffectParameterCatalog.layout(forType: 0) == nil)
        #expect(EffectParameterCatalog.layout(forType: 48) == nil)
        for type in 1 ... 47 { #expect(EffectParameterCatalog.layout(forType: type) != nil, "type \(type)") }
    }

    @Test func layoutsStayInsideTheEightBytesWithoutOverlap() throws {
        for type in 1 ... 47 {
            let layout = try #require(EffectParameterCatalog.layout(forType: type))
            var used: [Int] = []
            for parameter in layout.parameters {
                used += Array(parameter.offset ..< parameter.offset + parameter.width)
            }
            used += Array(layout.fixedBytes.keys)
            #expect(used.allSatisfy { (0 ... 7).contains($0) }, "type \(type) offsets")
            #expect(Set(used).count == used.count, "type \(type) overlaps")
        }
    }

    @Test func defaultsAreInRangeAndRoundTrip() throws {
        for type in 1 ... 47 {
            let layout = try #require(EffectParameterCatalog.layout(forType: type))
            let bytes = layout.defaultBytes
            #expect(bytes.count == 8)
            for parameter in layout.parameters {
                #expect(parameter.rawRange.contains(parameter.defaultRaw), "type \(type) \(parameter.name) default")
                #expect(parameter.value(in: bytes) == parameter.defaultRaw, "type \(type) \(parameter.name) round trip")
            }
            // Bytes that are neither a parameter nor fixed are NUL and must be 00.
            let covered = Set(layout.parameters.flatMap { Array($0.offset ..< $0.offset + $0.width) } + layout.fixedBytes.keys)
            for position in 0 ..< 8 where !covered.contains(position) { #expect(bytes[position] == 0, "type \(type) byte \(position)") }
        }
        #expect(EffectParameterCatalog.defaultBytes(forType: 0) == [UInt8](repeating: 0, count: 8))
    }

    @Test func everyParameterHasAName() throws {
        for type in 1 ... 47 {
            let layout = try #require(EffectParameterCatalog.layout(forType: type))
            #expect(layout.parameters.allSatisfy { !$0.name.isEmpty }, "type \(type)")
            #expect(Set(layout.parameters.map(\.name)).count == layout.parameters.count, "type \(type) duplicate names")
        }
    }

    // MARK: Layouts match the manual

    @Test func hallFamilyShareOneLayoutWithNulBytes() throws {
        let hall = try #require(EffectParameterCatalog.layout(forType: 1))
        #expect(hall.parameters.map(\.name) == ["Reverb Time", "High Damp", "Pre Delay", "E.R Level", "EQ High", "EQ Low"])
        #expect(hall.parameters.map(\.offset) == [0, 2, 3, 4, 6, 7])
        for type in 2 ... 6 { #expect(EffectParameterCatalog.layout(forType: type) == hall, "type \(type)") }
        // Offsets 1 and 5 are NUL: never edited, always 00.
        #expect(hall.defaultBytes[1] == 0 && hall.defaultBytes[5] == 0)
    }

    @Test func eqOrderDiffersBetweenFamilies() throws {
        #expect(try parameter(1, "EQ High").offset == 6)   // Hall: High then Low
        #expect(try parameter(7, "EQ Low").offset == 6)    // Plates and Spring: Low then High
        #expect(try parameter(25, "EQ Low").offset == 6)   // Flanger
        #expect(try parameter(37, "High Gain").offset == 6)
    }

    @Test func sharedLayoutsAreShared() {
        for (types, first) in [(7 ... 9, 7), (10 ... 12, 10), (13 ... 14, 13), (16 ... 18, 16), (19 ... 20, 19), (21 ... 22, 21),
                               (25 ... 27, 25), (30 ... 31, 30), (38 ... 39, 38), (44 ... 45, 44)] {
            for type in types { #expect(EffectParameterCatalog.layout(forType: type) == EffectParameterCatalog.layout(forType: first), "type \(type)") }
        }
    }

    @Test func differentFamiliesDiffer() {
        #expect(EffectParameterCatalog.layout(forType: 1) != EffectParameterCatalog.layout(forType: 7))
        #expect(EffectParameterCatalog.layout(forType: 32) != EffectParameterCatalog.layout(forType: 33)) // phaser 1 and 2 differ in MG bits
        #expect(EffectParameterCatalog.layout(forType: 35) != EffectParameterCatalog.layout(forType: 36)) // auto pan and tremolo likewise
        #expect(EffectParameterCatalog.layout(forType: 42) != EffectParameterCatalog.layout(forType: 43))
    }

    @Test func delayFlangerFixesItsWaveShapeByte() throws {
        let layout = try #require(EffectParameterCatalog.layout(forType: 43))
        #expect(layout.fixedBytes == [6: 0b100])
        #expect(layout.defaultBytes[6] == 0b100)
        #expect(try parameter(42, "Mod Waveform").offset == 6)
    }

    // MARK: Display values from the manual's ranges

    @Test func reverbTimeMatchesTheManualRange() throws {
        let hall = try parameter(1, "Reverb Time")
        #expect(hall.displayText(0x2F) == "4.9 s")
        #expect(hall.displayText(0) == "0.2 s")
        #expect(hall.displayText(0x61) == "9.9 s")
        #expect(hall.defaultRaw == 0x2F)
        #expect(try parameter(41, "Reverb Time").rawRange == 0 ... 0x2F)
        #expect(try parameter(41, "Reverb Time").displayText(0x2F) == "4.9 s")
    }

    @Test func signedEqAndFeedbackUseTwosComplement() throws {
        let eq = try parameter(1, "EQ High")
        var bytes = [UInt8](repeating: 0, count: 8)
        eq.encode(-12, into: &bytes)
        #expect(bytes[6] == 0xF4)
        #expect(eq.value(in: bytes) == -12)
        eq.encode(12, into: &bytes)
        #expect(bytes[6] == 0x0C)
        #expect(eq.displayText(-12) == "-12 dB" && eq.displayText(12) == "+12 dB" && eq.displayText(0) == "0 dB")
        let feedback = try parameter(13, "Feedback")
        feedback.encode(-99, into: &bytes)
        #expect(bytes[2] == 0x9D)
        feedback.encode(99, into: &bytes)
        #expect(bytes[2] == 0x63)
        // Out-of-range values are clamped, never wrapped.
        eq.encode(100, into: &bytes)
        #expect(eq.value(in: bytes) == 12)
    }

    @Test func delayTimesAreSixteenBitLowByteFirst() throws {
        let delay = try parameter(13, "Delay Time L")
        #expect(delay.width == 2 && delay.offset == 0 && delay.rawRange == 0 ... 500)
        var bytes = [UInt8](repeating: 0, count: 8)
        delay.encode(500, into: &bytes)
        #expect(bytes[0] == 0xF4 && bytes[1] == 0x01) // 1F4h
        #expect(delay.value(in: bytes) == 500)
        #expect(delay.displayText(500) == "500 ms")
        let right = try parameter(13, "Delay Time R")
        #expect(right.offset == 4 && right.width == 2)
        right.encode(300, into: &bytes)
        #expect(delay.value(in: bytes) == 500 && right.value(in: bytes) == 300)
        #expect(try parameter(7, "Pre Delay").rawRange == 0 ... 400) // 190h
    }

    @Test func modulationSpeedFollowsThreeRanges() {
        let speed = EffectParameter(offset: 1, name: "s", kind: .lfoSpeed, unit: "Hz", defaultRaw: 0)
        #expect(speed.displayText(0x00) == "0.03 Hz")
        #expect(speed.displayText(0x63) == "3.00 Hz")
        #expect(speed.displayText(0x64) == "3.1 Hz")
        #expect(speed.displayText(0xC7) == "13.0 Hz")
        #expect(speed.displayText(0xC8) == "14 Hz")
        #expect(speed.displayText(0xD8) == "30 Hz")
        #expect(speed.rawRange == 0 ... 0xD8)
    }

    @Test func plainRangesFromTheManual() throws {
        #expect(try parameter(10, "E.R Time").displayText(0) == "100 ms")
        #expect(try parameter(10, "E.R Time").displayText(0x46) == "800 ms")
        #expect(try parameter(28, "Emphatic Point").displayValue(0) == "1")
        #expect(try parameter(28, "Emphatic Point").displayValue(9) == "10")
        #expect(try parameter(30, "Drive (Edge)").rawRange == 1 ... 111)
        #expect(try parameter(37, "Low Freq").rawRange == 0 ... 29)
        #expect(try parameter(23, "Filter Split Point").rawRange == 0 ... 18)
        #expect(try parameter(25, "Delay Time").rawRange == 0 ... 200)
        #expect(try parameter(21, "Delay Time L").rawRange == 0 ... 250)
        #expect(try parameter(38, "Delay Time 2").displayText(0xE1) == "450 ms")
        #expect(try parameter(7, "E.R Level").rawRange == 1 ... 10)
    }

    @Test func waveformChoices() throws {
        let chorus = try parameter(19, "Mod Waveform")
        #expect(chorus.offset == 2 && chorus.choices?.map(\.raw) == [0b010, 0b011])
        #expect(chorus.displayText(0b011) == "Triangle" && chorus.displayText(0b010) == "Sine")
        #expect(try parameter(33, "Mod Waveform").choices?.map(\.raw) == [0b000, 0b001]) // Phaser 2: bit1 is 0
        #expect(try parameter(32, "Mod Waveform").choices?.map(\.raw) == [0b010, 0b011]) // Phaser 1: bit1 is 1
        let quad = try parameter(21, "Mod Waveform")
        #expect(quad.choices?.map(\.raw) == [0xEB, 0xFF, 0x00, 0x14])
        #expect(quad.displayText(0xEB) == "Triangle +10" && quad.displayText(0x14) == "Sine +10")
        #expect(quad.displayText(7) == "Other (7)")
        var bytes = [UInt8](repeating: 0, count: 8)
        quad.encode(0xEB, into: &bytes)
        #expect(bytes[4] == 0xEB && quad.value(in: bytes) == 0xEB)
    }

    @Test func editingOneParameterLeavesTheOthersAlone() throws {
        let layout = try #require(EffectParameterCatalog.layout(forType: 1))
        var bytes = layout.defaultBytes
        let before = bytes
        try parameter(1, "High Damp").encode(60, into: &bytes)
        #expect(bytes[2] == 60)
        for i in 0 ..< 8 where i != 2 { #expect(bytes[i] == before[i]) }
    }
}
