// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// The 200 program names (banks A and B) as last read from the synth.
public struct ProgramCatalogue: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion = Self.currentSchemaVersion
    /// Index 0–99 is bank A, 100–199 is bank B.
    public var names: [String]
    public var readAt: Date

    public init(names: [String], readAt: Date = Date()) {
        self.names = names
        self.readAt = Date(timeIntervalSince1970: readAt.timeIntervalSince1970.rounded(.down))
    }
}

/// Keeps the program names between sessions. The synth's programs survive a power cycle, so a
/// saved copy stays right until programs are edited on the synth, which is what "Read Program
/// Names" is for. A missing, damaged or newer-format file is treated as "no names yet" and never
/// stops the app.
public struct ProgramNameCache: Sendable {
    public let file: URL

    public init(folder: URL) {
        file = folder.appendingPathComponent("ProgramNames.json")
    }

    public func load() -> ProgramCatalogue? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let catalogue = try? decoder.decode(ProgramCatalogue.self, from: data),
              catalogue.schemaVersion <= ProgramCatalogue.currentSchemaVersion, catalogue.names.count == 200
        else { return nil }
        return catalogue
    }

    public func save(_ catalogue: ProgramCatalogue) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(catalogue).write(to: file, options: .atomic)
    }
}
