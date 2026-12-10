import AppKit
import SwiftUI

/// Keeps plain letters typed into Nova's Studio and Settings windows from ending in AppKit's alert beep when
/// no control takes them (SwiftUI's focusable controls answer only Space, Return, arrows and similar).
/// SwiftUI creates those windows, so they cannot override `noResponder(for:)`; one local key monitor drops a
/// printable key aimed at a registered window while nothing that takes typed keys has focus. Shortcuts, menus,
/// navigation keys and text fields are untouched (`KeyBeepPolicy`). The notch panel handles this itself.
/// Nothing about the key is kept or logged.
@MainActor enum KeyBeepGuard {
    private static var monitor: Any?
    private static let windows = NSHashTable<NSWindow>.weakObjects()

    #if DEBUG
    /// Keys a guard dropped and keyDowns that reached `noResponder(for:)`, for `--keybeep-probe`.
    static var probeSwallowed = 0
    static var probeNoResponder = 0
    #endif

    /// Installed with the first registered window; lives for the app.
    static func register(_ window: NSWindow) {
        windows.add(window)
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // AppKit documents monitor handlers on the main thread.
            let keep = MainActor.assumeIsolated { filter(event) != nil }
            return keep ? event : nil
        }
    }

    static func isRegistered(_ window: NSWindow) -> Bool { windows.contains(window) }

    /// Nil when the key is dropped.
    static func filter(_ event: NSEvent) -> NSEvent? {
        guard event.type == .keyDown, let window = event.window, windows.contains(window),
              window.attachedSheet == nil,
              KeyBeepPolicy.swallows(keyCode: Int(event.keyCode), characters: event.charactersIgnoringModifiers,
                                     command: event.modifierFlags.contains(.command),
                                     control: event.modifierFlags.contains(.control),
                                     textInputFocused: isTextInput(window.firstResponder)) else { return event }
        #if DEBUG
        probeSwallowed &+= 1
        #endif
        return nil
    }

    /// Whether the first responder takes typed keys itself. Only a responder known not to take them keeps a
    /// printable key from going on: the window, a SwiftUI hosting view or another plain view, and AppKit
    /// controls that answer only Space/arrows (buttons, sliders, steppers, segmented controls, switches, color
    /// wells, path controls). Everything else is a receiver: text views and field editors, text fields (search,
    /// combo box, token field), date pickers, lists and browsers (type-to-select), any `NSTextInputClient` and any
    /// other control that accepts first responder.
    static func isTextInput(_ responder: NSResponder?) -> Bool {
        guard let responder, !(responder is NSWindow) else { return false }
        if responder is NSText || responder is NSTextField || responder is NSDatePicker || responder is NSTableView
            || responder is NSTextInputClient { return true }
        if let control = responder as? NSControl {
            if control is NSButton || control is NSSlider || control is NSStepper || control is NSSegmentedControl
                || control is NSSwitch || control is NSColorWell || control is NSPathControl { return false }
            return control.acceptsFirstResponder
        }
        return false
    }
}

extension View {
    /// Attach once at a Nova window's root: plain letters no control takes stay silent there.
    func novaQuietKeys() -> some View {
        background { KeyBeepWindowReader().frame(width: 0, height: 0).accessibilityHidden(true) }
    }
}

private struct KeyBeepWindowReader: NSViewRepresentable {
    func makeNSView(context: Context) -> ReaderView { ReaderView() }
    func updateNSView(_ view: ReaderView, context: Context) {}

    @MainActor final class ReaderView: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { KeyBeepGuard.register(window) }
        }
    }
}
