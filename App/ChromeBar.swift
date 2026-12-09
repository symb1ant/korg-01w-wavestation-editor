// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import SwiftUI
import SynthEngine

// MARK: - What the bar says (pure, tested)

/// The connection module's text and light, worked out from the connection status.
struct ConnectionDisplay: Equatable {
    var led: LEDStyle
    var title: String
    var subtitle: String
    /// For VoiceOver and the tooltip: the whole status in one sentence.
    var spoken: String
    /// No interface has been chosen yet: the bar draws the module as the thing to click.
    var needsSetup = false

    /// The light colours: green connected, orange trying or not answering, red broken, grey nothing chosen.
    static func make(status: ConnectionStatus, interfaceName: String?, selectedPorts: Bool = true) -> ConnectionDisplay {
        let interface = (interfaceName ?? "").uppercased()
        switch status {
        case let .connected(info):
            let channel = info.globalChannel.map { "GLOBAL CH \($0)" }
            let subtitle = [interface.isEmpty ? nil : interface, channel].compactMap { $0 }.joined(separator: " · ")
            return ConnectionDisplay(
                led: LEDStyle(shape: .circle, color: Theme.ledSynced, glows: true), title: info.modelName,
                subtitle: subtitle, spoken: "\(info.modelName)\(info.globalChannel.map { " · Global Channel \($0)" } ?? "")")
        case .idle:
            return ConnectionDisplay(led: .unknown, title: "Choose MIDI interface", subtitle: "Click to set up MIDI",
                                     spoken: "No interface chosen. Open MIDI Setup", needsSetup: true)
        case .connecting:
            return ConnectionDisplay(led: orange, title: "Connecting…", subtitle: interface, spoken: "Connecting…")
        case .noReply:
            return ConnectionDisplay(led: orange, title: "Synth not responding", subtitle: interface, spoken: "Synth not responding")
        case let .unexpectedDevice(what):
            return ConnectionDisplay(led: orange, title: "Unexpected device", subtitle: what.uppercased(), spoken: "Unexpected device: \(what)")
        case let .portMissing(name):
            return ConnectionDisplay(led: red, title: "MIDI port missing", subtitle: name.uppercased(), spoken: "MIDI port missing: \(name)")
        case let .failed(message):
            return ConnectionDisplay(led: red, title: "MIDI error", subtitle: message.uppercased(), spoken: "MIDI error: \(message)")
        }
    }

    /// The same for the Wavestation SR. The "no reply" text names the channel it asked on, so a wrong
    /// fixed channel is easy to spot.
    static func make(wavestation status: WavestationStatus, interfaceName: String?) -> ConnectionDisplay {
        let interface = (interfaceName ?? "").uppercased()
        switch status {
        case .disabled:
            return ConnectionDisplay(led: .unknown, title: "Wavestation SR off", subtitle: "Switch it on in MIDI Setup",
                                     spoken: "Wavestation SR is switched off")
        case .idle:
            return ConnectionDisplay(led: .unknown, title: "Choose MIDI interface", subtitle: "Click to set up the SR's MIDI",
                                     spoken: "No interface chosen for the Wavestation SR. Open MIDI Setup", needsSetup: true)
        case .connecting:
            return ConnectionDisplay(led: orange, title: "Connecting…", subtitle: interface, spoken: "Connecting to the Wavestation SR…")
        case let .connected(channel):
            let subtitle = [interface.isEmpty ? nil : interface, "GLOBAL CH \(channel)"].compactMap { $0 }.joined(separator: " · ")
            return ConnectionDisplay(led: LEDStyle(shape: .circle, color: Theme.ledSynced, glows: true), title: "Wavestation SR",
                                     subtitle: subtitle, spoken: "Wavestation SR · Global Channel \(channel)")
        case let .noReply(channel):
            let title = channel.map { "No reply on global channel \($0)" } ?? "No reply on any channel"
            return ConnectionDisplay(led: orange, title: title, subtitle: interface, spoken: title)
        case let .portMissing(name):
            return ConnectionDisplay(led: red, title: "MIDI port missing", subtitle: name.uppercased(), spoken: "MIDI port missing: \(name)")
        case let .failed(message):
            return ConnectionDisplay(led: red, title: "MIDI error", subtitle: message.uppercased(), spoken: "MIDI error: \(message)")
        }
    }

    private static let orange = LEDStyle(shape: .circle, color: Theme.ledPending, glows: true)
    private static let red = LEDStyle(shape: .circle, color: Theme.ledConflict, glows: true)
}

/// The song display's four pieces of text, in the LCD's upper case.
struct SongDisplayText: Equatable {
    var songLine: String
    var nameLine: String
    var modeLine: String
    var setupLine: String

    static func make(songIndex: Int, songName: String?, modeName: String?, setupName: String, isSaved: Bool, isModified: Bool) -> SongDisplayText {
        let setup = !isSaved ? "\(setupName) · not saved" : (isModified ? "\(setupName) · edited" : setupName)
        return SongDisplayText(
            songLine: "SONG \(songIndex)",
            nameLine: (songName ?? "—").uppercased(),
            modeLine: modeName.map { "\($0) mode".uppercased() } ?? "MODE UNKNOWN",
            setupLine: setup.uppercased())
    }
}

// MARK: - Pieces

/// The connection module: a light, the synth's model, and the interface and Global Channel. Clicking
/// it opens MIDI Setup.
struct ConnectionModule: View {
    let display: ConnectionDisplay
    var showsDetail = true
    /// Just the light, for a narrow window: the name is in the tooltip and the spoken label.
    var lightOnly = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                LED(style: display.led).scaleEffect(1.1)
                if !lightOnly {
                VStack(alignment: .leading, spacing: 1) {
                    Text(display.title)
                        .font(Theme.Fonts.condensed(14, .bold))
                        .tracking(0.5)
                        .foregroundStyle(display.needsSetup ? Theme.accent : Theme.text)
                    if showsDetail, !display.subtitle.isEmpty {
                        Text(display.subtitle)
                            .font(Theme.Fonts.condensed(11, .medium))
                            .tracking(0.8)
                            .foregroundStyle(Theme.label)
                    }
                }
                .lineLimit(1)
                }
            }
            .padding(.horizontal, lightOnly ? 10 : 12)
            .padding(.vertical, lightOnly ? 9 : 6)
            .background(Color(hex: 0x222529), in: RoundedRectangle(cornerRadius: Theme.Radius.toolbar))
            .overlay(alignment: .top) { Rectangle().fill(Color.white.opacity(0.06)).frame(height: 1).padding(.horizontal, 1) }
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.toolbar).stroke(display.needsSetup ? Theme.accent : Color.black,
                                                                                lineWidth: display.needsSetup ? 1.5 : 1))
            .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.toolbar))
        }
        .buttonStyle(.plain)
        .help(lightOnly ? "\(display.title). \(display.subtitle)\nOpen MIDI Setup" : "Open MIDI Setup")
        .accessibilityLabel("MIDI interface: \(display.spoken). Open MIDI Setup")
    }
}

/// Two lit buttons that flip the window between the synths, each with its own connection light so
/// the other synth's state is visible without switching. Only shown when both synths are switched on.
struct SynthSwitcher: View {
    let model: SynthModel
    let link: WavestationLink
    @Bindable var state: AppState
    var compact = false

    var body: some View {
        HStack(spacing: 0) {
            ForEach(SynthKind.allCases) { kind in
                let selected = kind == state.shownSynth(wavestationEnabled: link.isEnabled)
                let led = led(for: kind)
                Button {
                    state.activeSynth = kind
                } label: {
                    HStack(spacing: 7) {
                        LED(style: led)
                        Text(title(for: kind))
                            .font(Theme.Fonts.condensed(12, .bold))
                            .tracking(1.2)
                            .textCase(.uppercase)
                            .foregroundStyle(selected ? Color(hex: 0xF2F3F5) : Theme.label)
                    }
                    .padding(.horizontal, compact ? 8 : 12)
                    .frame(height: 28)
                    .background(selected ? Theme.panelEdgeTop : Color.clear, in: RoundedRectangle(cornerRadius: Theme.Radius.button))
                    .overlay(alignment: .top) {
                        if selected { Rectangle().fill(Color.white.opacity(0.1)).frame(height: 1).padding(.horizontal, 1) }
                    }
                    .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.button))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(kind.displayName): \(spoken(for: kind))")
                .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
                .help("Show the \(kind.displayName) (\(AppShortcut.shortcut(for: kind).display))")
            }
        }
        .padding(3)
        .background(Theme.recessDeep, in: RoundedRectangle(cornerRadius: Theme.Radius.toolbar))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.toolbar).stroke(Color.black, lineWidth: 1))
        .fixedSize()
    }

    private func title(for kind: SynthKind) -> String {
        switch kind {
        case .korg01WFD: compact ? "01/W" : "01/W FD"
        case .wavestationSR: compact ? "SR" : "Wavestation SR"
        }
    }

    private func display(for kind: SynthKind) -> ConnectionDisplay {
        switch kind {
        case .korg01WFD: ConnectionDisplay.make(status: model.status, interfaceName: model.selectedOutput?.name)
        case .wavestationSR: ConnectionDisplay.make(wavestation: link.status, interfaceName: link.profile.output?.name)
        }
    }

    private func led(for kind: SynthKind) -> LEDStyle { display(for: kind).led }
    private func spoken(for kind: SynthKind) -> String { display(for: kind).spoken }
}

/// The song display: ◀ an LCD with the song, its name, the mode and the setup, ▶. The arrows change
/// the song with the same check for unsent changes as before; clicking the LCD lists the ten songs.
/// The centre of the bar on the sound pages, in place of the song: what the synth is doing, not which song it has.
struct SoundsDisplay: View {
    let model: SynthModel
    var minimumWidth: CGFloat = 300

    var body: some View {
        let editing = model.programEditor.isOpen ? "Program" : (model.combinationEditor.isOpen ? "Combination" : nil)
        LCDDisplay(padding: EdgeInsets(top: 5, leading: 14, bottom: 5, trailing: 14), spacing: 1) {
            HStack(spacing: 16) {
                LCDText("SOUNDS", size: 15, weight: .semibold, tracking: 1)
                Spacer(minLength: 0)
                LCDText(editing.map { "EDITING A \($0.uppercased())" } ?? "PROGRAMS & COMBINATIONS", size: 15, weight: .semibold, tracking: 1)
            }
            HStack(spacing: 16) {
                LCDText(model.modeName.map { "\($0) mode".uppercased() } ?? "MODE UNKNOWN", size: 11, dim: true, tracking: 0.8)
                Spacer(minLength: 0)
                LCDText("NOT PART OF THE SONG SETUP", size: 11, dim: true, tracking: 0.8)
            }
        }
        .frame(minWidth: minimumWidth)
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Sounds: \(model.modeName ?? "mode unknown") mode")
    }
}

struct SongDisplay: View {
    let model: SynthModel
    let state: AppState
    var minimumWidth: CGFloat = 300

    var body: some View {
        let text = SongDisplayText.make(
            songIndex: model.songIndex, songName: model.songName, modeName: model.modeName,
            setupName: model.currentSetupName, isSaved: model.currentSetupID != nil, isModified: model.setupIsModified)
        HStack(spacing: 10) {
            arrow(direction: -1)
            Menu {
                Picker("Song", selection: Binding(get: { model.songIndex }, set: { choose($0) })) {
                    ForEach(0 ..< 10, id: \.self) { Text("Song \($0)").tag($0) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: {
                LCDDisplay(padding: EdgeInsets(top: 5, leading: 14, bottom: 5, trailing: 14), spacing: 1) {
                    HStack(spacing: 16) {
                        LCDText(text.songLine, size: 15, weight: .semibold, tracking: 1)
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
            .help("Song to show. Select the same song on the synth.")
            .accessibilityLabel("Song \(model.songIndex)\(model.songName.map { ", \($0)" } ?? ""), \(model.modeName ?? "mode unknown"), setup \(model.currentSetupName)")
            arrow(direction: 1)
        }
        .fixedSize()
        .padding(4)
        .background(Theme.recessDeep, in: RoundedRectangle(cornerRadius: 5))
        .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.black, lineWidth: 1))
    }

    private func arrow(direction: Int) -> some View {
        let target = model.songIndex + direction
        return ArrowKey(pointsRight: direction > 0, size: CGSize(width: 26, height: 38), isEnabled: (0 ... 9).contains(target),
                        label: direction < 0 ? "Previous song" : "Next song") { choose(target) }
    }

    private func choose(_ song: Int) {
        guard song != model.songIndex, (0 ... 9).contains(song) else { return }
        if model.hasUnsentChanges { state.pendingDiscard = .song(song) } else { model.selectSong(song) }
    }
}

/// REFRESH: reads the synth again. Asks first if that would discard unsent changes.
struct RefreshButton: View {
    let model: SynthModel
    let state: AppState
    var showsTitle = true

    var body: some View {
        Button {
            if model.hasUnsentChanges { state.pendingDiscard = .refresh } else { Task { await model.refresh() } }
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
        .disabled(model.refreshDisabledReason != nil)
        .opacity(model.refreshDisabledReason != nil ? 0.45 : 1)
        .help(model.refreshDisabledReason ?? "Read the synth")
        .accessibilityLabel("Refresh: read the synth")
    }
}

/// SEND SETUP, lit in the accent: writes the setup to the synth and checks it. The same button, in the same style, as the Wavestation's.
struct SendSetupButton: View {
    let model: SynthModel

    var body: some View {
        let enabled = model.canSendSetup
        Button {
            Task { await model.sendSetup() }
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
        .help(model.sendSetupDisabledReason ?? "Write this setup to the synth and check it. A backup of the synth's song is saved first.")
        .accessibilityLabel("Send Setup: write to the synth and check it")
    }
}

// MARK: - The bar

/// The window's top bar: the connection module, the song display, Refresh and Send Setup. It runs
/// the full width above the sidebar and the page, with the window's traffic lights inside it at the
/// left (`WindowConfigurator` hides the system title bar and centres them).
struct ChromeBar: View {
    let model: SynthModel
    let link: WavestationLink
    @Bindable var state: AppState

    init(model: SynthModel, link: WavestationLink = .inert(), state: AppState) {
        self.model = model
        self.link = link
        self.state = state
    }

    static let height: CGFloat = 50
    /// Room for the traffic lights at the left.
    static let lightsWidth: CGFloat = 88

    var body: some View {
        GeometryReader { geometry in
            let compact = geometry.size.width < 1000
            let shown = state.shownSynth(wavestationEnabled: link.isEnabled)
            let squeezed = compact && link.isEnabled
            ZStack {
                HStack(spacing: 16) {
                    if link.isEnabled { SynthSwitcher(model: model, link: link, state: state, compact: compact) }
                    switch shown {
                    case .korg01WFD where squeezed:
                        // No room beside the song display; the switcher's lights show the state and
                        // MIDI Setup is in the View menu.
                        EmptyView()
                    case .korg01WFD:
                        ConnectionModule(display: ConnectionDisplay.make(status: model.status, interfaceName: model.selectedOutput?.name),
                                         showsDetail: !compact, lightOnly: compact) { state.showMIDISetup.toggle() }
                    case .wavestationSR where squeezed:
                        EmptyView()
                    case .wavestationSR:
                        ConnectionModule(display: ConnectionDisplay.make(wavestation: link.status, interfaceName: link.profile.output?.name),
                                         showsDetail: !compact, lightOnly: compact) { state.showMIDISetup.toggle() }
                    }
                    Spacer(minLength: 0)
                    switch shown {
                    case .korg01WFD where state.page.isSoundPage:
                        EmptyView() // the song's Refresh and Send Setup have no place on the sound pages
                    case .korg01WFD:
                        RefreshButton(model: model, state: state, showsTitle: !compact)
                        SendSetupButton(model: model)
                    case .wavestationSR where state.wavestationTab == .library:
                        EmptyView() // the Multiset's Refresh and Send Setup have no place on the Library page
                    case .wavestationSR:
                        WavestationRefreshButton(link: link, state: state, showsTitle: !compact)
                        WavestationSendSetupButton(link: link)
                    }
                }
                .padding(.leading, Self.lightsWidth)
                .padding(.trailing, 16)
                switch shown {
                case .korg01WFD where state.page.isSoundPage:
                    SoundsDisplay(model: model, minimumWidth: compact ? 190 : 300)
                case .korg01WFD:
                    SongDisplay(model: model, state: state, minimumWidth: compact ? 190 : 300)
                case .wavestationSR:
                    MultisetDisplay(link: link, state: state, minimumWidth: compact ? 190 : 300)
                }
            }
            .frame(maxHeight: .infinity)
        }
        .frame(height: Self.height)
        .background(WindowDragArea())
        .background(Theme.chrome)
        .overlay(alignment: .bottom) {
            VStack(spacing: 0) {
                Rectangle().fill(Theme.panelEdge).frame(height: 1)
                Rectangle().fill(Color.black).frame(height: 1)
            }
        }
    }
}

/// A view that lets the window be dragged by it, since the system title bar is hidden.
private struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
    }
}

// MARK: - The window

/// Hides the system title bar so `ChromeBar` is the top of the window, keeps the traffic lights
/// (centred in the bar) and makes the window dark. Applied from `ContentView`, so it also applies
/// in tests that host the view in their own window.
struct WindowConfigurator: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { ConfiguratorView() }
    func updateNSView(_ nsView: NSView, context: Context) { (nsView as? ConfiguratorView)?.configure() }

    final class ConfiguratorView: NSView {
        private var observers: [NSObjectProtocol] = []

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // Drop the observers of any earlier window (this also runs when the view leaves a window).
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            configure()
            guard let window else { return }
            // The title bar resets its layout on resize and full screen, so centre the lights again.
            // SwiftUI re-applies its own title bar settings after the window is shown (the first version of
            // this set `titlebarAppearsTransparent` once and found it back at false, with an opaque title
            // bar painted over the top bar), so it is checked on every window update as well.
            let names: [Notification.Name] = [NSWindow.didResizeNotification, NSWindow.didEndLiveResizeNotification,
                                              NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification,
                                              NSWindow.didBecomeKeyNotification, NSWindow.didBecomeMainNotification,
                                              NSWindow.didUpdateNotification]
            observers = names.map { name in
                NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.configure() }
                }
            }
        }

        #if DEBUG
        private var snapshotScheduled = false

        /// Developer aid: with `KORG_WINDOW_SNAPSHOT=/path/to/file` set, the real window saves a picture of
        /// itself (title bar included) and a layout report next to it, then the app quits. Lets the
        /// window be checked without a screen. Debug builds only.
        private func scheduleSnapshotIfRequested() {
            guard !snapshotScheduled, let path = ProcessInfo.processInfo.environment["KORG_WINDOW_SNAPSHOT"] else { return }
            snapshotScheduled = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                guard let self, let window = self.window, let frameView = window.contentView?.superview else { NSApp.terminate(nil); return }
                if let rep = frameView.bitmapImageRepForCachingDisplay(in: frameView.bounds) {
                    frameView.cacheDisplay(in: frameView.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
                }
                let close = window.standardWindowButton(.closeButton)
                var report = "styleMask=\(window.styleMask.rawValue) fullSize=\(window.styleMask.contains(.fullSizeContentView))\n"
                report += "titlebarAppearsTransparent=\(window.titlebarAppearsTransparent) titleVisibility=\(window.titleVisibility.rawValue)\n"
                report += "frame=\(window.frame) contentLayoutRect=\(window.contentLayoutRect)\n"
                report += "contentView=\(String(describing: window.contentView?.frame)) frameView=\(frameView.frame)\n"
                report += "closeButton=\(String(describing: close?.frame)) titlebar=\(String(describing: close?.superview?.frame)) container=\(String(describing: close?.superview?.superview?.frame))\n"
                report += "subviews=\(frameView.subviews.map { String(describing: type(of: $0)) })\n"
                try? report.write(toFile: path + ".txt", atomically: true, encoding: .utf8)
                NSApp.terminate(nil)
            }
        }
        #endif

        func configure() {
            guard let window else { return }
            // Cheap to call often: only touch the window when something has been reset.
            if window.titlebarAppearsTransparent, window.titleVisibility == .hidden, window.styleMask.contains(.fullSizeContentView),
               window.appearance?.name == .darkAqua, titleBarIsCentred(in: window) {
                #if DEBUG
                scheduleSnapshotIfRequested()
                #endif
                return
            }
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.styleMask.insert(.fullSizeContentView)
            window.appearance = NSAppearance(named: .darkAqua)
            window.backgroundColor = NSColor(Theme.window)
            centreTrafficLights(in: window)
            #if DEBUG
            scheduleSnapshotIfRequested()
            #endif
        }

        /// Whether the title bar container already has the bar's height (so `configure` can skip the work).
        private func titleBarIsCentred(in window: NSWindow) -> Bool {
            guard let container = window.standardWindowButton(.closeButton)?.superview?.superview else { return true }
            return abs(container.frame.height - ChromeBar.height) < 0.5
        }

        /// Makes the title bar as tall as `ChromeBar` and moves the three buttons to its middle.
        private func centreTrafficLights(in window: NSWindow) {
            guard !window.styleMask.contains(.fullScreen),
                  let close = window.standardWindowButton(.closeButton),
                  let mini = window.standardWindowButton(.miniaturizeButton),
                  let zoom = window.standardWindowButton(.zoomButton),
                  let titlebar = close.superview,
                  let container = titlebar.superview,
                  let frameView = container.superview
            else { return }
            let height = ChromeBar.height
            container.frame = NSRect(x: 0, y: frameView.bounds.height - height, width: frameView.bounds.width, height: height)
            titlebar.frame = container.bounds
            // With the content running under the title bar the system keeps the buttons on top; make sure.
            if frameView.subviews.last !== container { frameView.addSubview(container, positioned: .above, relativeTo: nil) }
            let y = (height - close.frame.height) / 2
            for (index, button) in [close, mini, zoom].enumerated() {
                button.setFrameOrigin(NSPoint(x: 20 + CGFloat(index) * 20, y: y))
            }
        }
    }
}

#if DEBUG
#Preview("Chrome bar (mixer.png top)", traits: .fixedLayout(width: 1440, height: 50)) {
    ChromeBar(model: SynthModel.preview(), state: AppState(page: .mixer))
}

#Preview("Chrome bar: edited setup, not connected", traits: .fixedLayout(width: 1440, height: 50)) {
    ChromeBar(model: SynthModel.preview(.disconnected), state: AppState(page: .mixer))
}

#Preview("Chrome bar: unsent changes", traits: .fixedLayout(width: 1440, height: 50)) {
    ChromeBar(model: SynthModel.preview(.unsentChanges), state: AppState(page: .effects))
}

#Preview("Chrome bar: both synths, 01/W shown", traits: .fixedLayout(width: 1440, height: 50)) {
    ChromeBar(model: SynthModel.preview(), link: .inert(status: .connected(channel: 1), enabled: true), state: AppState(page: .mixer, activeSynth: .korg01WFD))
}

#Preview("Chrome bar: Wavestation shown, no reply", traits: .fixedLayout(width: 1440, height: 50)) {
    ChromeBar(model: SynthModel.preview(), link: .inert(status: .noReply(channel: 1), enabled: true), state: AppState(page: .mixer, activeSynth: .wavestationSR))
}

#Preview("Chrome bar: narrowest (820 pt)", traits: .fixedLayout(width: 820, height: 50)) {
    ChromeBar(model: SynthModel.preview(), state: AppState(page: .mixer))
}
#endif
