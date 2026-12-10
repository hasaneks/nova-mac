import AppKit

/// Optional menu bar tidy-up with public `NSStatusItem` only: a divider and a chevron. Icons the user
/// ⌘-drags to the left of the divider slide out of view while it is collapsed; the chevron shows them
/// again and they hide once more after a short while. Other apps' items are never moved or read.
@MainActor final class MenuBarSeparator: NSObject {
    static let shared = MenuBarSeparator()
    static let defaultsKey = "menuBarSeparator.enabled"
    /// Wide enough to push every item left of the divider past the screen edge.
    private static let collapsedLength: CGFloat = 10_000
    private static let hideDelay: TimeInterval = 15

    private var chevron: NSStatusItem?
    private var divider: NSStatusItem?
    private var hideTask: Task<Void, Never>?
    private(set) var isCollapsed = true

    var isEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: Self.defaultsKey) }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.defaultsKey)
            newValue ? install() : uninstall()
        }
    }

    func start() { if isEnabled { install() } }

    private func install() {
        guard chevron == nil else { return }
        // Created first, so it sits to the right of the divider; autosave names keep the user's placement.
        let chevron = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        chevron.autosaveName = "NovaMenuBarChevron"
        chevron.button?.target = self
        chevron.button?.action = #selector(toggle)
        chevron.button?.setAccessibilityLabel(L("menuBar.separator.toggle"))
        chevron.button?.toolTip = L("menuBar.separator.toggle")
        let divider = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        divider.autosaveName = "NovaMenuBarDivider"
        divider.button?.image = NSImage(systemSymbolName: "line.diagonal", accessibilityDescription: L("menuBar.separator.divider"))
        divider.button?.appearsDisabled = true
        self.chevron = chevron
        self.divider = divider
        setCollapsed(true)
    }

    private func uninstall() {
        hideTask?.cancel()
        [chevron, divider].compactMap { $0 }.forEach(NSStatusBar.system.removeStatusItem)
        chevron = nil
        divider = nil
    }

    @objc private func toggle() { setCollapsed(!isCollapsed) }

    private func setCollapsed(_ collapsed: Bool) {
        isCollapsed = collapsed
        divider?.length = collapsed ? Self.collapsedLength : NSStatusItem.variableLength
        // The divider's own mark only shows while open, so the user can see where to drag icons.
        divider?.button?.image?.isTemplate = true
        divider?.button?.isHidden = collapsed
        chevron?.button?.image = NSImage(systemSymbolName: collapsed ? "chevron.left" : "chevron.right",
                                         accessibilityDescription: L("menuBar.separator.toggle"))
        hideTask?.cancel()
        guard !collapsed else { return }
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.hideDelay))
            guard !Task.isCancelled else { return }
            self?.setCollapsed(true)
        }
    }
}
