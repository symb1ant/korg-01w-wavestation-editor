// SPDX-License-Identifier: GPL-3.0-or-later
#if DEBUG
import Foundation
import Korg01WProtocol
import MIDITransport

/// Which situation a preview model shows.
public enum PreviewScenario: Sendable, CaseIterable {
    /// Connected to a 01/W FD, everything read and in step with the synth.
    case connected
    /// Connected, with a few strips and an effect edited since the last read, so the markers differ.
    case unsentChanges
    /// No interface chosen. Strips show the defaults and nothing has been read.
    case disconnected
    /// Connected, and the last send was read back and matched.
    case sendVerified
    /// Connected, and the last send ended with an error.
    case sendFailed
    /// Connected, and the program names are being read from the synth.
    case readingProgramNames
    /// A saved setup is offered for restoring, as after a power cycle.
    case restoreOffer
    /// Tracks 1–6 are the same track in each sync state, as in the design's strip-states image:
    /// same as synth, not sent, sending, different, not read, and FX off with the track muted.
    case stripStates
}

extension SynthModel {
    /// A model filled with sample data for SwiftUI previews. It never opens CoreMIDI: the engine is
    /// not started, `start()` and the port actions do nothing, and its settings and setup library
    /// live in a scratch location, so a preview cannot touch the real synth, settings or saved setups.
    ///
    /// `effectTypes` swaps in two other effect types (with their starting parameters), to look at a
    /// type's controls. Only compiled into debug builds. Sample data is invented; it is not a capture.
    @MainActor
    public static func preview(_ scenario: PreviewScenario = .connected, effectTypes: (Int, Int)? = nil) -> SynthModel {
        let suite = "Korg01WEditor.preview"
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Korg01WEditorPreview", isDirectory: true)
        let model = SynthModel(defaults: UserDefaults(suiteName: suite) ?? .standard, library: SetupLibrary(folder: folder))

        let connected = scenario != .disconnected
        model.installPreviewConnection(
            status: connected ? .connected(DeviceInfo(modelName: "01/W FD", globalChannel: 1)) : .idle,
            mode: connected ? .sequencer : nil,
            outputs: [PortChoice(uniqueID: 1, name: "USB MIDI Interface"), PortChoice(uniqueID: 2, name: "Studio MIDI Out")],
            inputs: [PortChoice(uniqueID: 11, name: "USB MIDI Interface"), PortChoice(uniqueID: 12, name: "Studio MIDI In")],
            selectedOutput: connected ? PortSelection(uniqueID: 1, name: "USB MIDI Interface") : nil,
            selectedInput: connected ? PortSelection(uniqueID: 11, name: "USB MIDI Interface") : nil
        )

        model.programNames = sampleProgramNames
        model.songName = "Sample Song"
        if scenario != .disconnected { model.fillSampleSetup() }

        switch scenario {
        case .connected, .disconnected:
            break
        case .unsentChanges:
            model.tracks[0].setup.settings.level = 70
            model.tracks[1].setup.settings.program = 31
            model.tracks[2].setup.settings.transpose = 7
            model.effects.parameters2[7] = 3 // Quadrature Chorus EQ High +3 dB, as in effects.png
        case .sendVerified:
            model.writeStatus = .verified(Date())
            model.lastBackupURL = FileManager.default.temporaryDirectory // so the Show Backup button is offered
        case .sendFailed:
            model.writeStatus = .failed("The synth didn't confirm the setup. Make sure its own sequencer is stopped.")
        case .readingProgramNames:
            model.programNames = nil
            model.programReadStatus = .reading
            model.programReadProgress = 14_320
        case .restoreOffer:
            model.restoreOffer = model.savedSetups.first
        case .stripStates:
            model.applyStripStates()
        }
        if let (first, second) = effectTypes {
            model.effects.type1 = first
            model.effects.type2 = second
            model.effects.parameters1 = EffectParameterCatalog.defaultBytes(forType: first)
            model.effects.parameters2 = EffectParameterCatalog.defaultBytes(forType: second)
            model.storedEffects = model.effects
        }
        model.addSampleMonitorTraffic()
        return model
    }

    /// Sixteen tracks with varied programs, channels, levels, pans and statuses; two effects; and a
    /// few saved setups. The synth's stored copy matches, so every marker shows "in step".
    private func fillSampleSetup() {
        // (label, program, level, pan position, status)
        let sample: [(String, Int, Int, UInt8, TrackStatus)] = [
            ("Bass", 5, 110, 5, .both), ("Pad", 12, 90, 3, .both), ("Lead", 109, 100, 7, .both),
            ("Keys", 23, 95, 5, .both), ("Strings", 44, 85, 2, .both), ("Brass", 61, 100, 8, .both),
            ("Drums", 150, 120, 5, .both), ("Arp", 33, 80, 9, .int),
            ("Vox", 70, 90, 4, .off),
        ]
        for i in tracks.indices {
            let id = i + 1
            var setup = TrackSetup.defaults(track: id)
            if i < sample.count {
                let (label, program, level, pan, status) = sample[i]
                setup.label = label
                setup.settings.program = program
                setup.settings.level = level
                setup.settings.pan = StoredPan(rawValue: pan)
                setup.settings.status = status
            }
            if id == 3 { setup.settings.transpose = 12 }
            if id == 4 { setup.settings.detune = -7 }
            if id == 7 { setup.settings.muted = true }
            if id == 8 { setup.wetPanPosition = 9; setup.settings.pan = StoredPan(rawValue: 12) } // FX send off
            tracks[i].setup = setup
            tracks[i].stored = StoredTrack(setup.settings)
            tracks[i].pan = Track.livePan(forPosition: Int(setup.settings.pan.rawValue)) ?? 64
        }
        // The two effects of the design's effects.png: Hall 1 and Quadrature Chorus, balance 30, FX2 R off.
        effects = EffectSettings(
            type1: 1, type2: 21, balance: [30, 30, 30, 30], output3Pan: 0x65, output4Pan: 0x01, io: 0b0111,
            parameters1: [0x2F, 0, 0, 0, 50, 0, 0, 0], parameters2: [20, 20, 50, 49, 0x00, 0, 0, 0],
            modulationSource1: 0, modulationAmount1: 0, modulationSource2: 0, modulationAmount2: 0
        )
        storedEffects = effects

        // Saved at 20 Oct 18:42, 19 Oct 21:10 and 18 Oct 16:05 (2026, local time), as in the design's sidebar.
        func date(_ day: Int, _ hour: Int, _ minute: Int) -> Date {
            Calendar.current.date(from: DateComponents(year: 2026, month: 10, day: day, hour: hour, minute: minute)) ?? Date()
        }
        let saved = [("Studio Template", date(20, 18, 42)), ("Live Rig", date(19, 21, 10)), ("Film Cue", date(18, 16, 5))]
        let setups = saved.enumerated().map { index, entry in
            Setup(name: entry.0, songIndex: index, tracks: tracks.map(\.setup), effects: effects, templateDump: Data(), now: entry.1)
        }
        savedSetups = setups
        currentSetupID = setups[0].id
        currentSetupName = setups[0].name
        loadedSetup = setups[0]
    }

    /// Six copies of one track ("Lead", B09, pan R2, level 100) in the six states of the design's
    /// strip-states image. Uses the internal state sets that real edits and refreshes drive.
    private func applyStripStates() {
        var lead = TrackSetup.defaults(track: 1)
        lead.label = "Lead"
        lead.settings.program = 109
        lead.settings.level = 100
        lead.settings.pan = StoredPan(rawValue: 7)
        for i in 0 ..< 6 {
            var setup = lead
            setup.settings.channel = 3
            tracks[i].setup = setup
            tracks[i].stored = StoredTrack(setup.settings)
            tracks[i].pan = Track.livePan(forPosition: 7) ?? 64
        }
        tracks[1].setup.settings.level = 70                 // not sent: differs from what the synth holds
        tracks[2].pending.insert(.program)                  // sending
        tracks[3].setup.settings.program = 31               // different: the synth holds something else
        tracks[3].conflicts.insert(.program)
        tracks[4].stored = nil                              // not read yet
        tracks[4].setup.label = ""
        tracks[4].setup.settings.level = 127
        tracks[5].setup.settings.muted = true               // FX off and muted
        tracks[5].setup.settings.transpose = 12
        tracks[5].wetPanPosition = 7
        tracks[5].panPosition = Track.fxOffPosition
        tracks[5].stored = StoredTrack(tracks[5].setup.settings)
    }

    /// A short conversation, so the monitor has rows to show.
    private func addSampleMonitorTraffic() {
        let conversation: [([UInt8], MIDIMonitorEvent.Direction)] = [
            ([0xF0, 0x7E, 0x7F, 0x06, 0x01, 0xF7], .sent),
            ([0xF0, 0x7E, 0x00, 0x06, 0x02, 0x42, 0x2B, 0x00, 0x00, 0x00, 0x1F, 0x00, 0x01, 0x00, 0xF7], .received),
            ([0xF0, 0x42, 0x30, 0x2B, 0x12, 0xF7], .sent),
            ([0xF0, 0x42, 0x30, 0x2B, 0x42, 0x06, 0x00, 0x00, 0x00, 0xF7], .received),
            ([0xB0, 0x07, 100], .sent), ([0xB0, 0x0A, 38], .sent), ([0xC2, 0x09], .sent),
            ([0xF8], .received), ([0xF0, 0x42, 0x30, 0x2B, 0x23, 0xF7], .received),
        ]
        for (bytes, direction) in conversation { engine.monitor.record(bytes, direction: direction) }
    }

    private static let sampleProgramNames: [String] = {
        let base = ["Warm Pad", "Fat Bass", "Glass Keys", "Soft Strings", "Brass Section", "Analog Lead", "Choir", "Bell Tree",
                    "Slap Bass", "E.Piano", "Pizzicato", "Sync Lead", "Pipe Organ", "Nylon Guitar", "Harp", "Sweep Pad"]
        return (0 ..< 200).map { "\(base[$0 % base.count]) \($0 / base.count + 1)" }
    }()
}
#endif
