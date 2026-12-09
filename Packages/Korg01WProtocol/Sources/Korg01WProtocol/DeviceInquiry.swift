// SPDX-License-Identifier: GPL-3.0-or-later
/// Universal Non-Realtime Device Inquiry (manual 2-4, p. 201).
public enum DeviceInquiry {
    /// `F0 7E <ch> 06 01 F7`. Channel `0x7F` means "any channel"; `0x00–0x0F` must equal the
    /// synth's Global Channel.
    public static func request(channel: UInt8 = 0x7F) -> [UInt8] {
        [0xF0, 0x7E, channel & 0x7F, 0x06, 0x01, 0xF7]
    }
}

/// `F0 7E <ch> 06 02 <manufacturer> <family 2> <member 2> <revision 4> F7`.
///
/// The manual extract documents only the request. This is the MIDI-standard reply layout, and
/// `Fixtures/device-inquiry.syx` (a real 01/W FD capture) confirms it:
/// `F0 7E 00 06 02 42 2B 00 00 00 1F 00 01 00 F7`.
public struct DeviceInquiryReply: Equatable, Sendable {
    /// Channel byte as sent by the device (`0x00–0x0F`, or `0x7F`).
    public var channel: UInt8
    /// One byte (Korg is `42`), or three bytes starting with `00`.
    public var manufacturer: [UInt8]
    public var family: [UInt8]
    public var member: [UInt8]
    public var revision: [UInt8]

    public init(parsing message: [UInt8]) throws {
        guard message.count >= 6 else { throw SysExError.tooShort }
        guard message.first == 0xF0, message.last == 0xF7 else { throw SysExError.badFraming }
        guard message[1] == 0x7E, message[3] == 0x06, message[4] == 0x02 else {
            throw SysExError.notInquiryReply
        }
        let payload = Array(message[5 ..< message.count - 1])
        if let bad = payload.firstIndex(where: { $0 >= 0x80 }) {
            throw SysExError.notSevenBit(offset: bad + 5)
        }
        let idLength = payload.first == 0x00 ? 3 : 1
        guard payload.count == idLength + 8 else { throw SysExError.badInquiryLength }

        channel = message[2]
        manufacturer = Array(payload[0 ..< idLength])
        family = Array(payload[idLength ..< idLength + 2])
        member = Array(payload[idLength + 2 ..< idLength + 4])
        revision = Array(payload[idLength + 4 ..< idLength + 8])
    }

    /// Model name from the member code (00 = 01/W FD, 01 = 01/W, 02 = 01R/W, 03 = pro,
    /// 04 = pro X). Only `00` is confirmed by a capture; the other codes are **unverified**.
    public var unverifiedModelName: String? {
        switch member.first {
        case 0x00: "01/W FD"
        case 0x01: "01/W"
        case 0x02: "01R/W"
        case 0x03: "01/W pro"
        case 0x04: "01/W pro X"
        default: nil
        }
    }
}
