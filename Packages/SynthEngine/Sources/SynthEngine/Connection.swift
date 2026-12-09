// SPDX-License-Identifier: GPL-3.0-or-later
import MIDITransport

/// A MIDI port remembered by CoreMIDI unique ID, with the name as a fallback for matching.
public struct PortSelection: Codable, Equatable, Hashable, Sendable {
    public var uniqueID: Int32?
    public var name: String

    public init(uniqueID: Int32?, name: String) {
        self.uniqueID = uniqueID
        self.name = name
    }

    init(_ port: MIDIPort) {
        self.init(uniqueID: port.uniqueID, name: port.name)
    }
}

public struct DeviceInfo: Equatable, Sendable {
    /// 01/W FD when the Device Inquiry member code is `00`.
    public var modelName: String
    /// Global Channel 1–16, from the reply's channel byte.
    public var globalChannel: Int?

    public init(modelName: String, globalChannel: Int?) {
        self.modelName = modelName
        self.globalChannel = globalChannel
    }
}

public enum ConnectionStatus: Equatable, Sendable {
    case idle
    case connecting
    case connected(DeviceInfo)
    /// Ports opened, but nothing answered the Device Inquiry.
    case noReply
    /// Something answered, but it is not a 01/W FD.
    case unexpectedDevice(String)
    case portMissing(String)
    case failed(String)
}
