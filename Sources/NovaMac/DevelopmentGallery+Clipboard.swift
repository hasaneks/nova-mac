#if DEBUG
import AppKit
import SwiftUI

/// Debug gallery only: the Clipboard tab with fixture entries in a store that never persists or reads
/// the pasteboard, written as `notch-expanded-clipboard*.png` (empty, list, private).
@MainActor enum ClipboardGallery {
    static func render(store: AppStore, shot: (String, Bool, Bool, NotchTab?, Date?, Bool, Bool) -> Void) {
        let original = store.document.notch
        let live = ClipboardStore.shared
        var notch = original
        notch.enabledContents.append(.clipboard)
        store.setNotchPreferences(notch)
        let fixture = ClipboardStore(directory: FileManager.default.temporaryDirectory
            .appendingPathComponent("NovaClipboard-\(UUID().uuidString)", isDirectory: true), persistent: false)
        ClipboardStore.shared = fixture
        shot("notch-expanded-clipboard-empty", true, false, .module(.clipboard), nil, false, false)
        let now = Date()
        let image = ClipboardEntry(kind: .image, createdAt: now.addingTimeInterval(-25 * 60), imageWidth: 1920, imageHeight: 1080,
                                   ocrText: "Fatura", sourceBundleID: "com.apple.Preview", sourceName: "Preview",
                                   byteCount: 1, fingerprint: "image:fixture")
        let screenshot = ClipboardEntry(kind: .image, createdAt: now.addingTimeInterval(-90), imageWidth: 3024, imageHeight: 1964,
                                        sourceBundleID: ClipboardCoordinator.screenshotAppBundleID, sourceName: "Screenshot",
                                        origin: .screenshot, sourcePath: "/tmp/Screenshot.png",
                                        byteCount: 1, fingerprint: "image:screenshot")
        let entries = [
            screenshot,
            ClipboardEntry(kind: .text, createdAt: now.addingTimeInterval(-3 * 86_400), pinned: true,
                           text: "Toplantı notları: yeni pano sekmesi ve OCR araması", sourceBundleID: "com.apple.Notes",
                           sourceName: "Notes", byteCount: 1, fingerprint: "text:1"),
            ClipboardEntry(kind: .link, createdAt: now.addingTimeInterval(-20),
                           text: "https://developer.apple.com/documentation/appkit/nspasteboard",
                           sourceBundleID: "com.apple.Safari", sourceName: "Safari", byteCount: 1, fingerprint: "link:1"),
            ClipboardEntry(kind: .text, createdAt: now.addingTimeInterval(-8 * 60), text: "let changeCount = NSPasteboard.general.changeCount",
                           sourceBundleID: "com.apple.dt.Xcode", sourceName: "Xcode", byteCount: 1, fingerprint: "text:2"),
            image,
            ClipboardEntry(kind: .files, createdAt: now.addingTimeInterval(-2 * 3600),
                           filePaths: ["/Applications/Safari.app", "/System/Library/CoreServices/Finder.app"],
                           sourceBundleID: "com.apple.finder", sourceName: "Finder", byteCount: 1, fingerprint: "files:1")
        ]
        var thumbnails: [UUID: NSImage] = [:]
        if let artwork = DevelopmentGallery.galleryArtwork() {
            thumbnails[image.id] = NSImage(cgImage: artwork, size: NSSize(width: 28, height: 28))
            thumbnails[screenshot.id] = NSImage(cgImage: artwork, size: NSSize(width: 28, height: 28))
        }
        fixture.galleryFixture(entries, thumbnails: thumbnails)
        shot("notch-expanded-clipboard", true, false, .module(.clipboard), nil, false, false)
        var hidden = notch
        hidden.hideSensitiveData = true
        store.setNotchPreferences(hidden)
        shot("notch-expanded-clipboard-private", true, false, .module(.clipboard), nil, false, false)
        ClipboardStore.shared = live
        store.setNotchPreferences(original)
    }
}
#endif
