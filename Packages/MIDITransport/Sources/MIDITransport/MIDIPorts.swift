// SPDX-License-Identifier: GPL-3.0-or-later
import CoreMIDI

/// One CoreMIDI source (something we read from) or destination (something we write to).
public struct MIDIPort: Sendable, Equatable {
    public let index: Int
    public let name: String
    public let uniqueID: Int32
    public let endpoint: MIDIEndpointRef
    /// The device entity the endpoint belongs to; 0 for virtual ports. A real interface's
    /// input and output share one entity, which is how a destination finds its matching source.
    public let entity: MIDIEntityRef
}

public enum MIDIPorts {
    /// Ports that deliver MIDI to us (the interface's MIDI IN jacks).
    public static func sources() -> [MIDIPort] {
        stableList(count: MIDIGetNumberOfSources, endpoint: MIDIGetSource)
    }

    /// Ports we send MIDI to (the interface's MIDI OUT jacks).
    public static func destinations() -> [MIDIPort] {
        stableList(count: MIDIGetNumberOfDestinations, endpoint: MIDIGetDestination)
    }

    /// The source on the same device as `destination`, if there is one.
    public static func matchingSource(for destination: MIDIPort) -> MIDIPort? {
        guard destination.entity != 0 else { return nil }
        return sources().first { $0.entity == destination.entity }
    }

    /// Finds a saved port again after a restart or replug: by CoreMIDI unique ID first, then by
    /// name. Endpoint refs can change when a device is replugged, so don't keep them.
    public static func find(uniqueID: Int32?, name: String?, in ports: [MIDIPort]) -> MIDIPort? {
        if let uniqueID, let match = ports.first(where: { $0.uniqueID == uniqueID }) { return match }
        if let name { return ports.first { $0.name == name } }
        return nil
    }

    /// CoreMIDI lists endpoints by index, so a device appearing or disappearing while we read
    /// can shift or drop entries. Read again until the count is the same before and after.
    private static func stableList(count: () -> Int, endpoint: (Int) -> MIDIEndpointRef) -> [MIDIPort] {
        var ports: [MIDIPort] = []
        for _ in 0 ..< 5 {
            let before = count()
            ports = (0 ..< before).compactMap { index in
                let ref = endpoint(index)
                // A USB interface that was unplugged stays in CoreMIDI's list, marked offline. It is not
                // there to send to, so it is left out: a saved port then reads as missing.
                return ref == 0 || isOffline(ref) ? nil : describe(ref, index: index)
            }
            if count() == before, ports.count == before { break }
        }
        return ports
    }

    /// Whether CoreMIDI marks the endpoint, or the entity or device it belongs to, offline (`kMIDIPropertyOffline`:
    /// 1 when a known device is not connected). Any of the three being offline counts; an object that does not
    /// carry the property reads as online.
    static func isOffline(_ endpoint: MIDIEndpointRef) -> Bool {
        func offline(_ object: MIDIObjectRef) -> Bool {
            guard object != 0 else { return false }
            var value: Int32 = 0
            return MIDIObjectGetIntegerProperty(object, kMIDIPropertyOffline, &value) == noErr && value != 0
        }
        var entity = MIDIEntityRef()
        var device = MIDIDeviceRef()
        if MIDIEndpointGetEntity(endpoint, &entity) == noErr, entity != 0 { MIDIEntityGetDevice(entity, &device) }
        return offline(endpoint) || offline(entity) || offline(device)
    }

    private static func describe(_ endpoint: MIDIEndpointRef, index: Int) -> MIDIPort {
        var name: Unmanaged<CFString>?
        MIDIObjectGetStringProperty(endpoint, kMIDIPropertyDisplayName, &name)
        var uniqueID: Int32 = 0
        MIDIObjectGetIntegerProperty(endpoint, kMIDIPropertyUniqueID, &uniqueID)
        var entity = MIDIEntityRef()
        MIDIEndpointGetEntity(endpoint, &entity)
        return MIDIPort(index: index, name: (name?.takeRetainedValue() as String?) ?? "(unnamed)",
                        uniqueID: uniqueID, endpoint: endpoint, entity: entity)
    }
}
