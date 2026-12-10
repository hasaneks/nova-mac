import SwiftUI

/// Short steps in the iOS onboarding idiom: hello, how you work, the live notch, what Nova turns on, the
/// permissions those features use, a tour of the desktop widgets, and ready. Only the notch step's switch acts
/// at once (and its own undo); everything else waits for the setup step's "Apply".
struct OnboardingView: View {
    @Bindable var store: AppStore
    let onClose: () -> Void

    fileprivate enum Step: Int, CaseIterable { case welcome, personas, notch, setup, permissions, desktop, ready }
    static var stepCount: Int { Step.allCases.count }
    @State private var step: Step = .welcome
    @State private var forward = true
    @State private var personas: Set<WorkPersona> = []
    @State private var modules: [NotchContent] = []
    @State private var widgets: [WidgetKind] = []
    @State private var routines: Set<OnboardingRoutine> = []
    @State private var prayer = false
    @State private var pickedModules: Set<NotchContent> = []
    @State private var pickedWidgets: Set<WidgetKind> = []
    @State private var pickedRoutines: Set<OnboardingRoutine> = []
    @State private var applied = false
    @State private var weather = false
    @State private var recommendedModules: Set<NotchContent> = []
    @State private var recommendedWidgets: Set<WidgetKind> = []
    @State private var recommendedRoutines: Set<OnboardingRoutine> = []
    @State private var expanded: Set<String> = []
    @State private var trial = OnboardingNotchTrial()
    @State private var demoSent = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(store: AppStore, onClose: @escaping () -> Void) {
        self.store = store; self.onClose = onClose
    }

    #if DEBUG
    /// Gallery stills of a later step with chosen personas.
    init(store: AppStore, previewStep: Int, personas: Set<WorkPersona>) {
        self.init(store: store, onClose: {})
        let plan = OnboardingPlan.recommend(personas: WorkPersona.allCases.filter(personas.contains))
        _step = State(initialValue: Step(rawValue: previewStep) ?? .welcome)
        _personas = State(initialValue: personas)
        _modules = State(initialValue: OnboardingPlan.catalog(Self.allModules, recommended: plan.notchModules))
        _widgets = State(initialValue: OnboardingPlan.catalog(WidgetKind.allCases, recommended: plan.widgets))
        _pickedModules = State(initialValue: Set(plan.notchModules)); _pickedWidgets = State(initialValue: Set(plan.widgets))
        _recommendedModules = State(initialValue: Set(plan.notchModules)); _recommendedWidgets = State(initialValue: Set(plan.widgets))
        _routines = State(initialValue: Set(OnboardingRoutine.allCases)); _pickedRoutines = State(initialValue: plan.routines)
        _recommendedRoutines = State(initialValue: plan.routines)
        _applied = State(initialValue: previewStep >= Step.permissions.rawValue)
    }
    #endif

    private var accent: Color { store.sceneAppearance.accent.color }
    private var theme: Theme { store.mode.theme }
    private var recommendation: OnboardingRecommendation { OnboardingPlan.recommend(personas: WorkPersona.allCases.filter(personas.contains)) }

    var body: some View {
        ZStack {
            OnboardingAurora(accent: accent)
            if step == .desktop {
                OnboardingDesktopStep(store: store, accent: accent, theme: theme, back: { go(-1) }, next: advance)
            } else {
                VStack(spacing: 0) {
                    topBar
                    ZStack {
                        content(step)
                            .id(step)
                            .transition(stepTransition)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    footer
                }
            }
        }
        .frame(width: 760, height: step == .desktop ? OnboardingController.compactSize.height : 600)
        .preferredColorScheme(theme == .dark ? .dark : theme == .system ? nil : .light)
        .toggleStyle(.nova)
        .tint(accent)
    }

    private var stepTransition: AnyTransition {
        guard !reduceMotion else { return .opacity }
        let edge: Edge = forward ? .trailing : .leading
        return .asymmetric(insertion: .move(edge: edge).combined(with: .opacity),
                           removal: .move(edge: edge == .trailing ? .leading : .trailing).combined(with: .opacity))
    }

    @ViewBuilder private func content(_ step: Step) -> some View {
        switch step {
        case .welcome: welcome
        case .personas: personaStep
        case .notch:
            OnboardingNotchStep(store: store, trial: $trial, demoSent: $demoSent,
                                modules: recommendation.notchModules, accent: accent, theme: theme)
        case .setup: setupStep
        case .permissions: permissionStep
        case .desktop: EmptyView()
        case .ready: readyStep
        }
    }

    // MARK: Chrome

    private var topBar: some View {
        HStack {
            Spacer()
            if step.rawValue < Step.permissions.rawValue {
                Button(L("onboarding.skip")) { finish() }
                    .buttonStyle(.novaPlain(.secondary))
                    .transition(.opacity)
            }
        }
        .frame(height: 30).padding(.horizontal, 22).padding(.top, 12)
    }

    private var footer: some View {
        HStack(spacing: 14) {
            Button { go(-1) } label: { Label(L("onboarding.back"), systemImage: "chevron.left") }
                .buttonStyle(.novaCircle)
                .opacity(step == .welcome || step == .ready ? 0 : 1)
                .disabled(step == .welcome || step == .ready)
                .accessibilityLabel(L("onboarding.back"))
            Spacer()
            pageDots
            Spacer()
            Button(action: advance) {
                Label(primaryTitle, systemImage: step == .ready ? "sparkles" : step == .setup ? "checkmark" : "arrow.right")
                    .frame(minWidth: 112)
                    .contentTransition(.opacity)
            }
            .buttonStyle(.novaProminent(accent))
            .keyboardShortcut(.defaultAction)
            .disabled(step == .personas && personas.isEmpty)
        }
        .padding(.horizontal, 28).padding(.vertical, 20)
    }

    private var pageDots: some View {
        HStack(spacing: 7) {
            ForEach(Step.allCases, id: \.self) { item in
                Capsule().fill(item == step ? accent : Color.primary.opacity(0.18))
                    .frame(width: item == step ? 22 : 7, height: 7)
            }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.75), value: step)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("onboarding.step") + " \(step.rawValue + 1)/\(Step.allCases.count)")
    }

    private var primaryTitle: String {
        switch step {
        case .welcome: L("onboarding.start")
        case .personas, .notch, .permissions, .desktop: L("onboarding.next")
        case .setup: L("onboarding.apply")
        case .ready: L("onboarding.done")
        }
    }

    private func header(_ title: String, _ subtitle: String) -> some View {
        VStack(spacing: 6) {
            Text(L(title)).font(.system(size: 28, weight: .bold, design: .rounded))
            Text(L(subtitle)).font(.system(size: 14)).foregroundStyle(.secondary)
        }.multilineTextAlignment(.center).novaRiseIn(0)
    }

    // MARK: Welcome

    private var welcome: some View {
        VStack(spacing: 0) {
            FloatingLogo().padding(.bottom, 18)
            header("onboarding.welcome.title", "onboarding.welcome.subtitle")
            HStack(spacing: 14) {
                previewCard("onboarding.feature.notch", "onboarding.feature.notch.detail", 1) { NotchHint() }
                previewCard("onboarding.feature.widgets", "onboarding.feature.widgets.detail", 2) { DesktopPreview(accent: accent) }
                previewCard("onboarding.feature.reminders", "onboarding.feature.reminders.detail", 3) { MomentPreview() }
            }
            .padding(.top, 26)
            Spacer(minLength: 0)
        }.padding(.top, 4)
    }

    private func previewCard<Preview: View>(_ title: String, _ detail: String, _ index: Int,
                                            @ViewBuilder preview: () -> Preview) -> some View {
        VStack(spacing: 10) {
            preview().frame(width: 196, height: 96)
            Text(L(title)).font(.system(size: 14, weight: .semibold))
        }
        .padding(12)
        .background { NovaCardSurface(theme: theme, cornerRadius: 20) }
        .novaRiseIn(index + 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L(title))
        .accessibilityHint(L(detail))
    }

    // MARK: Personas

    private var personaStep: some View {
        VStack(spacing: 22) {
            header("onboarding.personas.title", "onboarding.personas.subtitle")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 14) {
                ForEach(Array(WorkPersona.allCases.enumerated()), id: \.element) { index, persona in
                    PersonaCard(persona: persona, selected: personas.contains(persona), accent: accent, theme: theme) {
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.65)) {
                            if personas.contains(persona) { personas.remove(persona) } else { personas.insert(persona) }
                        }
                    }
                    .novaRiseIn(index + 1)
                }
            }
            .padding(.horizontal, 60)
            Spacer(minLength: 0)
        }.padding(.top, 8)
    }

    // MARK: Setup

    private var setupStep: some View {
        VStack(spacing: 16) {
            header("onboarding.setup.title", "onboarding.setup.subtitle")
            NotchStage(modules: modules.filter(pickedModules.contains), accent: accent)
                .frame(width: 520, height: 86)
                .novaRiseIn(1)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    tileSection("surface.notch", items: modules.map {
                        .init(id: "m." + $0.rawValue, symbol: NotchLive.symbol($0), color: Self.color($0),
                              title: L("notch.content.\($0.rawValue)"), on: pickedModules.contains($0),
                              recommended: recommendedModules.contains($0))
                    })
                    tileSection("settings.widgets", items: widgets.map {
                        .init(id: "w." + $0.rawValue, symbol: $0.symbol, color: $0.catalogColor, title: $0.localizedName,
                              on: pickedWidgets.contains($0), recommended: recommendedWidgets.contains($0))
                    })
                    tileSection("settings.routines", items: OnboardingRoutine.allCases.map {
                        .init(id: "r." + $0.rawValue, symbol: Self.symbol($0), color: Self.color($0), title: L("widget.\($0.rawValue)"),
                              on: pickedRoutines.contains($0), recommended: recommendedRoutines.contains($0))
                    })
                    tileSection("onboarding.extras", items: [
                        .init(id: "x.prayer", symbol: "moon.stars.fill", color: .teal, title: L("widget.prayer"), on: prayer, recommended: false),
                        .init(id: "x.weather", symbol: "cloud.sun.fill", color: .orange, title: L("widget.weather"), on: weather, recommended: false),
                    ])
                }.padding(.horizontal, 60).padding(.top, 4).padding(.bottom, 18)
            }.scrollIndicators(.never)
                .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.03),
                                             .init(color: .black, location: 0.9), .init(color: .clear, location: 1)],
                                     startPoint: .top, endPoint: .bottom))
        }.padding(.top, 8)
    }

    /// Recommended and picked items show at once; the rest of the catalog folds behind "Show all".
    private func tileSection(_ titleKey: String, items: [SetupTile.Item]) -> some View {
        let open = expanded.contains(titleKey)
        let primary = items.filter { $0.recommended || $0.on }
        let shown = open || primary.isEmpty ? items : primary
        let hidden = items.count - shown.count
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L(titleKey)).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                Spacer()
                if hidden > 0 || (open && items.count > primary.count && !primary.isEmpty) {
                    Button {
                        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
                            if open { expanded.remove(titleKey) } else { expanded.insert(titleKey) }
                        }
                    } label: {
                        Label(open ? L("onboarding.showLess") : L("onboarding.showAll") + " · \(hidden)",
                              systemImage: open ? "chevron.up" : "chevron.down")
                    }.buttonStyle(.novaPlain(accent))
                }
            }.padding(.leading, 4)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                ForEach(shown) { item in
                    SetupTile(item: item, accent: accent, theme: theme) { toggle(item.id) }
                        .transition(.scale(scale: 0.9).combined(with: .opacity))
                }
            }
        }.novaRiseIn(2)
    }

    private func toggle(_ id: String) {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.7)) {
            let raw = String(id.dropFirst(2))
            switch id.prefix(2) {
            case "m.": if let value = NotchContent(rawValue: raw) { flip(&pickedModules, value) }
            case "w.": if let value = WidgetKind(rawValue: raw) { flip(&pickedWidgets, value) }
            case "r.": if let value = OnboardingRoutine(rawValue: raw) { flip(&pickedRoutines, value) }
            default: if raw == "weather" { weather.toggle() } else { prayer.toggle() }
            }
        }
    }

    private func flip<T: Hashable>(_ set: inout Set<T>, _ value: T) {
        if set.contains(value) { set.remove(value) } else { set.insert(value) }
    }

    // MARK: Permissions

    private var permissionStep: some View {
        VStack(spacing: 22) {
            header("onboarding.permissions.title", "onboarding.permissions.subtitle")
            let kinds = neededPermissions
            if kinds.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "checkmark.seal.fill").font(.system(size: 44)).foregroundStyle(.green)
                    Text(L("onboarding.permissions.none")).font(.system(size: 14, weight: .medium)).foregroundStyle(.secondary)
                }.novaRiseIn(1).padding(.top, 30)
            } else {
                NovaCard(theme: theme, padding: 16) {
                    PermissionChecklist(kinds: kinds, tint: accent)
                }
                .frame(width: 500)
                .novaRiseIn(1)
                Label(L("permission.footer"), systemImage: "lock.shield")
                    .font(.system(size: 11.5)).foregroundStyle(.secondary).novaRiseIn(2)
            }
            Spacer(minLength: 0)
        }.padding(.top, 8)
    }

    // MARK: Ready

    private var readyStep: some View {
        VStack(spacing: 18) {
            Spacer(minLength: 0)
            ReadyBurst(accent: accent)
            header("onboarding.ready.title", "onboarding.ready.subtitle")
            if store.canFocusNotch || widgetCount > 0 {
                HStack(spacing: 10) {
                    if store.canFocusNotch { readyChip("capsule.fill", L("onboarding.ready.notch")) }
                    if widgetCount > 0 { readyChip("square.grid.2x2.fill", String(format: L("onboarding.ready.widgets"), widgetCount)) }
                }.novaRiseIn(2)
            } else {
                NotchHint().frame(width: 300, height: 90).novaRiseIn(2)
            }
            Spacer(minLength: 0)
        }
    }

    private var widgetCount: Int {
        guard store.document.preferences.desktopEnabled else { return 0 }
        return store.displays.reduce(0) { $0 + store.layout(for: $1.id).widgets.count }
    }

    private func readyChip(_ symbol: String, _ title: String) -> some View {
        Label(title, systemImage: "checkmark.circle.fill")
            .font(.system(size: 13, weight: .semibold))
            .labelStyle(ReadyChipLabel(symbol: symbol, accent: accent))
            .padding(.horizontal, 14).padding(.vertical, 9)
            .background(Capsule().fill(accent.opacity(0.14)))
    }

    // MARK: Flow

    private func go(_ delta: Int) {
        guard let next = Step(rawValue: step.rawValue + delta) else { return }
        forward = delta > 0
        withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.5, dampingFraction: 0.86)) { step = next }
    }

    private func advance() {
        switch step {
        case .welcome: go(1)
        case .personas:
            let plan = recommendation
            modules = OnboardingPlan.catalog(Self.allModules, recommended: plan.notchModules)
            widgets = OnboardingPlan.catalog(WidgetKind.allCases, recommended: plan.widgets)
            routines = Set(OnboardingRoutine.allCases)
            recommendedModules = Set(plan.notchModules); recommendedWidgets = Set(plan.widgets); recommendedRoutines = plan.routines
            // Desktop widgets are opt-in: recommended ones are marked, none is picked until the user taps it.
            pickedModules = recommendedModules; pickedWidgets = []; pickedRoutines = plan.routines
            weather = store.document.weather.enabled
            go(1)
        case .notch: go(1)
        case .setup:
            apply()
            // The tour shows the widgets; until then they wait hidden instead of landing behind this window.
            if widgetCount > 0 { AppRuntime.shared.holdWidgetsForTour() }
            go(1)
        case .permissions: go(widgetCount > 0 ? 1 : 2)
        case .desktop: go(1)
        case .ready: finish()
        }
    }

    /// Permissions of the features the user kept.
    private var neededPermissions: [PermissionKind] {
        var needed = Set<PermissionKind>()
        if !pickedRoutines.isEmpty || pickedModules.contains(.todo) || prayer { needed.insert(.notifications) }
        if pickedModules.contains(.calendar) { needed.insert(.calendar) }
        if prayer { needed.insert(.location) }
        if !pickedModules.isEmpty && store.document.notch.volumeHUDEnabled { needed.insert(.accessibility) }
        if pickedModules.contains(.music) || pickedWidgets.contains(.music) { needed.insert(.automation) }
        if pickedModules.contains(.home) || pickedWidgets.contains(.home) { needed.insert(.localNetwork) }
        return PermissionKind.offered.filter(needed.contains)
    }

    private func apply() {
        // Going back and applying again only adds what is still picked; present widgets are not duplicated.
        applied = true
        let keptModules = modules.filter(pickedModules.contains)
        var document = store.document
        if !keptModules.isEmpty {
            document.notch.enabledContents = OnboardingPlan.mergedModules(picked: keptModules, existing: document.notch.enabledContents)
            document.preferences.notchEnabled = true
        }
        if pickedRoutines.contains(.pomodoro) { document.preferences.pomodoroEnabled = true }
        if pickedRoutines.contains(.eye) { document.preferences.eyeEnabled = true }
        if pickedRoutines.contains(.breathing) { document.preferences.breathingEnabled = true }
        if pickedRoutines.contains(.water) { document.preferences.waterEnabled = true }
        if prayer { document.prayer.enabled = true }
        if weather != document.weather.enabled { document.weather.enabled = weather }
        if !pickedWidgets.isEmpty { document.preferences.desktopEnabled = true }
        document.onboarding.personas = WorkPersona.allCases.filter(personas.contains)
        store.document = document
        let present = Set(store.layout(for: store.selectedDisplayID).widgets.map(\.kind))
        for kind in widgets where pickedWidgets.contains(kind) && !present.contains(kind) {
            store.addWidgetEnablingIfNeeded(kind)
        }
    }

    private func finish() {
        store.document.onboarding.completedVersion = OnboardingState.current
        if store.document.preferences.notchEnabled {
            store.document.onboarding.markSeen(OnboardingState.Hint.notch)
            if !demoSent { store.showNotice(L("onboarding.hint.notch"), title: "Nova", symbol: "hand.point.up.left") }
        }
        onClose()
    }

    /// Every notch tab with a finished view, in catalog order.
    static var allModules: [NotchContent] { NotchContent.allCases.filter { $0 != .automatic && NotchModuleRegistry.isImplemented($0) } }

    // MARK: Symbols

    static func symbol(_ persona: WorkPersona) -> String {
        switch persona {
        case .developer: "chevron.left.forwardslash.chevron.right"
        case .student: "graduationcap.fill"
        case .designer: "paintbrush.pointed.fill"
        case .office: "briefcase.fill"
        case .wellbeing: "figure.mind.and.body"
        }
    }

    static func color(_ persona: WorkPersona) -> Color {
        switch persona {
        case .developer: .indigo
        case .student: .orange
        case .designer: .pink
        case .office: .blue
        case .wellbeing: .mint
        }
    }

    static func symbol(_ routine: OnboardingRoutine) -> String {
        switch routine {
        case .pomodoro: "timer"
        case .eye: "eye.fill"
        case .breathing: "wind"
        case .water: "drop.fill"
        }
    }

    static func color(_ routine: OnboardingRoutine) -> Color {
        switch routine {
        case .pomodoro: .red
        case .eye: .teal
        case .breathing: .mint
        case .water: .blue
        }
    }

    static func color(_ module: NotchContent) -> Color {
        switch module {
        case .music: .pink
        case .ai: .purple
        case .todo: .orange
        case .clipboard: .brown
        case .system: .gray
        case .calendar: .red
        case .routines: .red
        case .shelf: .cyan
        case .prayer: .teal
        case .health: .green
        case .audio: .blue
        case .clock: .indigo
        case .revenue: .green
        case .home: .orange
        case .automatic: .gray
        }
    }
}

// MARK: - Pieces

/// Soft colored light drifting behind the steps.
private struct OnboardingAurora: View {
    let accent: Color
    @State private var drift = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    /// A radial falloff instead of a blur filter: the same soft light in every renderer.
    private func glow(_ color: Color, opacity: Double, size: CGFloat) -> some View {
        Circle().fill(RadialGradient(colors: [color.opacity(opacity), color.opacity(opacity * 0.35), .clear],
                                     center: .center, startRadius: 0, endRadius: size / 2))
            .frame(width: size, height: size)
    }

    var body: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)
            glow(accent, opacity: colorScheme == .dark ? 0.38 : 0.26, size: 620)
                .offset(x: drift ? -250 : -170, y: drift ? -210 : -150)
            glow(.indigo, opacity: colorScheme == .dark ? 0.42 : 0.22, size: 600)
                .offset(x: drift ? 270 : 200, y: drift ? -130 : -200)
            glow(.cyan, opacity: colorScheme == .dark ? 0.22 : 0.18, size: 560)
                .offset(x: drift ? 140 : 220, y: drift ? 270 : 220)
        }
        .ignoresSafeArea()
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 9).repeatForever(autoreverses: true)) { drift = true }
        }
        .accessibilityHidden(true)
    }
}

private struct FloatingLogo: View {
    @State private var up = false
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        NovaLogo(size: 108, glows: true)
            .shadow(color: .black.opacity(0.22), radius: 18, y: 10)
            .offset(y: up ? -5 : 5)
            .scaleEffect(shown || reduceMotion ? 1 : 0.6)
            .opacity(shown ? 1 : 0)
            .onAppear {
                withAnimation(.spring(response: 0.7, dampingFraction: 0.6)) { shown = true }
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 2.6).repeatForever(autoreverses: true).delay(0.4)) { up = true }
            }
    }
}

private struct PersonaCard: View {
    let persona: WorkPersona
    let selected: Bool
    let accent: Color
    let theme: Theme
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        let preview = OnboardingPlan.recommend(personas: [persona]).notchModules.filter { $0 != .music }.prefix(4)
        Button(action: action) {
            HStack(spacing: 14) {
                NovaIconTile(symbol: OnboardingView.symbol(persona), color: OnboardingView.color(persona), size: 46)
                    .scaleEffect(selected ? 1.06 : 1)
                VStack(alignment: .leading, spacing: 7) {
                    Text(L("onboarding.persona.\(persona.rawValue)")).font(.system(size: 14.5, weight: .semibold))
                    HStack(spacing: 8) {
                        ForEach(Array(preview), id: \.self) { module in
                            Image(systemName: NotchLive.symbol(module)).font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(OnboardingView.color(module))
                        }
                    }.accessibilityHidden(true)
                }
                Spacer(minLength: 0)
                ZStack {
                    Circle().strokeBorder(Color.primary.opacity(0.18), lineWidth: 1.5)
                    if selected {
                        Circle().fill(accent)
                        Image(systemName: "checkmark").font(.system(size: 11, weight: .heavy)).foregroundStyle(.white)
                            .transition(.scale.combined(with: .opacity))
                    }
                }.frame(width: 24, height: 24)
            }
            .padding(16)
            .background { NovaCardSurface(theme: theme, cornerRadius: 20) }
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(selected ? accent : .clear, lineWidth: 2))
            .shadow(color: selected ? accent.opacity(0.25) : .black.opacity(hovered ? 0.1 : 0.04), radius: selected ? 14 : 8, y: 4)
            .scaleEffect(hovered && !selected ? 1.015 : 1)
            .contentShape(RoundedRectangle(cornerRadius: 20))
        }
        .buttonStyle(.plain)
        .onHover { value in withAnimation(.easeOut(duration: 0.15)) { hovered = value } }
        .accessibilityLabel(L("onboarding.persona.\(persona.rawValue)"))
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
    }
}

private struct SetupTile: View {
    struct Item: Identifiable { let id: String; let symbol: String; let color: Color; let title: String; let on: Bool; var recommended = false }
    let item: Item
    let accent: Color
    let theme: Theme
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                NovaIconTile(symbol: item.symbol, color: item.on ? item.color : .gray, size: 30)
                    .saturation(item.on ? 1 : 0.2)
                Text(item.title).font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(item.on ? .primary : .secondary).lineLimit(1).minimumScaleFactor(0.85)
                if item.recommended {
                    Image(systemName: "sparkle").font(.system(size: 9, weight: .bold)).foregroundStyle(accent)
                        .help(L("onboarding.recommended"))
                        .accessibilityLabel(L("onboarding.recommended"))
                }
                Spacer(minLength: 0)
                Image(systemName: item.on ? "checkmark.circle.fill" : "plus.circle")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(item.on ? accent : Color.secondary)
                    .contentTransition(.symbolEffect(.replace))
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .background { NovaCardSurface(theme: theme, cornerRadius: 14) }
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(item.on ? accent.opacity(0.5) : .clear, lineWidth: 1.2))
            .contentShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.title)
        .accessibilityAddTraits(item.on ? [.isSelected, .isButton] : .isButton)
    }
}

/// A drawn top of a screen with the notch, showing the picked tabs as they will appear.
struct NotchStage: View {
    let modules: [NotchContent]
    let accent: Color
    @State private var open = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .top) {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(LinearGradient(colors: [Color(red: 0.16, green: 0.2, blue: 0.32), Color(red: 0.32, green: 0.36, blue: 0.5)],
                                     startPoint: .top, endPoint: .bottom))
            UnevenRoundedRectangle(bottomLeadingRadius: 22, bottomTrailingRadius: 22, style: .continuous)
                .fill(.black)
                .frame(width: open ? max(170, CGFloat(modules.count) * 36 + 40) : 150, height: open ? 64 : 26)
                .overlay(alignment: .bottom) {
                    HStack(spacing: 12) {
                        ForEach(modules, id: \.self) { module in
                            Image(systemName: NotchLive.symbol(module))
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(OnboardingView.color(module).mix(with: .white, by: 0.25))
                                .transition(.scale(scale: 0.3).combined(with: .opacity))
                        }
                    }
                    .padding(.bottom, 12).opacity(open ? 1 : 0)
                }
                .animation(.spring(response: 0.45, dampingFraction: 0.75), value: modules)
        }
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .shadow(color: .black.opacity(0.18), radius: 12, y: 6)
        .onAppear {
            withAnimation(reduceMotion ? nil : .spring(response: 0.6, dampingFraction: 0.72).delay(0.25)) { open = true }
        }
        .accessibilityHidden(true)
    }
}

/// Drawn check with a ring of dots flying out.
private struct ReadyBurst: View {
    let accent: Color
    @State private var drawn = false
    @State private var burst = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            ForEach(0..<12, id: \.self) { index in
                Circle().fill([accent, .indigo, .teal, .pink][index % 4])
                    .frame(width: 7, height: 7)
                    .offset(y: burst ? -78 : -30)
                    .rotationEffect(.degrees(Double(index) * 30))
                    .opacity(burst ? 0 : 1)
            }
            Circle().fill(LinearGradient(colors: [accent.mix(with: .white, by: 0.2), accent], startPoint: .top, endPoint: .bottom))
                .frame(width: 96, height: 96)
                .shadow(color: accent.opacity(0.45), radius: 20, y: 8)
                .scaleEffect(drawn || reduceMotion ? 1 : 0.4)
            CheckShape().trim(from: 0, to: drawn || reduceMotion ? 1 : 0)
                .stroke(.white, style: StrokeStyle(lineWidth: 8, lineCap: .round, lineJoin: .round))
                .frame(width: 42, height: 32)
        }
        .frame(width: 180, height: 180)
        .onAppear {
            withAnimation(.spring(response: 0.55, dampingFraction: 0.6)) { drawn = true }
            guard !reduceMotion else { return }
            withAnimation(.easeOut(duration: 0.9).delay(0.25)) { burst = true }
        }
        .accessibilityHidden(true)
    }
}

private struct CheckShape: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.minX, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.width * 0.38, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        }
    }
}

/// A cursor gliding to the notch, which opens: where Nova lives.
struct NotchHint: View {
    @State private var phase = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .top) {
            RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.06))
            UnevenRoundedRectangle(bottomLeadingRadius: phase ? 18 : 9, bottomTrailingRadius: phase ? 18 : 9, style: .continuous)
                .fill(.black)
                .frame(width: phase ? 190 : 110, height: phase ? 46 : 20)
                .overlay(alignment: .bottom) {
                    HStack(spacing: 10) {
                        ForEach(["music.note", "checklist", "moon.stars.fill", "timer"], id: \.self) {
                            Image(systemName: $0).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.85))
                        }
                    }.padding(.bottom, 9).opacity(phase ? 1 : 0)
                }
            Image(systemName: "cursorarrow").font(.system(size: 18, weight: .bold))
                .foregroundStyle(.primary)
                .offset(x: phase ? 8 : 70, y: phase ? 14 : 58)
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .task {
            guard !reduceMotion else { phase = true; return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(700))
                withAnimation(.spring(response: 0.7, dampingFraction: 0.78)) { phase = true }
                try? await Task.sleep(for: .milliseconds(2200))
                withAnimation(.easeInOut(duration: 0.5)) { phase = false }
            }
        }
        .accessibilityHidden(true)
    }
}

private struct ReadyChipLabel: LabelStyle {
    let symbol: String
    let accent: Color
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 7) {
            Image(systemName: symbol).foregroundStyle(accent).accessibilityHidden(true)
            configuration.title
            configuration.icon.foregroundStyle(accent)
        }
    }
}

/// Widgets popping onto a small wallpaper.
private struct DesktopPreview: View {
    let accent: Color
    @State private var shown = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let tiles: [(x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat, symbol: String, color: Color)] = [
        (14, 14, 70, 40, "clock.fill", .indigo), (110, 12, 72, 30, "cloud.sun.fill", .orange),
        (96, 52, 86, 32, "music.note", .pink), (14, 62, 60, 22, "checklist", .teal),
    ]

    var body: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(LinearGradient(colors: [accent.opacity(0.35), .indigo.opacity(0.3)], startPoint: .topLeading, endPoint: .bottomTrailing))
            ForEach(Array(tiles.enumerated()), id: \.offset) { index, tile in
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.ultraThinMaterial)
                    .overlay(Image(systemName: tile.symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(tile.color))
                    .frame(width: tile.w, height: tile.h)
                    .offset(x: tile.x, y: tile.y)
                    .scaleEffect(index < shown ? 1 : 0.6)
                    .opacity(index < shown ? 1 : 0)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .task {
            guard !reduceMotion else { shown = tiles.count; return }
            while !Task.isCancelled {
                for index in 1...tiles.count {
                    try? await Task.sleep(for: .milliseconds(380))
                    withAnimation(.spring(response: 0.4, dampingFraction: 0.7)) { shown = index }
                }
                try? await Task.sleep(for: .milliseconds(1800))
                withAnimation(.easeInOut(duration: 0.35)) { shown = 0 }
            }
        }
        .accessibilityHidden(true)
    }
}

/// A reminder dropping out of the notch.
private struct MomentPreview: View {
    @State private var down = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .top) {
            RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.06))
            UnevenRoundedRectangle(bottomLeadingRadius: down ? 16 : 9, bottomTrailingRadius: down ? 16 : 9, style: .continuous)
                .fill(.black)
                .frame(width: down ? 176 : 110, height: down ? 44 : 20)
                .overlay(alignment: .bottom) {
                    HStack(spacing: 8) {
                        Image(systemName: "drop.fill").foregroundStyle(.cyan)
                        Capsule().fill(.white.opacity(0.75)).frame(width: 70, height: 6)
                        Spacer(minLength: 0)
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.white.opacity(0.7))
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 14).padding(.bottom, 9)
                    .opacity(down ? 1 : 0)
                }
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .task {
            guard !reduceMotion else { down = true; return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(900))
                withAnimation(.spring(response: 0.55, dampingFraction: 0.72)) { down = true }
                try? await Task.sleep(for: .milliseconds(2300))
                withAnimation(.easeInOut(duration: 0.45)) { down = false }
            }
        }
        .accessibilityHidden(true)
    }
}
