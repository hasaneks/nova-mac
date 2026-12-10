import SwiftUI

/// The live notch on a "screen top" stage: the real surface drawn at its width and scaled to fit,
/// the enabled modules as a dock under it (a click opens that tab), and an expand/collapse button.
struct NotchSettingsPreview: View {
    var store: AppStore
    let displayID: String
    /// Starts open so the page shows the panel, not only the camera band.
    var startsExpanded = true
    @State private var interaction = NotchInteraction()
    /// The tab the surface opens on; changing it rebuilds the surface on that tab.
    @State private var focusModule: NotchContent?
    @State private var stageWidth: CGFloat = 640
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var display: DisplayInfo? { store.displays.first { $0.id == displayID } }
    private var cameraBand: CGSize {
        CGSize(width: display?.notchWidth ?? 0, height: display?.notchHeight ?? 0)
    }
    private var size: NotchSize { store.document.notch.size(for: displayID) }
    /// The panel's real width on this display.
    private var width: CGFloat {
        NotchMetrics.expandedWidth(cutoutWidth: cameraBand.width, screenWidth: display.map { CGFloat($0.width) } ?? 1512, size: size)
    }
    private var previewEnabled: Bool {
        store.document.preferences.notchEnabled &&
            (cameraBand.height > 0 || store.document.notch.additionalDisplayIDs.contains(displayID))
    }
    private var enabledModules: [NotchContent] {
        store.document.notch.enabledContents.filter(NotchModuleRegistry.isImplemented)
    }

    private var previewExpanded: Bool { interaction.expanded }
    private var presentationDemand: PresentationProviderDemand {
        guard previewEnabled, previewExpanded else { return .init() }
        let preferences = store.document.notch
        // Automatic selection needs fresh candidate providers before the surface
        // can choose a module. An explicit module only requests its own data.
        let selected = interaction.previewModule ?? preferences.content
        let contents = selected != .automatic && preferences.enabledContents.contains(selected)
            ? [selected] : preferences.enabledContents
        var kinds: Set<WidgetKind> = []
        if contents.contains(.system) { kinds.insert(.system) }
        if contents.contains(.music) { kinds.insert(.music) }
        return .init(kinds: kinds)
    }
    private var previewHeight: CGFloat {
        if interaction.surfaceHeight > 0 { return interaction.surfaceHeight }
        return cameraBand.height > 0 ? cameraBand.height : CGFloat(size.idleHeight)
    }
    /// Fills the stage up to a comfortable size, leaving margins on both sides.
    private var scale: CGFloat { min(0.86, max(0.35, (stageWidth - 48) / width)) }
    /// Open, the panel shows its own tab bar; closed, the module dock below offers a way in.
    private var stageHeight: CGFloat { previewExpanded ? max(250, previewHeight * scale + 44) : max(190, previewHeight * scale + 118) }
    private var motion: Animation? { reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.84) }

    var body: some View {
        ZStack(alignment: .top) {
            NovaBackdrop(theme: .dark, appearance: store.sceneAppearance, wallpaper: store.wallpaperImage)
                .overlay(LinearGradient(colors: [.black.opacity(0.35), .clear, .black.opacity(0.25)], startPoint: .top, endPoint: .bottom))
                .accessibilityHidden(true)
            surface
            VStack {
                HStack(alignment: .top) {
                    Spacer()
                    expandButton
                }
                Spacer()
                if !enabledModules.isEmpty && !previewExpanded {
                    moduleDock.transition(.scale(scale: 0.9).combined(with: .opacity))
                }
            }
            .padding(14)
        }
        .frame(maxWidth: .infinity)
        .frame(height: stageHeight)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(.white.opacity(0.12), lineWidth: 0.75))
        .shadow(color: .black.opacity(0.18), radius: 16, y: 8)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { stageWidth = $0 }
        .animation(motion, value: stageHeight)
        .environment(\.colorScheme, .dark)
        .novaBackdropDemand(store: store, presentation: presentationDemand)
        .onAppear { if startsExpanded && previewEnabled { interaction.pinned = true } }
        .onChange(of: previewEnabled) { _, enabled in
            if !enabled { interaction.hovered = false; interaction.pinned = false; interaction.clickOpened = false }
        }
    }

    private var surface: some View {
        // Drawn at its real width, scaled to fit the stage.
        NotchSurface(store: store, cameraBand: cameraBand, displayID: displayID, expandedWidth: width, size: size,
                     onExpansion: { _ in }, interaction: interaction, previewOnly: true,
                     initialTab: focusModule.map { .module($0) })
            .id(focusModule)
            .frame(width: width, height: previewHeight, alignment: .top)
            .scaleEffect(scale, anchor: .top)
            .frame(width: width * scale, height: previewHeight * scale, alignment: .top)
            .opacity(previewEnabled ? 1 : 0.35)
            .allowsHitTesting(previewEnabled)
            .disabled(!previewEnabled)
            .accessibilityHidden(!previewEnabled)
    }

    private var expandButton: some View {
        Button {
            withAnimation(motion) { setExpanded(!previewExpanded) }
        } label: {
            Label(L(previewExpanded ? "notch.collapse" : "notch.expand"),
                  systemImage: previewExpanded ? "chevron.up" : "chevron.down")
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(NovaCircleButtonStyle(size: 30))
        .disabled(!previewEnabled)
        .help(L(previewExpanded ? "notch.collapse" : "notch.expand"))
    }

    /// The enabled modules in order; a click opens the panel on that module.
    private var moduleDock: some View {
        HStack(spacing: 4) {
            ForEach(enabledModules, id: \.self) { module in
                Button {
                    withAnimation(motion) {
                        focusModule = module
                        setExpanded(true)
                    }
                } label: {
                    NovaIconTile(symbol: NotchLive.symbol(module), color: module.tileColor, size: 28)
                        .padding(2)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(module.localizedName)
                .accessibilityLabel(module.localizedName)
            }
        }
        .padding(6)
        .background(Capsule().fill(.ultraThinMaterial))
        .overlay(Capsule().strokeBorder(.white.opacity(0.14), lineWidth: 0.5))
        .disabled(!previewEnabled)
        .opacity(previewEnabled ? 1 : 0.5)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("widget.preview"))
    }

    private func setExpanded(_ expanded: Bool) {
        interaction.pinned = expanded
        if !expanded {
            interaction.clickOpened = false
            interaction.hovered = false
            interaction.suppressHoverUntilExit = true
            interaction.noticeDismissed = store.notchNotice != nil
        }
    }
}
