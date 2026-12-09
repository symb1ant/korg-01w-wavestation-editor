// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import SynthEngine

/// How fast messages leave the app, and an echo test for the whole round trip. Opened from the
/// Debug menu.
struct TimingView: View {
    let model: SynthModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Timing").font(.headline)

            Text(sendText).font(.callout).textSelection(.enabled)

            Divider()

            Text("MIDI Echo Test").font(.subheadline.bold())
            Text("Sends a series of messages and times how long each takes to come back. It needs the synth's MIDI THRU socket connected to a MIDI input.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("Run Test") { Task { await model.runLatencyProbe() } }
                    .disabled(!model.isConnected || model.isProbing)
                if model.isProbing { ProgressView().controlSize(.small) }
            }
            if let probe = model.probeResult { Text(probeText(probe)).font(.callout).textSelection(.enabled) }

            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 480)
    }

    private var sendText: String {
        let s = model.stats
        let counts = "Messages sent: \(s.immediate) straight away, \(s.delayed) delayed, \(s.coalesced) merged into newer values, \(s.dropped) discarded because nothing was connected."
        guard s.sampleCount > 0 else { return counts + "\nNo timing yet." }
        return counts + String(format: "\nDelay from your action to MIDI (last %d): average %.2f ms, 99%% under %.2f ms, slowest %.2f ms.",
                               s.sampleCount, s.averageMicros / 1000, s.p99Micros / 1000, s.maxMicros / 1000)
    }

    private func probeText(_ r: ProbeResult) -> String {
        guard r.samples > 0 else { return "No echoes came back (\(r.lost) lost). Is MIDI THRU connected to a MIDI input?" }
        return String(format: "Round trip (%d samples, %d lost): fastest %.2f ms, average %.2f ms, 99%% under %.2f ms, slowest %.2f ms.",
                      r.samples, r.lost, r.minMillis, r.averageMillis, r.p99Millis, r.maxMillis)
    }
}

#if DEBUG
#Preview("Timing") {
    TimingView(model: SynthModel.preview())
}
#endif
