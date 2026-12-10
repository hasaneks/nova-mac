import Foundation

/// App uninstaller: pure rules for which apps Nova may list, which files under the Library folders
/// belong to an app, and what may go to the Trash. Nothing here touches the disk; the Mac scanner
/// lists folder entries itself and hands them in.

/// An installed app as the scanner read it from its bundle.
public struct UninstallApp: Identifiable, Hashable, Sendable {
    public var id: URL { url }
    public var name: String
    public var bundleID: String
    /// Signing team; nil for unsigned or ad-hoc signed apps.
    public var teamID: String?
    public var url: URL

    public init(name: String, bundleID: String, teamID: String? = nil, url: URL) {
        self.name = name
        self.bundleID = bundleID
        self.teamID = teamID
        self.url = url
    }
}

/// Where a leftover lives, in the order the page lists them.
public enum LeftoverCategory: String, CaseIterable, Identifiable, Sendable {
    case applicationSupport, caches, preferences, savedState, containers, groupContainers, httpStorages, webKit
    case logs, cookies, launchAgents, applicationScripts, launchDaemons, privilegedHelperTools
    public var id: String { rawValue }
}

public enum LeftoverConfidence: Equatable, Sendable {
    /// Named after the bundle identifier (or the team's group container for it).
    case exact
    /// Named after the app, or a vendor-wide group container; shown but not selected by default.
    case name
}

/// A Library folder whose direct children are checked against an app.
public struct LeftoverRoot: Equatable, Hashable, Sendable {
    public enum Kind: Equatable, Hashable, Sendable {
        /// Children named after the bundle identifier.
        case bundleID
        /// Property lists named after the bundle identifier (Preferences, ByHost, launch agents).
        case propertyList
        /// `<TEAM>.<identifier>` group containers.
        case groupContainer
    }

    public let category: LeftoverCategory
    /// Path components below the home folder (user domain) or below "/" (system domain).
    public let components: [String]
    /// A `/Library` folder: moving its items needs an administrator.
    public let isSystem: Bool
    public let kind: Kind
    /// Children named after the app (not its identifier) are offered here too.
    public let allowsNameMatch: Bool

    public var requiresAdmin: Bool { isSystem }

    public init(category: LeftoverCategory, components: [String], isSystem: Bool = false, kind: Kind = .bundleID,
                allowsNameMatch: Bool = false) {
        self.category = category
        self.components = components
        self.isSystem = isSystem
        self.kind = kind
        self.allowsNameMatch = allowsNameMatch
    }

    /// The folder on disk; nil when a component is unsafe.
    public func url(home: URL) -> URL? {
        guard !components.isEmpty, components.allSatisfy(CleanupRule.isSafeComponent) else { return nil }
        let base = isSystem ? URL(fileURLWithPath: "/", isDirectory: true) : home.standardizedFileURL
        return components.reduce(base) { $0.appendingPathComponent($1, isDirectory: true) }
    }
}

/// One child of a root as the scanner listed it.
public struct LeftoverEntry: Equatable, Sendable {
    public var url: URL
    public var isSymbolicLink: Bool
    public var name: String { url.lastPathComponent }

    public init(url: URL, isSymbolicLink: Bool) {
        self.url = url
        self.isSymbolicLink = isSymbolicLink
    }
}

/// A file or folder that belongs to the app.
public struct Leftover: Identifiable, Hashable, Sendable {
    public var id: URL { url }
    public var url: URL
    public var category: LeftoverCategory
    public var confidence: LeftoverConfidence
    public var requiresAdmin: Bool
    /// Allocated bytes; nil until measured, or when it could not be measured without extra access.
    public var size: Int64?
    /// Some files inside could not be read, so `size` is a lower bound.
    public var isPartial: Bool

    public init(url: URL, category: LeftoverCategory, confidence: LeftoverConfidence, requiresAdmin: Bool,
                size: Int64? = nil, isPartial: Bool = false) {
        self.url = url
        self.category = category
        self.confidence = confidence
        self.requiresAdmin = requiresAdmin
        self.size = size
        self.isPartial = isPartial
    }

    public var name: String { url.lastPathComponent }
    public var isSelectedByDefault: Bool { confidence == .exact }
}

public enum AppUninstallRules {
    /// Folders checked for every app, user domain first.
    public static let roots: [LeftoverRoot] = [
        LeftoverRoot(category: .applicationSupport, components: ["Library", "Application Support"], allowsNameMatch: true),
        LeftoverRoot(category: .caches, components: ["Library", "Caches"], allowsNameMatch: true),
        LeftoverRoot(category: .preferences, components: ["Library", "Preferences"], kind: .propertyList),
        LeftoverRoot(category: .preferences, components: ["Library", "Preferences", "ByHost"], kind: .propertyList),
        LeftoverRoot(category: .savedState, components: ["Library", "Saved Application State"]),
        LeftoverRoot(category: .containers, components: ["Library", "Containers"]),
        LeftoverRoot(category: .groupContainers, components: ["Library", "Group Containers"], kind: .groupContainer),
        LeftoverRoot(category: .httpStorages, components: ["Library", "HTTPStorages"]),
        LeftoverRoot(category: .webKit, components: ["Library", "WebKit"]),
        LeftoverRoot(category: .logs, components: ["Library", "Logs"], allowsNameMatch: true),
        LeftoverRoot(category: .cookies, components: ["Library", "Cookies"]),
        LeftoverRoot(category: .launchAgents, components: ["Library", "LaunchAgents"], kind: .propertyList),
        LeftoverRoot(category: .applicationScripts, components: ["Library", "Application Scripts"]),
        LeftoverRoot(category: .applicationSupport, components: ["Library", "Application Support"], isSystem: true, allowsNameMatch: true),
        LeftoverRoot(category: .caches, components: ["Library", "Caches"], isSystem: true, allowsNameMatch: true),
        LeftoverRoot(category: .preferences, components: ["Library", "Preferences"], isSystem: true, kind: .propertyList),
        LeftoverRoot(category: .launchAgents, components: ["Library", "LaunchAgents"], isSystem: true, kind: .propertyList),
        LeftoverRoot(category: .launchDaemons, components: ["Library", "LaunchDaemons"], isSystem: true, kind: .propertyList),
        LeftoverRoot(category: .privilegedHelperTools, components: ["Library", "PrivilegedHelperTools"], isSystem: true)
    ]

    /// App names too generic to stand for one app's folder.
    public static let genericNames: Set<String> = [
        "notes", "music", "photos", "mail", "safari", "google", "apple", "microsoft", "adobe", "common", "shared",
        "data", "cache", "caches", "logs", "temp", "default", "config", "settings", "preferences", "support",
        "files", "documents", "downloads", "desktop", "library", "application", "applications", "app", "apps",
        "update", "updates", "updater", "helper", "helpers", "plugins", "plug-ins", "extensions", "crashreporter",
        "crash reports", "diagnostics", "backup", "backups", "sync", "cloud", "user", "users", "system", "tools",
        "mozilla", "chrome", "firefox", "code", "electron", "java", "python", "node", "steam", "games", "fonts",
        "calendar", "contacts", "messages", "maps", "reminders", "books", "news", "stocks", "weather", "clock",
        "home", "tv", "podcasts", "preview", "finder", "terminal", "xcode", "keychains", "accounts", "metadata",
        "containers", "group containers", "webkit", "cookies", "httpstorages", "launchagents", "launchdaemons"
    ]

    static let minimumNameLength = 4

    /// A well-formed reverse-DNS identifier: at least two non-empty parts, nothing that walks paths.
    public static func isValidBundleID(_ bundleID: String) -> Bool {
        let parts = bundleID.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count >= 2 && parts.allSatisfy { !$0.isEmpty } && CleanupRule.isSafeComponent(bundleID)
            && !bundleID.contains(" ")
    }

    public static func isApple(_ bundleID: String) -> Bool {
        let id = bundleID.lowercased()
        return id == "com.apple" || id.hasPrefix("com.apple.")
    }

    /// Nova and its own extensions are never listed or touched.
    public static func isOwn(_ bundleID: String, own: String?) -> Bool {
        guard let own, !own.isEmpty else { return false }
        let id = bundleID.lowercased(), mine = own.lowercased()
        return id == mine || id.hasPrefix(mine + ".")
    }

    static func isInsideSystem(_ url: URL) -> Bool {
        let path = url.standardizedFileURL.path
        return path == "/System" || path.hasPrefix("/System/")
    }

    /// Whether the app may appear in the list at all.
    public static func isListable(_ app: UninstallApp, own: String?) -> Bool {
        isValidBundleID(app.bundleID) && !isApple(app.bundleID) && !isOwn(app.bundleID, own: own)
            && app.url.isFileURL && app.url.pathExtension.lowercased() == "app" && !isInsideSystem(app.url)
            && !app.url.standardizedFileURL.pathComponents.contains("..")
    }

    /// Folders an app bundle may be moved from: the Applications folders, or anywhere in the home
    /// folder outside its Library.
    public static func mayMoveAppToTrash(_ app: UninstallApp, resolved: URL?, isSymbolicLink: Bool, home: URL,
                                         own: String?) -> Bool {
        guard isListable(app, own: own), !isSymbolicLink else { return false }
        func allowed(_ url: URL) -> Bool {
            let home = home.standardizedFileURL
            let library = home.appendingPathComponent("Library", isDirectory: true)
            // Never an app nested inside another bundle.
            let parents = url.standardizedFileURL.deletingLastPathComponent().pathComponents
            if parents.contains(where: { $0.lowercased().hasSuffix(".app") }) { return false }
            if CleanupRule.isInside(url, root: URL(fileURLWithPath: "/Applications", isDirectory: true)) { return true }
            return CleanupRule.isInside(url, root: home) && !CleanupRule.isInside(url, root: library, allowRoot: true)
                && !isInsideSystem(url)
        }
        guard allowed(app.url) else { return false }
        if let resolved { guard allowed(resolved), !isInsideSystem(resolved) else { return false } }
        return true
    }

    /// Children of `root` that belong to `app`. `installedBundleIDs` lets a more specific installed
    /// app keep its own files ("com.example.app.pro" is not "com.example.app"'s leftover).
    public static func leftovers(for app: UninstallApp, root: LeftoverRoot, entries: [LeftoverEntry], home: URL,
                                 own: String?, installedBundleIDs: Set<String> = []) -> [Leftover] {
        guard isValidBundleID(app.bundleID), !isApple(app.bundleID), !isOwn(app.bundleID, own: own),
              let rootURL = root.url(home: home) else { return [] }
        let others = installedBundleIDs.map { $0.lowercased() }.filter { $0 != app.bundleID.lowercased() }
        var seen: Set<String> = []
        var result: [Leftover] = []
        for entry in entries {
            guard let confidence = match(entry, app: app, root: root, rootURL: rootURL, others: others) else { continue }
            guard seen.insert(entry.url.standardizedFileURL.path).inserted else { continue }
            result.append(Leftover(url: entry.url, category: root.category, confidence: confidence, requiresAdmin: root.requiresAdmin))
        }
        return result
    }

    /// Final gate before an item goes to the Trash: still a direct, real child of its root that
    /// matches the app, also after resolving links.
    public static func mayMoveToTrash(_ leftover: Leftover, app: UninstallApp, root: LeftoverRoot, resolved: URL?,
                                      resolvedRoot: URL?, isSymbolicLink: Bool, home: URL, own: String?,
                                      installedBundleIDs: Set<String> = []) -> Bool {
        guard root.category == leftover.category, root.requiresAdmin == leftover.requiresAdmin else { return false }
        let entry = LeftoverEntry(url: leftover.url, isSymbolicLink: isSymbolicLink)
        guard leftovers(for: app, root: root, entries: [entry], home: home, own: own,
                        installedBundleIDs: installedBundleIDs).first?.url == leftover.url else { return false }
        if let resolved {
            guard let base = resolvedRoot ?? root.url(home: home), CleanupRule.isInside(resolved, root: base),
                  !isInsideSystem(resolved) else { return false }
        }
        return true
    }

    // MARK: Matching

    private static func match(_ entry: LeftoverEntry, app: UninstallApp, root: LeftoverRoot, rootURL: URL,
                              others: [String]) -> LeftoverConfidence? {
        let name = entry.name
        guard !entry.isSymbolicLink, CleanupRule.isSafeComponent(name), entry.url.isFileURL,
              !entry.url.pathComponents.contains(".."),
              CleanupRule.isInside(entry.url, root: rootURL),
              entry.url.standardizedFileURL.deletingLastPathComponent().path == rootURL.standardizedFileURL.path,
              !isInsideSystem(entry.url),
              !CleanupRule.privacyProtectedNames.contains(name),
              !CleanupRule.ignoredNames.contains(name.lowercased()),
              !isApple(name) else { return nil }
        let lower = name.lowercased()
        let id = app.bundleID.lowercased()
        switch root.kind {
        case .bundleID:
            if matchesIdentifier(lower, id: id, others: others) { return .exact }
        case .propertyList:
            guard lower.hasSuffix(".plist") else { break }
            if matchesIdentifier(String(lower.dropLast(6)), id: id, others: others) { return .exact }
        case .groupContainer:
            return groupContainerMatch(lower, id: id, team: app.teamID?.lowercased(), others: others)
        }
        if root.allowsNameMatch, matchesName(name, app: app) { return .name }
        return nil
    }

    /// `name` is the identifier itself or an item below it (`<id>.savedState`, `<id>.binarycookies`,
    /// `<id>.<host UUID>`), and no other installed app owns it more specifically.
    private static func matchesIdentifier(_ name: String, id: String, others: [String]) -> Bool {
        guard name == id || name.hasPrefix(id + ".") else { return false }
        let moreSpecific = others.contains { other in
            other.count > id.count && (name == other || name.hasPrefix(other + "."))
        }
        return !moreSpecific
    }

    /// `<TEAM>.<id>` (or an item below it) is the app's own; `<TEAM>.<vendor prefix of id>` is shared
    /// with the vendor's other apps, so it is offered but not selected.
    private static func groupContainerMatch(_ name: String, id: String, team: String?, others: [String]) -> LeftoverConfidence? {
        guard let team, !team.isEmpty, name.hasPrefix(team + ".") else { return nil }
        let rest = String(name.dropFirst(team.count + 1))
        guard isValidBundleID(rest) else { return nil }
        if matchesIdentifier(rest, id: id, others: others) { return .exact }
        if id.hasPrefix(rest + ".") { return .name }
        return nil
    }

    private static func matchesName(_ entryName: String, app: UninstallApp) -> Bool {
        let appName = app.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard appName.count >= minimumNameLength, !genericNames.contains(appName.lowercased()) else { return false }
        return entryName.compare(appName, options: [.caseInsensitive]) == .orderedSame
    }
}

/// A finished uninstall, item by item.
public struct UninstallReport: Equatable, Sendable {
    public enum Outcome: Equatable, Sendable { case trashed, failed, skipped }

    public struct Item: Identifiable, Equatable, Sendable {
        public var id: URL { url }
        public var url: URL
        public var outcome: Outcome
        public var size: Int64?
        public init(url: URL, outcome: Outcome, size: Int64? = nil) {
            self.url = url
            self.outcome = outcome
            self.size = size
        }
    }

    public var appName: String
    public var items: [Item]

    public init(appName: String, items: [Item]) {
        self.appName = appName
        self.items = items
    }

    public func count(_ outcome: Outcome) -> Int { items.filter { $0.outcome == outcome }.count }
    public var trashedBytes: Int64 { items.filter { $0.outcome == .trashed }.reduce(0) { $0 + max(0, $1.size ?? 0) } }
}
