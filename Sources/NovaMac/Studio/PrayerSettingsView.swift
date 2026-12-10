import SwiftUI

struct PrayerSettingsView: View {
    @Bindable var store: AppStore
    @State private var draftCity = ""
    @State private var draftCountry = ""
    @State private var locationResolver = PrayerLocationResolver()
    /// The prayer last edited; "apply to all" copies its settings.
    @State private var focusPrayer: Prayer = .asr

    var body: some View {
        GeometryReader { geometry in
            HStack(alignment: .top, spacing: 0) {
                settingsForm(showPreview: geometry.size.width < 780)
                if geometry.size.width >= 780 {
                    Divider()
                    preview.padding(22).frame(width: 290)
                        .frame(maxHeight: .infinity, alignment: .top)
                }
            }
        }
        .environment(\.locale, store.locale)
        .onAppear { syncLocation() }
        .onDisappear { locationResolver.cancel() }
        .onChange(of: store.document.prayer.city) { _, _ in syncLocation() }
        .onChange(of: store.document.prayer.country) { _, _ in syncLocation() }
    }

    private func settingsForm(showPreview: Bool) -> some View {
        Form {
            if showPreview {
                Section {
                    WidgetCard(widget: WidgetInstance(kind: .prayer), store: store)
                        .frame(height: 160).allowsHitTesting(false).environment(\.ambientAnimation, false)
                    if let status = store.prayerStatus {
                        Label(status, systemImage: "info.circle").font(.callout).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } header: { Label(L("studio.preview"), systemImage: "rectangle.inset.filled") }
            }
            Section {
                HStack(spacing: 12) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField(L("location.searchCity"), text: $draftCity).textFieldStyle(.plain)
                        .onSubmit { locationResolver.search(draftCity) }
                    if locationResolver.loading { ProgressView().controlSize(.small) }
                    Button(L("action.search")) { locationResolver.search(draftCity) }
                        .disabled(locationResolver.loading || draftCity.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                HStack {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 8) {
                            Label(store.document.prayer.placeName + ", " + store.document.prayer.country, systemImage: "mappin.circle.fill")
                                .fontWeight(.medium)
                            if store.prayerLoading { ProgressView().controlSize(.small) }
                        }
                        Label(store.document.prayer.timeZoneIdentifier ?? store.prayerSchedules.first?.timeZoneIdentifier ?? L("status.notConfigured"), systemImage: "globe")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button { locationResolver.useCurrentLocationAfterPrimer() } label: { Label(L("location.useCurrent"), systemImage: "location.fill") }
                        .disabled(locationResolver.loading)
                }
                ForEach(locationResolver.choices) { choice in
                    Button {
                        store.updatePrayerPreferences(choice.applied(to: store.document.prayer))
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(choice.displayName).fontWeight(.medium)
                                Text(choice.country + " · " + choice.timeZoneIdentifier).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if choice.applied(to: store.document.prayer).sameLocation(as: store.document.prayer) {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                            }
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
                if let status = locationResolver.statusKey { Text(L(status)).foregroundStyle(.secondary) }
                DisclosureGroup(L("location.manual")) {
                    TextField(L("prayer.city"), text: $draftCity)
                    TextField(L("prayer.country"), text: $draftCountry)
                    Button(L("action.apply")) { applyLocation() }.disabled(!validDraftLocation || store.prayerLoading)
                }
            } header: { Label(L("prayer.location"), systemImage: "location") }

            Section {
                Toggle(isOn: preferenceBinding(\.enabled)) {
                    Label(L("prayer.reminders"), systemImage: "bell.badge")
                }
                ForEach(Prayer.allCases) { prayer in
                    prayerRow(prayer)
                        .contextMenu {
                            Button(L("prayer.applyAll")) { applyMinutesToAll(from: prayer) }
                        }
                }
                HStack {
                    Spacer()
                    Button { withAnimation(.spring(response: 0.35)) { applyMinutesToAll(from: focusPrayer) } } label: {
                        Label(L("prayer.applyAll"), systemImage: "square.on.square")
                    }.buttonStyle(NovaCapsuleButtonStyle(kind: .glass, large: false))
                        .help(L("prayer.\(focusPrayer.rawValue)"))
                        .accessibilityHint(L("prayer.\(focusPrayer.rawValue)"))
                }
            } header: { Text(L("prayer.times")) }

            Section {
                channelToggle("prayer.channel.notification", symbol: "bell", path: \.notificationEnabled)
                channelToggle("prayer.channel.notch", symbol: "capsule", path: \.notchEnabled)
                channelToggle("prayer.channel.sound", symbol: "speaker.wave.2", path: \.soundEnabled)
            } header: { Text(L("prayer.channels")) }

            Section {
                channelToggle("prayer.tracking", symbol: "checkmark.circle", path: \.trackingEnabled)
            }

            Section {
                NotificationPermissionRow(store: store)
            }

        }
        .formStyle(.grouped).tint(store.sceneAppearance.accent.color)
    }

    private var preview: some View {
        VStack(alignment: .leading, spacing: 18) {
            Label(L("studio.preview"), systemImage: "rectangle.inset.filled").font(.headline)
            WidgetCard(widget: WidgetInstance(kind: .prayer), store: store)
                .frame(height: 245).allowsHitTesting(false).environment(\.ambientAnimation, false)
            if let status = store.prayerStatus {
                Label(status, systemImage: "info.circle").font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func prayerColor(_ prayer: Prayer) -> Color {
        switch prayer {
        case .fajr: .orange
        case .dhuhr: .yellow
        case .asr: .orange
        case .maghrib: .pink
        case .isha: .indigo
        }
    }

    private func prayerSymbol(_ prayer: Prayer) -> String {
        switch prayer {
        case .fajr: "sunrise"
        case .dhuhr: "sun.max"
        case .asr: "sun.haze"
        case .maghrib: "sunset"
        case .isha: "moon.stars"
        }
    }

    private func minutesField(value: Binding<Int>, label: String) -> some View {
        HStack(spacing: 6) {
            TextField("", value: value, format: .number.locale(store.locale))
                .textFieldStyle(.roundedBorder).frame(width: 48)
                .accessibilityLabel(label + ", " + L("prayer.leadTime"))
            Text(L("prayer.beforeShort")).font(.caption).foregroundStyle(.secondary)
            Stepper(value: value, in: 0...180) { EmptyView() }.labelsHidden().fixedSize()
                .accessibilityLabel(label + ", " + L("prayer.leadTime"))
        }
    }
    private static let leadChoices = [0, 5, 10, 15, 20, 30, 45, 60]
    private static let followUpChoices = [10, 20, 30, 45]

    /// One prayer: tile, name and today's time, the lead-time capsule and the switch; under it the
    /// "if not prayed" choice as one segmented control (Off · 10 · 20 · 30 · 45 min left).
    private func prayerRow(_ prayer: Prayer) -> some View {
        let rule = store.document.prayer.rules[prayer] ?? .init()
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                NovaIconTile(symbol: prayerSymbol(prayer) + ".fill", color: prayerColor(prayer), size: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text(L("prayer.\(prayer.rawValue)")).font(.system(size: 13.5, weight: .semibold))
                    if let time = store.activePrayerSchedule?.times[prayer] {
                        Text(time.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: store.locale,
                            timeZone: TimeZone(identifier: store.activePrayerSchedule?.timeZoneIdentifier ?? "") ?? .current)))
                            .font(.system(size: 11.5, weight: .medium)).foregroundStyle(.secondary).monospacedDigit()
                    }
                }
                Spacer(minLength: 6)
                leadMenu(prayer, minutes: rule.minutesBefore)
                    .opacity(rule.enabled ? 1 : 0.4).disabled(!rule.enabled)
                Toggle(L("prayer.\(prayer.rawValue)"), isOn: ruleBinding(prayer, \.enabled, fallback: true).animation(.spring(response: 0.3)))
                    .labelsHidden().toggleStyle(.nova)
            }
            HStack(spacing: 10) {
                Label(L("prayer.followUp"), systemImage: "arrow.uturn.backward.circle.fill")
                    .labelStyle(.titleAndIcon)
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                    .frame(minWidth: 96, alignment: .leading)
                Spacer(minLength: 4)
                NotchSegmentedControl(selection: followUpSelection(prayer), items: followUpItems(rule), compact: true)
                    .fixedSize()
            }
            .padding(.leading, 42)
            .opacity(rule.enabled ? 1 : 0.4).disabled(!rule.enabled)
        }
        .padding(.vertical, 6)
    }

    /// "15 min before" as a capsule menu; a value set elsewhere stays listed.
    private func leadMenu(_ prayer: Prayer, minutes: Int) -> some View {
        let choices = Array(Set(Self.leadChoices + [minutes])).sorted()
        return Menu {
            ForEach(choices, id: \.self) { value in
                Button { ruleBinding(prayer, \.minutesBefore, fallback: 15).wrappedValue = value; focusPrayer = prayer } label: {
                    if value == minutes { Label(leadTitle(value), systemImage: "checkmark") } else { Text(leadTitle(value)) }
                }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "bell.fill").font(.system(size: 10, weight: .semibold))
                Text(leadTitle(minutes)).monospacedDigit()
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 8, weight: .bold)).foregroundStyle(.secondary)
            }
            .font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, 11).frame(height: 28)
            .background(Capsule().fill(Color.primary.opacity(0.07)))
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .accessibilityLabel(L("prayer.\(prayer.rawValue)") + ", " + L("prayer.leadTime"))
        .accessibilityValue(leadTitle(minutes))
    }

    private func leadTitle(_ minutes: Int) -> String {
        minutes == 0 ? L("prayer.onTime") : minutes.formatted(.number.locale(store.locale)) + " " + L("prayer.beforeShort")
    }

    private func followUpItems(_ rule: PrayerReminderRule) -> [NotchSegmentedControl<Int>.Item] {
        var values = Self.followUpChoices
        if rule.followUpEnabled && !values.contains(rule.followUpMinutesBeforeEnd) {
            values = (values + [rule.followUpMinutesBeforeEnd]).sorted()
        }
        return [.init(value: 0, title: L("prayer.followUp.off"))]
            + values.map { .init(value: $0, title: $0.formatted(.number.locale(store.locale)) + " " + L("unit.minutes")) }
    }

    /// 0 is off; any other value turns the follow-up on with that many minutes before the window ends.
    private func followUpSelection(_ prayer: Prayer) -> Binding<Int> {
        Binding(get: {
            let rule = store.document.prayer.rules[prayer] ?? .init()
            return rule.followUpEnabled ? rule.followUpMinutesBeforeEnd : 0
        }, set: { value in
            var preferences = store.document.prayer
            var changed = preferences.rules[prayer] ?? .init()
            changed.followUpEnabled = value > 0
            if value > 0 { changed.followUpMinutesBeforeEnd = value; preferences.trackingEnabled = true }
            preferences.rules[prayer] = changed
            store.updatePrayerPreferences(preferences)
            focusPrayer = prayer
        })
    }

    /// A follow-up needs to know whether the prayer was marked, so turning it on turns tracking on.
    private func followUpBinding(_ prayer: Prayer) -> Binding<Bool> {
        Binding(get: { store.document.prayer.rules[prayer]?.followUpEnabled ?? false }, set: { value in
            var preferences = store.document.prayer
            var changed = preferences.rules[prayer] ?? .init()
            changed.followUpEnabled = value
            preferences.rules[prayer] = changed
            if value { preferences.trackingEnabled = true }
            store.updatePrayerPreferences(preferences)
        })
    }
    private func boundedMinutes(_ source: Binding<Int>) -> Binding<Int> {
        Binding(get: { source.wrappedValue }, set: { source.wrappedValue = min(180, max(0, $0)) })
    }
    private var validDraftLocation: Bool {
        !draftCity.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !draftCountry.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    private func syncLocation() {
        draftCity = store.document.prayer.city
        draftCountry = store.document.prayer.country
    }
    private func applyLocation() {
        guard validDraftLocation else { return }
        let city = draftCity.trimmingCharacters(in: .whitespacesAndNewlines)
        let country = draftCountry.trimmingCharacters(in: .whitespacesAndNewlines)
        var preferences = store.document.prayer
        if preferences.city == city && preferences.country == country {
            store.refreshPrayer()
        } else {
            preferences.city = city
            preferences.country = country
            // A manual city change must resolve its own zone, never retain the previous city’s.
            preferences.timeZoneIdentifier = nil
            preferences.latitude = nil; preferences.longitude = nil; preferences.displayName = nil
            store.updatePrayerPreferences(preferences)
        }
    }

    private func preferenceBinding<Value>(_ path: WritableKeyPath<PrayerPreferences, Value>) -> Binding<Value> {
        Binding(get: { store.document.prayer[keyPath: path] }, set: { value in
            var preferences = store.document.prayer
            preferences[keyPath: path] = value
            store.updatePrayerPreferences(preferences)
        })
    }
    private func ruleBinding<Value>(_ prayer: Prayer, _ path: WritableKeyPath<PrayerReminderRule, Value>, fallback: Value) -> Binding<Value> {
        Binding(get: { store.document.prayer.rules[prayer]?[keyPath: path] ?? fallback }, set: { value in
            var preferences = store.document.prayer
            var changed = preferences.rules[prayer] ?? .init()
            changed[keyPath: path] = value
            preferences.rules[prayer] = changed
            store.updatePrayerPreferences(preferences)
        })
    }
    private func applyMinutesToAll(from prayer: Prayer) {
        var preferences = store.document.prayer
        let source = preferences.rules[prayer] ?? .init()
        for target in Prayer.allCases {
            var changed = preferences.rules[target] ?? .init()
            changed.minutesBefore = source.minutesBefore
            changed.followUpEnabled = source.followUpEnabled
            changed.followUpMinutesBeforeEnd = source.followUpMinutesBeforeEnd
            preferences.rules[target] = changed
        }
        if source.followUpEnabled { preferences.trackingEnabled = true }
        store.updatePrayerPreferences(preferences)
    }

    private func channelToggle(_ key: String, symbol: String, path: WritableKeyPath<PrayerPreferences, Bool>) -> some View {
        Toggle(isOn: preferenceBinding(path)) { Label(L(key), systemImage: symbol) }
    }
}
