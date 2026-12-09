// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Korg01WProtocol

public enum SetupLibraryError: Error, Equatable, CustomStringConvertible {
    /// The file was saved by a newer version of the app.
    case newerSchema(found: Int)
    case notFound
    /// The file is for a different synth than the library it was found in.
    case wrongSynth

    public var description: String {
        switch self {
        case let .newerSchema(found): "saved by a newer version of the app (schema \(found))"
        case .notFound: "setup not found"
        case .wrongSynth: "saved for a different synth"
        }
    }
}

/// Setups as JSON files in a folder (one file each), plus backups of the synth's song data as
/// raw `.syx`. Files are small and plain so they can be read, diffed and kept in version control.
public struct SetupLibrary: Sendable {
    public struct Listing: Sendable {
        public var setups: [Setup]
        /// Files that could not be read, with the reason. They are left alone, never deleted.
        public var problems: [String]
    }

    public let folder: URL
    private var setupsFolder: URL { folder.appendingPathComponent("Setups", isDirectory: true) }
    private var backupsFolder: URL { folder.appendingPathComponent("Backups", isDirectory: true) }

    public init(folder: URL) {
        self.folder = folder
    }

    /// `~/Library/Application Support/Korg01WEditor`.
    public static var defaultFolder: URL {
        URL.applicationSupportDirectory.appendingPathComponent("Korg01WEditor", isDirectory: true)
    }

    public func list() -> Listing {
        let files = (try? FileManager.default.contentsOfDirectory(at: setupsFolder, includingPropertiesForKeys: nil)) ?? []
        var setups: [Setup] = []
        var problems: [String] = []
        for file in files where file.pathExtension == "json" {
            do {
                setups.append(try read(file))
            } catch {
                problems.append("\(file.lastPathComponent): \(error)")
            }
        }
        setups.sort { ($0.name.lowercased(), $0.createdAt) < ($1.name.lowercased(), $1.createdAt) }
        return Listing(setups: setups, problems: problems.sorted())
    }

    public func load(id: UUID) throws -> Setup {
        let file = url(for: id)
        guard FileManager.default.fileExists(atPath: file.path) else { throw SetupLibraryError.notFound }
        return try read(file)
    }

    public func save(_ setup: Setup) throws {
        try FileManager.default.createDirectory(at: setupsFolder, withIntermediateDirectories: true)
        try Self.encoder.encode(setup).write(to: url(for: setup.id), options: .atomic)
    }

    public func delete(id: UUID) throws {
        let file = url(for: id)
        guard FileManager.default.fileExists(atPath: file.path) else { throw SetupLibraryError.notFound }
        try FileManager.default.removeItem(at: file)
    }

    /// A copy with a new identity and the name "<name> copy".
    public func duplicate(_ setup: Setup, now: Date = Date()) throws -> Setup {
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

    /// Saves the song data the synth held before a write, as a raw `.syx` named by time. Never
    /// overwrites an earlier backup.
    @discardableResult
    public func saveBackup(_ bytes: [UInt8], at date: Date = Date()) throws -> URL {
        try FileManager.default.createDirectory(at: backupsFolder, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let stem = formatter.string(from: date)
        var url = backupsFolder.appendingPathComponent("\(stem).syx")
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = backupsFolder.appendingPathComponent("\(stem)-\(n).syx")
            n += 1
        }
        try Data(bytes).write(to: url, options: .atomic)
        return url
    }

    public func backups() -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: backupsFolder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "syx" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private func url(for id: UUID) -> URL {
        setupsFolder.appendingPathComponent("\(id.uuidString).json")
    }

    private func read(_ file: URL) throws -> Setup {
        let data = try Data(contentsOf: file)
        struct Probe: Decodable { var schemaVersion: Int }
        let version = try Self.decoder.decode(Probe.self, from: data).schemaVersion
        guard version <= Setup.currentSchemaVersion else { throw SetupLibraryError.newerSchema(found: version) }
        return try Self.decoder.decode(Setup.self, from: data)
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
