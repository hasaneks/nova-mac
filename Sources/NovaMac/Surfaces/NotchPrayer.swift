import SwiftUI

/// Next prayer and the week on the left, the day's five prayers with their marks on the right.
/// Marks (prayed / qada / missed) are hidden with the rest of the log while sensitive data is hidden.
struct NotchPrayerModule: View {
    let store: AppStore
    let isPrivate: Bool

    var body: some View {
        let timeline = PrayerTimeline(store: store)
        let accent = store.sceneAppearance.accent.color
        if let next = timeline.next, let schedule = store.activePrayerSchedule {
            let tracking = store.prayerTrackingEnabled && !isPrivate
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 12) {
                    hero(timeline: timeline, next: next, accent: accent)
                    if tracking {
                        PrayerWeekStrip(store: store, today: schedule.day, accent: accent)
                    } else if !isPrivate {
                        Label(store.document.prayer.placeName, systemImage: "location.fill")
                            .font(.system(size: 11, weight: .medium)).foregroundStyle(Color.white.opacity(0.5))
                            .lineLimit(1)
                    }
                }
                .frame(width: 214, alignment: .leading)
                VStack(spacing: 2) {
                    ForEach(Prayer.allCases) { prayer in
                        if let date = schedule.times[prayer] {
                            NotchPrayerRow(store: store, prayer: prayer, date: date, schedule: schedule,
                                           isNext: next.prayer == prayer && next.date == date, tracking: tracking, accent: accent)
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                .overlay(alignment: .leading) {
                    Rectangle().fill(Color.white.opacity(0.07)).frame(width: 1).padding(.vertical, 4)
                        .offset(x: -8).accessibilityHidden(true)
                }
            }
            .notchCard(padding: 14)
        } else {
            NotchUnavailable(symbol: "moon.stars", title: L("widget.prayer"), status: store.summary(for: .prayer)).notchCard()
        }
    }

    /// The rows keep the current prayer day for marking; when the next prayer falls on the location's next
    /// civil day (after isha) the hero says so instead of looking like a second time for a row.
    private func hero(timeline: PrayerTimeline, next: PrayerTimeline.Moment, accent: Color) -> some View {
        let name = L("prayer." + next.prayer.rawValue)
        let zone = TimeZone(identifier: next.schedule.timeZoneIdentifier) ?? .gmt
        let day = next.schedule.day != PrayerDay(date: timeline.now, timeZone: zone)
            ? PrayerTimeline.tomorrowText(locale: store.locale) : nil
        return HStack(spacing: 12) {
            NovaRing(progress: timeline.progress, color: accent, lineWidth: 5) {
                Image(systemName: PrayerTimeline.symbol(next.prayer))
                    .font(.system(size: 17, weight: .semibold)).symbolRenderingMode(.hierarchical)
                    .foregroundStyle(accent)
            }
            .frame(width: 54, height: 54)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    Text(name).font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.white.opacity(0.62))
                    if let day {
                        Text(day).font(.system(size: 10, weight: .bold)).foregroundStyle(accent)
                            .padding(.horizontal, 6).padding(.vertical, 1.5)
                            .background(accent.opacity(0.16), in: Capsule())
                    }
                }
                .lineLimit(1)
                Text(PrayerTimeline.time(next.date, zone: next.schedule.timeZoneIdentifier, locale: store.locale))
                    .font(.novaNumber(30)).monospacedDigit().lineLimit(1)
                Text(PrayerTimeline.remainingText(minutes: timeline.minutesRemaining))
                    .font(.system(size: 11, weight: .semibold)).monospacedDigit().foregroundStyle(accent).lineLimit(1)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("prayer.next"))
        .accessibilityValue(name + (day.map { ", " + $0 } ?? "") + ", "
            + PrayerTimeline.time(next.date, zone: next.schedule.timeZoneIdentifier, locale: store.locale) + ", "
            + PrayerTimeline.remainingText(minutes: timeline.minutesRemaining))
    }
}

/// One prayer of the day: glyph, name, time and its mark control.
private struct NotchPrayerRow: View {
    let store: AppStore
    let prayer: Prayer
    let date: Date
    let schedule: PrayerSchedule
    let isNext: Bool
    let tracking: Bool
    let accent: Color
    @Environment(\.notchControls) private var controls

    var body: some View {
        let past = date <= store.now
        let name = L("prayer." + prayer.rawValue)
        let time = PrayerTimeline.time(date, zone: schedule.timeZoneIdentifier, locale: store.locale)
        HStack(spacing: 10) {
            Image(systemName: PrayerTimeline.symbol(prayer))
                .font(.system(size: 12, weight: .semibold)).symbolRenderingMode(.hierarchical)
                .frame(width: 18)
                .foregroundStyle(isNext ? AnyShapeStyle(accent) : AnyShapeStyle(Color.white.opacity(0.55)))
                .accessibilityHidden(true)
            Text(name).font(.system(size: 13, weight: isNext ? .semibold : .medium)).lineLimit(1)
            Spacer(minLength: 6)
            Text(time).font(.system(size: 14, weight: isNext ? .semibold : .medium)).monospacedDigit()
                .foregroundStyle(isNext ? AnyShapeStyle(accent) : AnyShapeStyle(Color.white.opacity(past ? 0.6 : 0.9)))
            if tracking {
                if past {
                    PrayerMarkButton(mark: store.prayerMark(prayer, on: schedule.day), accent: accent, name: name) {
                        guard !controls.previewOnly else { return }
                        withAnimation(.snappy(duration: 0.22)) { store.cyclePrayerMark(prayer, in: schedule) }
                    } set: { mark in
                        guard !controls.previewOnly else { return }
                        withAnimation(.snappy(duration: 0.22)) { store.setPrayerMark(mark, prayer: prayer, in: schedule) }
                    }
                } else {
                    // Not yet due: a quiet placeholder keeps the time column aligned.
                    Circle().strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
                        .frame(width: 24, height: 24).accessibilityHidden(true)
                }
            }
        }
        .padding(.leading, 10).padding(.trailing, tracking ? 4 : 10)
        .frame(height: 30)
        .background(isNext ? accent.opacity(0.16) : Color.clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(name + ", " + time)
    }
}

/// Tap steps none → prayed → qada → missed; the context menu sets one directly.
private struct PrayerMarkButton: View {
    var mark: PrayerMark?
    var accent: Color
    var name: String
    var cycle: () -> Void
    var set: (PrayerMark?) -> Void
    @Environment(\.notchControls) private var controls

    static func symbol(_ mark: PrayerMark?) -> String {
        switch mark {
        case .prayed?: "checkmark"
        case .qada?: "arrow.uturn.backward"
        case .missed?: "xmark"
        case nil: ""
        }
    }

    static func color(_ mark: PrayerMark?, accent: Color) -> Color {
        switch mark {
        case .prayed?: accent
        case .qada?: Color(white: 0.86)
        case .missed?: Color(red: 0.95, green: 0.42, blue: 0.42)
        case nil: .white
        }
    }

    static func label(_ mark: PrayerMark?) -> String { L("prayer.mark." + (mark?.rawValue ?? "none")) }

    var body: some View {
        let tint = Self.color(mark, accent: accent)
        Button(action: cycle) {
            ZStack {
                if mark == nil {
                    Circle().strokeBorder(Color.white.opacity(0.32), style: StrokeStyle(lineWidth: 1.2, dash: [2.5, 2.5]))
                } else {
                    Circle().fill(mark == .prayed ? tint : tint.opacity(0.2))
                    Image(systemName: Self.symbol(mark))
                        .font(.system(size: 10, weight: .heavy))
                        .foregroundStyle(mark == .prayed ? Color.black.opacity(0.78) : tint)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .frame(width: 24, height: 24)
            .contentShape(Circle())
        }
        .buttonStyle(NotchControlStyle(shape: .circle))
        .focusable(controls.keyboardActive)
        .contextMenu {
            ForEach(PrayerMark.allCases, id: \.self) { option in
                Button { set(option) } label: { Label(Self.label(option), systemImage: Self.symbol(option)) }
            }
            if mark != nil { Divider(); Button(L("prayer.mark.none")) { set(nil) } }
        }
        .accessibilityLabel(name)
        .accessibilityValue(Self.label(mark))
        .accessibilityHint(L("prayer.mark.hint"))
        .help(Self.label(mark))
    }
}

/// Seven days of marks (a dot per prayer), the streak and this week's count.
struct PrayerWeekStrip: View {
    let store: AppStore
    let today: PrayerDay
    let accent: Color

    var body: some View {
        let days = PrayerLog.week(endingAt: today)
        let summary = store.prayerLog.kept(in: days)
        let streak = store.prayerLog.streak(today: today)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                ForEach(days, id: \.self) { day in
                    VStack(spacing: 3) {
                        ForEach(Prayer.allCases) { prayer in
                            dot(store.prayerLog.mark(day: day, prayer: prayer))
                        }
                        Text(weekday(day)).font(.system(size: 8.5, weight: day == today ? .bold : .medium))
                            .foregroundStyle(Color.white.opacity(day == today ? 0.85 : 0.4)).padding(.top, 2)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .accessibilityHidden(true)
            HStack(spacing: 10) {
                Label { Text(streak.formatted(.number.locale(store.locale))).monospacedDigit() } icon: {
                    Image(systemName: "flame.fill").foregroundStyle(streak > 0 ? accent : Color.white.opacity(0.35))
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(L("prayer.streak")).accessibilityValue(streak.formatted(.number.locale(store.locale)))
                Spacer(minLength: 4)
                Text(L("prayer.week") + " " + "\(summary.kept)/\(summary.total)").monospacedDigit()
                    .foregroundStyle(Color.white.opacity(0.62)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .font(.system(size: 11, weight: .semibold))
        }
    }

    private func dot(_ mark: PrayerMark?) -> some View {
        let color = PrayerMarkButton.color(mark, accent: accent)
        return Circle()
            .fill(mark == nil ? Color.white.opacity(0.1) : mark == .missed ? color.opacity(0.75) : color)
            .frame(width: 6, height: 6)
    }

    private func weekday(_ day: PrayerDay) -> String {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        guard let date = try? day.start(in: calendar.timeZone) else { return "" }
        let formatter = DateFormatter(); formatter.locale = store.locale; formatter.timeZone = calendar.timeZone
        formatter.setLocalizedDateFormatFromTemplate("EEEEE")
        return formatter.string(from: date)
    }
}
