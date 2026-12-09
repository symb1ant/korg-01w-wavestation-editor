// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Korg01WProtocol
import Testing
@testable import SynthEngine

private func fixtureDump(_ name: String = "song-dump.syx") throws -> SequenceDump {
    try SequenceDump(parsing: loadFixtureBytes(name))
}

private func tempFolder() -> URL {
    URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("Korg01W-\(UUID().uuidString)", isDirectory: true)
}

struct SetupTests {
    @Test func aSetupBuiltFromADumpExportsThatExactDump() throws {
        for name in ["empty-song.syx", "song-dump.syx"] {
            let dump = try fixtureDump(name)
            let setup = try #require(Setup(name: "Studio", song: 0, dump: dump))
            #expect(setup.tracks.count == 16)
            #expect(try setup.exportedDump() == dump, "\(name): export differs from the dump it was built from")
        }
    }

    @Test func editsLandInTheExportAndNowhereElse() throws {
        let dump = try fixtureDump()
        var setup = try #require(Setup(name: "Edited", song: 0, dump: dump))
        setup.tracks[3].settings.level = 60
        setup.tracks[3].settings.channel = 12
        setup.tracks[4].settings.muted = true
        setup.effects.type1 = 1
        setup.effects.balance = [100, 100, 0, 0]

        let exported = try setup.exportedDump()
        let song = try #require(exported.song(0))
        #expect(song.tracks[3].level == 60 && song.tracks[3].channel == 12 && song.tracks[3].blockChannel == 12)
        #expect(song.tracks[4].muted)
        #expect(song.effects.type1 == 1 && song.effects.balance == [100, 100, 0, 0])
        // Nothing outside song 0's tracks 4 and 5 and its effects moved.
        for offset in exported.differingOffsets(from: dump) {
            let description = SequenceDump.describe(offset: offset)
            #expect(description.contains("track 4") || description.contains("track 5") || description.contains("effects"),
                    "unexpected change: \(description)")
        }
        #expect(exported.song(1) == dump.song(1))
    }

    @Test func aBadValueAppliesNothing() throws {
        let dump = try fixtureDump()
        var setup = try #require(Setup(name: "Bad", song: 0, dump: dump))
        setup.tracks[0].settings.level = 10
        setup.tracks[15].settings.level = 500 // last track is out of range
        var target = dump
        #expect(throws: SysExError.self) { try setup.apply(to: &target) }
        #expect(target == dump, "a failed apply must not leave a half-written dump")
    }

    @Test func jsonRoundTripKeepsEverythingIncludingLabelsAndTheTemplate() throws {
        let dump = try fixtureDump()
        var setup = try #require(Setup(name: "Roundtrip", song: 2, dump: dump, labels: ["Bass", "Pad"]))
        setup.tracks[1].settings.pan = StoredPan(rawValue: 12)
        let folder = tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = SetupLibrary(folder: folder)

        try library.save(setup)
        let loaded = try library.load(id: setup.id)
        #expect(loaded == setup)
        #expect(loaded.tracks[0].label == "Bass" && loaded.tracks[2].label == "")
        #expect(loaded.templateDump == Data(dump.encoded()))
        #expect(setup.songIndex == 2)
    }

    @Test func theFileIsReadableJsonWithTheSchemaVersion() throws {
        let setup = try #require(Setup(name: "Plain", song: 0, dump: try fixtureDump()))
        let folder = tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        try SetupLibrary(folder: folder).save(setup)
        let file = folder.appendingPathComponent("Setups/\(setup.id.uuidString).json")
        let text = try String(contentsOf: file, encoding: .utf8)
        #expect(text.contains("\"schemaVersion\" : 1") && text.contains("\"name\" : \"Plain\""))
    }

    @Test func differencesDescribeWhatChanged() throws {
        let dump = try fixtureDump()
        let base = try #require(Setup(name: "A", song: 0, dump: dump))
        var changed = base
        changed.tracks[0].settings.program = 142
        changed.tracks[2].settings.level = 60
        changed.tracks[2].label = "Lead"
        changed.effects.type2 = 19
        #expect(base.differences(from: base).isEmpty)
        let diff = changed.differences(from: base)
        #expect(diff.contains("Track 1 program: A06 → B42"))
        #expect(diff.contains("Track 3 level: 127 → 60"))
        #expect(diff.contains("Track 3 label: “” → “Lead”"))
        #expect(diff.contains("Effect 2: Off → Stereo Chorus 1"))
    }
}

struct SetupLibraryTests {
    private func make(_ name: String, song: Int = 0) throws -> Setup {
        try #require(Setup(name: name, song: song, dump: try fixtureDump()))
    }

    @Test func savesListsRenamesDuplicatesAndDeletes() throws {
        let folder = tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = SetupLibrary(folder: folder)
        #expect(library.list().setups.isEmpty) // a missing folder is just empty

        let b = try make("Beta"), a = try make("alpha")
        try library.save(b)
        try library.save(a)
        #expect(library.list().setups.map(\.name) == ["alpha", "Beta"]) // sorted ignoring case

        try library.rename(id: b.id, to: "Zeta")
        #expect(try library.load(id: b.id).name == "Zeta")

        let copy = try library.duplicate(a)
        #expect(copy.id != a.id && copy.name == "alpha copy" && library.list().setups.count == 3)

        try library.delete(id: a.id)
        #expect(library.list().setups.count == 2)
        #expect(throws: SetupLibraryError.notFound) { try library.load(id: a.id) }
        #expect(throws: SetupLibraryError.notFound) { try library.delete(id: a.id) }
    }

    @Test func unreadableFilesAreReportedAndLeftAlone() throws {
        let folder = tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = SetupLibrary(folder: folder)
        let good = try make("Good")
        try library.save(good)

        let setups = folder.appendingPathComponent("Setups")
        try "not json".write(to: setups.appendingPathComponent("broken.json"), atomically: true, encoding: .utf8)
        var newer = try make("Future")
        newer.schemaVersion = 99
        try library.save(newer)

        let listing = library.list()
        #expect(listing.setups.map(\.name) == ["Good"])
        #expect(listing.problems.count == 2)
        #expect(listing.problems.contains { $0.contains("newer version") })
        #expect(FileManager.default.fileExists(atPath: setups.appendingPathComponent("broken.json").path), "a bad file must not be deleted")
    }

    @Test func backupsAreNamedByTimeAndNeverOverwritten() throws {
        let folder = tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = SetupLibrary(folder: folder)
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let first = try library.saveBackup([1, 2, 3], at: date)
        let second = try library.saveBackup([4, 5, 6], at: date) // same second
        #expect(first != second)
        #expect(try Data(contentsOf: first) == Data([1, 2, 3]))
        #expect(try Data(contentsOf: second) == Data([4, 5, 6]))
        #expect(library.backups().count == 2)
        #expect(first.lastPathComponent.hasSuffix(".syx"))
    }
}
