// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Testing

/// The repo's `Fixtures/wavestation` folder: real captures from the developer's Wavestation SR.
func wavestationFolder(file: String = #filePath) -> URL {
    // .../Packages/WavestationProtocol/Tests/WavestationProtocolTests/<this file> -> repo root is 5 levels up.
    var url = URL(fileURLWithPath: file)
    for _ in 0 ..< 5 { url.deleteLastPathComponent() }
    return url.appendingPathComponent("Fixtures/wavestation", isDirectory: true)
}

/// `name` is relative to `Fixtures/wavestation`, for example `run1-3-62.syx`. A missing
/// file skips the test: some captures are kept out of the public repository.
func loadWavestation(_ name: String) throws -> [UInt8] {
    try readFixture(wavestationFolder().appendingPathComponent(name))
}

/// Every `.syx` file under `Fixtures/wavestation`, folders included.
func allWavestationFixtures() -> [URL] {
    let folder = wavestationFolder()
    let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)
    return (walker?.compactMap { $0 as? URL } ?? []).filter { $0.pathExtension == "syx" }.sorted { $0.path < $1.path }
}

/// Whether the experiment captures (`Fixtures/wavestation/exp`, not in the public repository) are in this checkout.
func hasExperimentCaptures() -> Bool {
    FileManager.default.fileExists(atPath: wavestationFolder().appendingPathComponent("exp").path)
}

/// Reads a capture, or skips the calling test when the file is not in this checkout (some captures, such as
/// factory and experiment dumps, are kept out of the public repository).
func readFixture(_ url: URL) throws -> [UInt8] {
    guard FileManager.default.fileExists(atPath: url.path) else {
        try Test.cancel("Fixture \(url.lastPathComponent) is not in this checkout")
    }
    return [UInt8](try Data(contentsOf: url))
}
