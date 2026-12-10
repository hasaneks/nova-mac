import SwiftUI

/// The Standby page in the Notch page's idiom: the live slideshow on a dark stage, then Pages,
/// Schedule, Night and Displays. Shown in Settings and in Studio's standby surface.
struct StandbySettingsView: View {
    @Bindable var store: AppStore
    @State private var tab: StandbySettingsTab
    /// The stage's own slideshow, so the stage arrows and the page list can move it.
    @State private var session = StandbySession()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(store: AppStore, initialTab: StandbySettingsTab = .pages) {
        self.store = store
        _tab = State(initialValue: initialTab)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                StandbySettingsStage(store: store, session: session)
                    .novaRiseIn(0)
                NotchSegmentedControl(selection: $tab, items: StandbySettingsTab.allCases.map { .init(value: $0, title: L($0.titleKey), symbol: $0.symbol) })
                    .novaRiseIn(1)
                ZStack(alignment: .top) {
                    switch tab {
                    case .pages: StandbyPagesTab(store: store, session: session).transition(pageTransition)
                    case .schedule: StandbyScheduleTab(store: store).transition(pageTransition)
                    case .night: StandbyNightTab(store: store).transition(pageTransition)
                    case .displays: StandbyDisplaysTab(store: store).transition(pageTransition)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .top)
                .novaRiseIn(2)
            }
            .padding(.horizontal, 28).padding(.top, 14).padding(.bottom, 28)
        }
        .environment(\.locale, store.locale)
        .onAppear { session.start(store: store) }
        .onDisappear { session.stop() }
    }

    private var pageTransition: AnyTransition {
        reduceMotion ? .opacity : .asymmetric(insertion: .opacity.combined(with: .offset(y: 12)).combined(with: .scale(scale: 0.98, anchor: .top)),
                                              removal: .opacity)
    }
}

/// The Standby page's sub-pages.
enum StandbySettingsTab: String, CaseIterable, Identifiable {
    case pages, schedule, night, displays
    var id: String { rawValue }
    var titleKey: String {
        switch self {
        case .pages: "standby.pages"
        case .schedule: "standby.tab.schedule"
        case .night: "standby.tab.night"
        case .displays: "notch.tab.displays"
        }
    }
    var symbol: String {
        switch self {
        case .pages: "rectangle.stack"
        case .schedule: "timer"
        case .night: "moon.stars"
        case .displays: "display.2"
        }
    }
}

extension AppStore {
    /// Applies one change to the standby preferences. Every write goes through here so the legacy
    /// `layout` keeps mirroring the first playlist page; an unchanged value writes nothing.
    func editStandby(_ change: (inout StandbyPreferences) -> Void) {
        var updated = document.standby
        change(&updated)
        if let first = updated.playlist.first { updated.layout = first.layout }
        guard updated != document.standby else { return }
        updateStandbyPreferences(updated)
    }

    func standbyBinding<Value>(_ keyPath: WritableKeyPath<StandbyPreferences, Value>) -> Binding<Value> {
        Binding(get: { self.document.standby[keyPath: keyPath] }, set: { value in
            self.editStandby { $0[keyPath: keyPath] = value }
        })
    }
}

enum StandbyFormat {
    /// "30 sn", "1 dk 30 sn".
    static func seconds(_ seconds: Int, locale: Locale) -> String {
        Duration.seconds(seconds).formatted(.units(allowed: [.minutes, .seconds], width: .abbreviated).locale(locale))
    }

    /// "9 sa", "1 sa 30 dk".
    static func minutes(_ minutes: Int, locale: Locale) -> String {
        Duration.seconds(minutes * 60).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated).locale(locale))
    }

    /// Minute of the day as "22:00".
    static func clock(_ minute: Int) -> String { String(format: "%02d:%02d", minute / 60, minute % 60) }
}

// MARK: - Stage

/// The live slideshow on a dark "screen": arrows step it, the play button opens the real preview.
struct StandbySettingsStage: View {
    var store: AppStore
    var session: StandbySession
    @State private var stageWidth: CGFloat = 640
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static let natural = CGSize(width: 1512, height: 982)

    private var pages: [StandbyPage] { StandbyPlaylist.pages(store) }
    private var index: Int { session.pageIndex % max(1, pages.count) }
    private var screenWidth: CGFloat { min(480, max(260, stageWidth - 64)) }
    private var screenHeight: CGFloat { screenWidth * Self.natural.height / Self.natural.width }
    private var accent: Color { store.sceneAppearance.accent.color }

    var body: some View {
        VStack(spacing: 16) {
            screen
            controls
        }
        .padding(.top, 24).padding(.bottom, 16).padding(.horizontal, 20)
        .frame(maxWidth: .infinity)
        .background {
            ZStack {
                LinearGradient(colors: [Color(white: 0.13), Color(white: 0.05)], startPoint: .top, endPoint: .bottom)
                RadialGradient(colors: [accent.opacity(0.22), .clear], center: .top, startRadius: 0, endRadius: stageWidth * 0.6)
            }
            .accessibilityHidden(true)
        }
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(.white.opacity(0.12), lineWidth: 0.75))
        .shadow(color: .black.opacity(0.18), radius: 16, y: 8)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { stageWidth = $0 }
        .environment(\.colorScheme, .dark)
    }

    /// The real standby view drawn at the main display's size and scaled into a bezel.
    private var screen: some View {
        let scale = screenWidth / Self.natural.width
        return StandbyRoot(store: store, displayID: store.selectedDisplayID, safeInsets: NSEdgeInsets(), preview: true, session: session)
            .frame(width: Self.natural.width, height: Self.natural.height)
            .environment(\.ambientAnimation, false)
            .scaleEffect(scale, anchor: .topLeading)
            .frame(width: screenWidth, height: screenHeight, alignment: .topLeading)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .allowsHitTesting(false)
            .padding(7)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.black))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.16), lineWidth: 1))
            .shadow(color: .black.opacity(0.5), radius: 18, y: 10)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(L("standby.preview"))
            .accessibilityValue(pages[safeIndex: index].map { L("standby.layout." + $0.layout.rawValue) } ?? "")
    }

    private var controls: some View {
        HStack(spacing: 10) {
            Button { session.step(-1) } label: { Label(L("standby.previous"), systemImage: "chevron.left") }
                .buttonStyle(NovaCircleButtonStyle(size: 30))
                .disabled(pages.count < 2)
                .help(L("standby.previous"))
            VStack(spacing: 5) {
                Text(pages[safeIndex: index].map { L("standby.layout." + $0.layout.rawValue) } ?? "")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .contentTransition(.opacity)
                    .lineLimit(1)
                HStack(spacing: 5) {
                    ForEach(pages.indices, id: \.self) { page in
                        Circle().fill(Color.white.opacity(page == index ? 1 : 0.3)).frame(width: 5, height: 5)
                    }
                }
                .accessibilityHidden(true)
            }
            .frame(minWidth: 120)
            .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.8), value: index)
            Button { session.step(1) } label: { Label(L("standby.next"), systemImage: "chevron.right") }
                .buttonStyle(NovaCircleButtonStyle(size: 30))
                .disabled(pages.count < 2)
                .help(L("standby.next"))
            Spacer(minLength: 12)
            StandbyShortcutKeys()
            Button { AppRuntime.shared.previewStandby() } label: { Label(L("standby.preview"), systemImage: "play.fill") }
                .buttonStyle(.novaProminent(accent, large: false))
                .help(L("standby.preview"))
        }
        .frame(maxWidth: screenWidth + 14)
    }
}

/// ⌃⌥⌘S as small key caps.
struct StandbyShortcutKeys: View {
    var body: some View {
        HStack(spacing: 3) {
            ForEach(["⌃", "⌥", "⌘", "S"], id: \.self) { key in
                Text(key)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 20, minHeight: 20)
                    .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color.primary.opacity(0.08)))
                    .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("standby.shortcut"))
        .accessibilityValue("Control Option Command S")
    }
}

extension Array {
    subscript(safeIndex index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
