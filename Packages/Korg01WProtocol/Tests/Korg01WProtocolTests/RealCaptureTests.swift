// SPDX-License-Identifier: GPL-3.0-or-later
import Testing
@testable import Korg01WProtocol

/// Captures taken from the developer's 01/W FD with the app's Debug menu (2026-10-18).
struct RealCaptureTests {
    @Test func songDumpRepacksByteForByte() throws {
        let bytes = try loadFixture("song-dump.syx")
        let dump = try SequenceDump(parsing: bytes)
        #expect(bytes.count == 3966)
        #expect(dump.globalChannel == 0 && dump.sequenceSize == 0)
        #expect(dump.data.count == SequenceDump.controlDataLength)
        #expect(dump.encoded() == bytes)
    }

    /// This capture has the same layout as `empty-song.syx` but a different stored program on tracks 1 and 2.
    @Test func songDumpDecodesToWhatTheSynthHeld() throws {
        let dump = try SequenceDump(parsing: loadFixture("song-dump.syx"))
        let song = try #require(dump.song(0))
        #expect(song.name == "New Song" && song.tempo == 90)

        #expect(song.tracks[0].program == 6) // A06
        #expect(song.tracks[1].program == 0) // A00 (the older fixture has A01)
        for (i, track) in song.tracks.enumerated() {
            #expect(track.channel == i + 1 && track.blockChannel == i + 1)
            #expect(track.level == 127 && track.status == .both && !track.muted)
            #expect(track.pan.label == "A5:B5")
            #expect(track.transpose == 0 && track.detune == 0)
            if i >= 2 { #expect(track.program == 0) }
        }
        for index in 1 ..< 10 { #expect(dump.song(index)?.tracks[0].program == 0) }
    }

    @Test func modeDataMatchesTheManualsLayout() throws {
        let message = try KorgMessage(parsing: loadFixture("mode-data.syx"))
        // Sequencer mode, no card, no PCM card: F0 42 30 2B 42 06 00 00 00 F7.
        #expect(message == .modeData(ModeData(rawMode: 6, mode: .sequencer, cardVariation: 0, pcmMemoryStatus: 0)))
    }
}

/// `Fixtures/program-data.syx`: all 200 programs, read from the developer's 01/W FD with the Debug menu.
struct RealProgramDumpTests {
    @Test func repacksByteForByte() throws {
        let bytes = try loadFixture("program-data.syx")
        let dump = try ProgramDump(parsing: bytes)
        #expect(bytes.count == 39_322 && dump.globalChannel == 0)
        #expect(dump.hasExpectedLength, "200 programs of 172 bytes, as the manual says")
        #expect(dump.encoded() == bytes)
    }

    @Test func namesAreTheFactorySounds() throws {
        let dump = try ProgramDump(parsing: loadFixture("program-data.syx"))
        #expect(dump.name(0) == "Ephemerals" && dump.name(1) == "16' Piano" && dump.name(2) == "Orchbrass")
        #expect(dump.name(3) == "Woodwind" && dump.name(99) == "Flutter")
        #expect(dump.name(100) == "DreamWeave" && dump.name(101) == "8' Piano" && dump.name(199) == "Steam")
        #expect(dump.name(200) == nil && dump.name(-1) == nil)
    }

    @Test func everyProgramHasAReadableName() throws {
        let names = try ProgramDump(parsing: loadFixture("program-data.syx")).names
        #expect(names.count == 200)
        #expect(names.allSatisfy { !$0.isEmpty && !$0.contains("?") && $0.count <= 10 && $0 == $0.trimmingCharactersEnd() },
                "unreadable names: \(names.enumerated().filter { $0.element.isEmpty || $0.element.contains("?") }.map { "\($0.offset)=\($0.element)" })")
    }
}

private extension String {
    /// The string without trailing spaces.
    func trimmingCharactersEnd() -> String {
        var copy = self
        while copy.last == " " { copy.removeLast() }
        return copy
    }
}
