// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import SynthEngine
import WavestationProtocol

// The Wavestation tab's counterparts of the 01/W's top-bar and page pieces, built to look the same (see
// the design's Wavestation SR tab): the Multiset display, Refresh, Send Setup, the page row and the message line.

// MARK: - Multiset display

/// The Multiset display's four pieces of text, in the LCD's upper case: the twin of `SongDisplayText`.
struct MultisetDisplayText: Equatable {
    var multisetLine: String
    var nameLine: String
    var modeLine: String
    var setupLine: String

    static func make(number: Int?, name: String?, mode: WavestationMode?, setupName: String, isSaved: Bool, isModified: Bool) -> MultisetDisplayText {
        let setup = !isSaved ? "\(setupName) · not saved" : (isModified ? "\(setupName) · edited" : setupName)
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{A0}")))
        return MultisetDisplayText(
            multisetLine: "MULTISET \(number.map(String.init) ?? "—")",
            nameLine: (trimmed.flatMap { $0.isEmpty ? nil : $0 } ?? "—").uppercased(),
            modeLine: mode.map { WavestationPage.modeName($0) } ?? "MODE UNKNOWN",
            setupLine: setup.uppercased())
    }
}

/// ◀ an LCD with the Multiset's number and name, the mode and the setup, ▶. The arrows select the neighbouring Multiset on the
/// SR and read it (asking first if the strips hold changes that are not on the SR); clicking the LCD lists the 32 Multisets.
struct MultisetDisplay: View {
    let link: WavestationLink
    let state: AppState
    var minimumWidth: CGFloat = 300

    var body: some View {
        let text = MultisetDisplayText.make(
            number: link.multisetNumber, name: link.multisetName, mode: link.mode,
            setupName: link.currentSetupID == nil ? "Untitled setup" : link.currentSetupName,
            isSaved: link.currentSetupID != nil, isModified: link.setupIsModified)
        HStack(spacing: 10) {
            arrow(direction: -1)
            Menu {
                if link.multisetNames.count == 32 {
                    Picker("Multiset", selection: Binding(get: { link.multisetNumber ?? -1 }, set: { choose($0) })) {
                        ForEach(0 ..< 32, id: \.self) { number in
                            Text(link.multisetNames[number].isEmpty ? "Multiset \(number)" : "\(number)  \(link.multisetNames[number])").tag(number)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } else {
                    Text("Choose Refresh to read the Multisets.")
                }
            } label: {
                LCDDisplay(padding: EdgeInsets(top: 5, leading: 14, bottom: 5, trailing: 14), spacing: 1) {
                    HStack(spacing: 16) {
                        LCDText(text.multisetLine, size: 15, weight: .semibold, tracking: 1)
                        Spacer(minLength: 0)
                        LCDText(text.nameLine, size: 15, weight: .semibold, tracking: 1)
                    }
                    HStack(spacing: 16) {
                        LCDText(text.modeLine, size: 11, dim: true, tracking: 0.8)
                        Spacer(minLength: 0)
                        LCDText(text.setupLine, size: 11, dim: true, tracking: 0.8)
                    }
                }
                .frame(minWidth: minimumWidth)
                .fixedSize(horizontal: true, vertical: false) // grows with its text, never below `minimumWidth`
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .help("Multiset to show. Choosing one selects it on the SR.")
            .accessibilityLabel("\(text.multisetLine), \(text.nameLine), \(text.modeLine), setup \(link.currentSetupName)")
            arrow(direction: 1)
        }
        .fixedSize()
        .padding(4)
        .background(Theme.recessDeep, in: RoundedRectangle(cornerRadius: 5))
        .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.black, lineWidth: 1))
    }

    private var canSelect: Bool { link.isConnected && link.multisetNumber != nil && !link.isInPerformanceMode && link.refreshDisabledReason == nil }

    private func arrow(direction: Int) -> some View {
        let target = (link.multisetNumber ?? 0) + direction
        return ArrowKey(pointsRight: direction > 0, size: CGSize(width: 26, height: 38), isEnabled: canSelect && (0 ... 31).contains(target),
                        label: direction < 0 ? "Previous Multiset" : "Next Multiset") { choose(target) }
    }

    private func choose(_ number: Int) {
        guard number != link.multisetNumber, (0 ... 31).contains(number), canSelect else { return }
        if link.hasUnsentChanges { state.pendingDiscard = .multiset(number) } else { Task { await link.selectMultiset(number) } }
    }
}

// MARK: - Refresh and Send Setup

/// REFRESH for the SR: the 01/W's button, reading the Multiset. Asks first if that would discard unsent changes.
struct WavestationRefreshButton: View {
    let link: WavestationLink
    let state: AppState
    var showsTitle = true

    var body: some View {
        let reason = link.refreshDisabledReason
        Button {
            if link.hasUnsentChanges { state.pendingDiscard = .wavestationRefresh } else { Task { await link.refresh() } }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "arrow.clockwise").font(.system(size: 12, weight: .semibold))
                if showsTitle { Text("Refresh") }
            }
            .font(Theme.Fonts.condensed(13, .bold))
            .tracking(1.2)
            .textCase(.uppercase)
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 12)
            .frame(height: 38)
            .background(Theme.control, in: RoundedRectangle(cornerRadius: Theme.Radius.toolbar))
            .overlay(alignment: .top) { Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1).padding(.horizontal, 1) }
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.toolbar).stroke(Color.black, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .disabled(reason != nil)
        .opacity(reason != nil ? 0.45 : 1)
        .help(reason ?? "Read the Multiset the SR holds")
        .accessibilityLabel("Refresh: read the Multiset from the SR")
    }
}

/// SEND SETUP for the SR, lit in the accent, the same button as the 01/W's.
struct WavestationSendSetupButton: View {
    let link: WavestationLink

    var body: some View {
        let reason = link.sendSetupDisabledReason
        let enabled = reason == nil
        Button {
            Task { await link.sendSetup() }
        } label: {
            Text("Send Setup")
                .font(Theme.Fonts.condensed(14, .bold))
                .tracking(1.4)
                .textCase(.uppercase)
                .foregroundStyle(Theme.onLit)
                .padding(.horizontal, 16)
                .frame(height: 38)
                .background(Theme.accent, in: RoundedRectangle(cornerRadius: 4))
                .overlay(alignment: .top) { Rectangle().fill(Color.white.opacity(0.4)).frame(height: 1).padding(.horizontal, 1) }
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.black, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .fixedSize()
        .shadow(color: Theme.accent.opacity(enabled ? 0.35 : 0), radius: 6)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.45)
        .help(reason ?? "Write the strips into the Multiset the SR is on and check it. A backup of the SR's Multisets is saved first.")
        .accessibilityLabel("Send Setup: write the strips to the SR and check it")
    }
}

// MARK: - Page row

/// The row of page tabs across the top of the window, above the sidebar, laid out exactly like the 01/W's (`PageRow`): a captioned
/// group with the two pages, MULTI and LIBRARY, and on the right the light legend (Multi) or a note (Library). The SR has no Sounds pages.
struct WavestationPageRow: View {
    @Bindable var state: AppState

    var body: some View {
        HStack(alignment: .bottom, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Mode").engraved(9, tracking: 1.4).padding(.leading, 4)
                HStack(spacing: 0) {
                    ForEach(WavestationTab.allCases) { tab($0) }
                }
                .padding(3)
                .background(Theme.recessDeep, in: RoundedRectangle(cornerRadius: Theme.Radius.toolbar))
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.toolbar).stroke(Color.black, lineWidth: 1))
            }
            Spacer(minLength: 12)
            switch state.wavestationTab {
            case .multi:
                ViewThatFits(in: .horizontal) {
                    LEDLegend()
                    LEDLegend(compact: true)
                    Color.clear.frame(width: 0, height: 0)
                }
            case .library:
                ViewThatFits(in: .horizontal) {
                    ForEach(["Restores are backed up first", "Backed up first"], id: \.self) { text in
                        HStack(spacing: 8) {
                            LED(.live)
                            Text(text).engraved(12, tracking: 1).lineLimit(1).fixedSize()
                        }
                    }
                    Color.clear.frame(width: 0, height: 0)
                }
                .padding(.bottom, 6)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private func tab(_ candidate: WavestationTab) -> some View {
        let selected = candidate == state.wavestationTab
        return Button {
            state.wavestationTab = candidate
        } label: {
            Text(candidate.rawValue)
                .font(Theme.Fonts.condensed(13, .bold))
                .tracking(1.4)
                .textCase(.uppercase)
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(selected ? Color(hex: 0xF2F3F5) : Theme.label)
                .padding(.horizontal, 14)
                .frame(height: 28)
                .background(selected ? Theme.panelEdgeTop : Color.clear, in: RoundedRectangle(cornerRadius: Theme.Radius.button))
                .overlay(alignment: .top) {
                    if selected { Rectangle().fill(Color.white.opacity(0.1)).frame(height: 1).padding(.horizontal, 1) }
                }
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.button).stroke(selected ? Color.black : Color.clear, lineWidth: 1))
                .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.button))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(candidate.rawValue) page")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

// MARK: - Message line

/// The parts of the SR's state the message line reads, as a plain value so the choice of message can be tested.
struct WavestationMessageSnapshot: Equatable {
    var status: WavestationStatus = .connected(channel: 1)
    var mode: WavestationMode?
    var refresh: WavestationRefreshStatus = .done
    var write: WavestationWriteStatus = .idle
}

enum WavestationMessageQueue {
    /// Every message that applies, most important first (the same `LineMessage` the 01/W's line uses).
    static func messages(for s: WavestationMessageSnapshot) -> [LineMessage] {
        var out: [LineMessage] = []
        let choose = [LineAction(action: .choosePorts, title: "MIDI Setup…", isProminent: true)]
        switch s.status {
        case .disabled, .connecting:
            break
        case .idle:
            out.append(LineMessage(id: "interface", severity: .prompt, text: "Choose your MIDI interface to get started.",
                                   actions: [LineAction(action: .choosePorts, title: "Choose…", isProminent: true)]))
        case let .portMissing(name):
            out.append(LineMessage(id: "port", severity: .error, text: "The MIDI port “\(name)” is missing. Plug it in, or choose another.", actions: choose))
        case let .failed(message):
            out.append(LineMessage(id: "failed", severity: .error, text: "MIDI error: \(message)", actions: choose))
        case let .noReply(channel):
            let where_ = channel.map { "on global channel \($0)" } ?? "on any channel"
            out.append(LineMessage(id: "offline", severity: .error,
                                   text: "The Wavestation SR isn't answering \(where_). Check the cables, that it is switched on and its global channel, then choose Refresh. Values stay as they were until it responds.",
                                   actions: choose))
        case .connected:
            if s.mode == .performance {
                out.append(LineMessage(id: "mode", severity: .warning,
                                       text: "The SR is in Performance mode, not Multi. The strips are off until it is switched to Multi mode."))
            }
        }

        switch s.refresh {
        case .refreshing:
            out.append(LineMessage(id: "refresh", severity: .progress, text: "Reading the SR's Multiset…"))
        case let .failed(message):
            out.append(LineMessage(id: "refresh", severity: .error, text: message, actions: [LineAction(action: .dismissRefresh, title: "Dismiss")]))
        case .idle:
            if case .connected = s.status {
                out.append(LineMessage(id: "not-read", severity: .hint, text: "Choose Refresh to read the SR's Multiset."))
            }
        case .done:
            break
        }

        switch s.write {
        case .idle:
            break
        case .sending:
            out.append(LineMessage(id: "write", severity: .progress, text: "Sending the setup to the SR and checking it…"))
        case let .done(message):
            out.append(LineMessage(id: "write", severity: .success, text: message, actions: [LineAction(action: .dismissWrite, title: "Dismiss")]))
        case let .unchecked(message):
            out.append(LineMessage(id: "write", severity: .warning, text: message, actions: [LineAction(action: .dismissWrite, title: "Dismiss")]))
        case let .failed(message):
            out.append(LineMessage(id: "write", severity: .error, text: message, actions: [LineAction(action: .dismissWrite, title: "Dismiss")]))
        }
        return out.sorted { $0.severity < $1.severity }
    }
}

/// The message line wired to the SR: reads the link, performs the actions and fades a success after eight seconds.
struct WavestationMessageLineHost: View {
    let link: WavestationLink
    let state: AppState

    var body: some View {
        let messages = WavestationMessageQueue.messages(for: WavestationMessageSnapshot(
            status: link.status, mode: link.mode, refresh: link.refreshStatus, write: link.writeStatus))
        Group {
            if !messages.isEmpty {
                MessageLine(messages: messages, perform: perform)
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
            }
        }
        .task(id: link.writeStatus) {
            guard case .done = link.writeStatus else { return }
            try? await Task.sleep(for: .seconds(8))
            if !Task.isCancelled { link.dismissWriteStatus() }
        }
    }

    private func perform(_ action: MessageAction) {
        switch action {
        case .choosePorts: state.showMIDISetup = true
        case .dismissWrite: link.dismissWriteStatus()
        case .dismissRefresh: link.dismissRefreshStatus()
        default: break
        }
    }
}
