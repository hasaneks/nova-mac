import AppKit
import Quartz

/// Shows a history image large in a Quick Look view (`QLPreviewView`) in Nova's own floating window, so it
/// works from the non-activating notch panel. A screenshot whose file still exists is shown from that file;
/// other images from a private temporary copy (folder 0700, file 0600) deleted when the window closes.
@MainActor final class ClipboardPreview: NSObject, NSWindowDelegate {
    static let shared = ClipboardPreview()
    private var window: NSPanel?
    private var temporaryFile: URL?

    private static var temporaryFolder: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("NovaClipboardPreview", isDirectory: true)
    }

    @discardableResult func show(_ entry: ClipboardEntry) -> Bool {
        let store = ClipboardStore.shared
        guard entry.kind == .image, let url = store.sourceFileURL(for: entry) ?? temporaryCopy(of: entry) else { return false }
        let panel = window ?? makeWindow()
        guard let view = panel.contentView as? QLPreviewView else { return false }
        view.previewItem = url as NSURL
        panel.title = url == temporaryFile ? NotchClipboardRow.kindName(.image) : FileManager.default.displayName(atPath: url.path)
        size(panel, for: entry)
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
        return true
    }

    private func makeWindow() -> NSPanel {
        let panel = PreviewPanel(contentRect: NSRect(x: 0, y: 0, width: 720, height: 480),
                                 styleMask: [.titled, .closable, .resizable, .fullSizeContentView, .utilityWindow],
                                 backing: .buffered, defer: true)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.titlebarAppearsTransparent = true
        panel.contentView = QLPreviewView(frame: panel.contentRect(forFrameRect: panel.frame), style: .normal)
        panel.delegate = self
        window = panel
        return panel
    }

    /// Fits the image into most of the screen under the pointer, centered.
    private func size(_ panel: NSPanel, for entry: ClipboardEntry) {
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main else { return }
        let area = screen.visibleFrame.insetBy(dx: screen.visibleFrame.width * 0.12, dy: screen.visibleFrame.height * 0.12)
        let width = CGFloat(entry.imageWidth ?? 1600) / max(1, screen.backingScaleFactor)
        let height = CGFloat(entry.imageHeight ?? 1000) / max(1, screen.backingScaleFactor)
        let scale = min(1, area.width / max(1, width), area.height / max(1, height))
        let content = NSSize(width: max(320, width * scale), height: max(220, height * scale))
        var frame = panel.frameRect(forContentRect: NSRect(origin: .zero, size: content))
        frame.origin = NSPoint(x: area.midX - frame.width / 2, y: area.midY - frame.height / 2)
        panel.setFrame(frame, display: true)
    }

    private func temporaryCopy(of entry: ClipboardEntry) -> URL? {
        guard let data = ClipboardStore.shared.imageData(for: entry) else { return nil }
        removeTemporaryFile()
        let manager = FileManager.default, folder = Self.temporaryFolder
        try? manager.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let url = folder.appendingPathComponent(UUID().uuidString + ".png")
        guard manager.createFile(atPath: url.path, contents: data, attributes: [.posixPermissions: 0o600]) else { return nil }
        temporaryFile = url
        return url
    }

    private func removeTemporaryFile() {
        guard let temporaryFile else { return }
        try? FileManager.default.removeItem(at: temporaryFile)
        self.temporaryFile = nil
    }

    func windowWillClose(_ notification: Notification) {
        (window?.contentView as? QLPreviewView)?.previewItem = nil
        removeTemporaryFile()
    }

    /// Escape closes the preview like Quick Look.
    private final class PreviewPanel: NSPanel {
        override var canBecomeKey: Bool { true }
        override func cancelOperation(_ sender: Any?) { close() }
    }
}
