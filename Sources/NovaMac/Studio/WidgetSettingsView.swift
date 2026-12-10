import SwiftUI

/// The Widgets page: the selected display as a live mini desktop, then every widget family as a card with
/// its live default style. A card opens the add sheet; Add drops the widget onto the desktop and the
/// card flies to its place on the stage.
struct WidgetSettingsView: View {
    @Bindable var store: AppStore
    /// Gallery renders open the add sheet for this family.
    var initialSheet: WidgetKind? = nil
    @State private var sheetKind: WidgetKind?
    @State private var flight: WidgetAddFlight?
    @State private var highlightedID: UUID?
    @State private var cardFrames: [WidgetKind: CGRect] = [:]
    @State private var screenFrame: CGRect = .zero
    @State private var bounced: WidgetKind?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(store: AppStore, initialSheet: WidgetKind? = nil) {
        self.store = store
        self.initialSheet = initialSheet
        _sheetKind = State(initialValue: initialSheet)
    }

    private var theme: Theme { store.mode.theme }
    private var desktopOn: Bool { store.document.preferences.desktopEnabled }
    private var accent: Color { store.sceneAppearance.accent.color }
    private var spring: Animation? { reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.82) }
    private var widgets: [WidgetInstance] { store.layout(for: store.selectedDisplayID).widgets }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if !desktopOn { offBanner.transition(.move(edge: .top).combined(with: .opacity)) }
                Group {
                    WidgetDesktopStage(store: store, hiddenWidgetID: flight?.widgetID, highlightedWidgetID: highlightedID) { screenFrame = $0 }
                        .novaRiseIn(0)
                    galleryHeader.novaRiseIn(1)
                    catalog.novaRiseIn(2)
                    // Native macOS widgets (WidgetKit): what exists and where to add it.
                    NativeWidgetsCard(theme: theme, accent: accent, avoidNative: $store.document.preferences.avoidNativeWidgets).novaRiseIn(3)
                }
                .opacity(desktopOn ? 1 : 0.5)
                .saturation(desktopOn ? 1 : 0.4)
            }
            .padding(.horizontal, 28).padding(.top, 14).padding(.bottom, 28)
            .overlay(alignment: .topLeading) { flightLayer }
            .coordinateSpace(name: WidgetSettingsSpace.name)
            .animation(spring, value: desktopOn)
        }
        .environment(\.locale, store.locale)
        .novaBackdropDemand(store: store, presentation: .init(kinds: Set(widgets.map(\.kind))))
        .sheet(item: $sheetKind) { kind in
            WidgetAddSheet(store: store, kind: kind,
                           onAdd: { add(kind, $0) },
                           onStudio: { sheetKind = nil; AppRuntime.shared.showStudio() },
                           onClose: { sheetKind = nil })
        }
    }

    // MARK: Banner and header

    private var offBanner: some View {
        NovaCard(theme: theme, padding: 12) {
            HStack(spacing: 12) {
                NovaIconTile(symbol: "macwindow", color: .gray, size: 30)
                Text(L("widgets.desktopOff")).font(.system(size: 13, weight: .semibold))
                Spacer()
                Button(L("notch.turnOn")) {
                    withAnimation(spring) { store.document.preferences.desktopEnabled = true }
                }
                .buttonStyle(.novaProminent(accent, large: false))
            }
        }
    }

    private var galleryHeader: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(L("studio.gallery")).font(.system(size: 17, weight: .bold, design: .rounded))
                .accessibilityAddTraits(.isHeader)
            Text("\(widgets.count)")
                .font(.system(size: 12, weight: .semibold)).monospacedDigit().foregroundStyle(.secondary)
                .padding(.horizontal, 7).padding(.vertical, 2)
                .background(Color.primary.opacity(0.07), in: Capsule())
                .contentTransition(.numericText())
                .animation(spring, value: widgets.count)
                .accessibilityLabel(L("widgets.onDesktop"))
                .accessibilityValue("\(widgets.count)")
            Spacer()
            Button { AppRuntime.shared.showStudio() } label: {
                Label(L("widgets.editInStudio"), systemImage: "slider.horizontal.3")
            }
            .buttonStyle(NovaCapsuleButtonStyle(kind: .glass, large: false))
        }
        .padding(.horizontal, 4)
    }

    // MARK: Catalog

    private var catalog: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 168, maximum: 260), spacing: 14)], spacing: 14) {
            ForEach(WidgetKind.allCases) { kind in
                WidgetCatalogCard(store: store, kind: kind, count: widgets.filter { $0.kind == kind }.count,
                                  bouncing: bounced == kind) { sheetKind = kind }
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(WidgetSettingsSpace.name)) } action: { cardFrames[kind] = $0 }
            }
        }
    }

    // MARK: Adding

    /// Adds with the sheet's choices, closes the sheet and flies the card to the new widget's place.
    private func add(_ kind: WidgetKind, _ choice: WidgetAddChoice) {
        let previous = Set(widgets.map(\.id))
        store.addWidgetEnablingIfNeeded(kind, style: choice.style)
        guard var added = store.layout(for: store.selectedDisplayID).widgets.first(where: { !previous.contains($0.id) }) else { return }
        let size = choice.preset.size
        if added.width != size.width || added.height != size.height || added.theme != choice.theme {
            added.width = size.width; added.height = size.height
            added.theme = choice.theme
            // Merged into the add's undo step.
            store.updateWidget(added, coalesce: true)
            added = store.layout(for: store.selectedDisplayID).widgets.first { $0.id == added.id } ?? added
        }
        sheetKind = nil
        guard !reduceMotion, let from = cardFrames[kind], screenFrame.width > 0 else {
            highlight(added.id)
            return
        }
        let target = CGRect(x: screenFrame.minX + added.x * screenFrame.width, y: screenFrame.minY + added.y * screenFrame.height,
                            width: added.width * screenFrame.width, height: added.height * screenFrame.height)
        flight = WidgetAddFlight(widgetID: added.id, kind: kind, style: choice.style, from: from, to: target)
        Task { @MainActor in
            // Let the sheet slide away before the card leaves the grid.
            try? await Task.sleep(for: .milliseconds(260))
            withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { bounced = kind }
            withAnimation(.spring(response: 0.62, dampingFraction: 0.84)) {
                flight?.landed = true
            } completion: {
                withAnimation(.easeOut(duration: 0.2)) { flight = nil }
                bounced = nil
                highlight(added.id)
            }
        }
    }

    private func highlight(_ id: UUID) {
        withAnimation(.easeOut(duration: 0.2)) { highlightedID = id }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            if highlightedID == id { withAnimation(.easeOut(duration: 0.4)) { highlightedID = nil } }
        }
    }

    /// The flying card: the family's live preview moving from its catalog card to the stage.
    @ViewBuilder private var flightLayer: some View {
        if let flight {
            let frame = flight.landed ? flight.to : flight.from
            WidgetStylePreview(store: store, kind: flight.kind, style: flight.style, natural: CGSize(width: 340, height: 200), scale: 1)
                .frame(width: 340, height: 200)
                .scaleEffect(x: frame.width / 340, y: frame.height / 200)
                .frame(width: frame.width, height: frame.height)
                .clipShape(RoundedRectangle(cornerRadius: flight.landed ? 6 : 16, style: .continuous))
                .shadow(color: .black.opacity(flight.landed ? 0.1 : 0.3), radius: flight.landed ? 4 : 18, y: flight.landed ? 2 : 10)
                .position(x: frame.midX, y: frame.midY)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .transition(.opacity)
        }
    }
}

/// A card on its way from the catalog to the stage.
struct WidgetAddFlight: Equatable {
    var widgetID: UUID
    var kind: WidgetKind
    var style: String
    var from: CGRect
    var to: CGRect
    var landed = false
}

/// One widget family in the catalog: its live default style on a tinted well, the name and style count.
struct WidgetCatalogCard: View {
    @Bindable var store: AppStore
    let kind: WidgetKind
    var count: Int
    var bouncing = false
    var action: () -> Void
    @State private var hovering = false
    @Environment(\.colorScheme) private var colorScheme

    private var styleCount: Int { WidgetStyleCatalog.styles(for: kind).count }
    private var available: Bool { kind.isAvailable(in: store.document.preferences) }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                ZStack {
                    LinearGradient(colors: [kind.catalogColor.opacity(colorScheme == .dark ? 0.26 : 0.18), kind.catalogColor.opacity(0.05)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    WidgetStylePreview(store: store, kind: kind, style: WidgetStyleCatalog.defaultStyle(for: kind),
                                       natural: CGSize(width: 300, height: 190), scale: 0.47)
                        .shadow(color: .black.opacity(colorScheme == .dark ? 0.3 : 0.12), radius: hovering ? 10 : 5, y: hovering ? 5 : 2)
                        .scaleEffect(bouncing ? 0.86 : 1)
                }
                .frame(height: 118)
                .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                .overlay(alignment: .topTrailing) {
                    if kind.nativeWidget != nil { NativeWidgetBadge().padding(6) }
                }
                HStack(spacing: 8) {
                    NovaIconTile(symbol: kind.symbol, color: kind.catalogColor, size: 22)
                    Text(kind.localizedName).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Spacer(minLength: 4)
                    if count > 0 {
                        Label("\(count)", systemImage: "checkmark")
                            .labelStyle(.titleAndIcon)
                            .font(.system(size: 10.5, weight: .bold)).monospacedDigit()
                            .foregroundStyle(kind.catalogColor)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(kind.catalogColor.opacity(0.14), in: Capsule())
                            .transition(.scale.combined(with: .opacity))
                    } else if !available {
                        Text(L("widget.disabled")).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.secondary)
                    }
                    if styleCount > 1 {
                        Text("\(styleCount)").font(.system(size: 10.5, weight: .semibold)).monospacedDigit().foregroundStyle(.secondary)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Color.primary.opacity(0.06), in: Capsule())
                            .help(L("widget.style"))
                    }
                }
                .padding(.horizontal, 3)
            }
            .padding(8)
            .background { NovaCardSurface(theme: store.mode.theme, cornerRadius: 18) }
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(hovering ? kind.catalogColor.opacity(0.45) : .clear, lineWidth: 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(WidgetTilePressStyle(lift: 1.02))
        .onHover { hovering = $0 }
        .animation(.spring(response: 0.3, dampingFraction: 0.75), value: hovering)
        .animation(.spring(response: 0.35, dampingFraction: 0.6), value: count)
        .accessibilityLabel(kind.localizedName)
        .accessibilityValue([count > 0 ? L("widgets.onDesktop") + " \(count)" : nil,
                             available ? nil : L("widget.disabled"),
                             "\(styleCount) " + L("widget.style")].compactMap { $0 }.joined(separator: ", "))
        .accessibilityHint(L("widget.add"))
    }
}
