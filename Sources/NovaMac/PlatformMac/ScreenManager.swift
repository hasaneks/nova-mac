import AppKit
import ColorSync

/// AppKit screen objects remain on the main actor; persisted layouts use public display UUIDs.
@MainActor
final class ScreenManager {
    private let store: AppStore
    private let currentScreens: () -> [NSScreen]
    private var active = false
    private var generation: UInt64 = 0
    private var connectionTokens: [DisplayConnectionKey: String] = [:]
    private var mappedScreens: [String: NSScreen] = [:]
    private var topologyObserver: NSObjectProtocol?
    var onChange: (() -> Void)?

    init(store: AppStore, currentScreens: @escaping () -> [NSScreen] = { NSScreen.screens }) {
        self.store = store; self.currentScreens = currentScreens
    }

    func start() {
        guard !active else { return }
        active = true; generation &+= 1
        let observerGeneration = generation
        topologyObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.active, self.generation == observerGeneration else { return }
                self.refresh()
            }
        }
        refresh()
    }

    func stop() {
        active = false; generation &+= 1
        connectionTokens.removeAll()
        if let topologyObserver { NotificationCenter.default.removeObserver(topologyObserver) }
        topologyObserver = nil
        mappedScreens.removeAll()
    }

    func refresh() {
        guard active else { return }
        var mapping: [String: NSScreen] = [:]
        var displays: [DisplayInfo] = []
        let entries: [(screen: NSScreen, connection: DisplayConnectionKey)] = currentScreens().compactMap { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
            let displayID = number.uint32Value
            let uuid = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue()
            let baseID = uuid.map { CFUUIDCreateString(nil, $0) as String } ?? "display-\(displayID)"
            return (screen, DisplayConnectionKey(displayID: displayID, baseID: baseID))
        }
        let identifiers = resolvedIdentifiers(entries.map(\.connection))
        for (entry, id) in zip(entries, identifiers) {
            let screen = entry.screen
            mapping[id] = screen
            let geometry = NotchGeometry(screen: screen)
            displays.append(DisplayInfo(id: id, name: screen.localizedName,
                width: screen.frame.width, height: screen.frame.height,
                notchWidth: geometry.cutoutWidth, notchHeight: geometry.cutoutHeight,
                isBuiltIn: CGDisplayIsBuiltin(entry.connection.displayID) != 0,
                widgetAreaWidth: screen.visibleFrame.width, widgetAreaHeight: screen.visibleFrame.height))
        }
        mappedScreens = mapping
        store.setDisplays(displays)
        onChange?()
    }

    private struct DisplayConnectionKey: Hashable {
        let displayID: UInt32
        let baseID: String
    }

    private func resolvedIdentifiers(_ connections: [DisplayConnectionKey]) -> [String] {
        let counts = Dictionary(grouping: connections, by: \.baseID).mapValues(\.count)
        let collisions = Set(counts.compactMap { $0.value > 1 ? $0.key : nil })
        // Legacy connection layouts are evidence that a UUID has already been ambiguous.
        // Never treat the remaining screen as the old unique UUID after another disconnects.
        let storedIDs = store.document.modes.flatMap { mode in mode.scenes.flatMap { $0.layouts.keys } }
        let legacy = Set(storedIDs.compactMap { id -> String? in
            guard let marker = id.range(of: "-connection-", options: .backwards), marker.lowerBound != id.startIndex else { return nil }
            return String(id[..<marker.lowerBound])
        })
        // A missing ColorSync UUID leaves only a reusable CGDisplayID, never a stable
        // physical identity. Its legacy layouts also require explicit recovery.
        let fallbackIDs = Set(connections.filter { $0.baseID == "display-\($0.displayID)" }.map(\.baseID))
        let legacyFallbackIDs = Set(storedIDs.filter {
            $0.hasPrefix("display-") && UInt32($0.dropFirst("display-".count)) != nil
        })
        let ambiguous = store.document.ambiguousDisplayIDs.union(collisions).union(legacy)
            .union(fallbackIDs).union(legacyFallbackIDs)
        // Root-owned store persists this safety metadata before any new screen layout exists.
        store.recordAmbiguousDisplays(ambiguous)
        let connected = Set(connections)
        connectionTokens = connectionTokens.filter { connected.contains($0.key) }
        return connections.map { connection in
            guard ambiguous.contains(connection.baseID) else { return connection.baseID }
            if let token = connectionTokens[connection] { return token }
            // CGDisplayID is only a live attachment key: it can be reused by another device.
            // Random layout identity prevents a reused ID or app restart inheriting its privacy.
            let token = "\(connection.baseID)-connection-\(UUID().uuidString)"
            connectionTokens[connection] = token
            return token
        }
    }

    func screen(for id: String) -> NSScreen? { mappedScreens[id] }
    func displayID(for screen: NSScreen) -> String? { mappedScreens.first { $0.value == screen }?.key }
}

/// The gap between the two documented unobscured regions is reserved for the camera.
/// This gives a safe envelope, not a claim about the cutout's exact curved silhouette.
struct NotchGeometry: Equatable {
    let cutoutWidth: CGFloat
    let cutoutHeight: CGFloat
    let centerX: CGFloat

    init(screen: NSScreen) {
        let frame = screen.frame
        if screen.safeAreaInsets.top > 0,
           let left = screen.auxiliaryTopLeftArea,
           let right = screen.auxiliaryTopRightArea,
           right.minX > left.maxX {
            cutoutWidth = right.minX - left.maxX
            cutoutHeight = screen.safeAreaInsets.top
            centerX = (left.maxX + right.minX) / 2
        } else {
            cutoutWidth = 0
            cutoutHeight = 0
            centerX = frame.midX
        }
    }
}
