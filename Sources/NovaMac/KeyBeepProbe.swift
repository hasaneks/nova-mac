#if DEBUG
import AppKit
import SwiftUI

/// Debug-only check: `Nova --keybeep-probe` hosts a real `NotchPanel` and a guarded window off screen, sends
/// synthetic keyDowns through `sendEvent` and counts keyDowns that reach `noResponder(for:)` (AppKit's beep).
/// Printable keys must never get there; Escape, arrows, shortcuts and text fields keep working. Nothing is
/// shown on screen, the app is not activated and no key is read from the keyboard.
@MainActor enum KeyBeepProbe {
    static var requested: Bool { CommandLine.arguments.contains("--keybeep-probe") }

    private static var failures = 0

    private static func check(_ ok: Bool, _ label: String) {
        if !ok { failures += 1 }
        print(ok ? "PASS" : "FAIL", label)
    }

    static func key(_ characters: String, code: UInt16, flags: NSEvent.ModifierFlags = [], window: NSWindow) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                         windowNumber: window.windowNumber, context: nil, characters: characters,
                         charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
    }

    static func run() {
        setvbuf(stdout, nil, _IOLBF, 0)
        Task { @MainActor in
            await probeNotch()
            await probeGuardedWindow()
            print(failures == 0 ? "KEYBEEP OK" : "KEYBEEP FAILED \(failures)")
            exit(failures == 0 ? 0 : 1)
        }
    }

    private static let letters: [(String, UInt16)] = [("a", 0x00), ("s", 0x01), ("x", 0x07), (",", 0x2B), ("ğ", 0x21)]

    private static func probeNotch() async {
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("NovaKeyBeepProbe-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let store = AppStore(repository: DocumentRepository(url: scratch.appendingPathComponent("layouts.json")))
        defer { store.stopProviders() }
        store.document.preferences.notchEnabled = true
        ShelfStore.shared = ShelfStore(url: scratch.appendingPathComponent("shelf.json"))
        guard let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main else {
            check(false, "notch: no screen"); return
        }
        let panel = NotchPanel(store: store, screen: screen)
        panel.setFrameOrigin(NSPoint(x: -30000, y: -30000))
        panel.orderFrontRegardless()
        try? await Task.sleep(for: .milliseconds(700))
        panel.probeBeginKeyboardEntry()
        try? await Task.sleep(for: .milliseconds(200))

        KeyBeepGuard.probeNoResponder = 0; KeyBeepGuard.probeSwallowed = 0
        for (characters, code) in letters { panel.sendEvent(key(characters, code: code, window: panel)) }
        check(KeyBeepGuard.probeNoResponder == 0 && KeyBeepGuard.probeSwallowed == letters.count,
              "notch: printable keys reach noResponder \(KeyBeepGuard.probeNoResponder)× (swallowed \(KeyBeepGuard.probeSwallowed))")

        KeyBeepGuard.probeSwallowed = 0
        for (characters, code) in [("\u{F703}", UInt16(0x7C)), ("\u{F702}", 0x7B), (" ", 0x31), ("\r", 0x24), ("\t", 0x30)] {
            panel.sendEvent(key(characters, code: code, window: panel))
        }
        panel.sendEvent(key("c", code: 0x08, flags: .command, window: panel))
        check(KeyBeepGuard.probeSwallowed == 0, "notch: arrows, space, return, tab and ⌘C pass to the controls")

        // The clipboard search claims typing: letters go on to it (here nothing takes them; the panel stays silent).
        panel.probeClaimTyping(true)
        KeyBeepGuard.probeNoResponder = 0; KeyBeepGuard.probeSwallowed = 0
        panel.sendEvent(key("q", code: 0x0C, window: panel))
        check(KeyBeepGuard.probeSwallowed == 0, "notch: typing claimed, letters pass (fell through to the silent noResponder \(KeyBeepGuard.probeNoResponder)×)")
        panel.probeClaimTyping(false)

        panel.sendEvent(key("\u{1B}", code: 0x35, window: panel))
        try? await Task.sleep(for: .milliseconds(100))
        check(!panel.probeKeyboardEntryActive, "notch: Escape ends keyboard entry")
        panel.orderOut(nil)
        panel.close()
    }

    /// A window that counts what would beep, standing in for a SwiftUI Studio/Settings window.
    private final class CountingWindow: NSWindow {
        var noResponderKeyDowns = 0
        override func noResponder(for eventSelector: Selector) {
            if eventSelector == #selector(NSResponder.keyDown(with:)) { noResponderKeyDowns += 1; return }
            super.noResponder(for: eventSelector)
        }
    }

    private struct ProbeContent: View {
        var body: some View {
            VStack {
                Button("Probe") {}.focusable()
                Text("Probe")
            }
            .frame(width: 300, height: 120)
        }
    }

    private static func probeGuardedWindow() async {
        let window = CountingWindow(contentRect: CGRect(x: -20000, y: -20000, width: 320, height: 200),
                                    styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let container = NSView(frame: CGRect(x: 0, y: 0, width: 320, height: 200))
        let hosting = NSHostingView(rootView: ProbeContent())
        hosting.frame = CGRect(x: 0, y: 40, width: 320, height: 160)
        let field = NSTextField(frame: CGRect(x: 10, y: 8, width: 300, height: 24))
        container.addSubview(hosting)
        container.addSubview(field)
        window.contentView = container
        window.orderFrontRegardless()
        KeyBeepGuard.register(window)
        try? await Task.sleep(for: .milliseconds(500))

        // Without the guard a plain letter on a SwiftUI view ends in noResponder: the beep path.
        window.makeFirstResponder(hosting)
        window.sendEvent(key("a", code: 0x00, window: window))
        let baseline = window.noResponderKeyDowns
        print("guard window: unguarded letter reached noResponder \(baseline)×")

        window.noResponderKeyDowns = 0
        KeyBeepGuard.probeSwallowed = 0
        for (characters, code) in letters {
            if let event = KeyBeepGuard.filter(key(characters, code: code, window: window)) { window.sendEvent(event) }
        }
        check(window.noResponderKeyDowns == 0 && KeyBeepGuard.probeSwallowed == letters.count,
              "guard window: printable keys reach noResponder \(window.noResponderKeyDowns)×")

        let passing = [key("\u{F703}", code: 0x7C, window: window), key("\t", code: 0x30, window: window),
                       key(" ", code: 0x31, window: window), key(",", code: 0x2B, flags: .command, window: window),
                       key("q", code: 0x0C, flags: .control, window: window), key("\u{F704}", code: 0x7A, window: window)]
        check(passing.allSatisfy { KeyBeepGuard.filter($0) != nil }, "guard window: arrows, tab, space, ⌘, ⌃ and F1 pass")

        window.makeFirstResponder(field)
        let typed = [("n", UInt16(0x2D)), ("o", 0x1F), ("v", 0x09), ("a", 0x00)]
        var passed = 0
        for (characters, code) in typed {
            if let event = KeyBeepGuard.filter(key(characters, code: code, window: window)) { passed += 1; window.sendEvent(event) }
        }
        try? await Task.sleep(for: .milliseconds(100))
        let text = (window.firstResponder as? NSTextView)?.string ?? field.stringValue
        check(passed == typed.count, "guard window: text field gets every key (\(passed)/\(typed.count), field shows \(text.count) characters)")

        // A date picker (quiet hours) takes digits; the guard must let them through to it.
        let picker = NSDatePicker(frame: CGRect(x: 10, y: 8, width: 120, height: 24))
        picker.datePickerStyle = .textField
        picker.datePickerElements = .hourMinute
        container.addSubview(picker)
        window.makeFirstResponder(picker)
        let digits = [("1", UInt16(0x12)), ("2", 0x13), ("3", 0x14), ("0", 0x1D)]
        let pickerFocused = window.firstResponder === picker
        let digitsPassed = digits.filter { KeyBeepGuard.filter(key($0.0, code: $0.1, window: window)) != nil }.count
        check(pickerFocused && digitsPassed == digits.count,
              "guard window: date picker gets digits (\(digitsPassed)/\(digits.count), focused \(pickerFocused))")
        window.makeFirstResponder(nil)
        check(KeyBeepGuard.filter(key("a", code: 0x00, window: window)) == nil, "guard window: window itself focused, letter dropped")
        // Controls that take focus but no letters drop them; a browser keeps type-to-select.
        let quietControls: [NSControl] = [NSSwitch(), NSColorWell(), NSPathControl(), NSSlider(), NSButton()]
        check(quietControls.allSatisfy { !KeyBeepGuard.isTextInput($0) }, "guard: switch, color well, path control, slider, button drop letters")
        check(KeyBeepGuard.isTextInput(NSBrowser()) && KeyBeepGuard.isTextInput(NSTextField()), "guard: browser and text field receive letters")

        let unregistered = CountingWindow(contentRect: CGRect(x: -20000, y: -20000, width: 100, height: 100),
                                          styleMask: [.titled], backing: .buffered, defer: false)
        unregistered.isReleasedWhenClosed = false
        unregistered.orderFrontRegardless()
        check(KeyBeepGuard.filter(key("a", code: 0x00, window: unregistered)) != nil, "other windows are not guarded")
        unregistered.orderOut(nil); unregistered.close()
        window.orderOut(nil); window.close()
    }
}
#endif
