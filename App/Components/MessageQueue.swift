// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import SynthEngine

/// What a message in the message line can ask the app to do. The view turns each into a model call.
enum MessageAction: Equatable {
    case choosePorts
    case restore, dismissRestore
    case readProgramNames, importProgramNames, dismissProgramNamesOffer
    case cancelProgramRead, dismissProgramRead
    case cancelWrite, dismissWrite, showBackup, showDetails
    case dismissRefresh
}

struct LineAction: Equatable, Identifiable {
    let action: MessageAction
    let title: String
    var isProminent = false
    var isEnabled = true
    /// Tooltip, or why it is disabled.
    var help: String?
    var id: MessageAction { action }
}

/// One thing the message line has to say.
struct LineMessage: Equatable, Identifiable {
    /// How important it is; the line shows the lowest `rawValue` first. A progress message sits above
    /// a prompt so its Stop Waiting button is never hidden behind an offer.
    enum Severity: Int, Comparable {
        case error, warning, progress, prompt, success, hint
        static func < (a: Severity, b: Severity) -> Bool { a.rawValue < b.rawValue }
    }

    let id: String
    let severity: Severity
    let text: String
    /// Longer text for the tooltip and the DETAILS popover (the differences of a mismatched write).
    var detail: String?
    /// 0…1 for a determinate progress bar; nil for none.
    var progress: Double?
    /// A second, smaller line under the text (bytes received so far).
    var subtext: String?
    var actions: [LineAction] = []

    /// A success message fades by itself after a few seconds; anything that needs attention stays.
    var fades: Bool { severity == .success }
}

/// The parts of the app's state the message line reads, gathered into a plain value so the choice
/// of message can be tested without a model or a window.
struct MessageSnapshot: Equatable {
    var isOnline = true
    var modeName: String?
    var modeIsSequencer = true
    var restoreOfferName: String?
    var canSendSetup = true
    var sendSetupDisabledReason: String?
    var shouldOfferProgramNames = false
    var programRead: DataReadStatus = .idle
    var programReadProgress = 0
    var write: WriteStatus = .idle
    var hasBackup = false
    var refresh: RefreshStatus = .idle
    var songIndex = 0
    var songName: String?

    /// How many bytes a program read is expected to bring.
    static let programDataSize = SynthModel.programDataSize
}

enum MessageQueue {
    /// Every message that applies, most important first (ties keep the order the old banners had).
    static func messages(for s: MessageSnapshot) -> [LineMessage] {
        var out: [LineMessage] = []

        // No "choose your interface" line: the connection module in the top bar stands out until an interface is chosen.
        if !s.isOnline {
            out.append(LineMessage(id: "offline", severity: .error,
                                   text: "The synth has stopped responding. Check the MIDI cables, and make sure its own sequencer isn't playing or recording. Values stay unknown until it responds."))
        }
        if let mode = s.modeName, !s.modeIsSequencer {
            // No button: the Mixer and Effects pages switch the synth to Sequencer mode by themselves when they are opened.
            out.append(LineMessage(id: "mode", severity: .warning, text: "The synth is in \(mode) mode, not Sequencer."))
        }
        if let name = s.restoreOfferName {
            out.append(LineMessage(id: "restore", severity: .prompt, text: "The synth looks freshly started. Restore “\(name)”?", actions: [
                LineAction(action: .restore, title: "Restore", isProminent: true, isEnabled: s.canSendSetup,
                           help: s.sendSetupDisabledReason ?? "Send this setup to the synth"),
                LineAction(action: .dismissRestore, title: "Not Now"),
            ]))
        }
        if s.shouldOfferProgramNames {
            out.append(LineMessage(id: "names-offer", severity: .prompt,
                                   text: "Show program names in the pickers? The synth takes about 13 seconds to send them.", actions: [
                LineAction(action: .readProgramNames, title: "Read From Synth", isProminent: true, help: "Ask the synth for its program names"),
                LineAction(action: .importProgramNames, title: "Import File…", help: "Use a program dump (.syx) you already have"),
                LineAction(action: .dismissProgramNamesOffer, title: "Not Now"),
            ]))
        }

        switch s.programRead {
        case .idle:
            break
        case .reading:
            let size = Double(MessageSnapshot.programDataSize)
            out.append(LineMessage(
                id: "program-read", severity: .progress,
                text: "Reading the synth's program data. This takes about 13 seconds, and nothing else can be sent until it finishes.",
                progress: min(Double(s.programReadProgress) / size, 1),
                subtext: s.programReadProgress == 0
                    ? "Waiting for the synth to start sending…"
                    : "Received \(s.programReadProgress.formatted()) of about \(MessageSnapshot.programDataSize.formatted()) bytes.",
                actions: [LineAction(action: .cancelProgramRead, title: "Stop Waiting", help: "Give up waiting. The synth may keep sending for a moment.")]))
        case .done:
            out.append(LineMessage(id: "program-read", severity: .success, text: "Program data read.",
                                   actions: [LineAction(action: .dismissProgramRead, title: "Dismiss")]))
        case let .failed(message):
            out.append(LineMessage(id: "program-read", severity: .error, text: message,
                                   actions: [LineAction(action: .dismissProgramRead, title: "Dismiss")]))
        }

        switch s.write {
        case .idle:
            break
        case .writing:
            out.append(LineMessage(id: "write", severity: .progress,
                                   text: "Sending the setup to the synth and checking it…",
                                   actions: [LineAction(action: .cancelWrite, title: "Stop Waiting", help: "Give up waiting for the synth")]))
        case .verified:
            var actions: [LineAction] = []
            if s.hasBackup {
                actions.append(LineAction(action: .showBackup, title: "Show Backup", help: "The synth's song as it was before this was sent"))
            }
            actions.append(LineAction(action: .dismissWrite, title: "Dismiss"))
            out.append(LineMessage(id: "write", severity: .success, text: "Setup sent and checked. The synth now matches.", actions: actions))
        case let .mismatch(names):
            let differences = "Differences: " + names.joined(separator: ", ") + "."
            out.append(LineMessage(id: "write", severity: .warning,
                                   text: "The setup was sent, but the synth doesn't match it. The strips now show what the synth holds.",
                                   detail: differences, actions: [
                LineAction(action: .showDetails, title: "Details", help: "Show which values differ"),
                LineAction(action: .dismissWrite, title: "Dismiss"),
            ]))
        case let .failed(message):
            out.append(LineMessage(id: "write", severity: .error, text: message,
                                   actions: [LineAction(action: .dismissWrite, title: "Dismiss")]))
        }

        if case let .failed(message) = s.refresh {
            out.append(LineMessage(id: "refresh", severity: .warning, text: message,
                                   actions: [LineAction(action: .dismissRefresh, title: "Dismiss")]))
        }
        if let name = s.songName, s.refresh == .done {
            out.append(LineMessage(id: "song", severity: .hint,
                                   text: "Showing song \(s.songIndex), “\(name)”. Select the same song on the synth."))
        }

        // A stable sort: equal severities keep the order they were added in.
        return out.enumerated().sorted { ($0.element.severity, $0.offset) < ($1.element.severity, $1.offset) }.map(\.element)
    }

    /// The message to show and how many more are waiting ("+N").
    static func visible(_ messages: [LineMessage]) -> (shown: LineMessage?, more: Int) {
        (messages.first, max(messages.count - 1, 0))
    }
}
