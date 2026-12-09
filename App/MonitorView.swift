// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import Korg01WProtocol
import SwiftUI
import SynthEngine

/// The MIDI monitor: what the app sends to the synth and what comes back, one plain-English line
/// each. Click a line to see its raw bytes. The log keeps the newest few thousand messages, so
/// opening the monitor shows what just happened.
struct MonitorView: View {
    let model: SynthModel
    let state: AppState

    @State private var filter = MonitorFilter()
    /// While paused, the rows as they were; nil while following live traffic.
    @State private var frozen: [MonitorEntry]?
    @State private var selection: Int?

    var body: some View {
        VStack(spacing: 0) {
            controls
            Divider()
            // Reads the log a few times a second, and only while the monitor is on screen.
            TimelineView(.periodic(from: .now, by: 0.2)) { _ in
                let entries = frozen ?? model.monitorEntries(filter: filter)
                VStack(spacing: 0) {
                    list(entries)
                    Divider()
                    detail(entries)
                }
            }
        }
        .background(.background)
        .onChange(of: filter) { _, _ in
            if frozen != nil { frozen = model.monitorEntries(filter: filter) }
        }
    }

    // MARK: Controls

    private var controls: some View {
        HStack(spacing: 10) {
            Text("MIDI Monitor").font(.headline)

            Button(frozen == nil ? "Pause" : "Resume") {
                frozen = frozen == nil ? model.monitorEntries(filter: filter) : nil
            }
            .help(frozen == nil ? "Stop the list from moving" : "Follow new messages again")

            Button("Clear") {
                model.clearMonitor()
                frozen = frozen == nil ? nil : []
                selection = nil
            }
            .help("Empty the list")

            Button("Copy") { copy() }
                .help("Copy the messages shown, with their bytes")

            Menu("Show") {
                Toggle("Notes", isOn: binding(for: .note))
                Toggle("Controllers", isOn: binding(for: .controller))
                Toggle("Program Changes", isOn: binding(for: .program))
                Toggle("Other Channel Messages", isOn: binding(for: .otherChannel))
                Toggle("System Exclusive", isOn: binding(for: .sysEx))
                Toggle("System Messages", isOn: binding(for: .system))
                Divider()
                Toggle("Hide Clock and Active Sensing", isOn: $filter.hideClockAndSensing)
            }
            .fixedSize()
            .help("Choose which messages to show")

            Spacer()

            Button {
                state.showMonitor = false
            } label: {
                Image(systemName: "xmark.circle.fill")
            }
            .buttonStyle(.plain)
            .help("Close the monitor")
            .accessibilityLabel("Close the monitor")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    private func binding(for category: MessageCategory) -> Binding<Bool> {
        Binding(get: { filter.categories.contains(category) }, set: { filter.set(category, shown: $0) })
    }

    private func copy() {
        let entries = frozen ?? model.monitorEntries(filter: filter)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(MonitorText.copyText(entries), forType: .string)
    }

    // MARK: List

    private func list(_ entries: [MonitorEntry]) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(entries) { entry in
                        row(entry)
                            .id(entry.id)
                    }
                }
                .padding(.vertical, 4)
            }
            .overlay {
                if entries.isEmpty {
                    Text(frozen == nil ? "No messages yet. They appear here as the app and the synth talk."
                         : "Nothing to show.")
                        .foregroundStyle(.secondary)
                }
            }
            .onChange(of: entries.last?.id) { _, newest in
                if frozen == nil, let newest { proxy.scrollTo(newest, anchor: .bottom) }
            }
        }
    }

    private func row(_ entry: MonitorEntry) -> some View {
        HStack(spacing: 10) {
            Text(entry.timeText).foregroundStyle(.secondary).monospacedDigit()
            Text(entry.direction == .sent ? "Sent" : "Received")
                .foregroundStyle(entry.direction == .sent ? Color.blue : Color.green)
                .frame(width: 62, alignment: .leading)
            Text(entry.summary).lineLimit(1)
            Spacer(minLength: 0)
        }
        .font(.caption)
        .padding(.horizontal, 12)
        .padding(.vertical, 2)
        .background(selection == entry.id ? Color.accentColor.opacity(0.25) : .clear)
        .contentShape(Rectangle())
        .onTapGesture { selection = entry.id }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(entry.timeText), \(entry.direction == .sent ? "sent" : "received"), \(entry.summary)")
    }

    // MARK: Detail

    private func detail(_ entries: [MonitorEntry]) -> some View {
        let chosen = entries.first { $0.id == selection }
        return HStack(spacing: 8) {
            if let chosen {
                Text("Bytes:").font(.caption).foregroundStyle(.secondary)
                Text(chosen.hexText)
                    .font(.system(.caption, design: .monospaced))
                    .lineLimit(2)
                    .textSelection(.enabled)
            } else {
                Text("\(entries.count) message\(entries.count == 1 ? "" : "s") shown. Click one to see its bytes.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(minHeight: 30)
    }
}

#if DEBUG
#Preview("MIDI monitor", traits: .fixedLayout(width: 900, height: 420)) {
    MonitorView(model: SynthModel.preview(), state: AppState(page: .mixer, showMonitor: true))
}
#endif
