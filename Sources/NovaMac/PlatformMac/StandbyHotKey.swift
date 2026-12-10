import Carbon.HIToolbox
import Foundation

/// System-wide hot keys. `RegisterEventHotKey` is the documented hot-key API and,
/// unlike a global key monitor, needs no Accessibility permission.
@MainActor final class GlobalHotKeys {
    static let shared = GlobalHotKeys()
    private var handler: EventHandlerRef?
    private var hotKeys: [UInt32: EventHotKeyRef] = [:]
    private var actions: [UInt32: () -> Void] = [:]

    /// Registers (or replaces) the hot key for `id`; `modifiers` uses Carbon masks (`cmdKey`, `optionKey`…).
    /// Returns false when another app already owns the combination.
    @discardableResult
    func register(id: UInt32, keyCode: UInt32, modifiers: UInt32, action: @escaping () -> Void) -> Bool {
        // Unregister first: dropping the last key also removes the handler, which must exist afterwards.
        unregister(id: id)
        installHandlerIfNeeded()
        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: OSType(0x4E4F5641), id: id) // "NOVA"
        let status = RegisterEventHotKey(keyCode, modifiers, hotKeyID, GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else {
            if hotKeys.isEmpty, let handler { RemoveEventHandler(handler); self.handler = nil }
            return false
        }
        hotKeys[id] = ref
        actions[id] = action
        return true
    }

    func unregister(id: UInt32) {
        if let ref = hotKeys.removeValue(forKey: id) { UnregisterEventHotKey(ref) }
        actions[id] = nil
        if hotKeys.isEmpty, let handler {
            RemoveEventHandler(handler)
            self.handler = nil
        }
    }

    fileprivate func fire(_ id: UInt32) { actions[id]?() }

    private func installHandlerIfNeeded() {
        guard handler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var hotKeyID = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
            let id = hotKeyID.id
            DispatchQueue.main.async { MainActor.assumeIsolated { GlobalHotKeys.shared.fire(id) } }
            return noErr
        }, 1, &spec, nil, &handler)
    }
}

/// Hot-key identifiers; each feature owns one.
enum NovaHotKeyID {
    static let standby: UInt32 = 1
    static let launcher: UInt32 = 2
    static let clipboard: UInt32 = 3
}

/// ⌃⌥⌘S for standby.
@MainActor final class StandbyHotKey {
    static let shared = StandbyHotKey()
    /// False when another app already owns ⌃⌥⌘S; settings shows it instead of failing silently.
    private(set) var isAvailable = true { didSet { onAvailabilityChange?(isAvailable) } }
    var onAvailabilityChange: ((Bool) -> Void)? { didSet { onAvailabilityChange?(isAvailable) } }

    func install(_ action: @escaping () -> Void) {
        isAvailable = GlobalHotKeys.shared.register(id: NovaHotKeyID.standby, keyCode: UInt32(kVK_ANSI_S),
                                                    modifiers: UInt32(cmdKey | optionKey | controlKey), action: action)
    }

    func uninstall() { GlobalHotKeys.shared.unregister(id: NovaHotKeyID.standby) }
}
