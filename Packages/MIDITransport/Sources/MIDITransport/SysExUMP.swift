// SPDX-License-Identifier: GPL-3.0-or-later
/// MIDI carried as Universal MIDI Packets (UMP, MIDI 1.0 protocol).
///
/// SysEx is message type 3: each 64-bit packet holds up to 6 data bytes (no F0/F7). Word 0 is
/// `0x3 | group | status | byteCount | data0 | data1`, word 1 is `data2…data5`.
/// Status: 0 complete, 1 start, 2 continue, 3 end.
/// Channel messages are message type 2: one 32-bit word `0x2 | group | status | data1 | data2`.
public enum SysExUMP {
    /// Packets for a full SysEx message (`F0 … F7`).
    public static func words(for message: [UInt8], group: UInt8 = 0) -> [UInt32] {
        var payload = message
        if payload.first == 0xF0 { payload.removeFirst() }
        if payload.last == 0xF7 { payload.removeLast() }

        let chunks = stride(from: 0, to: max(payload.count, 1), by: 6).map {
            Array(payload[$0 ..< min($0 + 6, payload.count)])
        }
        var words: [UInt32] = []
        for (i, chunk) in chunks.enumerated() {
            let status: UInt32 = chunks.count == 1 ? 0 : (i == 0 ? 1 : (i == chunks.count - 1 ? 3 : 2))
            let d = chunk + [UInt8](repeating: 0, count: 6 - chunk.count)
            words.append(0x3000_0000 | UInt32(group & 0xF) << 24 | status << 20
                | UInt32(chunk.count) << 16 | UInt32(d[0]) << 8 | UInt32(d[1]))
            words.append(UInt32(d[2]) << 24 | UInt32(d[3]) << 16 | UInt32(d[4]) << 8 | UInt32(d[5]))
        }
        return words
    }
}

public enum ChannelUMP {
    /// The one UMP word for a 2- or 3-byte channel message (status `80`–`EF`), or nil if `bytes`
    /// is not one.
    public static func word(for bytes: [UInt8], group: UInt8 = 0) -> UInt32? {
        guard let status = bytes.first, (0x80 ... 0xEF).contains(status),
              bytes.count == length(ofStatus: status), bytes.dropFirst().allSatisfy({ $0 < 0x80 })
        else { return nil }
        let data1 = UInt32(bytes[1])
        let data2 = bytes.count > 2 ? UInt32(bytes[2]) : 0
        return 0x2000_0000 | UInt32(group & 0xF) << 24 | UInt32(status) << 16 | data1 << 8 | data2
    }

    /// The one UMP word for a system message (status `F1`–`FF`: clock, start, stop, song select…).
    public static func systemWord(for bytes: [UInt8], group: UInt8 = 0) -> UInt32? {
        guard let status = bytes.first, status >= 0xF1, bytes.count == systemLength(ofStatus: status),
              bytes.dropFirst().allSatisfy({ $0 < 0x80 })
        else { return nil }
        let data1 = bytes.count > 1 ? UInt32(bytes[1]) : 0
        let data2 = bytes.count > 2 ? UInt32(bytes[2]) : 0
        return 0x1000_0000 | UInt32(group & 0xF) << 24 | UInt32(status) << 16 | data1 << 8 | data2
    }

    /// Bytes in a system message (type 1 packet) by its status byte: song position is 3, MTC
    /// quarter frame and song select 2, everything else (clock, start, stop, sensing, reset) 1.
    static func systemLength(ofStatus status: UInt8) -> Int {
        switch status {
        case 0xF2: 3
        case 0xF1, 0xF3: 2
        default: 1
        }
    }

    /// Program change (`C0`) and channel pressure (`D0`) carry one data byte; the rest carry two.
    static func length(ofStatus status: UInt8) -> Int {
        (status & 0xF0 == 0xC0 || status & 0xF0 == 0xD0) ? 2 : 3
    }
}

/// Reassembles MIDI messages from a stream of UMP words: complete SysEx as `F0 … F7`, channel
/// messages as 2–3 raw bytes, system messages (clock, active sensing, start, stop…) as 1–3.
public struct UMPAssembler: Sendable {
    private var buffer: [UInt8] = []
    private var inMessage = false

    public init() {}

    /// True if these words include any SysEx data (message type 3). Background traffic such as
    /// timing clock and active sensing does not count, so it cannot make a reply look "still arriving".
    public static func containsSysEx(_ words: [UInt32]) -> Bool {
        var i = 0
        while i < words.count {
            let type = words[i] >> 28
            if type == 0x3 { return true }
            i += wordCount(messageType: type)
        }
        return false
    }

    /// Bytes of a SysEx message received so far but not yet complete, or 0 when none is in progress.
    /// Lets a long dump show how far it has got.
    public var pendingByteCount: Int { inMessage ? buffer.count + 1 : 0 }

    /// Returns each message completed by these words, in order.
    public mutating func feed(_ words: [UInt32]) -> [[UInt8]] {
        var done: [[UInt8]] = []
        var i = 0
        while i < words.count {
            let messageType = words[i] >> 28
            let size = Self.wordCount(messageType: messageType)
            guard i + size <= words.count else { break }
            if messageType == 0x1 {
                // System common and real-time: timing clock, active sensing, start, stop and so on.
                let w = words[i]
                let status = UInt8(truncatingIfNeeded: w >> 16)
                if status >= 0xF1 {
                    let data = [UInt8(truncatingIfNeeded: w >> 8), UInt8(truncatingIfNeeded: w)]
                    done.append([status] + data.prefix(ChannelUMP.systemLength(ofStatus: status) - 1))
                }
            } else if messageType == 0x2 {
                let w = words[i]
                let status = UInt8(truncatingIfNeeded: w >> 16)
                if (0x80 ... 0xEF).contains(status) {
                    let data = [UInt8(truncatingIfNeeded: w >> 8), UInt8(truncatingIfNeeded: w)]
                    done.append([status] + data.prefix(ChannelUMP.length(ofStatus: status) - 1))
                }
            } else if messageType == 0x3 {
                let (w0, w1) = (words[i], words[i + 1])
                let all = [w0 >> 8, w0, w1 >> 24, w1 >> 16, w1 >> 8, w1].map { UInt8(truncatingIfNeeded: $0) }
                let bytes = Array(all.prefix(min(Int(w0 >> 16 & 0xF), 6)))
                switch w0 >> 20 & 0xF {
                case 0:
                    done.append([0xF0] + bytes + [0xF7])
                    reset()
                case 1:
                    buffer = bytes
                    inMessage = true
                case 2:
                    if inMessage { buffer += bytes }
                case 3:
                    if inMessage { done.append([0xF0] + buffer + bytes + [0xF7]) }
                    reset()
                default:
                    break
                }
            }
            i += size
        }
        return done
    }

    private mutating func reset() {
        buffer = []
        inMessage = false
    }

    /// UMP packet size in 32-bit words by message type.
    static func wordCount(messageType: UInt32) -> Int {
        switch messageType {
        case 0x0, 0x1, 0x2, 0x6, 0x7: 1
        case 0x3, 0x4, 0x8, 0x9, 0xA: 2
        case 0xB, 0xC: 3
        default: 4
        }
    }
}
