// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Testing
import WavestationProtocol
@testable import SynthEngine

private func capture(_ name: String, file: String = #filePath) throws -> [UInt8] {
    var url = URL(fileURLWithPath: file)
    for _ in 0 ..< 5 { url.deleteLastPathComponent() }
    return try readFixture(url.appendingPathComponent("Fixtures/wavestation/\(name)"))
}

private func tempFolder() -> URL {
    URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("MultisetSetupTests-\(UUID().uuidString)", isDirectory: true)
}

/// A setup built from the real `62` capture's Multiset 2, the one the SR had selected when it was taken.
private func sampleSetup(name: String = "Studio") throws -> MultisetSetup {
    let bytes = try capture("run1-3-62.syx")
    let dump = try MultiModeDump(parsing: bytes)
    let multiset = try dump.multiset(2)
    let outputs = try dump.outputs(2) ?? []
    let parts = multiset.parts.enumerated().map { i, p in
        WavestationPart(channel: i + 1, enable: Int(p.enable), bank: Int(p.bank), program: Int(p.program), level: Int(p.level),
                        output: outputs.indices.contains(i) ? Int(outputs[i]) : 0)
    }
    return MultisetSetup(name: name, multisetNumber: 2, multisetName: try dump.name(2) ?? "", parts: parts, templateDump: Data(bytes))
}

struct MultisetSetupTests {
    @Test func anUnchangedSetupExportsTheDumpItWasBuiltFrom() throws {
        let setup = try sampleSetup()
        #expect(try setup.exportedDump().encoded() == [UInt8](setup.templateDump))
    }

    @Test func editsLandInTheChosenMultisetAndNothingElseMoves() throws {
        var setup = try sampleSetup()
        setup.parts[4].level = 33
        setup.parts[4].program = 77
        setup.parts[9].enable = 0
        let exported = try setup.exportedDump()
        let original = try MultiModeDump(parsing: [UInt8](setup.templateDump))

        let changed = try exported.multiset(2).parts
        #expect(changed[4].level == 33)
        #expect(changed[4].program == 77)
        #expect(changed[9].enable == 0)
        // Every other Multiset, and the effects block of this one, are untouched.
        for index in 0 ..< 32 where index != 2 {
            #expect(try exported.multiset(index) == original.multiset(index))
        }
        #expect(try exported.multiset(2).effectsBlock == original.multiset(2).effectsBlock)
        #expect(try exported.name(2) == original.name(2))
    }

    @Test func aValueThatDoesNotFitIsRefused() throws {
        var setup = try sampleSetup()
        setup.parts[0].level = 300
        #expect(throws: WavestationError.self) { try setup.exportedDump() }
    }

    @Test func labelsAreAlwaysSixteen() throws {
        let setup = MultisetSetup(name: "x", multisetNumber: 0, multisetName: "", parts: [], labels: ["Bass"], templateDump: Data())
        #expect(setup.labels.count == 16)
        #expect(setup.labels[0] == "Bass")
        #expect(setup.labels[15] == "")
    }

    @Test func differencesNameTheChange() throws {
        let a = try sampleSetup()
        var b = a
        b.parts[2].level = 10
        #expect(b.differences(from: a) == ["Channel 3 level: \(a.parts[2].level) → 10"])
        #expect(a.differences(from: a).isEmpty)
    }
}

struct MultisetLibraryTests {
    @Test func saveListLoadRenameDuplicateDelete() throws {
        let folder = tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = MultisetLibrary(folder: folder)
        let setup = try sampleSetup()

        try library.save(setup)
        #expect(library.list().setups == [setup])
        #expect(try library.load(id: setup.id) == setup)

        try library.rename(id: setup.id, to: "Renamed")
        #expect(try library.load(id: setup.id).name == "Renamed")

        let copy = try library.duplicate(setup)
        #expect(copy.name == "Studio copy")
        #expect(library.list().setups.count == 2)

        try library.delete(id: setup.id)
        #expect(library.list().setups.map(\.id) == [copy.id])
        #expect(throws: SetupLibraryError.notFound) { try library.load(id: setup.id) }
    }

    @Test func filesLiveInTheirOwnFolderSoThe01WLibraryNeverSeesThem() throws {
        let folder = tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        try MultisetLibrary(folder: folder).save(try sampleSetup())
        #expect(SetupLibrary(folder: folder).list().setups.isEmpty)
        #expect(SetupLibrary(folder: folder).list().problems.isEmpty)
    }

    @Test func aNewerOrForeignFileIsReportedAndLeftAlone() throws {
        let folder = tempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = MultisetLibrary(folder: folder)
        try library.save(try sampleSetup())
        let dir = folder.appendingPathComponent("Setups/WavestationSR")
        let newer = dir.appendingPathComponent("newer.json")
        let foreign = dir.appendingPathComponent("foreign.json")
        try Data(#"{"schemaVersion": 99, "synth": "wavestationSR"}"#.utf8).write(to: newer)
        try Data(#"{"schemaVersion": 2, "synth": "korg01WFD"}"#.utf8).write(to: foreign)

        let listing = library.list()
        #expect(listing.setups.count == 1)
        #expect(listing.problems.count == 2)
        #expect(FileManager.default.fileExists(atPath: newer.path))
        #expect(FileManager.default.fileExists(atPath: foreign.path))
    }
}
