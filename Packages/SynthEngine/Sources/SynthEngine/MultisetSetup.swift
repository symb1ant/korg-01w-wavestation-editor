// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import WavestationProtocol

/// A named snapshot of one Wavestation Multiset's 16 parts, saved in the library as JSON. Like the
/// 01/W's `Setup` it carries the dump it was built from, so every byte the app does not model (the
/// effects block above all) is kept when it is written back; the dump is never built from scratch.
///
/// Schema 2 is the first with a `synth` field. 01/W setup files have none (schema 1) and stay as they
/// are; they are the 01/W's by definition. Wavestation files live in their own folder.
public struct MultisetSetup: Codable, Equatable, Sendable, Identifiable {
    public static let currentSchemaVersion = 2

    public var schemaVersion: Int
    public var synth: SynthKind
    public var id: UUID
    public var name: String
    public var createdAt: Date
    public var modifiedAt: Date
    /// Which Multiset (0–31, as the panel numbers them) the setup was read from and is patched into.
    public var multisetNumber: Int
    /// The Multiset's own name on the SR, at the time of the snapshot.
    public var multisetName: String
    /// Always 16, channel 1 first.
    public var parts: [WavestationPart]
    /// Your own name for each part ("Strings"). Kept in the library only; the SR has no field for it.
    public var labels: [String]
    /// The `62` dump (all 32 Multisets) the setup was built from, as the SR sent it. Stored as base64.
    public var templateDump: Data

    public init(id: UUID = UUID(), name: String, multisetNumber: Int, multisetName: String, parts: [WavestationPart],
                labels: [String] = [], templateDump: Data, now: Date = Date()) {
        schemaVersion = Self.currentSchemaVersion
        synth = .wavestationSR
        self.id = id
        self.name = name
        createdAt = Setup.wholeSeconds(now)
        modifiedAt = Setup.wholeSeconds(now)
        self.multisetNumber = multisetNumber
        self.multisetName = multisetName
        self.parts = parts
        self.labels = (0 ..< 16).map { labels.indices.contains($0) ? labels[$0] : "" }
        self.templateDump = templateDump
    }

    /// The setup written into its own template: the `62` dump to export. Patches the 16 parts and their
    /// output/pan into Multiset `multisetNumber`, leaving every other byte as it was. Throws if a value
    /// does not fit its field.
    public func exportedDump() throws -> MultiModeDump {
        try MultiModeDump(parsing: [UInt8](templateDump)).patched(with: parts, multiset: multisetNumber)
    }

    /// Lines for the compare view ("Channel 3 level: 127 → 60").
    public func differences(from other: MultisetSetup) -> [String] {
        Self.differences(parts, from: other.parts)
    }

    public static func differences(_ mine: [WavestationPart], from theirs: [WavestationPart]) -> [String] {
        var out: [String] = []
        for (a, b) in zip(mine, theirs) {
            let n = a.channel
            if a.enable != b.enable { out.append("Channel \(n) part: \(b.enable == 0 ? "off" : "on") → \(a.enable == 0 ? "off" : "on")") }
            if a.bank != b.bank || a.program != b.program { out.append("Channel \(n) program: B\(b.bank) P\(b.program) → B\(a.bank) P\(a.program)") }
            if a.level != b.level { out.append("Channel \(n) level: \(b.level) → \(a.level)") }
            if a.output != b.output { out.append("Channel \(n) output/pan: \(b.output) → \(a.output)") }
        }
        return out
    }
}

extension MultiModeDump {
    /// A copy with Multiset `multiset`'s 16 parts (enable, bank, program, level and output/pan) set from
    /// `parts`; every other byte is as it was. Throws, changing nothing, if a value does not fit.
    public func patched(with parts: [WavestationPart], multiset: Int) throws -> MultiModeDump {
        var dump = self
        let current = try dump.multiset(multiset)
        for part in parts {
            guard (1 ... 16).contains(part.channel) else { throw WavestationError.badIndex }
            let index = part.channel - 1
            guard let enable = UInt8(exactly: part.enable), let bank = UInt8(exactly: part.bank),
                  let program = UInt8(exactly: part.program), let level = UInt8(exactly: part.level),
                  let output = UInt8(exactly: part.output) else { throw WavestationError.valueOutOfRange("channel \(part.channel) part") }
            var changed = current.parts[index]
            changed.enable = enable
            changed.bank = bank
            changed.program = program
            changed.level = level
            try dump.setPart(changed, channel: index, multiset: multiset)
            try dump.setOutput(output, channel: index, multiset: multiset)
        }
        return dump
    }
}

/// Wavestation setups as JSON files in `Setups/WavestationSR` under the app folder (one file each), with
/// backups of what the SR held before a write in `Backups/WavestationSR`. The 01/W's own `SetupLibrary`
/// reads only the top-level `Setups` folder, so the two never see each other's files.
public struct MultisetLibrary: Sendable {
    public struct Listing: Sendable {
        public var setups: [MultisetSetup]
        /// Files that could not be read, with the reason. They are left alone, never deleted.
        public var problems: [String]
    }

    public let folder: URL
    private var setupsFolder: URL { folder.appendingPathComponent("Setups/WavestationSR", isDirectory: true) }
    private var backupsFolder: URL { folder.appendingPathComponent("Backups/WavestationSR", isDirectory: true) }

    public init(folder: URL = SetupLibrary.defaultFolder) { self.folder = folder }

    public func list() -> Listing {
        let files = (try? FileManager.default.contentsOfDirectory(at: setupsFolder, includingPropertiesForKeys: nil)) ?? []
        var setups: [MultisetSetup] = []
        var problems: [String] = []
        for file in files where file.pathExtension == "json" {
            do { setups.append(try read(file)) } catch { problems.append("\(file.lastPathComponent): \(error)") }
        }
        setups.sort { ($0.name.lowercased(), $0.createdAt) < ($1.name.lowercased(), $1.createdAt) }
        return Listing(setups: setups, problems: problems.sorted())
    }

    public func load(id: UUID) throws -> MultisetSetup {
        let file = url(for: id)
        guard FileManager.default.fileExists(atPath: file.path) else { throw SetupLibraryError.notFound }
        return try read(file)
    }

    public func save(_ setup: MultisetSetup) throws {
        try FileManager.default.createDirectory(at: setupsFolder, withIntermediateDirectories: true)
        try Self.encoder.encode(setup).write(to: url(for: setup.id), options: .atomic)
    }

    public func delete(id: UUID) throws {
        let file = url(for: id)
        guard FileManager.default.fileExists(atPath: file.path) else { throw SetupLibraryError.notFound }
        try FileManager.default.removeItem(at: file)
    }

    /// A copy with a new identity and the name "<name> copy".
    public func duplicate(_ setup: MultisetSetup, now: Date = Date()) throws -> MultisetSetup {
        var copy = setup
        copy.id = UUID()
        copy.name = "\(setup.name) copy"
        copy.createdAt = Setup.wholeSeconds(now)
        copy.modifiedAt = Setup.wholeSeconds(now)
        try save(copy)
        return copy
    }

    public func rename(id: UUID, to name: String, now: Date = Date()) throws {
        var setup = try load(id: id)
        setup.name = name
        setup.modifiedAt = Setup.wholeSeconds(now)
        try save(setup)
    }

    /// Saves the `62` dump the SR held before a write as a raw `.syx` named by time. Never overwrites an
    /// earlier backup. Returns false if it could not be written.
    @discardableResult
    public func saveBackup(_ bytes: [UInt8], at date: Date = Date()) -> Bool {
        do {
            try FileManager.default.createDirectory(at: backupsFolder, withIntermediateDirectories: true)
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyyMMdd-HHmmss"
            let stem = formatter.string(from: date)
            var url = backupsFolder.appendingPathComponent("\(stem)-62.syx")
            var n = 2
            while FileManager.default.fileExists(atPath: url.path) {
                url = backupsFolder.appendingPathComponent("\(stem)-62-\(n).syx")
                n += 1
            }
            try Data(bytes).write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    public func backups() -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: backupsFolder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "syx" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private func url(for id: UUID) -> URL { setupsFolder.appendingPathComponent("\(id.uuidString).json") }

    private func read(_ file: URL) throws -> MultisetSetup {
        let data = try Data(contentsOf: file)
        struct Probe: Decodable { var schemaVersion: Int; var synth: SynthKind? }
        let probe = try Self.decoder.decode(Probe.self, from: data)
        guard probe.schemaVersion <= MultisetSetup.currentSchemaVersion else { throw SetupLibraryError.newerSchema(found: probe.schemaVersion) }
        guard probe.synth == .wavestationSR else { throw SetupLibraryError.wrongSynth }
        return try Self.decoder.decode(MultisetSetup.self, from: data)
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
