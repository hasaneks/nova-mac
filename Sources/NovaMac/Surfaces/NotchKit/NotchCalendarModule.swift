import SwiftUI

/// Calendar tab: the next meeting with a countdown and a join button, then today's remaining events.
struct NotchCalendarModule: View {
    let store: AppStore
    let isPrivate: Bool
    @Environment(\.notchControls) private var controls
    private var calendar: CalendarProvider { CalendarProvider.shared }

    var body: some View {
        Group {
            switch calendar.access {
            case .notDetermined, .denied:
                HStack(spacing: 12) {
                    NotchUnavailable(symbol: "calendar", title: L("notch.content.calendar"),
                                     status: L(calendar.access == .denied ? "calendar.denied" : "calendar.permission"))
                    Button { if !controls.previewOnly { PermissionCenter.shared.prime(.calendar) { if $0 { calendar.startIfAllowed() } } } } label: {
                        Text(L(calendar.access == .denied ? "settings.systemSettings" : "permission.allow"))
                            .font(.system(size: 12, weight: .semibold)).foregroundStyle(.black)
                            .padding(.horizontal, 14).frame(height: 30)
                            .background(Color.white, in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(NotchControlStyle(shape: .capsule))
                }
                .notchCard()
            case .allowed:
                if let item = calendar.current ?? calendar.next ?? calendar.events.first {
                    TimelineView(.everyMinute) { context in
                        HStack(alignment: .top, spacing: 10) {
                            featured(item, now: context.date).frame(width: 250)
                            list(now: context.date, excluding: item.id)
                        }
                        .frame(height: 168)
                    }
                } else {
                    NotchUnavailable(symbol: "calendar", title: L("notch.content.calendar"), status: L("calendar.empty")).notchCard()
                }
            }
        }
        .task(id: calendar.access) {
            // Fresh list once a minute only while this tab is on screen.
            guard calendar.access == .allowed, !controls.previewOnly else { return }
            while !Task.isCancelled {
                calendar.reload()
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    private func title(_ item: CalendarItem) -> String {
        isPrivate || item.title.isEmpty ? L("calendar.event") : item.title
    }

    private func time(_ date: Date) -> String {
        date.formatted(.dateTime.hour().minute().locale(store.locale))
    }

    // MARK: Featured

    @ViewBuilder private func featured(_ item: CalendarItem, now: Date) -> some View {
        let color = Color(nsColor: item.color)
        let live = !item.isAllDay && item.start <= now
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Circle().fill(live ? NotchLive.alertRed : color).frame(width: 7, height: 7)
                Text(L(live ? "calendar.now" : "calendar.next")).font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(live ? NotchLive.alertRed : Color.white.opacity(0.55))
                Spacer(minLength: 0)
                if !item.isAllDay {
                    Text(time(item.start) + "–" + time(item.end)).font(.system(size: 11, weight: .medium)).monospacedDigit()
                        .foregroundStyle(Color.white.opacity(0.5))
                }
            }
            Spacer(minLength: 6)
            Text(countdown(item, now: now))
                .font(.novaNumber(30, weight: .medium)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.6)
                .contentTransition(.numericText(countsDown: true))
            Text(title(item)).font(.system(size: 15, weight: .semibold)).lineLimit(2)
                .padding(.top, 2)
            Spacer(minLength: 8)
            if item.meetingURL != nil {
                Button { if !controls.previewOnly { calendar.join(item) } } label: {
                    Label(L("calendar.join"), systemImage: "video.fill")
                        .font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 14).frame(height: 30)
                        .background(Color(red: 0.2, green: 0.62, blue: 0.34), in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(NotchControlStyle(shape: .capsule))
                .accessibilityLabel(L("calendar.join") + ", " + title(item))
            }
        }
        .notchCard(padding: 14, radius: 18)
        .overlay(alignment: .leading) {
            UnevenRoundedRectangle(topLeadingRadius: 18, bottomLeadingRadius: 18, style: .continuous)
                .fill(color).frame(width: 4).accessibilityHidden(true)
        }
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func countdown(_ item: CalendarItem, now: Date) -> String {
        if item.isAllDay { return L("calendar.allDay") }
        let target = item.start > now ? item.start : item.end
        let minutes = max(0, Int((target.timeIntervalSince(now) / 60).rounded(.up)))
        let text = minutes >= 60
            ? Duration.seconds(minutes * 60).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated).locale(store.locale))
            : Duration.seconds(minutes * 60).formatted(.units(allowed: [.minutes], width: .abbreviated).locale(store.locale))
        return item.start > now ? text : L("calendar.endsIn") + " " + text
    }

    // MARK: List

    /// The rest of today; the featured event is not repeated.
    @ViewBuilder private func list(now: Date, excluding featuredID: String) -> some View {
        let rest = calendar.events.filter { $0.id != featuredID }
        if rest.isEmpty {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle").font(.system(size: 12, weight: .semibold)).accessibilityHidden(true)
                Text(L("calendar.empty")).font(.system(size: 12, weight: .medium)).lineLimit(1)
            }
            .foregroundStyle(Color.white.opacity(0.5))
            .notchCard(padding: 14, radius: 18, alignment: .center)
        } else {
            rows(rest, now: now)
        }
    }

    private func rows(_ items: [CalendarItem], now: Date) -> some View {
        NotchScroll {
            VStack(spacing: 4) {
                ForEach(items) { item in
                    HStack(spacing: 10) {
                        Capsule().fill(Color(nsColor: item.color)).frame(width: 3, height: 22).accessibilityHidden(true)
                        Text(item.isAllDay ? L("calendar.allDay") : time(item.start))
                            .font(.system(size: 11, weight: .semibold)).monospacedDigit()
                            .foregroundStyle(Color.white.opacity(0.55))
                            .frame(width: 48, alignment: .leading)
                        Text(title(item)).font(.system(size: 12, weight: .medium)).lineLimit(1)
                            .foregroundStyle(item.end <= now ? Color.white.opacity(0.35) : Color.white)
                        Spacer(minLength: 4)
                        if item.meetingURL != nil {
                            NotchIconButton(symbol: "video.fill", label: L("calendar.join") + ", " + title(item),
                                            size: 24, iconSize: 9) { if !controls.previewOnly { calendar.join(item) } }
                        }
                    }
                    .padding(.horizontal, 10).frame(height: 34)
                    .background(NotchCardBackground(radius: 12))
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }
}

/// One-line overview card: the next event and how soon.
struct NotchCalendarSummary: View {
    let store: AppStore
    let isPrivate: Bool
    private var calendar: CalendarProvider { CalendarProvider.shared }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "calendar").font(.system(size: 15, weight: .semibold))
                .foregroundStyle(calendar.next.map { Color(nsColor: $0.color) } ?? Color.white.opacity(0.6))
                .frame(width: 20).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                if let next = calendar.next {
                    Text(isPrivate || next.title.isEmpty ? L("calendar.event") : next.title)
                        .font(.system(size: 13, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                    Text(next.start.formatted(.dateTime.hour().minute().locale(store.locale)))
                        .font(.system(size: 11, weight: .medium)).monospacedDigit().foregroundStyle(Color.white.opacity(0.55))
                } else {
                    Text(L("notch.content.calendar")).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Text(L(calendar.access == .allowed ? "calendar.empty" : "calendar.permission"))
                        .font(.system(size: 11, weight: .medium)).foregroundStyle(Color.white.opacity(0.55)).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
    }
}
