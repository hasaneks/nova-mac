import AppIntents
import SwiftUI
import WidgetKit

/// Pomodoro and water reminders with a live countdown; the round button starts or pauses through
/// `ToggleRoutineIntent`. Only routines turned on in Nova appear.
struct RoutinesWidgetView: View {
    let entry: NovaEntry
    @NovaWidgetContext private var context

    private struct Item: Identifiable {
        var id: WidgetCommand.RoutineTarget
        var title: String
        var status: String
        var symbol: String
        var tint: Color
        var timer: WidgetSnapshot.RoutineTimer
    }

    private var items: [Item] {
        let text = entry.text
        var values: [Item] = []
        if let pomodoro = entry.snapshot?.routines?.pomodoro {
            values.append(Item(id: .pomodoro, title: text("widget.pomodoro"), status: text("routine.phase." + pomodoro.phase),
                               symbol: pomodoro.phase == "work" ? "timer" : "cup.and.saucer.fill",
                               tint: pomodoro.phase == "work" ? .orange : .green, timer: pomodoro.timer))
        }
        if let water = entry.snapshot?.routines?.water {
            values.append(Item(id: .water, title: text("widget.water"), status: text(water.state == .running ? "routine.running" : "routine.paused"),
                               symbol: "drop.fill", tint: .cyan, timer: water))
        }
        return values
    }

    var body: some View {
        let items = items
        Group {
            if items.isEmpty {
                WidgetUnavailableView(entry: entry, symbol: "timer", titleKey: "widgetkit.routines",
                                      missingKey: entry.snapshot == nil ? "status.noData" : "widgetkit.routinesOff")
            } else if context.family == .systemSmall {
                single(items[0], wide: false)
            } else if items.count == 1 {
                single(items[0], wide: true)
            } else {
                HStack(spacing: 8) {
                    ForEach(items) { panel($0) }
                }
            }
        }
        .environment(\.locale, entry.text.locale)
        .novaWidgetBackground(items.first?.tint ?? entry.accent)
    }

    private func statusText(_ item: Item) -> String {
        switch item.timer.state {
        case .running: item.status
        case .paused: entry.text("routine.paused")
        case .idle, .finished: entry.text("routine.ready")
        }
    }

    private func running(_ item: Item) -> Bool {
        item.timer.state == .running && (item.timer.endDate ?? .distantPast) > entry.date
    }

    // MARK: Layouts

    /// One routine filling the widget: the countdown is the hero, the button sits by the progress.
    private func single(_ item: Item, wide: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            WidgetHeader(symbol: item.symbol, title: item.title, tint: item.tint)
            Spacer(minLength: 4)
            Text(statusText(item)).font(WidgetStyle.captionStrong).foregroundStyle(.secondary).lineLimit(1)
            HStack(alignment: .center, spacing: 10) {
                countdown(item).font(WidgetStyle.number(wide ? 40 : 34, weight: .semibold))
                    .minimumScaleFactor(0.7)
                if wide { button(item, size: 44) }
            }
            HStack(spacing: 10) {
                progress(item)
                if !wide { button(item, size: 30) }
            }
            .frame(height: 30)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(item.title)
    }

    /// Half of a medium widget, on its own inner panel.
    private func panel(_ item: Item) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 5) {
                Image(systemName: item.symbol).font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(context.tint(item.tint)).widgetAccentable()
                Text(item.title).font(WidgetStyle.header).lineLimit(1)
                Spacer(minLength: 2)
                button(item, size: 28)
            }
            Spacer(minLength: 2)
            Text(statusText(item)).font(WidgetStyle.captionStrong).foregroundStyle(.secondary).lineLimit(1)
            countdown(item).font(WidgetStyle.number(30, weight: .semibold)).minimumScaleFactor(0.7)
            progress(item).padding(.top, 6)
        }
        .padding(11)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(WidgetPanel(tint: item.tint, strength: 0.8))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(item.title)
    }

    // MARK: Pieces

    private func button(_ item: Item, size: CGFloat) -> some View {
        let text = entry.text
        let isRunning = item.timer.state == .running
        return Button(intent: ToggleRoutineIntent(target: item.id)) {
            Image(systemName: isRunning ? "pause.fill" : "play.fill")
                .font(.system(size: size * 0.4, weight: .bold))
                .foregroundStyle(context.fullColor ? Color.white : Color.primary)
                .frame(width: size, height: size)
                .background(Circle().fill(context.fullColor ? AnyShapeStyle(item.tint.gradient) : AnyShapeStyle(Color.primary.opacity(0.18))))
                .widgetAccentable()
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(text(isRunning ? "timer.pause" : item.timer.state == .paused ? "timer.resume" : "timer.start") + ", " + item.title)
    }

    @ViewBuilder private func countdown(_ item: Item) -> some View {
        if running(item), let end = item.timer.endDate {
            WidgetCountdown(now: entry.date, end: end)
        } else {
            Text(WidgetText.timerString(item.timer.remaining(at: entry.date)))
                .monospacedDigit().lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .foregroundStyle(item.timer.state == .paused ? .secondary : .primary)
        }
    }

    @ViewBuilder private func progress(_ item: Item) -> some View {
        if running(item), let end = item.timer.endDate {
            WidgetLiveBar(start: min(end.addingTimeInterval(-item.timer.duration), entry.date), end: end, now: entry.date,
                          tint: item.tint, countsDown: true)
                .frame(height: 5)
        } else {
            WidgetBar(value: item.timer.remaining(at: entry.date) / item.timer.duration, tint: item.tint)
        }
    }
}
