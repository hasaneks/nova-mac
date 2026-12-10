import SwiftUI

/// One widget on any surface (Studio canvas, desktop panel, ambient/standby).
/// The shell owns surface, padding, scale, privacy and accessibility; each family draws its own content.
struct WidgetCard: View {
    var widget: WidgetInstance
    @Bindable var store: AppStore
    var displayID: String? = nil
    var selected: Bool = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var systemContrast
    @Environment(\.novaContrastPreview) private var previewContrast
    @Environment(\.novaGlassBackdrop) private var glassBackdrop
    private var contrast: ColorSchemeContrast { NovaContrastStyle.resolved(system: systemContrast, preview: previewContrast) }
    private var theme: Theme { widget.theme ?? store.mode.theme }
    private var privateContent: Bool { store.hidesPrivateContent(on: displayID ?? store.selectedDisplayID) && widget.kind.containsPrivateContent }
    private var cornerRadius: Double { store.sceneAppearance.cornerRadius }
    private var textScale: Double { store.sceneAppearance.textScale }
    private var accent: Color { store.sceneAppearance.accent.color }
    @Environment(\.novaReduceTransparencyPreview) private var previewReduceTransparency
    private var solidSurfaces: Bool {
        NovaTransparencyStyle.reduced(system: reduceTransparency, preview: previewReduceTransparency) || contrast == .increased
    }

    fileprivate enum Surface { case none, glass, music, weather, prayer }

    private var surface: Surface {
        // Matte is the opaque look: media cards keep its tile instead of their own artwork.
        if !privateContent && !solidSurfaces && theme != .matte {
            if widget.kind == .music, store.music.snapshot != nil, store.music.status == .ready { return .music }
            if widget.kind == .weather, store.weather.snapshot != nil, store.document.weather.enabled { return .weather }
            if widget.kind == .prayer, PrayerStyledBackground.paintsSky(widget.resolvedStyle), PrayerTimeline(store: store).next != nil { return .prayer }
        }
        if widget.presentation == .floating && !solidSurfaces { return .none }
        return .glass
    }
    /// Media surfaces always carry light text on their own dark artwork.
    private var scheme: ColorScheme {
        switch surface {
        case .music, .weather, .prayer: .dark
        default: theme == .dark ? .dark : theme == .light || theme == .matte ? .light : colorScheme
        }
    }
    private var palette: WidgetPalette { WidgetPalette(dark: scheme == .dark, matte: theme == .matte) }

    var body: some View {
        GeometryReader { geometry in
            let logical = CGSize(width: geometry.size.width / textScale, height: geometry.size.height / textScale)
            let sizeClass = WidgetSizeClass(logical)
            let padding = WidgetMetrics.padding(sizeClass, width: logical.width)
            let inner = CGSize(width: max(1, logical.width - 2 * padding), height: max(1, logical.height - 2 * padding))
            Group {
                if privateContent { privacyShield(sizeClass) } else { content(size: inner) }
            }
            .padding(padding)
            .frame(width: logical.width, height: logical.height, alignment: .topLeading)
            .scaleEffect(textScale, anchor: .topLeading)
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
            .modifier(CardSurface(surface: surface, finish: finish, dark: scheme == .dark, cornerRadius: cornerRadius) { mediaBackground })
            .overlay { border }
            // Desktop panels get the window server's shadow, which is not clipped at the panel edge.
            .novaCardShadow(NovaGlassTone(dark: scheme == .dark), cornerRadius: cornerRadius,
                            enabled: surface != .none && glassBackdrop == .window)
        }
        .environment(\.colorScheme, scheme)
        .environment(\.widgetPalette, palette)
        .tint(accent)
        .opacity(widget.opacity)
        .environment(\.locale, store.locale)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(widget.kind.localizedName)
        .accessibilityValue(accessibilityValue)
    }

    private var finish: NovaSurfaceFinish {
        if solidSurfaces { return .solid }
        return theme == .matte ? .matte : .glass
    }

    @ViewBuilder private var mediaBackground: some View {
        switch surface {
        case .music: MusicBackdrop(image: store.music.artworkImage, cornerRadius: cornerRadius)
        case .weather: WeatherStyledBackground(store: store, style: widget.resolvedStyle)
        case .prayer: PrayerStyledBackground(store: store, style: widget.resolvedStyle)
        case .none, .glass: Color.clear
        }
    }

    @ViewBuilder private var border: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if selected {
            shape.strokeBorder(contrast == .increased ? Color.primary : accent, lineWidth: contrast == .increased ? 3 : 2)
                .allowsHitTesting(false).accessibilityHidden(true)
        } else if contrast == .increased && surface != .none {
            shape.strokeBorder(NovaContrastStyle.borderColor(for: contrast), lineWidth: NovaContrastStyle.borderWidth(for: contrast))
                .allowsHitTesting(false).accessibilityHidden(true)
        } else if surface == .music || surface == .weather || surface == .prayer {
            shape.strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
    }

    @ViewBuilder private func privacyShield(_ sizeClass: WidgetSizeClass) -> some View {
        Group {
            if sizeClass == .tiny {
                Image(systemName: "shield.fill").accessibilityLabel(L("privacy.hidden"))
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    WidgetCaption(title: widget.kind.localizedName)
                    Spacer(minLength: 0)
                    Label(L("privacy.hidden"), systemImage: "shield.fill")
                }
            }
        }
        .font(.body).foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    @ViewBuilder private func content(size: CGSize) -> some View {
        switch widget.kind {
        case .clock:
            ClockStyledWidget(widget: widget, store: store, size: size, accent: accent)
        case .note:
            NoteStyledWidget(widget: widget, store: store, size: size, accent: accent, displayID: displayID)
        case .music:
            MusicStyledWidget(widget: widget, store: store, size: size, accent: accent)
        case .ai:
            if WidgetSizeClass(size) == .tiny { compactSummary(size: size, value: store.summary(for: .ai)) }
            else { AgentWidgetView(store: store, size: size) }
        case .weather:
            WeatherStyledWidget(widget: widget, store: store, size: size, accent: accent)
        case .pomodoro, .eye, .breathing, .water:
            RoutineStyledWidget(widget: widget, store: store, size: size, accent: accent)
        case .system:
            SystemStyledWidget(widget: widget, store: store, size: size, accent: accent)
        case .health:
            HealthStyledWidget(widget: widget, store: store, size: size, accent: accent)
        case .prayer:
            PrayerStyledWidget(widget: widget, store: store, size: size, accent: accent)
        case .home:
            HomeStyledWidget(widget: widget, store: store, size: size)
        }
    }

    @ViewBuilder private func compactSummary(size: CGSize, value: String) -> some View {
        if size.width < 45 || size.height < 16 {
            Image(systemName: widget.kind.symbol)
                .font(.system(size: min(18, max(1, size.height * 0.8))))
                .foregroundStyle(.secondary).accessibilityLabel(value)
        } else {
            Text(value.components(separatedBy: "\n").first ?? value)
                .font(.system(size: min(14, max(1, size.height / 1.25)), weight: .medium))
                .lineLimit(1).minimumScaleFactor(0.7)
        }
    }

    private var accessibilityValue: String {
        if privateContent { return L("privacy.hidden") }
        return switch widget.kind {
        case .clock: widget.clock.time(date: store.now, locale: store.locale, deviceTimeZone: .current, defaultShowSeconds: store.document.preferences.showSeconds) + (widget.clock.showDate ? ", " + widget.clock.date(date: store.now, locale: store.locale, deviceTimeZone: .current) : "")
        case .note: store.noteText(for: widget, displayID: displayID)
        case .health: HealthCardSnapshot(store: store).summary
        default: store.summary(for: widget.kind)
        }
    }
}

/// Glass, paper or solid for plain cards; artwork for media cards. Everything clips to one continuous shape.
private struct CardSurface<Artwork: View>: ViewModifier {
    var surface: WidgetCard.Surface
    var finish: NovaSurfaceFinish
    var dark: Bool
    var cornerRadius: CGFloat
    @ViewBuilder var artwork: Artwork

    @ViewBuilder func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        switch surface {
        case .none: content
        case .glass: content.clipShape(shape).novaGlassSurface(finish, dark: dark, cornerRadius: cornerRadius)
        case .music, .weather, .prayer: content.background { artwork }.clipShape(shape)
        }
    }
}
