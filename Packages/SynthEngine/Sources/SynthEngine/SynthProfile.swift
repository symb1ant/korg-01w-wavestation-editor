// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// The two synths the app can drive. `String` raw values make them readable in the saved JSON.
public enum SynthKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case korg01WFD
    case wavestationSR

    public var id: String { rawValue }

    /// Name in prose and in the MIDI Setup cards.
    public var displayName: String {
        switch self {
        case .korg01WFD: "01/W FD"
        case .wavestationSR: "Wavestation SR"
        }
    }
}

/// How the app learns the channel the synth uses for SysEx (`F0 42 3n …`, where `n` is the channel minus 1).
/// An enum with a payload is Swift's tagged union: `.fixed(1)` carries its channel, `.auto` carries nothing.
public enum GlobalChannelMode: Codable, Equatable, Hashable, Sendable {
    /// Read it from the synth on connect (the 01/W answers a Device Inquiry).
    case auto
    /// Always use this channel, 1–16.
    case fixed(Int)
}

/// One synth's saved MIDI settings. Ports are matched by CoreMIDI unique ID with the name as a fallback.
public struct SynthProfile: Codable, Equatable, Identifiable, Sendable {
    public var kind: SynthKind
    public var output: PortSelection?
    public var input: PortSelection?
    public var globalChannel: GlobalChannelMode
    public var isEnabled: Bool
    /// The synth is monitored through one mono input, so only its left output is heard and panning misleads.
    /// With this on, the app greys the pan controls and sends pan fully left (hard left, the SR's bus A) instead.
    /// Nothing stored on the synth is changed by it.
    public var isMono: Bool

    public var id: SynthKind { kind }

    public init(kind: SynthKind, output: PortSelection? = nil, input: PortSelection? = nil,
                globalChannel: GlobalChannelMode, isEnabled: Bool, isMono: Bool = false) {
        self.kind = kind
        self.output = output
        self.input = input
        self.globalChannel = globalChannel
        self.isEnabled = isEnabled
        self.isMono = isMono
    }

    // Profiles saved before `isMono` existed have no such key; they decode as stereo. (Swift's synthesized
    // Decodable would throw on the missing key, so this reads it with `decodeIfPresent` by hand.)
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decode(SynthKind.self, forKey: .kind)
        output = try c.decodeIfPresent(PortSelection.self, forKey: .output)
        input = try c.decodeIfPresent(PortSelection.self, forKey: .input)
        globalChannel = try c.decode(GlobalChannelMode.self, forKey: .globalChannel)
        isEnabled = try c.decode(Bool.self, forKey: .isEnabled)
        isMono = try c.decodeIfPresent(Bool.self, forKey: .isMono) ?? false
    }

    /// What a synth starts with. The 01/W is on and reads its channel; the Wavestation is off until
    /// the developer turns it on in MIDI Setup (so a 01/W-only window looks exactly as it always did)
    /// and uses global channel 1, which is what the SR answered on in the first captures.
    public static func standard(for kind: SynthKind) -> SynthProfile {
        switch kind {
        case .korg01WFD: SynthProfile(kind: kind, globalChannel: .auto, isEnabled: true)
        case .wavestationSR: SynthProfile(kind: kind, globalChannel: .fixed(1), isEnabled: false)
        }
    }

    /// The channel to use, 1–16, when it is fixed; nil when the synth is asked for it.
    public var fixedChannel: Int? {
        if case let .fixed(channel) = globalChannel { min(max(channel, 1), 16) } else { nil }
    }
}

/// Both profiles, always one per kind.
public struct SynthProfiles: Codable, Equatable, Sendable {
    public private(set) var all: [SynthProfile]

    public init(_ profiles: [SynthProfile] = []) {
        // Keep one profile per kind, in the order of `SynthKind.allCases`, filling gaps with the standard one.
        all = SynthKind.allCases.map { kind in profiles.first { $0.kind == kind } ?? .standard(for: kind) }
    }

    /// `profiles[.wavestationSR]` reads and writes that synth's profile.
    public subscript(kind: SynthKind) -> SynthProfile {
        get { all.first { $0.kind == kind } ?? .standard(for: kind) }
        set { all = SynthKind.allCases.map { $0 == kind ? newValue : self[$0] } }
    }

    public var enabledKinds: [SynthKind] { all.filter(\.isEnabled).map(\.kind) }
}

/// Saves the profiles as one JSON list in UserDefaults under `synthProfiles`.
public enum SynthProfileStore {
    static let key = "synthProfiles"

    /// The saved profiles. The first time (no `synthProfiles` key, or it cannot be read) the 01/W's
    /// profile is built from the `output`/`input` keys earlier versions saved, and the result is saved,
    /// so nothing needs setting up again. The old keys are left in place.
    public static func load(from defaults: UserDefaults = .standard) -> SynthProfiles {
        if let data = defaults.data(forKey: key), let saved = try? JSONDecoder().decode(SynthProfiles.self, from: data) {
            return saved
        }
        var migrated = SynthProfiles()
        migrated[.korg01WFD].output = legacyPort("output", from: defaults)
        migrated[.korg01WFD].input = legacyPort("input", from: defaults)
        save(migrated, to: defaults)
        return migrated
    }

    public static func save(_ profiles: SynthProfiles, to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(profiles) { defaults.set(data, forKey: key) }
    }

    /// Changes one synth's profile and saves, leaving the other synth's alone. Each part of the app
    /// that edits a profile goes through here, so none overwrites another's change.
    @discardableResult
    public static func update(_ kind: SynthKind, in defaults: UserDefaults = .standard,
                              _ change: (inout SynthProfile) -> Void) -> SynthProfile {
        var profiles = load(from: defaults)
        change(&profiles[kind])
        save(profiles, to: defaults)
        return profiles[kind]
    }

    private static func legacyPort(_ key: String, from defaults: UserDefaults) -> PortSelection? {
        guard let name = defaults.string(forKey: "\(key).name") else { return nil }
        let id = defaults.object(forKey: "\(key).uniqueID") as? Int
        return PortSelection(uniqueID: id.map { Int32(truncatingIfNeeded: $0) }, name: name)
    }
}
