// SPDX-License-Identifier: GPL-3.0-or-later
import Testing
@testable import MIDITransport

struct MIDITransportTests {
    @Test func coreMIDILinks() {
        #expect(MIDITransport.sourceCount >= 0)
    }
}
