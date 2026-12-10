import SwiftUI

// Building blocks of the Notch settings page: the sub-page switcher, grouped cards with tiled rows,
// choice chips and module colors.

/// The Notch page's sub-pages.
enum NotchSettingsTab: String, CaseIterable, Identifiable {
    case modules, behavior, appearance, displays
    var id: String { rawValue }
    var titleKey: String {
        switch self {
        case .modules: "notch.tab.modules"
        case .behavior: "notch.behavior"
        case .appearance: "notch.tab.appearance"
        case .displays: "notch.tab.displays"
        }
    }
    var symbol: String {
        switch self {
        case .modules: "square.grid.2x2"
        case .behavior: "cursorarrow.click.2"
        case .appearance: "paintbrush"
        case .displays: "display.2"
        }
    }
}

extension NotchContent {
    /// Tile color of the module, in the iOS Settings idiom.
    var tileColor: Color {
        switch self {
        case .automatic, .clock: .gray
        case .music: .pink
        case .system: .blue
        case .health: .green
        case .ai: .purple
        case .routines: .red
        case .prayer: .teal
        case .audio: .indigo
        case .shelf: .brown
        case .calendar: Color(red: 0.96, green: 0.36, blue: 0.22)
        case .clipboard: .cyan
        case .revenue: Color(red: 0.92, green: 0.66, blue: 0.08)
        case .home: .mint
        case .todo: .orange
        }
    }
    @MainActor var localizedName: String { L("notch.content." + rawValue) }
}

extension AppStore {
    /// Applies one change to the notch preferences; an unchanged value writes nothing.
    func editNotch(_ change: (inout NotchPreferences) -> Void) {
        var preferences = document.notch
        change(&preferences)
        guard preferences != document.notch else { return }
        setNotchPreferences(preferences)
    }
}

// MARK: - Segmented control

/// iOS style capsule segmented control; the highlight slides between segments.
struct NotchSegmentedControl<Value: Hashable>: View {
    struct Item { let value: Value; let title: String; var symbol: String? = nil }
    @Binding var selection: Value
    let items: [Item]
    var compact = false
    @Namespace private var highlight
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 2) {
            ForEach(items, id: \.value) { item in
                let selected = item.value == selection
                Button {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.82)) { selection = item.value }
                } label: {
                    HStack(spacing: 6) {
                        if let symbol = item.symbol { Image(systemName: symbol).font(.system(size: compact ? 10 : 11.5, weight: .semibold)) }
                        Text(item.title).lineLimit(1)
                    }
                    .font(.system(size: compact ? 11.5 : 12.5, weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected ? Color.primary : Color.secondary)
                    .padding(.horizontal, compact ? 10 : 12)
                    .frame(maxWidth: compact ? nil : .infinity, minHeight: compact ? 24 : 30)
                    .background {
                        if selected {
                            Capsule().fill(colorScheme == .dark ? Color.white.opacity(0.16) : Color.white)
                                .shadow(color: .black.opacity(colorScheme == .dark ? 0.3 : 0.12), radius: 3, y: 1)
                                .matchedGeometryEffect(id: "highlight", in: highlight)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.title)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Capsule().fill(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.07)))
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Cards and rows

/// Tile color for rows whose label comes from elsewhere (the HUD row, the launcher row).
private struct NotchRowTintKey: EnvironmentKey { static let defaultValue: Color = .gray }
extension EnvironmentValues {
    var notchRowTint: Color {
        get { self[NotchRowTintKey.self] }
        set { self[NotchRowTintKey.self] = newValue }
    }
}

/// A row label as an iOS Settings row: the symbol on a colored tile, then the title.
struct NotchRowLabelStyle: LabelStyle {
    @Environment(\.notchRowTint) private var tint
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(LinearGradient(colors: [tint.mix(with: .white, by: 0.18), tint.mix(with: .black, by: 0.08)],
                                     startPoint: .top, endPoint: .bottom))
                .frame(width: 26, height: 26)
                .overlay(configuration.icon.font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.white))
                .accessibilityHidden(true)
            configuration.title.font(.system(size: 13))
        }
    }
}

/// Label leading, control trailing, so native switches, pickers and buttons line up in a card.
struct NotchRowContentStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 12) {
            configuration.label
            Spacer(minLength: 12)
            configuration.content
        }
    }
}

/// A titled, inset grouped card: each child is a row, hairlines between rows.
struct NotchCardSection<Content: View>: View {
    var title: String?
    var theme: Theme
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                Text(title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.secondary)
                    .padding(.leading, 8)
                    .accessibilityAddTraits(.isHeader)
            }
            NovaCard(theme: theme, padding: 0) {
                Group(subviews: content) { rows in
                    ForEach(rows) { row in
                        if row.id != rows.first?.id {
                            Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 0.5).padding(.leading, 52)
                        }
                        row.padding(.horizontal, 14).padding(.vertical, 8).frame(minHeight: 44)
                    }
                }
            }
            .labelStyle(NotchRowLabelStyle())
            .labeledContentStyle(NotchRowContentStyle())
        }
    }
}

/// A row with a tiled symbol, a title and a trailing control.
struct NotchRow<Trailing: View>: View {
    let title: String
    let symbol: String
    let color: Color
    @ViewBuilder var trailing: Trailing
    var body: some View {
        LabeledContent {
            trailing
        } label: {
            Label(title, systemImage: symbol).environment(\.notchRowTint, color)
        }
    }
}

/// A switch row.
struct NotchToggleRow: View {
    let title: String
    let symbol: String
    let color: Color
    @Binding var isOn: Bool
    var body: some View {
        Toggle(isOn: $isOn) { Label(title, systemImage: symbol) }
            .toggleStyle(.nova)
            .environment(\.notchRowTint, color)
    }
}

/// A row whose choices sit under its title as icon chips.
struct NotchChoiceRow<Value: Hashable>: View {
    struct Choice { let value: Value; let title: String; let symbol: String }
    let title: String
    let symbol: String
    let color: Color
    @Binding var selection: Value
    let choices: [Choice]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: symbol).environment(\.notchRowTint, color)
            HStack(spacing: 8) {
                ForEach(choices, id: \.value) { choice in chip(choice) }
            }
            .padding(.leading, 38)
            .padding(.bottom, 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 2)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }

    private func chip(_ choice: Choice) -> some View {
        let selected = choice.value == selection
        return Button {
            withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.75)) { selection = choice.value }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: choice.symbol).font(.system(size: 11, weight: .semibold))
                Text(choice.title).font(.system(size: 12, weight: .medium)).lineLimit(1)
            }
            .padding(.horizontal, 12).frame(height: 28)
            .foregroundStyle(selected ? Color.white : Color.primary)
            .background {
                Capsule().fill(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.primary.opacity(0.06)))
            }
            .overlay(Capsule().strokeBorder(Color.primary.opacity(selected ? 0 : 0.08), lineWidth: 0.5))
            .scaleEffect(selected ? 1 : 0.98)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(choice.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - Tab bar placement cards

/// A tiny drawing of the open notch with its tab bar where `placement` puts it.
struct NotchTabBarSketch: View {
    let placement: NotchTabBarPlacement
    var selected: Bool

    var body: some View {
        ZStack(alignment: .top) {
            LinearGradient(colors: [Color(red: 0.36, green: 0.42, blue: 0.86), Color(red: 0.62, green: 0.4, blue: 0.78)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            VStack(spacing: 5) {
                VStack(spacing: 0) {
                    if placement == .header { dots.padding(.top, 6) } else { Color.clear.frame(height: 8) }
                    Spacer(minLength: 0)
                    VStack(spacing: 3) {
                        RoundedRectangle(cornerRadius: 2).fill(.white.opacity(0.28)).frame(width: 52, height: 5)
                        RoundedRectangle(cornerRadius: 2).fill(.white.opacity(0.16)).frame(width: 40, height: 5)
                    }
                    Spacer(minLength: 0)
                    if placement == .bottomDock {
                        Rectangle().fill(.white.opacity(0.12)).frame(height: 0.5)
                        dots.padding(.vertical, 5)
                    }
                }
                .frame(width: 96, height: placement == .bottomDock ? 62 : 52)
                .background(Color.black, in: UnevenRoundedRectangle(bottomLeadingRadius: 12, bottomTrailingRadius: 12, style: .continuous))
                if placement == .floatingDock {
                    dots.padding(.horizontal, 8).padding(.vertical, 5)
                        .background(Color.black, in: Capsule())
                }
            }
        }
        .frame(height: 92)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: selected)
        .accessibilityHidden(true)
    }

    private var dots: some View {
        HStack(spacing: 5) {
            ForEach(0..<4, id: \.self) { index in
                Circle().fill(index == 0 ? Color.white : Color.white.opacity(0.4)).frame(width: 5, height: 5)
            }
        }
    }
}

struct NotchTabBarPlacementPicker: View {
    @Binding var selection: NotchTabBarPlacement
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 12) {
            ForEach(NotchTabBarPlacement.allCases, id: \.self) { placement in
                let selected = placement == selection
                Button {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.72)) { selection = placement }
                } label: {
                    VStack(spacing: 9) {
                        NotchTabBarSketch(placement: placement, selected: selected)
                            .overlay {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.primary.opacity(0.1)), lineWidth: selected ? 2.5 : 0.75)
                            }
                            .scaleEffect(selected ? 1 : 0.97)
                        HStack(spacing: 5) {
                            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 13))
                                .foregroundStyle(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.secondary.opacity(0.6)))
                                .contentTransition(.symbolEffect(.replace))
                            Text(L("notch.tabBar." + placement.rawValue))
                                .font(.system(size: 12, weight: selected ? .semibold : .regular))
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("notch.tabBar." + placement.rawValue))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("notch.tabBar"))
    }
}
