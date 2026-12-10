import SwiftUI
import WidgetKit

/// The next prayer with a live countdown; medium adds the day's times, large a timeline of the day. Times are
/// always shown in the prayer location's own zone.
struct PrayerWidgetView: View {
    let entry: NovaEntry
    @NovaWidgetContext private var context

    var body: some View {
        Group {
            if let prayer = entry.snapshot?.prayer, let zone = prayer.timeZone, let next = prayer.next(after: entry.date) {
                content(prayer, zone: zone, next: next)
            } else {
                WidgetUnavailableView(entry: entry, symbol: "moon.stars", titleKey: "widget.prayer",
                                      missingKey: entry.snapshot?.prayer == nil ? "widgetkit.setLocation" : "status.noData")
            }
        }
        .environment(\.locale, entry.text.locale)
        .novaWidgetBackground(phaseTint)
    }

    /// The sky of the period being lived: dawn after fajr, day after sunrise and dhuhr, gold after asr…
    private var phaseTint: Color {
        let rgb = NovaWidgetStyle.rgb
        switch entry.snapshot?.prayer?.moments.last(where: { $0.date <= entry.date })?.name {
        case "Fajr": return rgb(126, 128, 240)
        case WidgetSnapshot.PrayerMoment.sunrise, "Dhuhr": return rgb(40, 140, 240)
        case "Asr": return rgb(255, 176, 76)
        case "Maghrib": return rgb(255, 140, 80)
        default: return rgb(110, 124, 255)
        }
    }

    static func symbol(_ name: String) -> String {
        switch name {
        case "Fajr": "sun.horizon"
        case "Dhuhr": "sun.max"
        case "Asr": "sun.min"
        case "Maghrib": "sunset"
        case "Isha": "moon.stars"
        default: "sunrise"
        }
    }

    // MARK: Layouts

    @ViewBuilder
    private func content(_ prayer: WidgetSnapshot.PrayerSection, zone: TimeZone, next: WidgetSnapshot.PrayerMoment) -> some View {
        // Snapshots from older Nova versions may still carry a repeated name ("Bursa Bursa").
        let place = PlaceName.cleaned(prayer.placeName)
        let rows = dayRows(prayer, next: next)
        switch context.family {
        case .systemSmall:
            VStack(alignment: .leading, spacing: 0) {
                WidgetHeader(symbol: "moon.stars.fill", title: place, tint: entry.accent)
                Spacer(minLength: 6)
                nextBlock(prayer, zone: zone, next: next, size: .small)
            }
        case .systemMedium:
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 0) {
                    WidgetHeader(symbol: "moon.stars.fill", title: place, tint: entry.accent)
                    Spacer(minLength: 6)
                    nextBlock(prayer, zone: zone, next: next, size: .small)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(spacing: 0) {
                    ForEach(rows, id: \.date) { compactRow($0, zone: zone, next: next) }
                }
                .frame(width: 158)
            }
        default:
            VStack(alignment: .leading, spacing: 0) {
                WidgetHeader(symbol: "moon.stars.fill", title: place, tint: entry.accent, trailing: dayTitle(rows.first?.date ?? entry.date, zone: zone))
                Spacer(minLength: 10).frame(maxHeight: 14)
                nextBlock(prayer, zone: zone, next: next, size: .large)
                Spacer(minLength: 10).frame(maxHeight: 16)
                VStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.date) { index, moment in
                        timelineRow(moment, zone: zone, next: next, first: index == 0, last: index == rows.count - 1)
                    }
                }
                .frame(maxHeight: .infinity)
            }
        }
    }

    /// The day being lived, or the next one once its last prayer has passed (so the next prayer is always listed).
    private func dayRows(_ prayer: WidgetSnapshot.PrayerSection, next: WidgetSnapshot.PrayerMoment) -> [WidgetSnapshot.PrayerMoment] {
        let today = prayer.day(at: entry.date)
        return today.contains(next) ? today : prayer.day(at: next.date)
    }

    /// The listed day ("Sal 21 Ekim"): tomorrow's once today's last prayer has passed.
    private func dayTitle(_ date: Date, zone: TimeZone) -> String {
        date.formatted(Date.FormatStyle(locale: entry.text.locale, timeZone: zone).weekday(.abbreviated).day().month(.wide))
    }

    private enum BlockSize { case small, large }

    private func nextBlock(_ prayer: WidgetSnapshot.PrayerSection, zone: TimeZone, next: WidgetSnapshot.PrayerMoment, size: BlockSize) -> some View {
        let text = entry.text
        let large = size == .large
        let name = Text(text.prayer(next.name)).font(WidgetStyle.title(large ? 30 : 23)).lineLimit(1)
        let time = Text(text.time(next.date, zone: zone, use24Hour: true))
            .font(WidgetStyle.number(large ? 20 : 15, weight: .medium)).foregroundStyle(.secondary).lineLimit(1).fixedSize()
        return VStack(alignment: .leading, spacing: large ? 4 : 2) {
            Text(text("prayer.next")).font(WidgetStyle.captionStrong).foregroundStyle(.secondary).lineLimit(1)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 6) { name.fixedSize(); time }
                VStack(alignment: .leading, spacing: 0) { name.minimumScaleFactor(0.7); time }
            }
            WidgetCountdown(now: entry.date, end: next.date)
                .font(WidgetStyle.number(large ? 30 : 22))
                .foregroundStyle(context.tint(entry.accent))
                .widgetAccentable()
            if let previous = prayer.previous(before: entry.date), previous.date < next.date {
                WidgetLiveBar(start: previous.date, end: next.date, now: entry.date, tint: entry.accent)
                    .frame(height: 5)
                    .padding(.top, large ? 6 : 4)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text("prayer.next") + ", " + text.prayer(next.name))
        .accessibilityValue(text.time(next.date, zone: zone, use24Hour: true))
    }

    // MARK: Rows

    private func compactRow(_ moment: WidgetSnapshot.PrayerMoment, zone: TimeZone, next: WidgetSnapshot.PrayerMoment) -> some View {
        let text = entry.text
        let isNext = moment == next
        return HStack(spacing: 7) {
            Image(systemName: Self.symbol(moment.name))
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(isNext ? context.tint(entry.accent) : .secondary)
                .frame(width: 16)
                .widgetAccentable(isNext)
            Text(text.prayer(moment.name)).font(.system(size: 12.5, weight: isNext ? .bold : .medium)).lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 4)
            Text(text.time(moment.date, zone: zone, use24Hour: true))
                .font(WidgetStyle.number(12.5, weight: isNext ? .bold : .medium)).monospacedDigit().fixedSize()
        }
        .foregroundStyle(moment.date <= entry.date ? .secondary : .primary)
        .padding(.horizontal, 8)
        .frame(maxHeight: 23)
        .background { if isNext { highlight(cornerRadius: 7) } }
        .frame(maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }

    private func timelineRow(_ moment: WidgetSnapshot.PrayerMoment, zone: TimeZone, next: WidgetSnapshot.PrayerMoment,
                             first: Bool, last: Bool) -> some View {
        let text = entry.text
        let isNext = moment == next
        let past = moment.date <= entry.date
        let tint = context.tint(entry.accent)
        return HStack(spacing: 10) {
            // The day's thread: a dot per time, filled once it has passed.
            ZStack {
                VStack(spacing: 0) {
                    Rectangle().fill(first ? .clear : Color.primary.opacity(0.14)).frame(width: 2)
                    Rectangle().fill(last ? .clear : Color.primary.opacity(0.14)).frame(width: 2)
                }
                Circle()
                    .fill(isNext ? tint : past ? Color.primary.opacity(0.45) : Color.primary.opacity(0.001))
                    .overlay { Circle().strokeBorder(isNext ? tint : Color.primary.opacity(0.35), lineWidth: 1.5) }
                    .frame(width: isNext ? 11 : 8, height: isNext ? 11 : 8)
                    .widgetAccentable(isNext)
            }
            .frame(width: 12)
            Image(systemName: Self.symbol(moment.name))
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(isNext ? tint : .secondary)
                .frame(width: 22)
                .widgetAccentable(isNext)
            Text(text.prayer(moment.name)).font(.system(size: 15, weight: isNext ? .bold : .medium)).lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 6)
            Text(text.time(moment.date, zone: zone, use24Hour: true))
                .font(WidgetStyle.number(16, weight: isNext ? .bold : .medium)).monospacedDigit().fixedSize()
        }
        .foregroundStyle(past && !isNext ? .secondary : .primary)
        .padding(.leading, 6).padding(.trailing, 10)
        .frame(maxHeight: .infinity)
        .background { if isNext { highlight(cornerRadius: 10) } }
        .accessibilityElement(children: .combine)
    }

    private func highlight(cornerRadius: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(context.fullColor ? entry.accent.opacity(0.18) : Color.primary.opacity(0.12))
    }
}
