import SwiftUI

/// Clock settings; only the controls the selected style actually draws.
struct ClockInspector: View {
    @Bindable var store: AppStore
    var widget: WidgetInstance
    private var capabilities: ClockStyleCapabilities { ClockStyleCapabilities.of(style: widget.resolvedStyle) }
    private var zones: [String] {
        Array(Set(["Europe/Istanbul", "Europe/London", "Europe/Berlin", "America/New_York", "America/Los_Angeles", "Asia/Dubai", "Asia/Tokyo", "UTC"] + [widget.clock.timezoneIdentifier].compactMap { $0 })).sorted()
    }
    /// Rows for a `NotchCardSection`: each control is its own row with a tiled symbol.
    var body: some View {
        Group {
            if capabilities.contains(.hourFormat) {
                StudioStackedRow(title: L("clock.format"), symbol: "clock.fill", color: .orange) {
                    NotchSegmentedControl(selection: binding(\.format, fallback: .system),
                                          items: ClockFormat.allCases.map { .init(value: $0, title: L("clock.format." + $0.rawValue)) })
                        .accessibilityLabel(L("clock.format"))
                }
            }
            if capabilities.contains(.timeZone) {
                NotchRow(title: L("clock.timezone"), symbol: "globe", color: .blue) {
                    Picker(L("clock.timezone"), selection: binding(\.timezoneIdentifier, fallback: nil)) {
                        Text(L("clock.device")).tag(Optional<String>.none)
                        ForEach(zones, id: \.self) { value in Text(TimeZone(identifier: value)?.localizedName(for: .generic, locale: store.locale) ?? value).tag(Optional(value)) }
                    }
                    .labelsHidden().frame(maxWidth: 130)
                    .accessibilityLabel(L("clock.timezone"))
                }
            }
            if capabilities.contains(.date) {
                NotchToggleRow(title: L("clock.date"), symbol: "calendar", color: .red, isOn: binding(\.showDate, fallback: true))
            }
            if capabilities.contains(.seconds) {
                NotchToggleRow(title: L("clock.seconds"), symbol: "stopwatch.fill", color: .orange, isOn: Binding(get: {
                    store.selectedWidget?.clock.showSeconds ?? store.document.preferences.showSeconds
                }, set: { enabled in
                    guard var current = store.selectedWidget, current.id == widget.id else { return }
                    current.clock.showSeconds = enabled; store.updateWidget(current)
                }))
            }
            if capabilities.contains(.typography) {
                NotchRow(title: L("clock.typography"), symbol: "textformat", color: .indigo) {
                    Picker(L("clock.typography"), selection: binding(\.typography, fallback: .standard)) {
                        ForEach(ClockTypography.allCases, id: \.self) { value in Text(L("clock.typography." + value.rawValue)).tag(value) }
                    }
                    .labelsHidden().fixedSize()
                    .accessibilityLabel(L("clock.typography"))
                }
            }
            if capabilities.contains(.weight) {
                NotchRow(title: L("clock.weight"), symbol: "bold", color: .purple) {
                    Picker(L("clock.weight"), selection: binding(\.weight, fallback: .regular)) {
                        ForEach(ClockWeight.allCases, id: \.self) { value in Text(L("clock.weight." + value.rawValue)).tag(value) }
                    }
                    .labelsHidden().fixedSize()
                    .accessibilityLabel(L("clock.weight"))
                }
            }
            if capabilities.contains(.size) {
                NotchRow(title: L("clock.size"), symbol: "textformat.size", color: .gray) {
                    HStack(spacing: 8) {
                        Slider(value: binding(\.sizeScale, fallback: 1), in: 0.7...1.5, step: 0.05)
                            .frame(width: 72)
                            .accessibilityLabel(L("clock.size"))
                        Text(widget.clock.sizeScale.formatted(.percent.locale(store.locale).precision(.fractionLength(0))))
                            .font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary)
                            .frame(width: 34, alignment: .trailing).accessibilityHidden(true)
                    }
                }
            }
            if capabilities.contains(.worldZones) {
                WorldZoneEditor(store: store, widget: widget).padding(.vertical, 4)
            }
        }
    }
    private func binding<Value>(_ key: WritableKeyPath<ClockPreferences, Value>, fallback: Value) -> Binding<Value> {
        Binding(get: { store.selectedWidget?.clock[keyPath: key] ?? fallback }, set: { value in
            guard var current = store.selectedWidget, current.id == widget.id else { return }
            current.clock[keyPath: key] = value
            guard (try? current.clock.validate()) != nil else { return }
            store.updateWidget(current)
        })
    }
}

/// World style cities: current list with remove buttons and a searchable add field.
private struct WorldZoneEditor: View {
    @Bindable var store: AppStore
    var widget: WidgetInstance
    @State private var query = ""

    private var current: [String] { store.selectedWidget?.clock.worldZones ?? widget.clock.worldZones }

    private var matches: [String] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return [] }
        let taken = Set(current)
        return TimeZone.knownTimeZoneIdentifiers.lazy
            .filter { !taken.contains($0) }
            .filter { identifier in
                ClockCityName.of(identifier).localizedStandardContains(text) || identifier.localizedStandardContains(text)
                    || (localizedName(identifier)?.localizedStandardContains(text) ?? false)
            }
            .prefix(6).map { $0 }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L("clock.cities")).font(.caption)
                Spacer()
                Text("\(current.count)/\(ClockPreferences.maxWorldZones)").font(.caption).monospacedDigit().foregroundStyle(.secondary)
            }
            ForEach(current, id: \.self) { identifier in
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(ClockCityName.of(identifier)).font(.system(size: 12, weight: .semibold))
                        if let name = localizedName(identifier) {
                            Text(name).font(.system(size: 10)).foregroundStyle(.secondary)
                        }
                    }.lineLimit(1)
                    Spacer(minLength: 4)
                    Button { update { $0.removeAll { $0 == identifier } } } label: {
                        Image(systemName: "minus.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L("action.delete") + " " + ClockCityName.of(identifier))
                    .help(L("action.delete"))
                }
                .accessibilityElement(children: .contain)
            }
            if current.count < ClockPreferences.maxWorldZones {
                HStack(spacing: 6) {
                    Image(systemName: "plus.magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                    TextField(L("clock.addCity"), text: $query)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                        .accessibilityLabel(L("clock.addCity"))
                        .onSubmit { if let first = matches.first { add(first) } }
                }
                ForEach(matches, id: \.self) { identifier in
                    Button { add(identifier) } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "plus.circle").foregroundStyle(.tint)
                            Text(ClockCityName.of(identifier)).font(.system(size: 12, weight: .medium))
                            Spacer(minLength: 4)
                            if let name = localizedName(identifier) {
                                Text(name).font(.system(size: 10)).foregroundStyle(.secondary)
                            }
                        }
                        .lineLimit(1)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L("clock.addCity") + " " + ClockCityName.of(identifier))
                }
            }
        }
    }

    private func localizedName(_ identifier: String) -> String? {
        TimeZone(identifier: identifier)?.localizedName(for: .generic, locale: store.locale)
    }

    private func add(_ identifier: String) {
        update { zones in if zones.count < ClockPreferences.maxWorldZones && !zones.contains(identifier) { zones.append(identifier) } }
        query = ""
    }

    private func update(_ change: (inout [String]) -> Void) {
        guard var widget = store.selectedWidget, widget.id == self.widget.id else { return }
        change(&widget.clock.worldZones)
        guard (try? widget.clock.validate()) != nil else { return }
        store.updateWidget(widget)
    }
}
