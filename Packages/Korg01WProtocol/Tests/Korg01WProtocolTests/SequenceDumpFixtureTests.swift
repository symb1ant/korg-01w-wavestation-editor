// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Testing
@testable import Korg01WProtocol

/// Fixtures are real captures from the developer's 01/W FD. They are read in place and never edited.
func loadFixture(_ name: String, file: String = #filePath) throws -> [UInt8] {
    // .../Packages/Korg01WProtocol/Tests/Korg01WProtocolTests/<this file> -> repo root is 5 levels up.
    var url = URL(fileURLWithPath: file)
    for _ in 0 ..< 5 { url.deleteLastPathComponent() }
    return try readFixture(url.appendingPathComponent("Fixtures/\(name)"))
}

struct SequenceDumpFixtureTests {
    @Test func emptySongHeaderAndSizes() throws {
        let bytes = try loadFixture("empty-song.syx")
        let dump = try SequenceDump(parsing: bytes)
        #expect(bytes.count == 3966)
        #expect(dump.globalChannel == 0) // Global Channel 1
        #expect(dump.sequenceSize == 0)
        #expect(dump.data.count == SequenceDump.controlDataLength)
    }

    @Test func emptySongRepacksByteForByte() throws {
        let bytes = try loadFixture("empty-song.syx")
        #expect(try SequenceDump(parsing: bytes).encoded() == bytes)
    }

    /// Facts observed in the capture, also confirmed with Tools/decode01w.py.
    @Test func emptySongMatchesDocumentedValues() throws {
        let data = try SequenceDump(parsing: loadFixture("empty-song.syx")).data
        for track in 0 ..< 16 {
            #expect(data[track] == UInt8(track))                // header channel
            #expect(data[77 + track * 11 + 10] == UInt8(track)) // track block channel
        }
        #expect(data[77] == 100 + 9) // track 1 on B09
        #expect(data[48] == 0 && data[49] == 0) // no effects
    }

    @Test func rejectsWrongFunctionCode() throws {
        var bytes = try loadFixture("empty-song.syx")
        bytes[4] = 0x4C
        #expect(throws: SysExError.wrongFunction(0x4C)) { try SequenceDump(parsing: bytes) }
    }
}

/// Reads a capture, or skips the calling test when the file is not in this checkout (some captures, such as
/// factory and experiment dumps, are kept out of the public repository).
func readFixture(_ url: URL) throws -> [UInt8] {
    guard FileManager.default.fileExists(atPath: url.path) else {
        try Test.cancel("Fixture \(url.lastPathComponent) is not in this checkout")
    }
    return [UInt8](try Data(contentsOf: url))
}
