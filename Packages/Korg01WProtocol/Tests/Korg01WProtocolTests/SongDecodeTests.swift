// SPDX-License-Identifier: GPL-3.0-or-later
import Testing
@testable import Korg01WProtocol

/// Values below are the fixture's documented defaults (as observed in the capture, and
/// Tools/decode01w.py). Non-default values (pan, mute, transpose, detune) wait for a capture.
struct SongDecodeTests {
    @Test func decodesSongZeroOfTheEmptyFixture() throws {
        let dump = try SequenceDump(parsing: loadFixture("empty-song.syx"))
        let song = try #require(dump.song(0))
        #expect(song.tempo == 90)
        #expect(song.name == "New Song")
        #expect(song.tracks.count == 16)

        let t1 = song.tracks[0]
        #expect(t1.channel == 1 && t1.blockChannel == 1)
        #expect(t1.program == 109) // B09
        #expect(t1.level == 127)
        #expect(t1.pan.rawValue == 5 && t1.pan.label == "A5:B5")
        #expect(t1.status == .both && !t1.muted)
        #expect(t1.transpose == 0 && t1.detune == 0)

        #expect(song.tracks[1].program == 1) // A01
        for (i, track) in song.tracks.enumerated() {
            #expect(track.channel == i + 1 && track.blockChannel == i + 1)
            #expect(track.level == 127 && track.status == .both)
            if i >= 2 { #expect(track.program == 0) }
        }
    }

    @Test func decodesEveryAvailableSongAndRejectsBadIndexes() throws {
        let dump = try SequenceDump(parsing: loadFixture("empty-song.syx"))
        for index in 0 ..< 10 { #expect(dump.song(index)?.index == index) }
        #expect(dump.song(-1) == nil && dump.song(10) == nil)
    }

    @Test func labelsStoredPan() {
        let labels = [0, 5, 10, 11, 12, 13, 14, 15, 16].map { StoredPan(rawValue: UInt8($0)).label }
        #expect(labels == ["A10:B0", "A5:B5", "A0:B10", "C", "C+D", "D", "ALL", "PRG", "?"])
    }

    @Test func displayLabelsAreLeftCentreRight() {
        let labels = (0 ... 16).map { StoredPan(rawValue: UInt8($0)).displayLabel }
        #expect(labels == ["L5", "L4", "L3", "L2", "L1", "C", "R1", "R2", "R3", "R4", "R5",
                           "Bus C", "Bus C+D", "Bus D", "All buses", "Program", "?"])
        // The manual's notation is kept for the decoder, and the two agree on the ends and centre.
        #expect(StoredPan(rawValue: 0).label == "A10:B0" && StoredPan(rawValue: 5).label == "A5:B5" && StoredPan(rawValue: 10).label == "A0:B10")
    }

    @Test func decodesFlagsAndSignedValuesFromPatchedBytes() throws {
        // Synthetic patch of a copy of the fixture, only to exercise the bit handling.
        var dump = try SequenceDump(parsing: loadFixture("empty-song.syx"))
        dump.data[16 + 2] = 0b101 // track 3: INT + mute
        dump.data[77 + 2 * 11 + 2] = 0xE8 // track 3 transpose −24
        dump.data[77 + 2 * 11 + 3] = 0x32 // track 3 detune +50
        let track = try #require(dump.song(0)).tracks[2]
        #expect(track.status == .int && track.muted)
        #expect(track.transpose == -24 && track.detune == 50)
    }
}
