import Foundation
import Testing
@testable import NovaCore

private let home = URL(fileURLWithPath: "/Users/tester", isDirectory: true)
private let own = "com.limoncreatif.nova"
private let slack = UninstallApp(name: "Slack", bundleID: "com.tinyspeck.slackmacgap", teamID: "BQR82RBBHL",
                                 url: URL(fileURLWithPath: "/Applications/Slack.app"))

private func root(_ category: LeftoverCategory, system: Bool = false, components: [String]? = nil) -> LeftoverRoot {
    AppUninstallRules.roots.first {
        $0.category == category && $0.isSystem == system && (components == nil || $0.components == components)
    }!
}

private func entries(_ root: LeftoverRoot, _ names: [String], symlink: Bool = false) -> [LeftoverEntry] {
    let base = root.url(home: home)!
    return names.map { LeftoverEntry(url: base.appendingPathComponent($0), isSymbolicLink: symlink) }
}

private func matched(_ root: LeftoverRoot, _ names: [String], symlink: Bool = false,
                     installed: Set<String> = []) -> [String: LeftoverConfidence] {
    matched(slack, root, names, symlink: symlink, installed: installed)
}

private func matched(_ app: UninstallApp, _ root: LeftoverRoot, _ names: [String], symlink: Bool = false,
                     installed: Set<String> = []) -> [String: LeftoverConfidence] {
    let found = AppUninstallRules.leftovers(for: app, root: root, entries: entries(root, names, symlink: symlink), home: home,
                                            own: own, installedBundleIDs: installed)
    return Dictionary(uniqueKeysWithValues: found.map { ($0.name, $0.confidence) })
}

@Test func appUninstallMatchesExactAndPrefixedIdentifiers() {
    let support = root(.applicationSupport)
    let found = matched(support, ["com.tinyspeck.slackmacgap", "com.tinyspeck.slackmacgap.ShipIt",
                                  "com.tinyspeck.slackmacgapX", "com.tinyspeck", "org.other.app"])
    #expect(found == ["com.tinyspeck.slackmacgap": .exact, "com.tinyspeck.slackmacgap.ShipIt": .exact])
    // Case differences in the folder name still match the identifier.
    #expect(matched(root(.caches), ["COM.TinySpeck.SlackMacGap"]) == ["COM.TinySpeck.SlackMacGap": .exact])
    #expect(matched(root(.savedState), ["com.tinyspeck.slackmacgap.savedState"]).count == 1)
    #expect(matched(root(.cookies), ["com.tinyspeck.slackmacgap.binarycookies"]).count == 1)
}

@Test func appUninstallPropertyListsAndByHost() {
    let prefs = root(.preferences, components: ["Library", "Preferences"])
    #expect(matched(prefs, ["com.tinyspeck.slackmacgap.plist", "com.tinyspeck.slackmacgap", "com.tinyspeck.plist"])
            == ["com.tinyspeck.slackmacgap.plist": .exact])
    let byHost = root(.preferences, components: ["Library", "Preferences", "ByHost"])
    let uuid = "com.tinyspeck.slackmacgap.6F1D2C3B-1111-2222-3333-444455556666.plist"
    #expect(matched(byHost, [uuid, "com.other.6F1D.plist"]) == [uuid: .exact])
    let agents = root(.launchAgents)
    #expect(matched(agents, ["com.tinyspeck.slackmacgap.helper.plist", "com.tinyspeck.slackmacgap.helper"]).count == 1)
}

@Test func appUninstallNameMatchesOnlyWholeNamesInAllowedFolders() {
    #expect(matched(root(.applicationSupport), ["Slack", "slack", "SlackHelper", "Slack Beta"]) == ["Slack": .name, "slack": .name])
    #expect(matched(root(.logs), ["Slack"]) == ["Slack": .name])
    // Containers and preferences never match by name.
    #expect(matched(root(.containers), ["Slack"]).isEmpty)
    #expect(matched(root(.preferences, components: ["Library", "Preferences"]), ["Slack.plist"]).isEmpty)
    // Too short.
    let short = UninstallApp(name: "Bob", bundleID: "com.example.bob", url: URL(fileURLWithPath: "/Applications/Bob.app"))
    #expect(matched(short, root(.applicationSupport), ["Bob"]).isEmpty)
}

@Test func appUninstallRejectsGenericNames() {
    for name in ["Notes", "Music", "Google", "Microsoft", "Adobe", "Common", "Photos", "Mail", "Safari", "Apple"] {
        let app = UninstallApp(name: name, bundleID: "com.thirdparty.\(name.lowercased())",
                               url: URL(fileURLWithPath: "/Applications/\(name).app"))
        #expect(matched(app, root(.applicationSupport), [name]).isEmpty, "\(name)")
        // The identifier still matches.
        #expect(matched(app, root(.applicationSupport), [app.bundleID]).count == 1)
    }
}

@Test func appUninstallRejectsAppleOwnAndInvalidApps() {
    let notes = UninstallApp(name: "Stickies", bundleID: "com.apple.Stickies", url: URL(fileURLWithPath: "/Applications/Stickies.app"))
    #expect(matched(notes, root(.applicationSupport), ["com.apple.Stickies", "Stickies"]).isEmpty)
    #expect(!AppUninstallRules.isListable(notes, own: own))
    let nova = UninstallApp(name: "Nova", bundleID: own, url: URL(fileURLWithPath: "/Applications/Nova.app"))
    #expect(!AppUninstallRules.isListable(nova, own: own))
    #expect(matched(nova, root(.caches), [own]).isEmpty)
    let widgets = UninstallApp(name: "Widgets", bundleID: own + ".widgets", url: URL(fileURLWithPath: "/Applications/W.app"))
    #expect(!AppUninstallRules.isListable(widgets, own: own))
    for id in ["", "single", "com..x", "../etc", "com.x/y", "com.x y"] {
        let bad = UninstallApp(name: "Thing", bundleID: id, url: URL(fileURLWithPath: "/Applications/Thing.app"))
        #expect(matched(bad, root(.caches), [id.isEmpty ? "x" : id]).isEmpty)
        #expect(!AppUninstallRules.isListable(bad, own: own))
    }
    let system = UninstallApp(name: "Thing", bundleID: "com.example.thing", url: URL(fileURLWithPath: "/System/Applications/Thing.app"))
    #expect(!AppUninstallRules.isListable(system, own: own))
    #expect(AppUninstallRules.isListable(slack, own: own))
    // Entries named for Apple are never offered, even under a matching name rule.
    let app = UninstallApp(name: "com.apple.thing", bundleID: "com.example.x", url: URL(fileURLWithPath: "/Applications/x.app"))
    #expect(matched(app, root(.applicationSupport), ["com.apple.thing"]).isEmpty)
}

@Test func appUninstallRejectsSymlinksAndEscapes() {
    let caches = root(.caches)
    #expect(matched(caches, ["com.tinyspeck.slackmacgap"], symlink: true).isEmpty)
    let base = caches.url(home: home)!
    let escapes = [
        LeftoverEntry(url: URL(fileURLWithPath: base.path + "/../com.tinyspeck.slackmacgap"), isSymbolicLink: false),
        LeftoverEntry(url: URL(fileURLWithPath: base.path + "/x/../com.tinyspeck.slackmacgap"), isSymbolicLink: false),
        LeftoverEntry(url: base.appendingPathComponent("deeper/com.tinyspeck.slackmacgap"), isSymbolicLink: false),
        LeftoverEntry(url: URL(fileURLWithPath: "/Users/other/Library/Caches/com.tinyspeck.slackmacgap"), isSymbolicLink: false),
        LeftoverEntry(url: URL(fileURLWithPath: "/System/Library/Caches/com.tinyspeck.slackmacgap"), isSymbolicLink: false)
    ]
    #expect(AppUninstallRules.leftovers(for: slack, root: caches, entries: escapes, home: home, own: own).isEmpty)
    // Unsafe root components never produce a folder.
    #expect(LeftoverRoot(category: .caches, components: ["Library", ".."]).url(home: home) == nil)
    #expect(LeftoverRoot(category: .caches, components: []).url(home: home) == nil)
}

@Test func appUninstallGroupContainerNeedsTeamAndIdentifier() {
    let groups = root(.groupContainers)
    let found = matched(groups, ["BQR82RBBHL.com.tinyspeck.slackmacgap", "BQR82RBBHL.com.tinyspeck",
                                 "BQR82RBBHL.slack", "OTHERTEAM1.com.tinyspeck.slackmacgap",
                                 "com.tinyspeck.slackmacgap", "group.com.tinyspeck.slackmacgap", "BQR82RBBHL.com"])
    #expect(found == ["BQR82RBBHL.com.tinyspeck.slackmacgap": .exact, "BQR82RBBHL.com.tinyspeck": .name])
    // Without a team ID nothing in Group Containers is offered.
    var unsigned = slack
    unsigned.teamID = nil
    #expect(matched(unsigned, groups, ["BQR82RBBHL.com.tinyspeck.slackmacgap"]).isEmpty)
}

@Test func appUninstallLeavesMoreSpecificInstalledAppsAlone() {
    let app = UninstallApp(name: "Editor", bundleID: "com.example.editor", url: URL(fileURLWithPath: "/Applications/Editor.app"))
    let found = matched(app, root(.containers), ["com.example.editor", "com.example.editor.pro", "com.example.editor.helper"],
                        installed: ["com.example.editor", "com.example.editor.pro"])
    #expect(found == ["com.example.editor": .exact, "com.example.editor.helper": .exact])
}

@Test func appUninstallDefaultSelectionAndSystemRoots() {
    let exact = Leftover(url: URL(fileURLWithPath: "/x"), category: .caches, confidence: .exact, requiresAdmin: false)
    let byName = Leftover(url: URL(fileURLWithPath: "/y"), category: .caches, confidence: .name, requiresAdmin: false)
    #expect(exact.isSelectedByDefault)
    #expect(!byName.isSelectedByDefault)
    let daemons = root(.launchDaemons, system: true)
    #expect(daemons.requiresAdmin)
    #expect(daemons.url(home: home)?.path == "/Library/LaunchDaemons")
    let found = AppUninstallRules.leftovers(for: slack, root: daemons, entries: entries(daemons, ["com.tinyspeck.slackmacgap.helper.plist"]),
                                            home: home, own: own)
    #expect(found.first?.requiresAdmin == true)
    #expect(AppUninstallRules.roots.filter { !$0.isSystem }.allSatisfy { !$0.requiresAdmin && $0.url(home: home)!.path.hasPrefix(home.path + "/Library/") })
}

@Test func appUninstallTrashGates() {
    let caches = root(.caches)
    let url = caches.url(home: home)!.appendingPathComponent("com.tinyspeck.slackmacgap")
    let item = Leftover(url: url, category: .caches, confidence: .exact, requiresAdmin: false)
    #expect(AppUninstallRules.mayMoveToTrash(item, app: slack, root: caches, resolved: url, resolvedRoot: nil,
                                             isSymbolicLink: false, home: home, own: own))
    #expect(!AppUninstallRules.mayMoveToTrash(item, app: slack, root: caches, resolved: url, resolvedRoot: nil,
                                              isSymbolicLink: true, home: home, own: own))
    // A link swapped in further up resolves elsewhere.
    #expect(!AppUninstallRules.mayMoveToTrash(item, app: slack, root: caches, resolved: URL(fileURLWithPath: "/etc/passwd"),
                                              resolvedRoot: nil, isSymbolicLink: false, home: home, own: own))
    #expect(!AppUninstallRules.mayMoveToTrash(item, app: slack, root: root(.logs), resolved: url, resolvedRoot: nil,
                                              isSymbolicLink: false, home: home, own: own))

    #expect(AppUninstallRules.mayMoveAppToTrash(slack, resolved: slack.url, isSymbolicLink: false, home: home, own: own))
    #expect(!AppUninstallRules.mayMoveAppToTrash(slack, resolved: slack.url, isSymbolicLink: true, home: home, own: own))
    var moved = slack
    moved.url = URL(fileURLWithPath: "/Users/tester/Downloads/Slack.app")
    #expect(AppUninstallRules.mayMoveAppToTrash(moved, resolved: nil, isSymbolicLink: false, home: home, own: own))
    for path in ["/Users/tester/Library/Slack.app", "/Applications/Other.app/Contents/Slack.app", "/opt/Slack.app",
                 "/System/Applications/Slack.app", "/Applications/Slack"] {
        moved.url = URL(fileURLWithPath: path)
        #expect(!AppUninstallRules.mayMoveAppToTrash(moved, resolved: nil, isSymbolicLink: false, home: home, own: own), "\(path)")
    }
    #expect(!AppUninstallRules.mayMoveAppToTrash(slack, resolved: URL(fileURLWithPath: "/System/Applications/Slack.app"),
                                                 isSymbolicLink: false, home: home, own: own))
}

@Test func appUninstallReportCounts() {
    let report = UninstallReport(appName: "Slack", items: [
        .init(url: URL(fileURLWithPath: "/a"), outcome: .trashed, size: 10),
        .init(url: URL(fileURLWithPath: "/b"), outcome: .trashed, size: nil),
        .init(url: URL(fileURLWithPath: "/c"), outcome: .failed, size: 5),
        .init(url: URL(fileURLWithPath: "/d"), outcome: .skipped)
    ])
    #expect(report.count(.trashed) == 2)
    #expect(report.count(.failed) == 1)
    #expect(report.trashedBytes == 10)
}
