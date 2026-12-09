// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Korg01WProtocol
import Observation

/// The 200 programs or 200 combinations as the Library page edits them: a working copy read from the synth (or from a
/// backup file, read-only), with the slots that differ from the synth marked pending until Write Changes stores them.
@MainActor
@Observable
public final class SoundBank {
    public enum Source: Equatable, Sendable {
        case none
        case synth
        /// A backup file: shown, and exported from, but not edited.
        case backup(String)
    }

    public let kind: SlotKind
    public private(set) var source = Source.none
    /// One message for the page: what the last action did or why it could not.
    public private(set) var message = ""
    public private(set) var slots: [[UInt8]] = []
    @ObservationIgnored private var original: [[UInt8]] = []
    @ObservationIgnored private unowned let librarian: Librarian

    init(kind: SlotKind, librarian: Librarian) {
        self.kind = kind
        self.librarian = librarian
    }

    public var isLoaded: Bool { source != .none }
    public var isEditable: Bool { source == .synth }
    public var bytesPerSlot: Int { kind.size }

    /// 0–199 → "A00"–"B99".
    public static func slotName(_ index: Int) -> String { Librarian.slotName(index) }

    public func name(_ slot: Int) -> String {
        slots.indices.contains(slot) ? KorgText.publicName(slots[slot]) : ""
    }

    public func isPending(_ slot: Int) -> Bool {
        slots.indices.contains(slot) && original.indices.contains(slot) && slots[slot] != original[slot]
    }

    public var pendingSlots: [Int] { slots.indices.filter(isPending) }
    public var hasPending: Bool { !pendingSlots.isEmpty }

    // MARK: Loading

    /// Reads the bank from the synth. Pending changes are replaced, so the page asks first.
    public func loadFromSynth() async {
        if let reason = librarian.unavailableReason { message = reason; return }
        let part = kind.part
        let result = await librarian.exclusively("Reading \(part.title.lowercased()) from the synth") { await librarian.read(part) }
        switch result {
        case let .success(bytes): adopt(bytes, as: .synth)
        case let .failure(problem): message = "Could not read the \(part.title.lowercased()): \(problem.text)"
        }
    }

    /// Shows a backup file (programs or combinations); it cannot be edited.
    public func load(backup: LibraryBackup) {
        guard backup.part == kind.part, let data = try? Data(contentsOf: backup.url) else {
            message = "That backup is not a \(kind.part.title.lowercased()) backup."
            return
        }
        adopt([UInt8](data), as: .backup(backup.url.lastPathComponent))
    }

    fileprivate func adopt(_ bytes: [UInt8], as source: Source) {
        var rows: [[UInt8]] = []
        switch kind {
        case .program:
            guard let dump = try? ProgramDump(parsing: bytes), dump.hasExpectedLength else { message = "The data is not a complete program dump."; return }
            rows = (0 ..< 200).compactMap(dump.programBytes)
        case .combination:
            guard let dump = try? AllCombinationsDump(parsing: bytes) else { message = "The data is not a complete combination dump."; return }
            rows = (0 ..< 200).compactMap(dump.combinationBytes)
        }
        slots = rows
        original = rows
        self.source = source
        message = source == .synth ? "Read from the synth." : "Showing a backup. It cannot be edited."
        if kind == .program, source == .synth { librarian.adoptProgramNames(rows.map { KorgText.publicName($0) }) }
    }

    // MARK: Editing (only when read from the synth)

    /// Copies `from` over `to`.
    public func copy(from: Int, to: Int) {
        guard canEdit(from), canEdit(to), from != to else { return }
        slots[to] = slots[from]
        message = "Copied \(Self.slotName(from)) to \(Self.slotName(to)). Not written yet."
    }

    public func swap(_ a: Int, _ b: Int) {
        guard canEdit(a), canEdit(b), a != b else { return }
        slots.swapAt(a, b)
        message = "Swapped \(Self.slotName(a)) and \(Self.slotName(b)). Not written yet."
    }

    /// Renames to at most 10 printable ASCII characters (anything else is dropped); returns the name used.
    @discardableResult
    public func rename(_ slot: Int, to text: String) -> String {
        guard canEdit(slot) else { return name(slot) }
        let cleaned = String(text.unicodeScalars.filter { (0x20 ... 0x7E).contains($0.value) }.prefix(10).map(Character.init))
        var bytes = slots[slot]
        let padded = Array(cleaned.utf8) + Array(repeating: UInt8(0x20), count: 10 - cleaned.utf8.count)
        bytes.replaceSubrange(0 ..< 10, with: padded)
        slots[slot] = bytes
        message = "Renamed \(Self.slotName(slot)). Not written yet."
        return cleaned
    }

    public func revert(_ slot: Int) {
        guard canEdit(slot) else { return }
        slots[slot] = original[slot]
    }

    /// Forgets every pending change.
    public func discardChanges() {
        slots = original
        message = "Changes discarded."
    }

    /// Puts a single program or combination (a `40` or `49` dump saved as a file) into `slot`.
    public func importItem(_ data: Data, into slot: Int) {
        guard canEdit(slot) else { return }
        let bytes = [UInt8](data)
        switch kind {
        case .program:
            guard let dump = try? ProgramParameterDump(parsing: bytes) else { message = "That file is not a single program from a 01/W."; return }
            slots[slot] = dump.data
        case .combination:
            guard let dump = try? CombinationDump(parsing: bytes) else { message = "That file is not a single combination from a 01/W."; return }
            slots[slot] = dump.data
        }
        message = "Imported into \(Self.slotName(slot)). Not written yet."
    }

    /// One slot as a `40` or `49` dump file, ready to import elsewhere.
    public func exportItem(_ slot: Int) -> [UInt8]? {
        guard slots.indices.contains(slot) else { return nil }
        switch kind {
        case .program: return ProgramParameterDump(globalChannel: 0, header: [], data: slots[slot]).encoded()
        case .combination: return CombinationDump(globalChannel: 0, header: [], data: slots[slot]).encoded()
        }
    }

    // MARK: Writing

    /// What Write Changes will say before it writes: the slots and what they hold now.
    public var writeSummary: String {
        let list = pendingSlots.map { "\(Self.slotName($0)) (now \(name($0)))" }
        return list.joined(separator: ", ")
    }

    /// Stores the pending slots in the synth after a backup of the whole bank. They stop being pending only if the
    /// synth was read back and held exactly what was written.
    public func writeChanges() async -> LibraryResult {
        guard isEditable, hasPending else { return LibraryResult(succeeded: true, text: "Nothing to write.") }
        let edits = Dictionary(uniqueKeysWithValues: pendingSlots.map { ($0, slots[$0]) })
        let result = await librarian.writeSlots(kind, edits)
        message = result.text
        // `writeSlots` has read the memory back and checked it, so what is shown is what the synth holds.
        if result.succeeded { original = slots }
        return result
    }

    /// The Program page stored `bytes` in `slot`: the bank shows it, as the synth's copy.
    func noteWritten(_ slot: Int, _ bytes: [UInt8]) {
        guard slots.indices.contains(slot), original.indices.contains(slot) else { return }
        let wasPending = isPending(slot)
        original[slot] = bytes
        if !wasPending { slots[slot] = bytes }
        if kind == .program { librarian.adoptProgramNames(original.map { KorgText.publicName($0) }) }
    }

    private func canEdit(_ slot: Int) -> Bool {
        isEditable && slots.indices.contains(slot)
    }
}

#if DEBUG
extension SoundBank {
    /// Fills the bank from a dump and marks some slots pending, for screenshots and previews.
    public func installPreview(_ bytes: [UInt8], pendingSlots: [Int] = []) {
        adopt(bytes, as: .synth)
        for slot in pendingSlots { rename(slot, to: "Edited \(slot % 100)") }
    }
}
#endif
