// Spike tool for the notch notification mirror (see ROADMAP.md).
// Reads Notification Center banners through the documented Accessibility API and, on request,
// drives a banner's own inline Reply action. Not part of the app; nothing here ships.
//
//   ax-banner-probe check                         Accessibility trust and Notification Center pid
//   ax-banner-probe watch [--raw] [--out DIR]     Dump each new banner tree; text is masked unless --raw
//   ax-banner-probe reply --app NAME --text TEXT  Wait for NAME's next banner and reply with TEXT
//
// Masked dumps keep roles, subroles, identifiers, action names and button labels, and replace message
// text with its length, so they can become test fixtures. --raw output must never be committed.

import AppKit
import ApplicationServices
import Foundation

let notificationCenterBundleID = "com.apple.notificationcenterui"

// MARK: - Arguments

var arguments = Array(CommandLine.arguments.dropFirst())
let command = arguments.isEmpty ? "check" : arguments.removeFirst()

func option(_ name: String) -> String? {
    guard let index = arguments.firstIndex(of: name), index + 1 < arguments.count else { return nil }
    return arguments[index + 1]
}
let raw = arguments.contains("--raw")
let outDirectory = option("--out").map { URL(fileURLWithPath: $0, isDirectory: true) }

func log(_ line: String) {
    FileHandle.standardError.write((line + "\n").data(using: .utf8)!)
}

// MARK: - AX helpers

func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
}

func string(_ element: AXUIElement, _ name: String) -> String? {
    guard let value = attribute(element, name) else { return nil }
    if let text = value as? String { return text.isEmpty ? nil : text }
    if let attributed = value as? NSAttributedString { return attributed.string.isEmpty ? nil : attributed.string }
    return nil
}

func children(_ element: AXUIElement) -> [AXUIElement] {
    (attribute(element, kAXChildrenAttribute) as? [AXUIElement]) ?? []
}

func actionNames(_ element: AXUIElement) -> [String] {
    var names: CFArray?
    guard AXUIElementCopyActionNames(element, &names) == .success else { return [] }
    return (names as? [String]) ?? []
}

/// Custom actions read as "Name:Reply\nTarget:0x0\nSelector:(null)"; keep only the name.
func displayName(ofAction action: String) -> String {
    guard action.hasPrefix("Name:") else { return action }
    return String(action.dropFirst(5).prefix { $0 != "\n" })
}

func size(_ element: AXUIElement) -> CGSize? {
    guard let value = attribute(element, kAXSizeAttribute), CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
    var size = CGSize.zero
    return AXValueGetValue(value as! AXValue, .cgSize, &size) ? size : nil
}

// MARK: - Snapshot

/// One node of a banner tree. `text` fields are masked unless the probe runs with --raw.
struct Node: Codable {
    var depth: Int
    var role: String?
    var subrole: String?
    var identifier: String?
    var title: String?
    var value: String?
    var label: String?
    var actions: [String]
    var size: [Int]?
}

/// Controls keep their labels (they are UI, not message content); everything else is masked.
func masked(_ text: String?, role: String?) -> String? {
    guard let text else { return nil }
    if raw || role == "AXButton" || role == "AXMenuButton" || role == "AXCheckBox" { return text }
    return "‹\(text.count)›"
}

func snapshot(_ root: AXUIElement, maxDepth: Int = 14, maxNodes: Int = 400) -> [Node] {
    var nodes: [Node] = []
    func visit(_ element: AXUIElement, _ depth: Int) {
        guard depth <= maxDepth, nodes.count < maxNodes else { return }
        let role = string(element, kAXRoleAttribute)
        nodes.append(Node(
            depth: depth, role: role, subrole: string(element, kAXSubroleAttribute),
            identifier: string(element, kAXIdentifierAttribute),
            title: masked(string(element, kAXTitleAttribute), role: role),
            value: masked(string(element, kAXValueAttribute), role: role),
            label: masked(string(element, kAXDescriptionAttribute), role: role),
            actions: actionNames(element).map(displayName(ofAction:)),
            size: size(element).map { [Int($0.width), Int($0.height)] }))
        for child in children(element) { visit(child, depth + 1) }
    }
    visit(root, 0)
    return nodes
}

func render(_ nodes: [Node]) -> String {
    nodes.map { node in
        var parts = [node.role ?? "?"]
        if let subrole = node.subrole { parts.append("/" + subrole) }
        if let identifier = node.identifier { parts.append("#" + identifier) }
        if let title = node.title { parts.append("title=\(title)") }
        if let value = node.value { parts.append("value=\(value)") }
        if let label = node.label { parts.append("desc=\(label)") }
        let actions = node.actions.filter { !["AXShowMenu", "AXScrollToVisible"].contains($0) }
        if !actions.isEmpty { parts.append("actions=[\(actions.joined(separator: ", "))]") }
        if let size = node.size { parts.append("\(size[0])×\(size[1])") }
        return String(repeating: "  ", count: node.depth) + parts.joined(separator: " ")
    }.joined(separator: "\n")
}

/// Unmasked text of a subtree, used only in memory to match an app name.
func allText(_ element: AXUIElement, depth: Int = 0) -> String {
    guard depth < 14 else { return "" }
    let own = [kAXTitleAttribute, kAXValueAttribute, kAXDescriptionAttribute].compactMap { string(element, $0) }
    return (own + children(element).map { allText($0, depth: depth + 1) }).joined(separator: " ")
}

// MARK: - Notification Center

func notificationCenter() -> (pid: pid_t, element: AXUIElement)? {
    guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: notificationCenterBundleID).first
    else { return nil }
    return (app.processIdentifier, AXUIElementCreateApplication(app.processIdentifier))
}

func windows(_ app: AXUIElement) -> [AXUIElement] {
    (attribute(app, kAXWindowsAttribute) as? [AXUIElement]) ?? []
}

/// Elements that carry a custom action, which only banners do; the outermost one per banner.
func banners(in app: AXUIElement) -> [AXUIElement] {
    var found: [AXUIElement] = []
    func visit(_ element: AXUIElement, _ depth: Int) {
        guard depth < 14 else { return }
        if actionNames(element).contains(where: { $0.hasPrefix("Name:") }) { found.append(element); return }
        for child in children(element) { visit(child, depth + 1) }
    }
    for window in windows(app) { visit(window, 0) }
    return found
}

func requireSetup() -> (pid: pid_t, element: AXUIElement) {
    guard AXIsProcessTrusted() else {
        log("Accessibility izni yok. Sistem Ayarları › Gizlilik ve Güvenlik › Erişilebilirlik'te bu aracı çalıştıran uygulamayı (Terminal vb.) açın.")
        exit(2)
    }
    guard let center = notificationCenter() else { log("Bildirim Merkezi süreci bulunamadı."); exit(3) }
    return center
}

// MARK: - Commands

func check() {
    let trusted = AXIsProcessTrusted()
    let center = notificationCenter()
    print("macOS: \(ProcessInfo.processInfo.operatingSystemVersionString)")
    print("Accessibility: \(trusted ? "verildi" : "yok")")
    print("NotificationCenter pid: \(center.map { String($0.pid) } ?? "yok")")
    if trusted, let center {
        print("Pencere: \(windows(center.element).count), banner: \(banners(in: center.element).count)")
    }
}

func save(_ nodes: [Node], index: Int) {
    guard let outDirectory else { return }
    try? FileManager.default.createDirectory(at: outDirectory, withIntermediateDirectories: true)
    let version = ProcessInfo.processInfo.operatingSystemVersion
    let name = "banner-\(version.majorVersion).\(version.minorVersion)-\(index)\(raw ? "-RAW" : "").json"
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    if let data = try? encoder.encode(nodes) {
        try? data.write(to: outDirectory.appendingPathComponent(name))
        log("→ \(outDirectory.appendingPathComponent(name).path)")
    }
}

/// Polls rather than relying on AXObserver: on recent macOS the banner window is reused and
/// kAXCreatedNotification does not always fire. The spike also records which notifications do arrive.
func watch() {
    let center = requireSetup()
    var seen = Set<String>()
    var index = 0
    var observer: AXObserver?
    if AXObserverCreate(center.pid, { _, _, name, _ in log("[AXObserver] \(name)") }, &observer) == .success,
       let observer {
        for name in [kAXWindowCreatedNotification, kAXCreatedNotification, kAXUIElementDestroyedNotification,
                     kAXLayoutChangedNotification] {
            let result = AXObserverAddNotification(observer, center.element, name as CFString, nil)
            log("observer \(name): \(result == .success ? "ok" : "hata \(result.rawValue)")")
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
    }
    log("Banner bekleniyor… (Ctrl-C ile çık)")
    Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { _ in
        for banner in banners(in: center.element) {
            let nodes = snapshot(banner)
            let key = render(nodes.map { var node = $0; node.size = nil; return node }) + allText(banner)
            guard seen.insert(key).inserted else { continue }
            index += 1
            print("\n=== Banner \(index) — \(Date().formatted(date: .omitted, time: .standard)) ===")
            print(render(nodes))
            save(nodes, index: index)
        }
    }
    RunLoop.main.run()
}

func findReplyAction(_ element: AXUIElement) -> String? {
    actionNames(element).first { action in
        let name = displayName(ofAction: action).lowercased()
        return name.contains("reply") || name.contains("yanıtla") || name.contains("yanitla")
    }
}

func textInputs(in app: AXUIElement) -> [AXUIElement] {
    var found: [AXUIElement] = []
    func visit(_ element: AXUIElement, _ depth: Int) {
        guard depth < 16 else { return }
        if let role = string(element, kAXRoleAttribute), role == "AXTextField" || role == "AXTextArea" {
            found.append(element)
        }
        for child in children(element) { visit(child, depth + 1) }
    }
    for window in windows(app) { visit(window, 0) }
    return found
}

func sendButtons(in app: AXUIElement) -> [AXUIElement] {
    var found: [AXUIElement] = []
    func visit(_ element: AXUIElement, _ depth: Int) {
        guard depth < 16 else { return }
        if string(element, kAXRoleAttribute) == "AXButton" {
            let label = [string(element, kAXTitleAttribute), string(element, kAXDescriptionAttribute)]
                .compactMap { $0?.lowercased() }.joined(separator: " ")
            if label.contains("send") || label.contains("gönder") { found.append(element) }
        }
        for child in children(element) { visit(child, depth + 1) }
    }
    for window in windows(app) { visit(window, 0) }
    return found
}

func step(_ name: String, _ result: AXError) -> Bool {
    print("  \(result == .success ? "✓" : "✗") \(name)\(result == .success ? "" : " (AXError \(result.rawValue))")")
    return result == .success
}

/// Each step reports what AX accepted. A ✓ means the call was accepted, not that the message arrived:
/// confirm on the other device.
func reply() {
    guard let app = option("--app"), let text = option("--text"), !text.isEmpty else {
        log("Kullanım: ax-banner-probe reply --app WhatsApp --text \"deneme\""); exit(64)
    }
    let center = requireSetup()
    let alreadyVisible = Set(banners(in: center.element).map { allText($0) })
    log("\(app) için yeni banner bekleniyor… (Ctrl-C ile çık)")
    Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { timer in
        guard let banner = banners(in: center.element).first(where: {
            let text = allText($0)
            return !alreadyVisible.contains(text) && text.localizedCaseInsensitiveContains(app)
        }) else { return }
        timer.invalidate()
        print("\n=== Banner bulundu ===")
        print(render(snapshot(banner)))
        guard let action = findReplyAction(banner) else {
            print("  ✗ Yanıtla eylemi yok. Eylemler: \(actionNames(banner).map(displayName(ofAction:)))")
            exit(1)
        }
        guard step("Yanıtla eylemi: \(displayName(ofAction: action))",
                   AXUIElementPerformAction(banner, action as CFString)) else { exit(1) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            print("\n=== Yanıtla sonrası pencereler ===")
            for window in windows(center.element) { print(render(snapshot(window))) }
            guard let field = textInputs(in: center.element).first else {
                print("  ✗ Metin alanı Bildirim Merkezi'nde görünmedi"); exit(1)
            }
            _ = step("Odak", AXUIElementSetAttributeValue(field, kAXFocusedAttribute as CFString, kCFBooleanTrue))
            guard step("Metin yazıldı", AXUIElementSetAttributeValue(field, kAXValueAttribute as CFString,
                                                                     text as CFString)) else { exit(1) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                let confirmed = actionNames(field).contains(kAXConfirmAction)
                    && step("AXConfirm", AXUIElementPerformAction(field, kAXConfirmAction as CFString))
                if confirmed {
                    // Sent through the field itself.
                } else if let button = sendButtons(in: center.element).first {
                    _ = step("Gönder düğmesi", AXUIElementPerformAction(button, kAXPressAction as CFString))
                } else {
                    // Last resort: Return to the focused field. Records whether AX alone is enough.
                    let source = CGEventSource(stateID: .hidSystemState)
                    for down in [true, false] {
                        CGEvent(keyboardEventSource: source, virtualKey: 36, keyDown: down)?.postToPid(center.pid)
                    }
                    print("  • Return gönderildi (AX onayı ve Gönder düğmesi yoktu)")
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                    print("\nKarşı cihazda mesajın geldiğini doğrulayın.")
                    exit(0)
                }
            }
        }
    }
    RunLoop.main.run()
}

switch command {
case "check": check()
case "watch": watch()
case "reply": reply()
default:
    log("Komutlar: check | watch [--raw] [--out DIR] | reply --app NAME --text TEXT")
    exit(64)
}
