// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import SwiftUI
import SynthEngine

extension LineMessage.Severity {
    /// The LED beside the message: the shape follows how serious it is.
    var ledStyle: LEDStyle {
        switch self {
        case .error: .conflict
        case .warning: .warning
        case .progress: .pending
        case .prompt: .live
        case .success: .synced
        case .hint: .unknown
        }
    }

    var textColor: Color {
        switch self {
        case .error: Theme.ledConflict
        case .warning: Theme.ledPending
        case .progress: Theme.textSoft
        case .prompt: Theme.text
        case .success: Theme.ledSynced
        case .hint: Theme.label
        }
    }
}

/// One recessed line that says the most important thing the app has to say: an LED whose shape
/// follows the severity, the message in upper-case mono, "+N" if more are waiting, and the
/// message's own buttons on the right. Replaces the stack of banners.
struct MessageLine: View {
    let messages: [LineMessage]
    let perform: (MessageAction) -> Void

    @State private var showDetails = false

    var body: some View {
        let (shown, more) = MessageQueue.visible(messages)
        HStack(spacing: 10) {
            if let shown {
                LED(style: shown.severity.ledStyle)
                VStack(alignment: .leading, spacing: 3) {
                    Text(shown.text)
                        .font(Theme.Fonts.mono(12, .medium))
                        .tracking(0.6)
                        .textCase(.uppercase)
                        .foregroundStyle(shown.severity.textColor)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    if let progress = shown.progress {
                        ProgressBar(fraction: progress)
                            .frame(height: 4)
                    }
                    if let sub = shown.subtext {
                        Text(sub).font(Theme.Fonts.mono(10, .regular)).foregroundStyle(Theme.label)
                    }
                }
                .help(shown.detail ?? shown.text)
                .accessibilityElement(children: .combine)
                Spacer(minLength: 8)
                if more > 0 {
                    Text("+\(more)")
                        .font(Theme.Fonts.mono(11, .semibold))
                        .foregroundStyle(Theme.label)
                        .help("\(more) more message\(more == 1 ? "" : "s") waiting")
                        .accessibilityLabel("\(more) more messages waiting")
                }
                ForEach(shown.actions) { action in
                    Button(action.title) {
                        if action.action == .showDetails { showDetails = true } else { perform(action.action) }
                    }
                    .buttonStyle(LitButtonStyle(isOn: action.isProminent, height: 24, fontSize: 11, secondary: true))
                    .fixedSize()
                    .disabled(!action.isEnabled)
                    .help(action.help ?? "")
                    .popover(isPresented: Binding(get: { showDetails && action.action == .showDetails }, set: { showDetails = $0 })) {
                        Text(shown.detail ?? "")
                            .font(Theme.Fonts.mono(11, .regular))
                            .textSelection(.enabled)
                            .padding(12)
                            .frame(maxWidth: 420)
                    }
                }
            } else {
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
        .background(Theme.recessDeep, in: RoundedRectangle(cornerRadius: Theme.Radius.button))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.button).stroke(Color.black, lineWidth: 1))
        .insetShadow(cornerRadius: Theme.Radius.button)
    }
}

/// A thin determinate bar in the accent colour.
private struct ProgressBar: View {
    let fraction: Double

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.slot)
                Capsule().fill(Theme.accent).frame(width: geometry.size.width * min(max(fraction, 0), 1))
            }
        }
        .accessibilityHidden(true)
    }
}

/// The message line wired to the app: reads the model, picks the messages, performs their actions
/// and fades success messages after eight seconds.
struct MessageLineHost: View {
    let model: SynthModel
    let state: AppState

    var body: some View {
        // The sound pages say nothing about the song: no "switch to Sequencer", restore offer, send results or name offers.
        let snapshot = state.page.isSoundPage
            ? MessageSnapshot(isOnline: model.isOnline)
            : MessageSnapshot(model: model)
        let messages = MessageQueue.messages(for: snapshot)
        Group {
            // With nothing to say the line is not there at all, and the page rises into its place.
            if !messages.isEmpty {
                MessageLine(messages: messages, perform: perform)
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
            }
        }
            .task(id: model.programReadStatus) {
                guard case .done = model.programReadStatus else { return }
                try? await Task.sleep(for: .seconds(8))
                if !Task.isCancelled { model.dismissProgramReadStatus() }
            }
            .task(id: model.writeStatus) {
                // A success message fades by itself; anything that needs attention stays.
                switch model.writeStatus {
                case .verified: break
                default: return
                }
                try? await Task.sleep(for: .seconds(8))
                if !Task.isCancelled { model.dismissWriteStatus() }
            }
    }

    private func perform(_ action: MessageAction) {
        switch action {
        case .choosePorts: state.showMIDISetup = true
        case .restore: Task { await model.restoreOffered() }
        case .dismissRestore: model.dismissRestoreOffer()
        case .readProgramNames: Task { _ = await model.readProgramNames() }
        case .importProgramNames:
            if let data = FilePanels.openSyx() { model.importProgramNamesFile(data) }
        case .dismissProgramNamesOffer: model.dismissProgramNamesOffer()
        case .cancelProgramRead: Task { await model.cancelProgramRead() }
        case .dismissProgramRead: model.dismissProgramReadStatus()
        case .cancelWrite: Task { await model.cancelWrite() }
        case .dismissWrite: model.dismissWriteStatus()
        case .showBackup:
            if let url = model.lastBackupURL { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        case .showDetails: break // handled by the line itself (a popover)
        case .dismissRefresh: model.dismissRefreshStatus()
        }
    }
}

extension MessageSnapshot {
    @MainActor
    init(model: SynthModel) {
        self.init(
            isOnline: model.isOnline,
            modeName: model.modeName,
            modeIsSequencer: model.modeIsSequencer || model.modeIsChangedByApp,
            restoreOfferName: model.restoreOffer?.name,
            canSendSetup: model.canSendSetup,
            sendSetupDisabledReason: model.sendSetupDisabledReason,
            shouldOfferProgramNames: model.shouldOfferProgramNames,
            programRead: model.programReadStatus,
            programReadProgress: model.programReadProgress,
            write: model.writeStatus,
            hasBackup: model.lastBackupURL != nil,
            refresh: model.refreshStatus,
            songIndex: model.songIndex,
            songName: model.songName
        )
    }
}

#if DEBUG
#Preview("Message line: send verified (mixer.png)", traits: .fixedLayout(width: 1208, height: 70)) {
    MessageLineHost(model: SynthModel.preview(.sendVerified), state: AppState(page: .mixer)).background(Theme.window)
}

#Preview("Message line: send failed", traits: .fixedLayout(width: 1208, height: 70)) {
    MessageLineHost(model: SynthModel.preview(.sendFailed), state: AppState(page: .mixer)).background(Theme.window)
}

#Preview("Message line: choose an interface", traits: .fixedLayout(width: 1208, height: 70)) {
    MessageLineHost(model: SynthModel.preview(.disconnected), state: AppState(page: .mixer)).background(Theme.window)
}

#Preview("Message line: reading program names", traits: .fixedLayout(width: 1208, height: 90)) {
    MessageLineHost(model: SynthModel.preview(.readingProgramNames), state: AppState(page: .mixer)).background(Theme.window)
}

#Preview("Message line: restore offer", traits: .fixedLayout(width: 1208, height: 70)) {
    MessageLineHost(model: SynthModel.preview(.restoreOffer), state: AppState(page: .mixer)).background(Theme.window)
}

#Preview("Message line: nothing to say (no line)", traits: .fixedLayout(width: 1208, height: 40)) {
    MessageLineHost(model: SynthModel.preview(), state: AppState(page: .mixer)).background(Theme.window)
}
#endif
