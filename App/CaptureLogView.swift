// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import SynthEngine

/// The Developer menu's capture window: what is running, and what each finished capture produced.
struct CaptureLogView: View {
    static let windowID = "captureLog"
    let runner: CaptureRunner

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let title = runner.runningTitle {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Running: \(title)").font(.headline)
                    Text(runner.step)
                    Text("\(runner.bytesReceived.formatted()) bytes arriving").monospacedDigit().foregroundStyle(.secondary)
                    ProgressView().controlSize(.small)
                }
                Divider()
            }
            if runner.log.isEmpty {
                Text("Nothing captured yet. Run the items in Developer ▸ Capture from 01/W, top to bottom.")
                    .foregroundStyle(.secondary)
            }
            List(runner.log) { entry in
                VStack(alignment: .leading, spacing: 2) {
                    Label(entry.title, systemImage: entry.succeeded ? "checkmark.circle.fill" : "xmark.octagon.fill")
                        .foregroundStyle(entry.succeeded ? Color.green : Color.red)
                    Text(entry.text).textSelection(.enabled)
                    if let file = entry.file {
                        Text(file.lastPathComponent).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }
                .padding(.vertical, 3)
            }
        }
        .padding()
        .frame(minWidth: 520, minHeight: 300)
    }
}
