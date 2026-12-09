// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Korg01WProtocol
import MIDITransport
import MIDITransportTestSupport
import Testing
@testable import SynthEngine

private let realReply: [UInt8] = [0xF0, 0x7E, 0x00, 0x06, 0x02, 0x42, 0x2B, 0x00, 0x00, 0x00, 0x1F, 0x00, 0x01, 0x00, 0xF7]

/// A fake 01/W with memory: it starts from the real All Data capture and answers the requests the librarian makes,
/// takes dumps into an edit buffer, and stores them with the write requests (or answers `22` when Protect is on).
private final class FakeSynth: @unchecked Sendable {
    private let lock = NSLock()
    private var all: AllDataDump
    private var song: [UInt8]
    private(set) var mode: UInt8 = 6
    private(set) var modeChanges: [UInt8] = []
    private var editProgram: [UInt8] = []
    private var editCombination: [UInt8] = []
    private var bank = 0
    var editProgramBytes: [UInt8] { lock.withLock { editProgram } }
    var editCombinationBytes: [UInt8] { lock.withLock { editCombination } }
    static let originalCombinations: [UInt8] = (try? AllDataDump(parsing: loadFixtureBytes("all-data.syx")).combinations.data) ?? []
    var protected = false
    func setMode(_ value: UInt8) { lock.withLock { mode = value } }
    let device: FakeMIDIDevice

    init() throws {
        all = try AllDataDump(parsing: loadFixtureBytes("all-data.syx"))
        song = try loadFixtureBytes("song-dump.syx")
        let box = Box()
        device = FakeMIDIDevice(name: "Lib \(UUID().uuidString.prefix(6))") { message in box.synth?.respond(message) ?? [] }
        box.synth = self
    }

    private final class Box: @unchecked Sendable { weak var synth: FakeSynth? }

    static let originalPrograms: [UInt8] = (try? AllDataDump(parsing: loadFixtureBytes("all-data.syx")).programs.data) ?? []
    var programs: [UInt8] { lock.withLock { all.programs.data } }
    var combinations: [UInt8] { lock.withLock { all.combinations.data } }
    func setProgramByte(_ index: Int, _ value: UInt8) { lock.withLock { all.data[AllDataDump.programsRange.lowerBound + index] = value } }

    private func respond(_ m: [UInt8]) -> [[UInt8]] {
        lock.lock()
        defer { lock.unlock() }
        if m == DeviceInquiry.request() { return [realReply] }
        if m.first == 0xB0, m.count == 3, m[1] == 32 { bank = Int(m[2]) }
        if m.first == 0xC0, m.count == 2, mode == 0 || mode == 1 {
            let start = AllDataDump.combinationsRange.lowerBound + (bank * 100 + Int(m[1])) * 128
            editCombination = Array(all.data[start ..< start + 128])
        } else if m.first == 0xC0, m.count == 2 {
            let start = AllDataDump.programsRange.lowerBound + (bank * 100 + Int(m[1])) * 172
            editProgram = Array(all.data[start ..< start + 172])
        }
        guard m.count > 5, m[1] == 0x42 else { return [] }
        let ack: [UInt8] = [0xF0, 0x42, 0x30, 0x2B, 0x23, 0xF7]
        switch m[4] {
        case 0x18: return [song]
        case 0x12: return [[0xF0, 0x42, 0x30, 0x2B, 0x42, mode, 0x00, 0x00, 0x00, 0xF7]]
        case 0x10: return [ProgramParameterDump(globalChannel: 0, header: [], data: editProgram).encoded()]
        case 0x19: return [CombinationDump(globalChannel: 0, header: [], data: editCombination).encoded()]
        case 0x41: return [ack]
        case 0x4E:
            if m[5] == mode { return [[0xF0, 0x42, 0x30, 0x2B, 0x24, 0xF7]] } // the real synth refuses a change to the mode it is in
            mode = m[5]; modeChanges.append(m[5]); return [ack]
        case 0x1C: return [all.programs.encoded()]
        case 0x1D: return [all.combinations.encoded()]
        case 0x0D: return [all.drums.encoded()]
        case 0x0E: return [all.global.encoded()]
        case 0x0F: return [all.encoded()]
        case 0x40:
            guard mode == 2 || mode == 3, let d = try? ProgramParameterDump(parsing: m) else { return [[0xF0, 0x42, 0x30, 0x2B, 0x24, 0xF7]] }
            editProgram = d.data
            return [ack]
        case 0x49:
            guard mode == 0 || mode == 1, let d = try? CombinationDump(parsing: m) else { return [[0xF0, 0x42, 0x30, 0x2B, 0x24, 0xF7]] }
            editCombination = d.data
            return [ack]
        case 0x11, 0x1A:
            if protected { return [[0xF0, 0x42, 0x30, 0x2B, 0x22, 0xF7]] }
            let slot = Int(m[5]) * 100 + Int(m[6])
            if m[4] == 0x11 {
                let start = AllDataDump.programsRange.lowerBound + slot * 172
                all.data.replaceSubrange(start ..< start + 172, with: editProgram)
            } else {
                let start = AllDataDump.combinationsRange.lowerBound + slot * 128
                all.data.replaceSubrange(start ..< start + 128, with: editCombination)
            }
            return [[0xF0, 0x42, 0x30, 0x2B, 0x21, 0xF7]]
        case 0x4C, 0x4D, 0x52, 0x51, 0x50:
            // A restore: take the data into memory.
            if m[4] == 0x4C, let d = try? ProgramDump(parsing: m) { all.data.replaceSubrange(AllDataDump.programsRange, with: d.data) }
            if m[4] == 0x4D, let d = try? AllCombinationsDump(parsing: m) { all.data.replaceSubrange(AllDataDump.combinationsRange, with: d.data) }
            if m[4] == 0x50, let d = try? AllDataDump(parsing: m) { all = d }
            return [ack]
        default: return []
        }
    }
}

@MainActor
private func makeModel(_ synth: FakeSynth) async throws -> SynthModel {
    let engine = SynthEngine(inquiryTimeout: .milliseconds(200), dumpIdleTimeout: .seconds(3), healthInterval: .seconds(60), sysExGap: .milliseconds(5))
    let model = SynthModel(engine: engine, defaults: UserDefaults(suiteName: "LIB-\(UUID().uuidString)")!,
                           library: SetupLibrary(folder: URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("lib-\(UUID().uuidString)")))
    await model.attach()
    let (destination, source) = try await synth.device.ports()
    await model.selectOutput(PortChoice(uniqueID: destination.uniqueID, name: destination.name))
    await model.selectInput(PortChoice(uniqueID: source.uniqueID, name: source.name))
    return model
}

struct LibrarianProtocolTests {
    @Test func writeRequestsSplitTheSlotIntoBankAndNumber() throws {
        #expect(try KorgSysEx.programWriteRequest(globalChannel: 0, index: 5) == [0xF0, 0x42, 0x30, 0x2B, 0x11, 0, 5, 0xF7])
        #expect(try KorgSysEx.programWriteRequest(globalChannel: 0, index: 199) == [0xF0, 0x42, 0x30, 0x2B, 0x11, 1, 99, 0xF7])
        #expect(try KorgSysEx.combinationWriteRequest(globalChannel: 3, index: 100) == [0xF0, 0x42, 0x33, 0x2B, 0x1A, 1, 0, 0xF7])
        #expect(throws: SysExError.badIndex) { try KorgSysEx.programWriteRequest(globalChannel: 0, index: 200) }
    }

    @Test func slotNames() {
        #expect(Librarian.slotName(0) == "A00" && Librarian.slotName(99) == "A99" && Librarian.slotName(100) == "B00" && Librarian.slotName(199) == "B99")
    }
}

@MainActor
struct LibrarianTests {
    @Test func backsUpPartsAndListsThemNewestFirst() async throws {
        let synth = try FakeSynth()
        defer { withExtendedLifetime(synth) {} }
        let model = try await makeModel(synth)
        let result = await model.librarian.backUp([.global, .drums, .combinations])
        #expect(result.succeeded && result.files.count == 3, Comment(rawValue: result.text))
        let listed = model.librarian.backups()
        #expect(Set(listed.map(\.part)) == [.global, .drums, .combinations])
        let drums = try #require(listed.first { $0.part == .drums })
        #expect(try Data(contentsOf: drums.url) == Data(loadFixtureBytes("drums-data.syx")))
    }

    /// The 74 KB All Data reply is its own test: the fake MIDI device (a CoreMIDI virtual port that sends far faster than
    /// a DIN cable) stops delivering after about three big replies in one session, so big reads are not chained here.
    @Test func everythingIsSavedAsTheWholeAllDataDump() async throws {
        let synth = try FakeSynth()
        defer { withExtendedLifetime(synth) {} }
        let model = try await makeModel(synth)
        let result = await model.librarian.backUp([.everything])
        #expect(result.succeeded, Comment(rawValue: result.text))
        let saved = try #require(model.librarian.backups().first)
        #expect(saved.part == .everything)
        #expect(try Data(contentsOf: saved.url) == Data(loadFixtureBytes("all-data.syx")))
    }

    @Test func aSlotWriteChangesOnlyThatSlotAfterABackupAndRestoresTheMode() async throws {
        let synth = try FakeSynth()
        defer { withExtendedLifetime(synth) {} }
        let model = try await makeModel(synth)
        let original = synth.programs
        var edited = Array(original[0 ..< 172])
        edited.replaceSubrange(0 ..< 10, with: Array("Edited One".utf8))

        let result = await model.librarian.writeSlots(.program, [7: edited])
        #expect(result.succeeded, Comment(rawValue: result.text))
        var expected = original
        expected.replaceSubrange(7 * 172 ..< 8 * 172, with: edited)
        #expect(synth.programs == expected)
        #expect(synth.modeChanges == [SynthMode.program.rawValue, SynthMode.sequencer.rawValue])
        let backup = try #require(model.librarian.backups().first { $0.part == .programs })
        #expect(try ProgramDump(parsing: [UInt8](Data(contentsOf: backup.url))).data == original)
    }

    @Test func memoryProtectStopsTheWriteChangesNothingAndSaysSo() async throws {
        let synth = try FakeSynth()
        synth.protected = true
        defer { withExtendedLifetime(synth) {} }
        let model = try await makeModel(synth)
        let original = synth.programs
        let result = await model.librarian.writeSlots(.program, [3: Array(original[0 ..< 172]), 4: Array(original[0 ..< 172])])
        #expect(!result.succeeded)
        #expect(result.text.contains("A03 was not written") && result.text.contains("Protect"))
        #expect(synth.programs == original)
        #expect(synth.modeChanges.last == SynthMode.sequencer.rawValue, "the synth is put back in its mode even after a failure")
    }

    @Test func aCombinationWriteGoesThroughCombinationMode() async throws {
        let synth = try FakeSynth()
        defer { withExtendedLifetime(synth) {} }
        let model = try await makeModel(synth)
        let original = synth.combinations
        var edited = Array(original[128 ..< 256])
        edited.replaceSubrange(0 ..< 10, with: Array("Renamed 05".utf8))
        let result = await model.librarian.writeSlots(.combination, [5: edited])
        #expect(result.succeeded, Comment(rawValue: result.text))
        #expect(Array(synth.combinations[5 * 128 ..< 6 * 128]) == edited)
        #expect(Array(synth.combinations[0 ..< 5 * 128]) == Array(original[0 ..< 5 * 128]))
        #expect(synth.modeChanges.first == SynthMode.combination.rawValue)
    }

    @Test func badEditsAreRefusedBeforeAnythingIsSent() async throws {
        let synth = try FakeSynth()
        defer { withExtendedLifetime(synth) {} }
        let model = try await makeModel(synth)
        let result = await model.librarian.writeSlots(.program, [7: [1, 2, 3]])
        #expect(!result.succeeded && synth.modeChanges.isEmpty && model.librarian.backups().isEmpty)
    }

    @Test func restoreBacksUpFirstThenSendsAndChecks() async throws {
        let synth = try FakeSynth()
        defer { withExtendedLifetime(synth) {} }
        let model = try await makeModel(synth)
        let original = synth.programs
        _ = await model.librarian.backUp([.programs])
        let saved = try #require(model.librarian.backups().first)

        synth.setProgramByte(5, 0x55) // something changes on the synth afterwards
        #expect(synth.programs != original)
        try await Task.sleep(for: .milliseconds(1100)) // backups are named to the second
        let result = await model.librarian.restore(saved)
        #expect(result.succeeded, Comment(rawValue: result.text))
        #expect(synth.programs == original)
        let programBackups = model.librarian.backups().filter { $0.part == .programs }
        #expect(programBackups.count == 2, "the state before the restore was saved too")
    }

    @Test func aDamagedBackupIsNeverSent() async throws {
        let synth = try FakeSynth()
        defer { withExtendedLifetime(synth) {} }
        let model = try await makeModel(synth)
        _ = await model.librarian.backUp([.global])
        let saved = try #require(model.librarian.backups().first)
        var bytes = [UInt8](try Data(contentsOf: saved.url))
        bytes.removeSubrange(10 ..< 20)
        try Data(bytes).write(to: saved.url)
        let result = await model.librarian.restore(saved)
        #expect(!result.succeeded && result.text.contains("not a complete"))
    }
}

@MainActor
struct SoundBankTests {
    @Test func theProgramBankReadsNamesIntoTheMixer() async throws {
        let synth = try FakeSynth()
        defer { withExtendedLifetime(synth) {} }
        let model = try await makeModel(synth)
        let bank = try #require(model.librarian.programs)
        #expect(!bank.isLoaded && !bank.hasPending)
        await bank.loadFromSynth()
        #expect(bank.isEditable && bank.slots.count == 200 && bank.name(0) == "Ephemerals")
        #expect(model.programName(0) == "Ephemerals", "the Mixer's program names come from the same read")
        bank.rename(11, to: "Héllo Wörld and more")
        #expect(bank.name(11) == "Hllo Wrld", "non-ASCII is dropped and the name is cut at 10")
        #expect(bank.slots[11].count == 172 && bank.pendingSlots == [11])
    }

    @Test func editsCollectAsPendingAndWriteChangesStoresThemAndClearsThem() async throws {
        let synth = try FakeSynth()
        defer { withExtendedLifetime(synth) {} }
        let model = try await makeModel(synth)
        let bank = try #require(model.librarian.combinations)
        await bank.loadFromSynth()
        let first = bank.name(0)
        bank.copy(from: 0, to: 10)
        bank.rename(11, to: "Renamed")
        #expect(bank.name(10) == first && bank.name(11) == "Renamed")
        #expect(bank.pendingSlots == [10, 11])
        #expect(bank.writeSummary.hasPrefix("A10 (now "))

        let result = await bank.writeChanges()
        #expect(result.succeeded, Comment(rawValue: result.text))
        #expect(!bank.hasPending)
        #expect(Array(synth.combinations[10 * 128 ..< 11 * 128]) == bank.slots[10])
        #expect(Array(synth.combinations[11 * 128 ..< 12 * 128]) == bank.slots[11])
    }

    @Test func swapRevertAndDiscard() async throws {
        let synth = try FakeSynth()
        defer { withExtendedLifetime(synth) {} }
        let model = try await makeModel(synth)
        let bank = try #require(model.librarian.combinations)
        await bank.loadFromSynth()
        let a = bank.name(0), b = bank.name(1)
        bank.swap(0, 1)
        #expect(bank.name(0) == b && bank.name(1) == a && bank.pendingSlots == [0, 1])
        bank.revert(0)
        #expect(bank.pendingSlots == [1])
        bank.discardChanges()
        #expect(!bank.hasPending && bank.name(0) == a)
    }

    @Test func aBackupIsShownButNeverEdited() async throws {
        let synth = try FakeSynth()
        defer { withExtendedLifetime(synth) {} }
        let model = try await makeModel(synth)
        _ = await model.librarian.backUp([.combinations])
        let saved = try #require(model.librarian.backups().first)
        let bank = try #require(model.librarian.combinations)
        bank.load(backup: saved)
        #expect(!bank.isEditable && bank.name(0) == "DawnOfTime")
        bank.rename(0, to: "Nope")
        bank.copy(from: 1, to: 0)
        #expect(!bank.hasPending && bank.name(0) == "DawnOfTime")
        bank.load(backup: LibraryBackup(url: saved.url, part: .programs, date: saved.date))
        #expect(bank.message.contains("not a combinations backup"))
    }

    @Test func anItemExportsAndImportsAsASingleDump() async throws {
        let synth = try FakeSynth()
        defer { withExtendedLifetime(synth) {} }
        let model = try await makeModel(synth)
        let bank = try #require(model.librarian.programs)
        await bank.loadFromSynth()
        let file = try #require(bank.exportItem(0))
        #expect(file.count == 203 && file[4] == 0x40)
        bank.importItem(Data(file), into: 20)
        #expect(bank.slots[20] == bank.slots[0] && bank.pendingSlots == [20])
        bank.importItem(Data([1, 2, 3]), into: 21)
        #expect(bank.message.contains("not a single program") && bank.pendingSlots == [20])
    }
}

@MainActor
struct ProgramEditorTests {
    private func openModel(_ synth: FakeSynth) async throws -> SynthModel {
        let model = try await makeModel(synth)
        await model.librarian.programs.loadFromSynth() // the names and the "before" copies the editor needs
        return model
    }

    @Test func opensInProgramModeSelectsTheSlotAndReadsIt() async throws {
        let synth = try FakeSynth()
        defer { withExtendedLifetime(synth) {} }
        let model = try await openModel(synth)
        let editor = try #require(model.programEditor)
        await editor.open(slot: 5)
        #expect(editor.isOpen && editor.slot == 5 && editor.name == "VS Bells 1" && !editor.isDirty)
        #expect(synth.modeChanges == [SynthMode.program.rawValue])
        #expect(editor.program == Array(synth.programs[5 * 172 ..< 6 * 172]))
        // Bank B too.
        await editor.open(slot: 107)
        #expect(editor.slot == 107 && editor.program == Array(synth.programs[107 * 172 ..< 108 * 172]))
        await editor.close()
        #expect(synth.modeChanges == [SynthMode.program.rawValue] && !editor.isOpen, "closing leaves the synth in Program mode")
    }

    @Test func editingWorksWhenTheSynthIsAlreadyInProgramMode() async throws {
        let synth = try FakeSynth()
        synth.setMode(SynthMode.program.rawValue)
        defer { withExtendedLifetime(synth) {} }
        let model = try await openModel(synth)
        let editor = try #require(model.programEditor)
        await editor.open(slot: 0)
        #expect(editor.isOpen, Comment(rawValue: editor.message))
        #expect(synth.modeChanges.isEmpty, "no mode change was sent")
        await editor.close()
        #expect(synth.modeChanges.isEmpty, "and the synth is left in Program mode, where it was")
    }

    @Test func openingTheProgramItIsOnFindsItsSlot() async throws {
        let synth = try FakeSynth()
        defer { withExtendedLifetime(synth) {} }
        let model = try await openModel(synth)
        let editor = try #require(model.programEditor)
        await editor.open(slot: 20)
        await editor.close()
        try await Task.sleep(for: .milliseconds(300))
        await editor.open() // no slot: the synth is still on A20
        #expect(editor.isOpen && editor.slot == 20 && editor.name == "OxygenMask", Comment(rawValue: editor.message))
        // Another sound can be chosen from there.
        await editor.open(slot: 3)
        #expect(editor.slot == 3 && editor.program == Array(synth.programs[3 * 172 ..< 4 * 172]))
    }

    @Test func anEditGoesToTheSynthAsTheWholeProgramAndRevertSendsItBack() async throws {
        let synth = try FakeSynth()
        defer { withExtendedLifetime(synth) {} }
        let model = try await openModel(synth)
        let editor = try #require(model.programEditor)
        await editor.open(slot: 0)
        let cutoff = try #require(ProgramParameterCatalog.parameter(offset: 50))
        let original = editor.program
        editor.set(cutoff, to: 12)
        #expect(editor.value(of: cutoff) == 12 && editor.isDirty)
        try await Task.sleep(for: .milliseconds(400))
        #expect(synth.editProgramBytes[50] == 12 && Array(synth.editProgramBytes[0 ..< 50]) == Array(original[0 ..< 50]))
        #expect(synth.programs == FakeSynth.originalPrograms, "an edit does not touch the stored program")

        editor.revert()
        try await Task.sleep(for: .milliseconds(400))
        #expect(!editor.isDirty && synth.editProgramBytes == original)
    }

    @Test func aFastKnobSendsFewerProgramsThanEdits() async throws {
        let synth = try FakeSynth()
        defer { withExtendedLifetime(synth) {} }
        let model = try await openModel(synth)
        let editor = try #require(model.programEditor)
        await editor.open(slot: 0)
        let cutoff = try #require(ProgramParameterCatalog.parameter(offset: 50))
        let before = synth.device.received.filter { $0.count > 5 && $0[4] == 0x40 }.count
        for value in 1 ... 40 { editor.set(cutoff, to: value) }
        try await Task.sleep(for: .milliseconds(600))
        let sent = synth.device.received.filter { $0.count > 5 && $0[4] == 0x40 }.count - before
        #expect(sent >= 1 && sent < 40)
        #expect(synth.editProgramBytes[50] == 40, "the last value always arrives")
    }

    @Test func writeSavesTheOldSlotThenStoresTheEditBuffer() async throws {
        let synth = try FakeSynth()
        defer { withExtendedLifetime(synth) {} }
        let model = try await openModel(synth)
        let editor = try #require(model.programEditor)
        await editor.open(slot: 0)
        editor.rename(to: "My Sound é")
        #expect(editor.name == "My Sound")
        try await Task.sleep(for: .milliseconds(300))
        let old = Array(synth.programs[20 * 172 ..< 21 * 172])
        let result = await editor.write(to: 20)
        #expect(result.succeeded, Comment(rawValue: result.text))
        #expect(Array(synth.programs[20 * 172 ..< 21 * 172]) == editor.program && !editor.isDirty && editor.slot == 20)
        let backups = try FileManager.default.contentsOfDirectory(at: model.librarian.folder, includingPropertiesForKeys: nil)
        let saved = try #require(backups.first { $0.lastPathComponent.hasSuffix("program-A20-before.syx") })
        #expect(try ProgramParameterDump(parsing: [UInt8](Data(contentsOf: saved))).data == old)
        #expect(model.programName(20) == "My Sound", "the Mixer's names follow")
    }

    @Test func writeReadsTheOldSlotItselfAndSavesItFirst() async throws {
        let synth = try FakeSynth()
        defer { withExtendedLifetime(synth) {} }
        let model = try await makeModel(synth) // programs not read by the user
        let editor = try #require(model.programEditor)
        await editor.open(slot: 0)
        let old = Array(synth.programs[3 * 172 ..< 4 * 172])
        editor.rename(to: "Fresh")
        try await Task.sleep(for: .milliseconds(300))
        let result = await editor.write(to: 3)
        #expect(result.succeeded && result.text.contains("A03") && result.text.contains("saved"), Comment(rawValue: result.text))
        #expect(synth.programs != FakeSynth.originalPrograms && old != Array(synth.programs[3 * 172 ..< 4 * 172]))
    }

    @Test func protectStopsTheWriteAndKeepsTheEdit() async throws {
        let synth = try FakeSynth()
        synth.protected = true
        defer { withExtendedLifetime(synth) {} }
        let model = try await openModel(synth)
        let editor = try #require(model.programEditor)
        await editor.open(slot: 0)
        editor.rename(to: "Blocked")
        try await Task.sleep(for: .milliseconds(300))
        let result = await editor.write(to: 4)
        #expect(!result.succeeded && result.text.contains("Protect") && editor.isDirty)
        #expect(synth.programs == FakeSynth.originalPrograms)
    }

    @Test func aProgramChangedOnThePanelReplacesTheWorkingCopy() async throws {
        let synth = try FakeSynth()
        defer { withExtendedLifetime(synth) {} }
        let model = try await openModel(synth)
        let editor = try #require(model.programEditor)
        await editor.open(slot: 0)
        let other = ProgramParameterDump(globalChannel: 0, header: [], data: Array(synth.programs[9 * 172 ..< 10 * 172]))
        synth.device.send(other.encoded())
        try await Task.sleep(for: .milliseconds(400))
        #expect(editor.program == other.data && editor.slot == 9 && !editor.isDirty, "the slot is found by matching the programs that were read")
    }

    @Test func openingWhenTheSynthIsSilentLeavesNoModeChangeBehind() async throws {
        let fake = FakeMIDIDevice(name: "Cap \(UUID().uuidString.prefix(6))") { $0 == DeviceInquiry.request() ? [realReply] : [] }
        defer { withExtendedLifetime(fake) {} }
        let engine = SynthEngine(inquiryTimeout: .milliseconds(200), dumpIdleTimeout: .milliseconds(300), healthInterval: .seconds(60), sysExGap: .milliseconds(5))
        let model = SynthModel(engine: engine, defaults: UserDefaults(suiteName: "PE-\(UUID().uuidString)")!,
                               library: SetupLibrary(folder: URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("pe-\(UUID().uuidString)")))
        await model.attach()
        let (destination, source) = try await fake.ports()
        await model.selectOutput(PortChoice(uniqueID: destination.uniqueID, name: destination.name))
        await model.selectInput(PortChoice(uniqueID: source.uniqueID, name: source.name))
        await model.programEditor.open(slot: 1)
        #expect(!model.programEditor.isOpen)
    }
}

@MainActor
struct ParameterChangeTestTests {
    @Test func theCutoffTestSendsFourParameterChangesAndLeavesTheWorkingCopyAlone() async throws {
        let synth = try FakeSynth()
        defer { withExtendedLifetime(synth) {} }
        let model = try await makeModel(synth)
        let editor = try #require(model.programEditor)
        #expect(await editor.testCutoffSweep().contains("Open the Program page"))
        await editor.open(slot: 0)
        let before = editor.program
        let original = Int(before[50])
        let report = await editor.testCutoffSweep()
        #expect(report.contains("99: acknowledged") && report.contains("\(original): acknowledged"), Comment(rawValue: report))
        let changes = synth.device.received.filter { $0.count == 11 && $0[4] == 0x41 }
        #expect(changes.count == 4)
        #expect(try changes.map { try ParameterChange(parsing: $0) } == [99, 10, 60, original].map { ParameterChange(page: 2, stage: 0, position: 0, value: $0) })
        #expect(editor.program == before && !editor.isDirty)
    }
}


@Suite(.serialized)
struct CombinationEditorTests {
    @Test @MainActor func opensInCombinationModeEditsAndWrites() async throws {
        let synth = try FakeSynth()
        defer { withExtendedLifetime(synth) {} }
        let model = try await makeModel(synth)
        await model.librarian.combinations.loadFromSynth()
        let editor = try #require(model.combinationEditor)
        await editor.open(slot: 5)
        #expect(editor.isOpen && editor.slot == 5, Comment(rawValue: editor.message))
        #expect(synth.modeChanges == [SynthMode.combination.rawValue])
        #expect(editor.combination == Array(synth.combinations[5 * 128 ..< 6 * 128]))
        let level = CombinationParameterCatalog.field(.level, timbre: 2)
        editor.set(level, to: 33)
        #expect(editor.isDirty && editor.value(of: level) == 33)
        try await Task.sleep(for: .milliseconds(400))
        #expect(synth.editCombinationBytes == editor.combination)
        let result = await editor.write(to: 150)
        #expect(result.succeeded, Comment(rawValue: result.text))
        #expect(Array(synth.combinations[150 * 128 ..< 151 * 128]) == editor.combination && !editor.isDirty)
        editor.revert()
        await editor.close()
        #expect(synth.modeChanges == [SynthMode.combination.rawValue], "closing leaves the synth in Combination mode")
    }

    @Test @MainActor func writeReadsTheOldSlotItselfAndSavesItFirst() async throws {
        let synth = try FakeSynth()
        defer { withExtendedLifetime(synth) {} }
        let model = try await makeModel(synth)
        let editor = try #require(model.combinationEditor)
        await editor.open(slot: 1)
        let result = await editor.write(to: 2)
        #expect(result.succeeded && result.text.contains("saved"), Comment(rawValue: result.text))
        #expect(Array(synth.combinations[2 * 128 ..< 3 * 128]) == editor.combination)
    }
}

@Suite(.serialized)
struct VoiceEffectsEditingTests {
    @Test @MainActor func aProgramEffectEditChangesOnlyItsEffectBytesAndIsSent() async throws {
        let synth = try FakeSynth()
        defer { withExtendedLifetime(synth) {} }
        let model = try await makeModel(synth)
        await model.librarian.programs.loadFromSynth() // so no background read is waiting ahead of the edit
        let editor = try #require(model.programEditor)
        await editor.open(slot: 0)
        let before = editor.program
        editor.setEffectType(slot: 1, 3)
        #expect(editor.effects.type1 == 3 && editor.isDirty)
        #expect(Array(editor.program[0 ..< 143]) == Array(before[0 ..< 143]))
        try await Task.sleep(for: .milliseconds(400))
        #expect(synth.editProgramBytes == editor.program)
        editor.revert()
        #expect(editor.program == before)
        await editor.close()
    }

    @Test @MainActor func aCombinationEffectEditChangesOnlyItsEffectBytesAndIsSent() async throws {
        let synth = try FakeSynth()
        defer { withExtendedLifetime(synth) {} }
        let model = try await makeModel(synth)
        await model.librarian.combinations.loadFromSynth()
        let editor = try #require(model.combinationEditor)
        await editor.open(slot: 0)
        let before = editor.combination
        editor.setEffectBalance(index: 0, 77)
        #expect(editor.effects.balance[0] == 77 && editor.isDirty)
        #expect(Array(editor.combination[0 ..< 11]) == Array(before[0 ..< 11]))
        #expect(Array(editor.combination[40...]) == Array(before[40...]))
        try await Task.sleep(for: .milliseconds(400))
        #expect(synth.editCombinationBytes == editor.combination)
        await editor.close()
    }
}

@Suite(.serialized)
struct VoiceDefaultsTests {
    @Test @MainActor func initializeKeepsTheNameResetsFieldsAndRevertGivesThemBack() async throws {
        let synth = try FakeSynth()
        defer { withExtendedLifetime(synth) {} }
        let model = try await makeModel(synth)
        let editor = try #require(model.programEditor)
        await editor.open(slot: 5)
        let before = editor.program
        editor.initialize()
        #expect(editor.name == KorgText.publicName(before) && editor.program != before)
        let cutoff = try #require(ProgramParameterCatalog.parameter(offset: 50))
        #expect(editor.value(of: cutoff) == 99 && editor.effects.type1 == 0 && editor.effects.type2 == 0)
        editor.revert()
        #expect(editor.program == before)
        editor.set(cutoff, to: 10)
        editor.reset(cutoff)
        #expect(editor.value(of: cutoff) == 99)
        await editor.close()
    }

    @Test func defaultsAreInsideEveryFieldsRange() {
        for parameter in ProgramParameterCatalog.parameters {
            #expect(parameter.range.contains(ProgramParameterCatalog.defaultValue(of: parameter)), "\(parameter.section) \(parameter.name)")
        }
        for n in 0 ..< 8 {
            for parameter in CombinationParameterCatalog.timbre(n) {
                #expect(parameter.range.contains(CombinationParameterCatalog.defaultValue(of: parameter)), "\(parameter.name)")
            }
        }
    }

    @Test func oscillatorTwoDefaultsMatchOscillatorOne() {
        for one in ProgramParameterCatalog.parameters where (40 ... 90).contains(one.offset) {
            guard let two = ProgramParameterCatalog.parameter(offset: one.offset + 51, mask: one.mask) else { continue }
            #expect(ProgramParameterCatalog.defaultValue(of: one) == ProgramParameterCatalog.defaultValue(of: two), "\(one.name)")
        }
    }
}


@Suite(.serialized)
struct BackgroundBankTests {
    @Test @MainActor func theEditorOpensBeforeTheBankIsReadAndTheNamesArriveAfterwards() async throws {
        let synth = try FakeSynth()
        defer { withExtendedLifetime(synth) {} }
        let model = try await makeModel(synth)
        let editor = try #require(model.programEditor)
        #expect(!model.librarian.programs.isEditable)
        await editor.open(slot: 3)
        #expect(editor.isOpen && editor.slot == 3, "open does not wait for the 200 programs")
        for _ in 0 ..< 60 where !model.librarian.programs.isEditable { try await Task.sleep(for: .milliseconds(100)) }
        #expect(model.librarian.programs.isEditable)
        try await Task.sleep(for: .milliseconds(200))
        #expect(!editor.message.contains("Reading"))
        // A write after that needs no further read.
        editor.rename(to: "BG Test")
        try await Task.sleep(for: .milliseconds(300))
        let result = await editor.write(to: 7)
        #expect(result.succeeded, Comment(rawValue: result.text))
        await editor.close()
    }

    @Test @MainActor func aWriteDuringTheBackgroundReadWaitsForItAndStillSavesTheOldSlot() async throws {
        let synth = try FakeSynth()
        defer { withExtendedLifetime(synth) {} }
        let model = try await makeModel(synth)
        let editor = try #require(model.combinationEditor)
        await editor.open(slot: 1)
        let result = await editor.write(to: 2)
        #expect(result.succeeded && result.text.contains("saved"), Comment(rawValue: result.text))
        await editor.close()
    }
}

@Suite(.serialized)
struct EditorHandOverTests {
    @Test @MainActor func movingFromTheProgramEditorToTheCombinationEditorGoesStraightAcross() async throws {
        let synth = try FakeSynth()
        synth.setMode(SynthMode.sequencer.rawValue)
        defer { withExtendedLifetime(synth) {} }
        let model = try await makeModel(synth)
        let programs = try #require(model.programEditor), combos = try #require(model.combinationEditor)
        await programs.open(slot: 2)
        #expect(programs.isOpen)
        await combos.open(slot: 4) // as the page change does: the other editor is closed first
        #expect(combos.isOpen && !programs.isOpen, Comment(rawValue: combos.message))
        await combos.close()
        #expect(synth.modeChanges == [2, 0], "program, then combination directly, with no trip through sequencer")
    }
}

@Suite(.serialized)
struct DiscardRestoresTheSynthTests {
    @Test @MainActor func leavingWithUnwrittenEditsPutsTheSynthsEditBufferBack() async throws {
        let synth = try FakeSynth()
        defer { withExtendedLifetime(synth) {} }
        let model = try await makeModel(synth)
        await model.librarian.programs.loadFromSynth()
        let editor = try #require(model.programEditor)
        await editor.open(slot: 4)
        let original = editor.program
        editor.setEffectType(slot: 1, 5)
        editor.rename(to: "Scratch")
        try await Task.sleep(for: .milliseconds(400))
        #expect(synth.editProgramBytes != original, "the edits were heard, so the synth's buffer holds them")
        await editor.close()
        #expect(synth.editProgramBytes == original, "closing restores the buffer")
        await editor.open() // as coming back to the page does
        #expect(editor.program == original && editor.effects.type1 == (try EffectSettings(decoding: Array(original[143...])).type1))
        await editor.close()
    }

    @Test @MainActor func aWrittenProgramIsNotRolledBack() async throws {
        let synth = try FakeSynth()
        defer { withExtendedLifetime(synth) {} }
        let model = try await makeModel(synth)
        await model.librarian.programs.loadFromSynth()
        let editor = try #require(model.programEditor)
        await editor.open(slot: 4)
        editor.rename(to: "Kept")
        try await Task.sleep(for: .milliseconds(300))
        let kept = editor.program
        let result = await editor.write(to: 9)
        #expect(result.succeeded, Comment(rawValue: result.text))
        await editor.close()
        #expect(synth.editProgramBytes == kept)
    }

    @Test @MainActor func aCombinationIsRestoredToo() async throws {
        let synth = try FakeSynth()
        defer { withExtendedLifetime(synth) {} }
        let model = try await makeModel(synth)
        await model.librarian.combinations.loadFromSynth()
        let editor = try #require(model.combinationEditor)
        await editor.open(slot: 3)
        let original = editor.combination
        editor.setEffectBalance(index: 1, 88)
        try await Task.sleep(for: .milliseconds(400))
        #expect(synth.editCombinationBytes != original)
        await editor.close()
        #expect(synth.editCombinationBytes == original)
    }
}

@Suite(.serialized)
struct EditFromLibraryTests {
    @Test @MainActor func aRequestedSlotIsOpenedByTheNextOpenAndOnlyOnce() async throws {
        let synth = try FakeSynth()
        defer { withExtendedLifetime(synth) {} }
        let model = try await makeModel(synth)
        let editor = try #require(model.programEditor)
        editor.requestOpen(slot: 12)
        await editor.open() // what the page does when it appears
        #expect(editor.slot == 12 && editor.program == Array(synth.programs[12 * 172 ..< 13 * 172]))
        await editor.close()
        for _ in 0 ..< 60 where !model.librarian.programs.isEditable { try await Task.sleep(for: .milliseconds(100)) } // the background read
        try await Task.sleep(for: .milliseconds(300))
        await editor.open() // the request was used up: this one opens whatever the synth is on
        #expect(editor.isOpen)
        await editor.close()
    }
}

@Suite(.serialized)
struct ModeChangedByAppTests {
    @Test @MainActor func theMixerIsNotToldOffWhileAnEditorOrTheSwitchToSequencerHasTheSynthInAnotherMode() async throws {
        let synth = try FakeSynth()
        synth.setMode(SynthMode.sequencer.rawValue)
        defer { withExtendedLifetime(synth) {} }
        let model = try await makeModel(synth)
        #expect(!model.modeIsChangedByApp)
        await model.programEditor.open(slot: 1)
        #expect(model.modeIsChangedByApp, "an editor is open")
        await model.programEditor.close()
        for _ in 0 ..< 60 where model.librarian.isBusy { try await Task.sleep(for: .milliseconds(100)) }
        #expect(!model.modeIsChangedByApp, "closing leaves the synth in Program mode and nothing is changing it")
        await model.switchToSequencer()
        #expect(synth.modeChanges.last == SynthMode.sequencer.rawValue)
        #expect(model.modeIsChangedByApp, "just switched: the model has not learned the mode yet")
        try await Task.sleep(for: .milliseconds(1500))
        #expect(!model.modeIsChangedByApp)
    }
}

@Suite(.serialized)
struct WriteWaitsForTheBankTests {
    @Test @MainActor func writeToIsUnavailableWhileTheBankIsReadAndAvailableAfterwards() async throws {
        let synth = try FakeSynth()
        defer { withExtendedLifetime(synth) {} }
        let model = try await makeModel(synth)
        let editor = try #require(model.combinationEditor)
        #expect(editor.writeUnavailableReason == nil)
        await editor.open(slot: 2)
        #expect(editor.isReadingBank && editor.writeUnavailableReason?.contains("Reading") == true)
        for _ in 0 ..< 80 where editor.isReadingBank { try await Task.sleep(for: .milliseconds(100)) }
        #expect(!editor.isReadingBank && editor.writeUnavailableReason == nil)
        let result = await editor.write(to: 5)
        #expect(result.succeeded, Comment(rawValue: result.text))
    }
}
