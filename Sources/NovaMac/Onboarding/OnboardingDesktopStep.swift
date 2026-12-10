import SwiftUI

/// The welcome flow's desktop tour, drawn in the window's bottom bar: the widgets rise above other windows
/// one by one with their names beside them. "Edit" turns on the real layout editing so they can be dragged
/// right away; the chips say where editing and the full catalog live afterwards.
struct OnboardingDesktopStep: View {
    @Bindable var store: AppStore
    let accent: Color
    let theme: Theme
    let back: () -> Void
    let next: () -> Void
    @State private var count = 0

    var body: some View {
        HStack(spacing: 18) {
            Button(action: back) { Label(L("onboarding.back"), systemImage: "chevron.left") }
                .buttonStyle(.novaCircle)
                .accessibilityLabel(L("onboarding.back"))
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "square.grid.2x2.fill").foregroundStyle(accent).accessibilityHidden(true)
                    Text(L("onboarding.desktop.title")).font(.system(size: 17, weight: .bold, design: .rounded))
                    if count > 0 {
                        Text("\(count)").font(.system(size: 12, weight: .bold)).monospacedDigit()
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background(Capsule().fill(accent.opacity(0.18)))
                            .accessibilityLabel(String(format: L("onboarding.desktop.count"), count))
                    }
                }
                HStack(spacing: 8) {
                    Button(action: toggleEditing) {
                        Label(L(store.desktopEditing ? "action.done" : "onboarding.desktop.edit"),
                              systemImage: store.desktopEditing ? "checkmark" : "hand.draw.fill")
                    }
                    .buttonStyle(.novaProminent(store.desktopEditing ? .green : accent, large: false))
                    tip("menubar.rectangle", "onboarding.desktop.tip.menu")
                    tip("square.grid.3x3.square", "onboarding.desktop.tip.studio")
                }
            }
            Spacer(minLength: 0)
            Button(action: next) {
                Label(L("onboarding.next"), systemImage: "arrow.right").frame(minWidth: 96)
            }
            .buttonStyle(.novaProminent(accent))
            .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 24)
        .frame(width: OnboardingController.compactSize.width, height: OnboardingController.compactSize.height)
        .task { await start() }
        .onDisappear(perform: stop)
    }

    private func tip(_ symbol: String, _ key: String) -> some View {
        Label(L(key), systemImage: symbol)
            .font(.system(size: 12, weight: .semibold))
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(Capsule().fill(Color.primary.opacity(0.07)))
    }

    private func start() async {
        OnboardingController.shared.setCompact(true)
        AppRuntime.shared.revealWidgetsForTour()
        // The window and the lifted widgets settle before the labels measure their frames.
        try? await Task.sleep(for: .milliseconds(350))
        guard !Task.isCancelled else { return }
        let widgets = AppRuntime.shared.tourWidgets()
        count = widgets.count
        let delays = widgets.indices.map { WidgetTourPlan.delay(index: $0, count: widgets.count) }
        WidgetCoachMarks.shared.show(widgets.map { .init(widget: $0.widget, frame: $0.frame, area: $0.area) },
                                     accent: accent, delays: delays, level: .floating)
        if !widgets.isEmpty {
            store.showNotice(String(format: L("onboarding.desktop.notice"), widgets.count), title: "Nova",
                             symbol: "square.grid.2x2.fill", kind: .general, key: "onboarding.widgets")
        }
        store.document.onboarding.markSeen(OnboardingState.Hint.widget)
    }

    private func toggleEditing() {
        store.desktopEditing.toggle()
        // Labels would point at the old places once widgets move.
        if store.desktopEditing { WidgetCoachMarks.shared.hide() }
    }

    private func stop() {
        store.desktopEditing = false
        WidgetCoachMarks.shared.hide()
        AppRuntime.shared.endWidgetTour()
        OnboardingController.shared.setCompact(false)
    }
}
