import SwiftUI

/// The scene switcher under the canvas: one capsule with the scene menu, add and more.
struct SceneControls: View {
    @Bindable var store: AppStore
    @Environment(\.colorScheme) private var colorScheme
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "square.stack.fill").font(.system(size: 11, weight: .semibold)).foregroundStyle(.tint)
                .padding(.leading, 4)
                .accessibilityHidden(true)
            Picker(L("scene.title"), selection: Binding(get: { store.mode.selectedSceneID }, set: { store.selectScene($0) })) {
                ForEach(store.mode.scenes) { scene in
                    Text(scene.nameKey.map { L($0) } ?? scene.name).tag(scene.id)
                }
            }
            .labelsHidden().pickerStyle(.menu).menuStyle(.borderlessButton).fixedSize()
            .accessibilityLabel(L("scene.title"))
            Divider().frame(height: 14).padding(.horizontal, 2)
            Button { store.addScene() } label: { Image(systemName: "plus").frame(width: 22, height: 22).contentShape(Rectangle()) }
                .accessibilityLabel(L("scene.add")).help(L(store.canAddScene ? "scene.add" : "quota.limitReached")).disabled(!store.canAddScene)
            Menu {
                Button { store.duplicateScene() } label: { Label(L("scene.duplicate"), systemImage: "square.on.square") }.disabled(!store.canAddScene)
                Button(role: .destructive) { store.removeScene() } label: { Label(L("scene.remove"), systemImage: "trash") }.disabled(store.mode.scenes.count <= 1)
            } label: { Image(systemName: "ellipsis") }.accessibilityLabel(L("scene.title"))
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .padding(.trailing, 4)
        }
        .buttonStyle(.borderless).controlSize(.small)
        .font(.system(size: 11.5, weight: .semibold))
        .foregroundStyle(.primary)
        .padding(.horizontal, 6).frame(height: 30)
        .background(Capsule().fill(.regularMaterial))
        .overlay(Capsule().strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.08), lineWidth: 0.75))
    }
}

/// Scene accent, background, text size and corners as card rows (inside a `NotchCardSection`).
struct SceneAppearanceSettingsView: View {
    @Bindable var store: AppStore
    @Namespace private var accentRing
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            NotchRow(title: L("scene.accent"), symbol: "paintpalette.fill", color: store.sceneAppearance.accent.color) {
                HStack(spacing: 8) {
                    ForEach(SceneAccent.allCases, id: \.self) { accent in accentDot(accent) }
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                Label(L("scene.background"), systemImage: "photo.fill").environment(\.notchRowTint, .cyan)
                NotchSegmentedControl(selection: appearanceBinding(\.background),
                                      items: SceneBackground.allCases.map { .init(value: $0, title: L("scene.background." + $0.rawValue)) })
                    .accessibilityLabel(L("scene.background"))
            }
            .padding(.vertical, 2)
            sliderRow("scene.textScale", symbol: "textformat.size", color: .blue, value: appearanceBinding(\.textScale), range: 0.8...1.4, step: 0.05,
                      text: store.sceneAppearance.textScale.formatted(.percent.locale(store.locale).precision(.fractionLength(0))))
            sliderRow("scene.corners", symbol: "square.dashed", color: .gray, value: appearanceBinding(\.cornerRadius), range: 0...40, step: 1,
                      text: store.sceneAppearance.cornerRadius.formatted(.number.locale(store.locale).precision(.fractionLength(0))))
        }
    }

    private func accentDot(_ accent: SceneAccent) -> some View {
        let selected = store.sceneAppearance.accent == accent
        return Button {
            var appearance = store.sceneAppearance; appearance.accent = accent
            withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.7)) { store.updateSceneAppearance(appearance) }
        } label: {
            Circle().fill(accent.color).frame(width: 16, height: 16)
                .overlay(Circle().strokeBorder(.white.opacity(0.5), lineWidth: 0.5))
                .padding(3)
                .overlay {
                    if selected {
                        Circle().strokeBorder(accent.color, lineWidth: 2)
                            .matchedGeometryEffect(id: "ring", in: accentRing)
                    }
                }
                .scaleEffect(selected ? 1.05 : 1)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L("scene.accent." + accent.rawValue))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func sliderRow(_ key: String, symbol: String, color: Color, value: Binding<Double>, range: ClosedRange<Double>, step: Double, text: String) -> some View {
        NotchRow(title: L(key), symbol: symbol, color: color) {
            HStack(spacing: 8) {
                Slider(value: value, in: range, step: step).frame(width: 72).accessibilityLabel(L(key))
                Text(text).font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary)
                    .frame(width: 34, alignment: .trailing).accessibilityHidden(true)
            }
        }
    }

    private func appearanceBinding<Value>(_ path: WritableKeyPath<SceneAppearance, Value>) -> Binding<Value> {
        Binding(get: { store.sceneAppearance[keyPath: path] }, set: { value in
            var appearance = store.sceneAppearance; appearance[keyPath: path] = value
            store.updateSceneAppearance(appearance)
        })
    }
}
