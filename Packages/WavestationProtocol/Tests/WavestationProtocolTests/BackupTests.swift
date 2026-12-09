// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Testing
@testable import WavestationProtocol

struct BackupTests {
    /// The backup captures: every message of an All Data reply, and the per-part dumps.
    static let backupCaptures = [
        "all-data-1-50", "all-data-2-5F", "all-data-3-60", "all-data-4-5E", "all-data-5-62", "all-data-6-4D",
        "all-data-7-4C", "all-data-8-54", "all-data-9-5C", "all-data-10-61",
        "all-patches-bank0-1-4C", "all-patches-bank1-1-4C", "all-patches-bank4-1-4C",
        "wave-sequences-bank0-1-54", "wave-sequences-bank1-1-54", "wave-sequences-bank4-1-54",
        "performance-map-1-5D", "performance-map-2-5F", "performance-map-3-60", "scales-1-5A",
        "all-performances-bank0-1-4D", "all-performances-bank1-1-4D", "all-performances-bank4-1-4D",
    ]

    @Test(arguments: backupCaptures)
    func captureRoundTripsByteForByte(name: String) throws {
        let bytes = try loadWavestation(name + ".syx")
        let backup = try WavestationBackup(parsing: bytes)
        #expect(backup.encoded() == bytes)
        #expect(backup.messages.count == 1)
    }

    @Test func allDataReplyConcatenatedKeepsItsTenMessagesInOrder() throws {
        var bytes: [UInt8] = []
        for name in Self.backupCaptures.prefix(10) { bytes += try loadWavestation(name + ".syx") }
        let backup = try WavestationBackup(parsing: bytes)
        #expect(backup.messages.map(\.function) == [0x50, 0x5F, 0x60, 0x5E, 0x62, 0x4D, 0x4C, 0x54, 0x5C, 0x61])
        #expect(backup.banks == [4])
        #expect(backup.encoded() == bytes)
    }

    @Test func readdressingChangesOnlyTheChannelNibble() throws {
        let bytes = try loadWavestation("all-patches-bank1-1-4C.syx")
        let moved = try WavestationBackup(parsing: bytes).readdressed(toChannel: 7)
        let out = moved.encoded()
        #expect(moved.messages[0].channel == 7)
        #expect(out[2] == 0x36)
        #expect(Array(out[3...]) == Array(bytes[3...]))
        #expect(try WavestationBackup(parsing: out).readdressed(toChannel: 1).encoded() == bytes)
        #expect(throws: WavestationError.badIndex) { try WavestationBackup(parsing: bytes).readdressed(toChannel: 17) }
    }

    @Test func bankIsReadFromBankDumpsOnly() throws {
        #expect(try WavestationBackup(parsing: loadWavestation("all-patches-bank4-1-4C.syx")).banks == [4])
        #expect(try WavestationBackup(parsing: loadWavestation("scales-1-5A.syx")).banks == [])
    }

    @Test func damagedFilesAreRefused() throws {
        let good = try loadWavestation("scales-1-5A.syx")
        var flipped = good; flipped[20] ^= 0x01
        #expect(throws: WavestationError.self) { try WavestationBackup(parsing: flipped) }
        var high = good; high[20] = 0x90
        #expect(throws: WavestationError.self) { try WavestationBackup(parsing: high) }
        #expect(throws: WavestationError.self) { try WavestationBackup(parsing: Array(good.dropLast())) }
        #expect(throws: WavestationError.self) { try WavestationBackup(parsing: good + [0x00]) }
        #expect(throws: WavestationError.self) { try WavestationBackup(parsing: []) }
        // A request (06) is not a dump, so it is not a backup.
        #expect(throws: WavestationError.wrongFunction(0x06)) {
            try WavestationBackup(parsing: [0xF0, 0x42, 0x30, 0x28, 0x06, 0x00, 0x00, 0xF7])
        }
    }

    @Test func requestsRebuildFromTheMessagesHeld() throws {
        var bytes: [UInt8] = []
        for name in Self.backupCaptures.prefix(10) { bytes += try loadWavestation(name + ".syx") }
        bytes += try loadWavestation("all-patches-bank0-1-4C.syx") + loadWavestation("all-performances-bank0-1-4D.syx")
        bytes += try loadWavestation("wave-sequences-bank0-1-54.syx") + loadWavestation("scales-1-5A.syx")
        let requests = try WavestationBackup(parsing: bytes).requests(channel: 3)
        #expect(requests.map(\.bytes) == [
            WavestationRequest.allData(channel: 3), WavestationRequest.patches(bank: 0, channel: 3),
            WavestationRequest.performances(bank: 0, channel: 3), WavestationRequest.waveSequences(bank: 0, channel: 3),
            WavestationRequest.scales(channel: 3),
        ])
        #expect(requests[0].expected == WavestationBackup.allDataReply)
    }

    @Test func multiAndSystemAndMapGroupTheirThreeMessages() throws {
        let map = try ["performance-map-1-5D", "performance-map-2-5F", "performance-map-3-60"].map { try loadWavestation($0 + ".syx") }
        let requests = try WavestationBackup(parsing: map.flatMap { $0 }).requests(channel: 1)
        #expect(requests == [.init(bytes: WavestationRequest.performanceMap(channel: 1), expected: [0x5D, 0x5F, 0x60])])
    }

    @Test func differencesNameWhatIsMissingAndIgnoreTheChannel() throws {
        let patches = try WavestationBackup(parsing: loadWavestation("all-patches-bank0-1-4C.syx"))
        let other = try WavestationBackup(parsing: loadWavestation("all-patches-bank1-1-4C.syx"))
        #expect(patches.differences(from: try patches.readdressed(toChannel: 9)).isEmpty)
        #expect(patches.differences(from: other) == ["4C (bank 0)"])
    }
}
