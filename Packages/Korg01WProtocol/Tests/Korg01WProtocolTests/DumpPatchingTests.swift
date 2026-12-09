// SPDX-License-Identifier: GPL-3.0-or-later
import Testing
@testable import Korg01WProtocol

struct DumpPatchingTests {
    private func fixtureDump(_ name: String = "empty-song.syx") throws -> SequenceDump {
        try SequenceDump(parsing: loadFixture(name))
    }

    @Test func patchingEveryTrackWithItsOwnValuesChangesNothing() throws {
        for name in ["empty-song.syx", "song-dump.syx"] {
            var dump = try fixtureDump(name)
            let original = dump
            for song in 0 ..< 10 {
                let decoded = try #require(original.song(song))
                for (t, track) in decoded.tracks.enumerated() { try dump.setTrack(track, track: t, song: song) }
                try dump.setEffects(decoded.effects, song: song)
            }
            #expect(dump == original, "\(name) changed when patched with its own values")
            #expect(dump.encoded() == (try loadFixture(name)))
        }
    }

    @Test func aChangeTouchesOnlyTheBytesItNames() throws {
        let original = try fixtureDump()
        var dump = original
        var track = try #require(original.song(0)).tracks[2]
        track.channel = 5
        track.program = 142
        track.level = 60
        track.status = .int
        track.muted = true
        track.pan = StoredPan(rawValue: 2)
        track.transpose = -12
        track.detune = 7
        try dump.setTrack(track, track: 2, song: 0)

        let decoded = try #require(dump.song(0)).tracks[2]
        track.blockChannel = 5 // the write puts the channel in both places
        #expect(decoded == track)

        // Exactly these offsets changed: header channel, status, program, level, transpose, detune, pan, block channel.
        let base = 0
        let expected = [base + 2, base + 16 + 2] + [0, 1, 2, 3, 4, 10].map { base + 77 + 2 * 11 + $0 }
        #expect(Set(dump.differingOffsets(from: original)) == Set(expected))
        // Everything else, including the reserved bytes and the other songs, is untouched.
        #expect(dump.song(1) == original.song(1))
        #expect(dump.data[47] == original.data[47] && Array(dump.data[253 ... 258]) == Array(original.data[253 ... 258]))
    }

    @Test func statusKeepsItsUpperBits() throws {
        var dump = try fixtureDump()
        dump.data[16] = 0b1010_0011 // upper bits set, as if the synth used them
        var track = try #require(dump.song(0)).tracks[0]
        track.status = .ext
        track.muted = true
        try dump.setTrack(track, track: 0, song: 0)
        #expect(dump.data[16] == 0b1010_0110)
    }

    @Test func effectsRoundTripAndTouchOnlyTheirBytes() throws {
        let original = try fixtureDump()
        var dump = original
        var effects = try #require(original.song(0)).effects
        #expect(effects.type1 == 0 && effects.type2 == 0)
        #expect(effects.output3Pan == 0x65 && effects.output4Pan == 0x01) // the observed defaults
        effects.type1 = 1
        effects.type2 = 19
        effects.balance = [100, 90, 50, 40]
        effects.parameters1 = [1, 2, 3, 4, 5, 6, 7, 8]
        effects.parameters2 = [8, 7, 6, 5, 4, 3, 2, 1]
        effects.modulationSource1 = 4
        effects.modulationAmount1 = -15
        effects.modulationSource2 = 7
        effects.modulationAmount2 = 15
        effects.placement = .parallel2
        effects.setOutput(0, on: true)
        effects.setOutput(3, on: true)
        try dump.setEffects(effects, song: 0)

        #expect(try #require(dump.song(0)).effects == effects)
        #expect(dump.differingOffsets(from: original).allSatisfy { (48 ... 76).contains($0) })
        #expect(effects.io == 0b0010_1001)
        #expect(effects.placement == .parallel2 && effects.isOutputOn(0) && !effects.isOutputOn(1))
    }

    @Test func rejectsValuesTheDumpCannotHold() throws {
        var dump = try fixtureDump()
        let good = try #require(dump.song(0)).tracks[0]
        for change in [
            { (t: inout TrackSettings) in t.channel = 17 }, { $0.channel = 0 }, { $0.program = 200 },
            { $0.level = 128 }, { $0.transpose = 25 }, { $0.detune = -51 }, { $0.pan = StoredPan(rawValue: 16) },
        ] {
            var bad = good
            change(&bad)
            #expect(throws: SysExError.self) { try dump.setTrack(bad, track: 0, song: 0) }
        }
        #expect(throws: SysExError.badIndex) { try dump.setTrack(good, track: 16, song: 0) }
        #expect(throws: SysExError.badIndex) { try dump.setTrack(good, track: 0, song: 10) }

        var effects = try #require(dump.song(0)).effects
        effects.type1 = 48
        #expect(throws: SysExError.self) { try dump.setEffects(effects, song: 0) }
        effects.type1 = 0
        effects.balance = [101, 0, 0, 0]
        #expect(throws: SysExError.self) { try dump.setEffects(effects, song: 0) }
        // A failed write leaves the dump as it was.
        #expect(dump.encoded() == (try loadFixture("empty-song.syx")))
    }

    @Test func describesDifferingOffsets() throws {
        let a = try fixtureDump("empty-song.syx")
        let b = try fixtureDump("song-dump.syx")
        let offsets = b.differingOffsets(from: a)
        #expect(offsets == [77, 77 + 11]) // T1 and T2 programs: the only difference between the two captures
        #expect(offsets.map(SequenceDump.describe(offset:)) == ["song 0 track 1 program", "song 0 track 2 program"])
        #expect(SequenceDump.describe(offset: 2) == "song 0 track 3 channel (header)")
        #expect(SequenceDump.describe(offset: 272 + 16 + 4) == "song 1 track 5 status")
        #expect(SequenceDump.describe(offset: 50) == "song 0 effects byte 2")
        #expect(SequenceDump.describe(offset: 3000) == "track data address")
        #expect(SequenceDump.describe(offset: 4000) == "sequence data")
    }

    @Test func effectCatalogNames() {
        #expect(EffectCatalog.names.count == 48)
        #expect(EffectCatalog.name(for: 0) == "Off" && EffectCatalog.name(for: 1) == "Hall 1")
        #expect(EffectCatalog.name(for: 34) == "Rotary Speaker" && EffectCatalog.name(for: 47) == "Delay/Rotary Speaker")
        #expect(EffectCatalog.name(for: 99) == "Type 99")
    }
}

struct FactoryDefaultTests {
    @Test func bothRealCapturesLookFreshlyBooted() throws {
        for name in ["empty-song.syx", "song-dump.syx"] {
            let dump = try SequenceDump(parsing: loadFixture(name))
            for index in 0 ..< 10 { #expect(dump.song(index)?.looksFactoryDefault == true, "\(name) song \(index)") }
        }
    }

    @Test func programsDoNotMatterButAnythingElseDoes() throws {
        let base = try SequenceDump(parsing: loadFixture("song-dump.syx"))
        var dump = base
        var track = try #require(dump.song(0)).tracks[7]
        track.program = 150
        try dump.setTrack(track, track: 7, song: 0)
        #expect(dump.song(0)?.looksFactoryDefault == true) // a different program is still "fresh"

        let changes: [(String, (inout SequenceDump) throws -> Void)] = [
            ("level", { var t = try #require($0.song(0)).tracks[3]; t.level = 100; try $0.setTrack(t, track: 3, song: 0) }),
            ("channel", { var t = try #require($0.song(0)).tracks[3]; t.channel = 9; try $0.setTrack(t, track: 3, song: 0) }),
            ("mute", { var t = try #require($0.song(0)).tracks[3]; t.muted = true; try $0.setTrack(t, track: 3, song: 0) }),
            ("status", { var t = try #require($0.song(0)).tracks[3]; t.status = .int; try $0.setTrack(t, track: 3, song: 0) }),
            ("pan", { var t = try #require($0.song(0)).tracks[3]; t.pan = StoredPan(rawValue: 1); try $0.setTrack(t, track: 3, song: 0) }),
            ("effect", { var e = try #require($0.song(0)).effects; e.type1 = 5; try $0.setEffects(e, song: 0) }),
            ("name", { $0.data[37] = UInt8(ascii: "X") }),
        ]
        for (what, change) in changes {
            var changed = base
            try change(&changed)
            #expect(changed.song(0)?.looksFactoryDefault == false, "\(what) should make it not look freshly booted")
        }
    }
}
