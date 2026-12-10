import Foundation

/// The only thing the keyboard sound ever learns about a key: which of five sound families it belongs to.
/// Characters and key codes are never kept, stored or logged; the code is classified and dropped at once.
public enum KeyClass: String, CaseIterable, Sendable {
    case normal, space, returnKey, delete
    /// Shift, Control, Option, Command, Fn and Caps Lock; heard only when `KeySoundPreferences.modifierSounds` is on.
    case modifier
}

public enum KeyPhase: String, CaseIterable, Sendable {
    case down, up
}

/// Maps virtual key codes (Carbon `kVK_*` values, documented in HIToolbox/Events.h) to a sound class.
public enum KeyClassifier {
    static let space = 0x31
    static let returnKey = 0x24
    static let keypadEnter = 0x4C
    static let delete = 0x33
    static let forwardDelete = 0x75

    public static func classify(keyCode: Int) -> KeyClass {
        switch keyCode {
        case space: .space
        case returnKey, keypadEnter: .returnKey
        case delete, forwardDelete: .delete
        default: .normal
        }
    }

    /// Device-independent modifier masks (`CGEventFlags` raw values) for each modifier key code.
    private static let modifierMasks: [Int: UInt64] = [
        0x38: 0x0002_0000, 0x3C: 0x0002_0000, // shift
        0x3B: 0x0004_0000, 0x3E: 0x0004_0000, // control
        0x3A: 0x0008_0000, 0x3D: 0x0008_0000, // option
        0x37: 0x0010_0000, 0x36: 0x0010_0000, // command
        0x3F: 0x0080_0000                     // fn
    ]
    static let capsLock = 0x39

    /// A flags-changed event carries no down/up of its own: the modifier went down when its flag is now set.
    /// Caps Lock reports a state toggle on press only, so it always sounds as a press. Nil: not a modifier key.
    public static func modifierPhase(keyCode: Int, flags: UInt64) -> KeyPhase? {
        if keyCode == capsLock { return .down }
        guard let mask = modifierMasks[keyCode] else { return nil }
        return flags & mask != 0 ? .down : .up
    }
}

/// Drops auto-repeat and floods of the same class and phase; nothing about the key itself is kept.
public struct KeyEventFilter: Sendable {
    /// Two presses of one class closer than this are one sound (chattering switches, synthetic floods).
    public static let minimumInterval: TimeInterval = 0.006
    private var last: [String: TimeInterval] = [:]

    public init() {}

    public mutating func accept(_ key: KeyClass, _ phase: KeyPhase, isAutorepeat: Bool, at time: TimeInterval) -> Bool {
        guard !isAutorepeat, time.isFinite else { return false }
        let slot = key.rawValue + phase.rawValue
        if let previous = last[slot], time >= previous, time - previous < Self.minimumInterval { return false }
        last[slot] = time
        return true
    }
}

public enum KeySoundPack: String, Codable, CaseIterable, Sendable {
    case linear, tactile, clicky, typewriter
}

/// Why a key stays silent right now; nil means it sounds.
public enum KeySoundMute: String, Equatable, Sendable {
    case disabled, excludedApp, quietHours, call
    /// The settings page's short "Nova off" window; the controller sets it, never the preference rules.
    case paused
}

/// What the rules look at for one key: the frontmost app, the clock and the communication app in a call, if any.
public struct KeySoundContext: Sendable {
    public var frontmostBundleID: String?
    public var date: Date
    /// The app bundle ID `KeySoundCallDetector` reports; nil when no call is running.
    public var callApp: String?
    public var quietHours: RoutineQuietHours
    public init(frontmostBundleID: String?, date: Date, callApp: String?, quietHours: RoutineQuietHours) {
        self.frontmostBundleID = frontmostBundleID; self.date = date
        self.callApp = callApp; self.quietHours = quietHours
    }
}

/// One Core Audio process object as the call rule sees it: its bundle ID and whether it records and plays.
public struct AudioProcessActivity: Equatable, Sendable {
    public var bundleID: String
    public var isOwn: Bool
    public var runningInput: Bool
    public var runningOutput: Bool
    public init(bundleID: String, isOwn: Bool = false, runningInput: Bool, runningOutput: Bool) {
        self.bundleID = bundleID; self.isOwn = isOwn
        self.runningInput = runningInput; self.runningOutput = runningOutput
    }
}

/// A call is duplex: a known communication app (or a browser, which hosts web meetings) both records and
/// plays at the same time. Microphone use alone (dictation, a VM, a recorder, a voice assistant) is never a call.
public enum KeySoundCallDetector {
    /// Bundle ID prefix → the app shown for it. Helpers (`com.google.Chrome.helper`, WebKit's GPU process,
    /// FaceTime's conference daemon) count for their app; input and output may come from different processes.
    static let communicationApps: [(prefix: String, app: String)] = [
        ("com.apple.FaceTime", "com.apple.FaceTime"), ("com.apple.avconferenced", "com.apple.FaceTime"),
        ("us.zoom.xos", "us.zoom.xos"),
        ("com.microsoft.teams2", "com.microsoft.teams2"), ("com.microsoft.teams", "com.microsoft.teams"),
        ("com.tinyspeck.slackmacgap", "com.tinyspeck.slackmacgap"),
        ("com.hnc.Discord", "com.hnc.Discord"),
        ("net.whatsapp.WhatsApp", "net.whatsapp.WhatsApp"), ("desktop.WhatsApp", "desktop.WhatsApp"),
        ("ru.keepcoder.Telegram", "ru.keepcoder.Telegram"), ("org.telegram.desktop", "org.telegram.desktop"),
        ("com.skype.skype", "com.skype.skype"),
        ("Cisco-Systems.Spark", "Cisco-Systems.Spark"), ("com.webex.meetingmanager", "com.webex.meetingmanager"),
        ("com.cisco.webexmeetingsapp", "com.cisco.webexmeetingsapp"),
        ("com.google.Chrome", "com.google.Chrome"),
        ("com.apple.Safari", "com.apple.Safari"), ("com.apple.WebKit.GPU", "com.apple.Safari"),
        ("company.thebrowser.Browser", "company.thebrowser.Browser"),
        ("com.microsoft.edgemac", "com.microsoft.edgemac"),
        ("org.mozilla.firefox", "org.mozilla.firefox"),
        ("com.brave.Browser", "com.brave.Browser")
    ]

    /// The app a process belongs to, when it is a communication app; matched on whole dot-separated components.
    public static func communicationApp(for bundleID: String) -> String? {
        communicationApps.first { entry in
            bundleID.hasPrefix(entry.prefix)
                && (bundleID.count == entry.prefix.count || bundleID.dropFirst(entry.prefix.count).first == ".")
        }?.app
    }

    /// Browsers host web meetings but also play and record for many other reasons (a video, a voice note), so
    /// their duplex counts as a call only after it has lasted `KeySoundCallHysteresis.browserHold`.
    public static let browsers: Set<String> = ["com.google.Chrome", "com.apple.Safari", "company.thebrowser.Browser",
                                               "com.microsoft.edgemac", "org.mozilla.firefox", "com.brave.Browser"]

    /// WebKit's GPU process serves every WebKit client (Mail, previews, other apps' web views); it stands for
    /// Safari only while Safari itself is running.
    static let sharedWebKitPrefix = "com.apple.WebKit.GPU"

    /// The first communication app (in list order) that records and plays at once; nil when there is no call.
    public static func callApp(_ processes: [AudioProcessActivity], safariRunning: Bool = false) -> String? {
        var input = Set<String>(), output = Set<String>()
        for process in processes where !process.isOwn && (process.runningInput || process.runningOutput) {
            guard let app = communicationApp(for: process.bundleID) else { continue }
            if !safariRunning, process.bundleID.hasPrefix(sharedWebKitPrefix) { continue }
            if process.runningInput { input.insert(app) }
            if process.runningOutput { output.insert(app) }
        }
        let duplex = input.intersection(output)
        guard !duplex.isEmpty else { return nil }
        return communicationApps.lazy.map(\.app).first { duplex.contains($0) }
    }
}

/// Debounces `KeySoundCallDetector.callApp`: a communication app's call counts at once, a browser's only after
/// its duplex has been continuous for `browserHold`. Pure; the owner re-evaluates at `recheckAt`.
public struct KeySoundCallHysteresis: Sendable {
    public static let browserHold: TimeInterval = 3
    private var candidate: String?
    private var since: TimeInterval = 0

    public init() {}

    /// `detected` is the raw duplex app now. Returns the call app to report and, while a browser is still within
    /// its hold, when to evaluate again.
    public mutating func update(_ detected: String?, at now: TimeInterval) -> (call: String?, recheckAt: TimeInterval?) {
        guard let detected else { candidate = nil; return (nil, nil) }
        if detected != candidate || !now.isFinite || now < since { candidate = detected; since = now }
        guard KeySoundCallDetector.browsers.contains(detected) else { return (detected, nil) }
        let due = since + Self.browserHold
        return now >= due ? (detected, nil) : (nil, due)
    }
}

/// The volume slider is perceptual: 0…1 maps to −30…0 dB, and 0 is silence.
public enum KeySoundVolume {
    public static let range: Double = 30

    public static func gain(_ slider: Double) -> Float {
        guard slider.isFinite, slider > 0.001 else { return 0 }
        return Float(pow(10, -range * (1 - min(1, slider)) / 20))
    }
}

/// Per-play loudness and the pre-rendered variants (pitch, level, timing) that keep repeated keys from sounding identical.
public enum KeySoundJitter {
    /// ±4 % pitch across the variants.
    public static let pitchSpread = 0.04
    public static let variantCount = 6
    /// ±1.5 dB across the variants.
    public static let gainSpreadDB = 1.5
    /// A small extra per play on top of the variant level.
    public static let volumeRange: ClosedRange<Float> = 0.94...1

    /// Evenly spread around 1 so no variant repeats another.
    public static func pitch(variant: Int) -> Double {
        let count = variantCount
        let index = min(count - 1, max(0, variant))
        return 1 + pitchSpread * (2 * Double(index) / Double(count - 1) - 1)
    }

    /// Level offset in dB, shuffled against pitch so a lower variant is not always the louder one.
    public static func gainDB(variant: Int) -> Double {
        let order = [-1.0, 0.6, -0.2, 1.0, -0.6, 0.2]
        return gainSpreadDB * order[min(order.count - 1, max(0, variant))]
    }

    /// Timing nudge in 0…1 for the later strikes of a press (bump, rattle, click jacket), different per variant.
    public static func timing(variant: Int) -> Double {
        let order = [0.5, 0.15, 0.85, 0.35, 1.0, 0.0]
        return order[min(order.count - 1, max(0, variant))]
    }

    /// `unit` is a uniform random number in 0..<1.
    public static func volume(unit: Double) -> Float {
        let clamped = unit.isFinite ? min(1, max(0, unit)) : 1
        return volumeRange.lowerBound + Float(clamped) * (volumeRange.upperBound - volumeRange.lowerBound)
    }

    public static func variant(unit: Double) -> Int {
        let clamped = unit.isFinite ? min(0.999_999, max(0, unit)) : 0
        return Int(clamped * Double(variantCount))
    }
}

public struct KeySoundPreferences: Codable, Equatable, Sendable {
    public static let maxExcludedApps = 100
    public static let volumeRange: ClosedRange<Double> = 0...1

    public var enabled: Bool
    public var pack: KeySoundPack
    public var volume: Double
    /// Core Audio device UID; nil follows the system default output.
    public var outputDeviceUID: String?
    public var excludedBundleIDs: [String]
    public var muteDuringCalls: Bool
    public var respectQuietHours: Bool
    /// Modifier keys (Shift, Command, …) click too; off by default, and then their events are not listened to at all.
    public var modifierSounds: Bool
    /// Only presses sound; releases are not listened to. On by default, so one key is one sound.
    public var pressOnly: Bool
    /// The small-room early reflections; off by default, so nothing trails the press.
    public var roomEcho: Bool

    public init(enabled: Bool = false, pack: KeySoundPack = .tactile, volume: Double = 0.5, outputDeviceUID: String? = nil,
                excludedBundleIDs: [String] = [], muteDuringCalls: Bool = false, respectQuietHours: Bool = true,
                modifierSounds: Bool = false, pressOnly: Bool = true, roomEcho: Bool = false) {
        self.enabled = enabled; self.pack = pack; self.volume = Self.clamp(volume); self.outputDeviceUID = outputDeviceUID
        self.excludedBundleIDs = Self.cleaned(excludedBundleIDs)
        self.muteDuringCalls = muteDuringCalls; self.respectQuietHours = respectQuietHours
        self.modifierSounds = modifierSounds
        self.pressOnly = pressOnly; self.roomEcho = roomEcho
    }

    private enum CodingKeys: String, CodingKey {
        case enabled, pack, volume, outputDeviceUID, excludedBundleIDs, muteDuringCalls, respectQuietHours, modifierSounds, pressOnly, roomEcho
    }

    /// Every field is optional; an unknown pack (from a newer build) falls back to the default.
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        enabled = (try? values.decodeIfPresent(Bool.self, forKey: .enabled)) ?? false
        pack = (try? values.decodeIfPresent(KeySoundPack.self, forKey: .pack)) ?? .tactile
        volume = Self.clamp((try? values.decodeIfPresent(Double.self, forKey: .volume)) ?? 0.5)
        outputDeviceUID = (try? values.decodeIfPresent(String.self, forKey: .outputDeviceUID)).flatMap { $0 }.flatMap { Self.validUID($0) ? $0 : nil }
        excludedBundleIDs = Self.cleaned((try? values.decodeIfPresent([String].self, forKey: .excludedBundleIDs)) ?? [])
        muteDuringCalls = (try? values.decodeIfPresent(Bool.self, forKey: .muteDuringCalls)) ?? false
        respectQuietHours = (try? values.decodeIfPresent(Bool.self, forKey: .respectQuietHours)) ?? true
        // Saved before the option existed: modifiers stay silent.
        modifierSounds = (try? values.decodeIfPresent(Bool.self, forKey: .modifierSounds)) ?? false
        // Saved before these options existed: one press sound, no room.
        pressOnly = (try? values.decodeIfPresent(Bool.self, forKey: .pressOnly)) ?? true
        roomEcho = (try? values.decodeIfPresent(Bool.self, forKey: .roomEcho)) ?? false
    }

    public func validate() throws {
        guard volume.isFinite, Self.volumeRange.contains(volume),
              excludedBundleIDs.count <= Self.maxExcludedApps, excludedBundleIDs.allSatisfy(Self.validBundleID),
              Set(excludedBundleIDs).count == excludedBundleIDs.count,
              outputDeviceUID.map(Self.validUID) ?? true else { throw DocumentError.invalid }
    }

    public static func clamp(_ value: Double) -> Double {
        guard value.isFinite else { return 0.5 }
        return min(volumeRange.upperBound, max(volumeRange.lowerBound, value))
    }

    public func isExcluded(_ bundleID: String?) -> Bool {
        guard let bundleID, !bundleID.isEmpty else { return false }
        return excludedBundleIDs.contains(bundleID)
    }

    public mutating func exclude(_ bundleID: String) {
        guard Self.validBundleID(bundleID), !excludedBundleIDs.contains(bundleID),
              excludedBundleIDs.count < Self.maxExcludedApps else { return }
        excludedBundleIDs.append(bundleID)
    }

    public mutating func include(_ bundleID: String) { excludedBundleIDs.removeAll { $0 == bundleID } }

    /// Which events make a sound at all: releases only without `pressOnly`, modifiers only with `modifierSounds`.
    public func sounds(_ key: KeyClass, _ phase: KeyPhase) -> Bool {
        (phase == .down || !pressOnly) && (key != .modifier || modifierSounds)
    }

    /// Rules in order: module off, excluded app, quiet hours, a call (a communication app records and plays).
    public func muteReason(_ context: KeySoundContext, calendar: Calendar = .autoupdatingCurrent) -> KeySoundMute? {
        guard enabled else { return .disabled }
        if isExcluded(context.frontmostBundleID) { return .excludedApp }
        if respectQuietHours, context.quietHours.contains(context.date, calendar: calendar) { return .quietHours }
        if muteDuringCalls, context.callApp != nil { return .call }
        return nil
    }

    static func validBundleID(_ value: String) -> Bool {
        !value.isEmpty && value.count <= 255 && !value.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) || $0 == " " }
    }

    static func validUID(_ value: String) -> Bool {
        !value.isEmpty && value.count <= 512 && !value.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
    }

    /// Drops invalid and duplicate IDs, keeps the first order and the cap.
    static func cleaned(_ ids: [String]) -> [String] {
        var seen = Set<String>()
        return Array(ids.filter { validBundleID($0) && seen.insert($0).inserted }.prefix(maxExcludedApps))
    }
}

/// The settings page's "Nova off" window: Nova's key sound stays silent for `duration`, then resumes by itself,
/// so the user can tell whether a remaining sound comes from Nova or from the app being typed in.
public struct KeySoundPause: Equatable, Sendable {
    public static let duration: TimeInterval = 10
    /// Uptime at which sound resumes.
    public let until: TimeInterval

    public init(from now: TimeInterval) { until = now + Self.duration }

    public func isActive(at now: TimeInterval) -> Bool { now.isFinite && now < until }

    /// Whole seconds left, rounded up, for the countdown; 0 once over.
    public func remaining(at now: TimeInterval) -> Int {
        guard isActive(at: now) else { return 0 }
        return Int((until - now).rounded(.up))
    }
}

/// Where the keyboard sound plays when the user picked an output.
public enum KeySoundRouting {
    /// The saved device was missing when the engine was built (it fell back to the default) and is listed again.
    public static func shouldReroute(savedUID: String?, routedUID: String?, availableUIDs: some Sequence<String>) -> Bool {
        guard let savedUID, routedUID != savedUID else { return false }
        return availableUIDs.contains(savedUID)
    }
}

/// How the keyboard sound hears keys. Input Monitoring allows a listen-only event tap; Accessibility alone
/// allows only a global `NSEvent` key monitor (a tap created on Accessibility alone may never be called).
public enum KeyListenMode: String, Equatable, Sendable {
    case inputMonitoring, accessibility, none

    public static func preferred(inputMonitoring: Bool, accessibility: Bool) -> KeyListenMode {
        inputMonitoring ? .inputMonitoring : accessibility ? .accessibility : .none
    }
}

/// Counts of what happened to key events between two log summaries. Only counts: no key, class or app.
public struct KeySoundTally: Equatable, Sendable {
    public private(set) var received = 0
    public private(set) var filtered = 0
    public private(set) var played = 0
    public private(set) var failed = 0
    public private(set) var muted: [KeySoundMute: Int] = [:]

    public init() {}

    public var isEmpty: Bool { received == 0 && played == 0 && failed == 0 }

    public mutating func noteReceived() { received += 1 }
    public mutating func noteFiltered() { filtered += 1 }
    public mutating func noteMuted(_ reason: KeySoundMute) { muted[reason, default: 0] += 1 }
    /// `rendered` is false when the engine could not start.
    public mutating func notePlayed(rendered: Bool) { if rendered { played += 1 } else { failed += 1 } }

    /// One line for the log, in a fixed order.
    public var summary: String {
        let reasons = [KeySoundMute.disabled, .excludedApp, .quietHours, .call, .paused]
            .map { "\($0.rawValue)=\(muted[$0] ?? 0)" }.joined(separator: " ")
        return "received=\(received) filtered=\(filtered) played=\(played) failed=\(failed) muted: \(reasons)"
    }
}

/// Which privacy signals the device hub listens to: the notch shows both; with the notch off the keyboard
/// sound's call rule needs only the audio process signals.
public struct PrivacySignalDemand: Equatable, Sendable {
    public var microphone: Bool
    public var camera: Bool
    /// Per-process output state; only the call rule (duplex) reads it.
    public var output: Bool

    public init(notchOn: Bool, keySoundNeedsMicrophone: Bool) {
        microphone = notchOn || keySoundNeedsMicrophone
        camera = notchOn
        output = keySoundNeedsMicrophone
    }
}

/// Reference-counted listener ownership: listeners run while any client needs them. Owners that re-evaluate
/// often use the idempotent `set`; views pair `retain` on appear with `release` on disappear.
public struct ListenerDemand<Client: Hashable & Sendable>: Sendable {
    public private(set) var counts: [Client: Int] = [:]
    public var isActive: Bool { !counts.isEmpty }

    public init() {}

    /// Returns true when this call changed `isActive`.
    @discardableResult public mutating func set(_ client: Client, needed: Bool) -> Bool {
        change { $0[client] = needed ? max(1, $0[client] ?? 0) : nil }
    }

    @discardableResult public mutating func retain(_ client: Client) -> Bool {
        change { $0[client, default: 0] += 1 }
    }

    /// Unbalanced releases are ignored.
    @discardableResult public mutating func release(_ client: Client) -> Bool {
        change { counts in
            guard let count = counts[client] else { return }
            counts[client] = count > 1 ? count - 1 : nil
        }
    }

    private mutating func change(_ body: (inout [Client: Int]) -> Void) -> Bool {
        let was = isActive
        body(&counts)
        return was != isActive
    }
}

/// Which plain key presses a Nova window takes silently instead of letting them fall through the responder
/// chain to AppKit's alert beep. Only printable characters with no Command or Control; navigation, editing,
/// Space, Return, Tab, Escape and function keys always pass, as does everything while text input has focus.
public enum KeyBeepPolicy {
    static let passingKeyCodes: Set<Int> = [
        0x24, 0x4C, // return, keypad enter
        0x30, 0x31, 0x35, // tab, space, escape
        0x33, 0x75, // delete, forward delete
        0x7B, 0x7C, 0x7D, 0x7E, // arrows
        0x73, 0x77, 0x74, 0x79, // home, end, page up, page down
        0x72 // help / insert
    ]

    /// `characters` is read only to tell a printable key from a function key and is not kept.
    public static func swallows(keyCode: Int, characters: String?, command: Bool, control: Bool,
                                textInputFocused: Bool, typingClaimed: Bool = false) -> Bool {
        guard !textInputFocused, !typingClaimed, !command, !control, !passingKeyCodes.contains(keyCode),
              let characters, let scalar = characters.unicodeScalars.first, characters.unicodeScalars.count == 1 else { return false }
        // AppKit's function keys (arrows, F1…F35, Home, …) use the private-use range U+F700…U+F8FF.
        if (0xF700...0xF8FF).contains(scalar.value) { return false }
        return !CharacterSet.controlCharacters.contains(scalar) && !CharacterSet.whitespacesAndNewlines.contains(scalar)
    }
}
