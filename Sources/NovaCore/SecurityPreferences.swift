import Foundation

/// How long Nova stays unlocked once the user has authenticated.
public enum NovaRelock: String, Codable, CaseIterable, Sendable {
    case oneMinute, fiveMinutes, fifteenMinutes, oneHour
    /// Only sleep, display sleep, a screen lock or a session switch lock Nova again.
    case onSleep

    /// Idle seconds after which Nova locks again; `nil` means idle time never locks.
    public var idleSeconds: TimeInterval? {
        switch self {
        case .oneMinute: 60
        case .fiveMinutes: 5 * 60
        case .fifteenMinutes: 15 * 60
        case .oneHour: 60 * 60
        case .onSleep: nil
        }
    }
}

/// Nova's own app lock. It gates Nova's surfaces only; it never claims to lock the Mac.
public struct SecurityPreferences: Codable, Equatable, Sendable {
    public var lockEnabled: Bool
    public var relock: NovaRelock
    /// While locked, private content (notes, AI, health, music, home, clipboard…) stays hidden everywhere.
    public var protectsPrivateContent: Bool
    /// While locked, Settings and Studio show only the unlock button.
    public var protectsSettings: Bool
    /// Bundle IDs that Nova hides behind its app curtain while locked. A curtain against casual
    /// access, not process-level security: it never blocks launches or background work.
    public private(set) var shieldedApps: [String]
    /// Webcam face unlock for Nova's lock and app curtain; Touch ID or the password always remain.
    public var faceUnlock: Bool
    public var faceStrictness: FaceMatchStrictness

    public static let maxShieldedApps = 64
    /// Nova itself and the system's login and security UI are never shielded.
    public static let unshieldableApps: Set<String> = ["com.limoncreatif.nova", "com.apple.loginwindow", "com.apple.SecurityAgent"]

    public init(lockEnabled: Bool = false, relock: NovaRelock = .fiveMinutes,
                protectsPrivateContent: Bool = true, protectsSettings: Bool = true, shieldedApps: [String] = [],
                faceUnlock: Bool = false, faceStrictness: FaceMatchStrictness = .balanced) {
        self.lockEnabled = lockEnabled; self.relock = relock
        self.faceUnlock = faceUnlock; self.faceStrictness = faceStrictness
        self.protectsPrivateContent = protectsPrivateContent; self.protectsSettings = protectsSettings
        self.shieldedApps = []
        shieldedApps.forEach { shield($0) }
    }
    public func shields(_ bundleID: String) -> Bool { shieldedApps.contains(bundleID) }
    public mutating func shield(_ bundleID: String) {
        guard Self.isValidBundleID(bundleID), !Self.unshieldableApps.contains(bundleID), !shields(bundleID),
              shieldedApps.count < Self.maxShieldedApps else { return }
        shieldedApps.append(bundleID)
    }
    public mutating func unshield(_ bundleID: String) { shieldedApps.removeAll { $0 == bundleID } }
    static func isValidBundleID(_ value: String) -> Bool {
        !value.isEmpty && value.count <= 255
            && value.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) || $0 == "." || $0 == "-" || $0 == "_" }
    }
    private enum CodingKeys: String, CodingKey { case lockEnabled, relock, protectsPrivateContent, protectsSettings, shieldedApps, faceUnlock, faceStrictness }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = SecurityPreferences()
        lockEnabled = (try? values.decodeIfPresent(Bool.self, forKey: .lockEnabled)) ?? defaults.lockEnabled
        relock = (try? values.decodeIfPresent(NovaRelock.self, forKey: .relock)) ?? defaults.relock
        protectsPrivateContent = (try? values.decodeIfPresent(Bool.self, forKey: .protectsPrivateContent)) ?? defaults.protectsPrivateContent
        protectsSettings = (try? values.decodeIfPresent(Bool.self, forKey: .protectsSettings)) ?? defaults.protectsSettings
        faceUnlock = (try? values.decodeIfPresent(Bool.self, forKey: .faceUnlock)) ?? defaults.faceUnlock
        faceStrictness = (try? values.decodeIfPresent(FaceMatchStrictness.self, forKey: .faceStrictness)) ?? defaults.faceStrictness
        shieldedApps = []
        ((try? values.decodeIfPresent([String].self, forKey: .shieldedApps)) ?? []).forEach { shield($0) }
    }
}

/// Something that may end an unlocked Nova session.
public enum NovaLockEvent: Equatable, Sendable {
    case systemSleep, screensSleep, sessionResigned, screenLocked, appLaunch
    case idle(seconds: TimeInterval)
}

/// Pure lock decisions, kept apart from LocalAuthentication so they can be tested.
public enum NovaLockPolicy {
    public static func shouldRelock(after event: NovaLockEvent, preferences: SecurityPreferences) -> Bool {
        guard preferences.lockEnabled else { return false }
        switch event {
        case .systemSleep, .screensSleep, .sessionResigned, .screenLocked, .appLaunch: return true
        case .idle(let seconds):
            guard let limit = preferences.relock.idleSeconds else { return false }
            return seconds >= limit
        }
    }
    public static func hidesPrivateContent(_ preferences: SecurityPreferences, unlocked: Bool) -> Bool {
        preferences.lockEnabled && preferences.protectsPrivateContent && !unlocked
    }
    public static func gatesSettings(_ preferences: SecurityPreferences, unlocked: Bool) -> Bool {
        preferences.lockEnabled && preferences.protectsSettings && !unlocked
    }
    public static func curtains(_ bundleID: String?, preferences: SecurityPreferences, unlocked: Bool) -> Bool {
        guard let bundleID else { return false }
        return preferences.lockEnabled && !unlocked && preferences.shields(bundleID)
    }
    /// Turning the lock on, or loosening it while it is on, needs a fresh authentication;
    /// tightening it never does, so a locked-out Mac can always hide more.
    public static func changeNeedsAuthentication(from old: SecurityPreferences, to new: SecurityPreferences) -> Bool {
        if !old.lockEnabled { return new.lockEnabled }
        if !new.lockEnabled { return true }
        if old.protectsPrivateContent && !new.protectsPrivateContent { return true }
        if old.protectsSettings && !new.protectsSettings { return true }
        if !Set(old.shieldedApps).isSubset(of: Set(new.shieldedApps)) { return true }
        if !old.faceUnlock && new.faceUnlock { return true }
        if old.faceStrictness == .strict && new.faceStrictness != .strict { return true }
        let oldIdle = old.relock.idleSeconds ?? .infinity, newIdle = new.relock.idleSeconds ?? .infinity
        return newIdle > oldIdle
    }
}
