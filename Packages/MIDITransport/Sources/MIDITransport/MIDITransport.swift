// SPDX-License-Identifier: GPL-3.0-or-later
import CoreMIDI

/// CoreMIDI access for the editor: port discovery, send/receive and hot-plug.
public enum MIDITransport {
    /// True when CoreMIDI is reachable. Placeholder so the package builds and links the framework.
    public static var sourceCount: Int { MIDIGetNumberOfSources() }
}
