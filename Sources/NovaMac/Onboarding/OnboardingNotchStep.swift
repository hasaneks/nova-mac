import SwiftUI

/// The welcome flow's live notch step: the switch turns the real panel on, a moment arrives through it at once,
/// and the two task chips tick when the pointer actually reaches and opens it.
struct OnboardingNotchStep: View {
    @Bindable var store: AppStore
    @Binding var trial: OnboardingNotchTrial
    /// The demo moment was sent; `finish()` then skips its own hint.
    @Binding var demoSent: Bool
    let modules: [NotchContent]
    let accent: Color
    let theme: Theme
    @State private var display: DisplayInfo?

    private var notchOn: Bool { store.document.preferences.notchEnabled }
    private var panelHere: Bool {
        display.map { OnboardingNotchTrial.panelShows(on: $0, preferences: store.document.notch) } ?? store.canFocusNotch
    }
    private var noHousingHere: Bool { display.map { $0.notchHeight == 0 } ?? false }

    var body: some View {
        VStack(spacing: 18) {
            VStack(spacing: 6) {
                Text(L("onboarding.notch.title")).font(.system(size: 28, weight: .bold, design: .rounded))
                Text(L("onboarding.notch.subtitle")).font(.system(size: 14)).foregroundStyle(.secondary)
            }.multilineTextAlignment(.center).novaRiseIn(0)
            NotchStage(modules: modules, accent: accent)
                .frame(width: 520, height: 86)
                .novaRiseIn(1)
            NovaCard(theme: theme, padding: 16) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 12) {
                        NovaIconTile(symbol: "capsule.fill", color: .indigo, size: 30)
                        Text(L("onboarding.notch.toggle")).font(.system(size: 14, weight: .semibold))
                        Spacer(minLength: 0)
                        Toggle(L("onboarding.notch.toggle"), isOn: Binding(get: { notchOn }, set: { setNotch($0) }))
                            .labelsHidden()
                    }
                    if notchOn && !panelHere, let display {
                        Button { showHere(display) } label: {
                            Label(L("onboarding.notch.showHere") + " · " + display.name, systemImage: "display")
                        }
                        .buttonStyle(.novaProminent(accent, large: false))
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                    // Shown before the switch too, so the step says what it will ask.
                    if !notchOn || store.canFocusNotch {
                        HStack(spacing: 10) {
                            TaskChip(title: L("onboarding.notch.task.hover"), symbol: "cursorarrow.motionlines",
                                     done: store.notchEngagement.hovered, accent: accent)
                            TaskChip(title: L("onboarding.notch.task.open"), symbol: "cursorarrow.click",
                                     done: store.notchEngagement.opened, accent: accent)
                        }
                        .opacity(notchOn ? 1 : 0.55)
                        .transition(.opacity)
                    }
                    if notchOn && panelHere && noHousingHere, let display { bandPresets(display) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(width: 500)
            .novaRiseIn(2)
            Spacer(minLength: 0)
        }
        .padding(.top, 8)
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: notchOn)
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: panelHere)
        .onAppear {
            display = OnboardingController.shared.display
            store.notchEngagement = NotchEngagement()
        }
        // The panel exists a moment after the switch: greet once it can show.
        .task(id: panelReady) { await greet() }
    }

    private var panelReady: Bool { notchOn && store.canFocusNotch }

    private func greet() async {
        guard panelReady, !demoSent else { return }
        try? await Task.sleep(for: .milliseconds(600))
        guard !Task.isCancelled, panelReady else { return }
        store.showNotice(L("onboarding.notch.demo"), title: "Nova", symbol: "hand.wave.fill", kind: .general, key: "onboarding.demo")
        demoSent = true
    }

    private func setNotch(_ on: Bool) {
        var document = store.document
        if on {
            // A screen without a panel gets one only from "Show here".
            trial.turnOn(notchEnabled: &document.preferences.notchEnabled, preferences: &document.notch, showOn: nil)
            if !modules.isEmpty {
                document.notch.enabledContents = OnboardingPlan.mergedModules(picked: modules, existing: document.notch.enabledContents)
            }
        } else {
            trial.turnOff(notchEnabled: &document.preferences.notchEnabled, preferences: &document.notch)
            demoSent = false
        }
        store.document = document
    }

    private func showHere(_ display: DisplayInfo) {
        var document = store.document
        trial.turnOn(notchEnabled: &document.preferences.notchEnabled, preferences: &document.notch, showOn: display)
        store.document = document
        demoSent = false
    }

    private func bandPresets(_ display: DisplayInfo) -> some View {
        let current = store.document.notch.size(for: display.id).idlePreset
        return HStack(spacing: 8) {
            Image(systemName: "rectangle.topthird.inset.filled").foregroundStyle(.secondary).accessibilityHidden(true)
            Picker(L("onboarding.notch.band"), selection: Binding(get: { current }, set: { preset in
                guard let preset else { return }
                store.editNotch { preferences in
                    var size = preferences.size(for: display.id)
                    size.apply(preset)
                    preferences.setSize(size, for: display.id)
                }
            })) {
                ForEach(NotchSize.IdlePreset.allCases, id: \.self) { preset in
                    Text(L("notch.size.preset.\(preset.rawValue)")).tag(Optional(preset))
                }
            }
            .pickerStyle(.segmented)
        }
    }
}

private struct TaskChip: View {
    let title: String
    let symbol: String
    let done: Bool
    let accent: Color

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: done ? "checkmark.circle.fill" : symbol)
                .foregroundStyle(done ? accent : .secondary)
                .contentTransition(.symbolEffect(.replace))
            Text(title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(done ? .primary : .secondary)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(Capsule().fill(done ? accent.opacity(0.14) : Color.primary.opacity(0.06)))
        .animation(.spring(response: 0.35, dampingFraction: 0.7), value: done)
        .accessibilityElement(children: .combine)
        .accessibilityValue(done ? L("onboarding.notch.task.done") : "")
    }
}
