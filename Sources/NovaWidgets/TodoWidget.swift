import AppIntents
import SwiftUI
import WidgetKit

/// The top open tasks in the Reminders layout: list glyph, open count and name, then rows whose circle checks a
/// task off through `ToggleTodoIntent`.
struct TodoWidgetView: View {
    let entry: NovaEntry
    @NovaWidgetContext private var context

    /// Rows that always fit: each row has a fixed height, so a long title or a reminder line never pushes the
    /// header out of the widget.
    private var limit: Int {
        switch context.family {
        case .systemSmall: 3
        case .systemMedium: 4
        default: WidgetSnapshot.TodoSection.maxItems
        }
    }

    var body: some View {
        Group {
            if let todos = entry.snapshot?.todos {
                content(todos)
            } else {
                WidgetUnavailableView(entry: entry, symbol: "checklist", titleKey: "widget.todo", missingKey: "status.noData")
            }
        }
        .environment(\.locale, entry.text.locale)
        .novaWidgetBackground(entry.accent)
    }

    @ViewBuilder private func content(_ todos: WidgetSnapshot.TodoSection) -> some View {
        let text = entry.text
        if todos.items.isEmpty {
            WidgetEmptyView(symbol: "checkmark.circle", title: text("widget.todo"), message: text("todo.empty"), tint: entry.accent)
        } else {
            let shown = Array(todos.items.prefix(limit))
            switch context.family {
            case .systemSmall:
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .top) {
                        listGlyph(size: 26)
                        Spacer(minLength: 4)
                        count(todos, size: 26)
                    }
                    listTitle(size: 13).padding(.top, 4)
                    Spacer(minLength: 4)
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(shown) { row($0, height: 20, showsReminder: false) }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            case .systemMedium:
                HStack(alignment: .top, spacing: 20) {
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(alignment: .top) {
                            listGlyph(size: 26)
                            Spacer(minLength: 4)
                            count(todos, size: 26)
                        }
                        listTitle(size: 13).padding(.top, 4)
                    }
                    .frame(width: 92, alignment: .leading)
                    .frame(maxHeight: .infinity, alignment: .topLeading)
                    rows(shown, height: 32)
                }
            default:
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .center, spacing: 8) {
                        listGlyph(size: 28)
                        listTitle(size: 15)
                        Spacer(minLength: 4)
                        count(todos, size: 28)
                    }
                    .padding(.bottom, 8)
                    rows(shown, height: 32)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
    }

    // MARK: Pieces

    private func listGlyph(size: CGFloat) -> some View {
        Image(systemName: "list.bullet")
            .font(.system(size: size * 0.46, weight: .bold))
            .foregroundStyle(context.fullColor ? Color.white : Color.primary)
            .frame(width: size, height: size)
            .background(Circle().fill(context.fullColor ? entry.accent : Color.primary.opacity(0.18)))
            .widgetAccentable()
            .accessibilityHidden(true)
    }

    private func count(_ todos: WidgetSnapshot.TodoSection, size: CGFloat) -> some View {
        Text(todos.openCount.formatted(.number.locale(entry.text.locale)))
            .font(WidgetStyle.number(size, weight: .bold)).monospacedDigit()
            .lineLimit(1).minimumScaleFactor(0.6)
            .accessibilityLabel(entry.text("todo.open"))
            .accessibilityValue(todos.openCount.formatted())
    }

    private func listTitle(size: CGFloat) -> some View {
        Text(entry.text("widget.todo"))
            .font(.system(size: size, weight: .bold))
            .foregroundStyle(context.fullColor ? AnyShapeStyle(entry.accent) : AnyShapeStyle(.secondary))
            .lineLimit(2).minimumScaleFactor(0.8)
            .widgetAccentable()
    }

    private func rows(_ items: [WidgetSnapshot.TodoEntry], height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                if index > 0 {
                    Rectangle().fill(Color.primary.opacity(0.1)).frame(height: 0.5).padding(.leading, 27)
                }
                row(item, height: height, showsReminder: true)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func row(_ item: WidgetSnapshot.TodoEntry, height: CGFloat, showsReminder: Bool) -> some View {
        let text = entry.text
        let small = height < 24
        let overdue = item.remindAt.map { $0 < entry.date } ?? false
        return HStack(spacing: small ? 6 : 9) {
            Button(intent: ToggleTodoIntent(todoID: item.id)) {
                Image(systemName: item.done ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: small ? 14 : 18, weight: .regular))
                    .foregroundStyle(item.done ? context.tint(entry.accent) : Color.secondary)
                    .widgetAccentable()
                    .frame(width: small ? 16 : 20, height: small ? 16 : 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(text(item.done ? "todo.reopen" : "todo.complete"))
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title)
                    .font(.system(size: small ? 12 : 13, weight: .medium))
                    .strikethrough(item.done)
                    .foregroundStyle(item.done ? .secondary : .primary)
                    .lineLimit(1)
                if showsReminder, let remind = item.remindAt, !item.done {
                    HStack(spacing: 3) {
                        Image(systemName: overdue ? "bell.badge.fill" : "bell")
                        Text(remind.formatted(Date.FormatStyle(locale: text.locale).day().month(.abbreviated).hour().minute()))
                    }
                    .font(.system(size: 10.5, weight: overdue ? .semibold : .medium))
                    .foregroundStyle(overdue && context.fullColor ? AnyShapeStyle(Color.red) : AnyShapeStyle(.secondary))
                    .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(height: height)
        .accessibilityElement(children: .contain)
        .accessibilityValue(item.done ? text("todo.done") : overdue ? text("todo.overdue") : "")
    }
}
