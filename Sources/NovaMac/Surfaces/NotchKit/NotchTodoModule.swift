import SwiftUI

/// To-do tab: one quick-entry line on top ("yarın 15:00 rapor"), the list below. Return adds, a click on
/// the circle checks, a double-click renames. Typing needs keyboard focus, which only a click on a
/// field (or an explicit command) grants this otherwise passive panel; Escape hands it back.
struct NotchTodoModule: View {
    let store: AppStore
    let isPrivate: Bool
    @Environment(\.notchControls) private var controls
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focus: Field?
    @State private var draft = ""
    @State private var editingID: UUID?
    @State private var renameDraft = ""
    /// The field to focus once the panel has become key.
    @State private var pendingFocus: Field?
    private var todos: TodoStore { TodoStore.shared }
    static let rowHeight: CGFloat = 32
    static let visibleRows = 5

    enum Field: Hashable { case entry, rename(UUID) }

    private var preferences: TodoPreferences { store.document.todo }
    private var items: [TodoItem] { todos.list.visible(hideCompleted: preferences.hideCompleted) }
    private var parsed: TodoQuickEntry {
        TodoQuickParser.parse(draft, now: Date(), calendar: .autoupdatingCurrent, defaultHour: preferences.defaultReminderHour)
    }
    private var interactive: Bool { !controls.previewOnly }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if isPrivate {
                privateSummary
            } else {
                entryField
                if items.isEmpty { empty } else { list }
            }
        }
        .notchCard(padding: 12, radius: 20)
        .onAppear { claimFocusIfRequested() }
        .onChange(of: controls.focusRequest) { _, _ in claimFocusIfRequested() }
        // While a field takes typed keys, digits and arrows stay here instead of switching tabs.
        .onChange(of: focus != nil && controls.keyboardActive && interactive, initial: true) { _, typing in
            controls.actions?.claimTyping(typing)
        }
        .onChange(of: controls.keyboardActive) { _, active in
            guard !active else { return }
            focus = nil; editingID = nil; pendingFocus = nil
        }
        .onChange(of: focus) { old, new in
            // Leaving a rename field without Return cancels it.
            if case .rename = old, new != old { editingID = nil }
        }
        .onDisappear { controls.actions?.claimTyping(false) }
    }

    // MARK: Entry

    private var entryField: some View {
        HStack(spacing: 7) {
            Image(systemName: "plus").font(.system(size: 11, weight: .bold))
                .foregroundStyle(Color.white.opacity(focus == .entry ? 0.9 : 0.5))
                .accessibilityHidden(true)
            if interactive {
                TextField("", text: $draft, prompt: Text(L("todo.placeholder")).foregroundStyle(Color.white.opacity(0.4)))
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.white)
                    .focused($focus, equals: .entry)
                    .onSubmit(submit)
                    .allowsHitTesting(controls.keyboardActive)
                    .onChange(of: draft) { _, value in
                        if value.count > TodoItem.titleLimit { draft = String(value.prefix(TodoItem.titleLimit)) }
                    }
                    .accessibilityLabel(L("todo.new"))
            } else {
                // Still renders (gallery) cannot draw an AppKit text field.
                Text(L("todo.placeholder")).font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.4))
                Spacer(minLength: 0)
            }
            if let remindAt = parsed.remindAt, !parsed.title.isEmpty {
                reminderChip(remindAt, overdue: false)
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 28)
        .background(Color.white.opacity(focus == .entry ? 0.12 : 0.07), in: Capsule())
        .contentShape(Capsule())
        .animation(reduceMotion ? nil : .snappy(duration: 0.18), value: parsed.remindAt)
        .overlay {
            // An opened-by-hover panel cannot type; the click asks for keyboard focus first.
            if interactive && !controls.keyboardActive {
                Color.clear.contentShape(Capsule()).onTapGesture { requestFocus(.entry) }
                    .accessibilityHidden(true)
            }
        }
    }

    private func submit() {
        let entry = parsed
        guard !entry.title.isEmpty else { return }
        let added = withAnimation(reduceMotion ? nil : NovaMotion.snappy) { todos.add(entry) }
        if added != nil { draft = "" }
        focus = .entry
    }

    // MARK: List

    private var list: some View {
        TimelineView(.everyMinute) { context in
            NotchScroll {
                LazyVStack(spacing: 2) {
                    ForEach(items) { item in row(item, now: context.date) }
                }
            }
        }
        .frame(height: CGFloat(min(items.count, Self.visibleRows)) * Self.rowHeight + 2)
    }

    private func row(_ item: TodoItem, now: Date) -> some View {
        let open = items.filter { !$0.done }
        let index = open.firstIndex { $0.id == item.id }
        return NotchTodoRow(
            store: store, item: item, now: now, editing: editingID == item.id, renameDraft: $renameDraft, focus: $focus,
            canMoveUp: (index ?? 0) > 0, canMoveDown: index.map { $0 < open.count - 1 } ?? false,
            toggle: { withAnimation(reduceMotion ? nil : NovaMotion.snappy) { todos.toggle(item.id) } },
            beginRename: { beginRename(item) },
            commitRename: {
                todos.rename(item.id, to: renameDraft)
                editingID = nil
                focus = .entry
            },
            setReminder: { date in todos.setReminder(item.id, at: date) },
            move: { step in withAnimation(reduceMotion ? nil : NovaMotion.snappy) { todos.move(item.id, by: step) } },
            delete: { withAnimation(reduceMotion ? nil : NovaMotion.snappy) { todos.delete(item.id) } }
        )
        .transition(.opacity)
    }

    private func beginRename(_ item: TodoItem) {
        guard interactive else { return }
        renameDraft = item.title
        editingID = item.id
        requestFocus(.rename(item.id))
    }

    private var empty: some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle").font(.system(size: 14, weight: .semibold))
                .accessibilityHidden(true)
            Text(L("todo.empty")).font(.system(size: 12, weight: .medium))
        }
        .foregroundStyle(Color.white.opacity(0.45))
        .frame(maxWidth: .infinity, minHeight: 2 * Self.rowHeight)
        .accessibilityElement(children: .combine)
    }

    /// Privacy mode: how many are open, never what they are.
    private var privateSummary: some View {
        NotchUnavailable(symbol: "checklist", title: L("notch.content.todo"),
                         status: todos.list.openCount.formatted(.number.locale(store.locale)) + " " + L("todo.open"))
    }

    private func reminderChip(_ date: Date, overdue: Bool) -> some View {
        NotchTodoReminderChip(date: date, now: Date(), overdue: overdue, locale: store.locale)
    }

    // MARK: Keyboard

    private func requestFocus(_ field: Field) {
        guard interactive else { return }
        if controls.keyboardActive {
            // A rename field appears in this same update; focus it once it exists.
            Task { @MainActor in focus = field }
        } else {
            pendingFocus = field
            controls.actions?.focusKeyboard(.todo)
        }
    }

    private func claimFocusIfRequested() {
        guard controls.keyboardActive, interactive, controls.focusedModule == .todo else { return }
        let field = pendingFocus ?? .entry
        pendingFocus = nil
        Task { @MainActor in focus = field }
    }
}

/// One item: check circle, title (struck through when done), reminder time; bell and trash on hover.
private struct NotchTodoRow: View {
    let store: AppStore
    let item: TodoItem
    let now: Date
    let editing: Bool
    @Binding var renameDraft: String
    var focus: FocusState<NotchTodoModule.Field?>.Binding
    let canMoveUp: Bool
    let canMoveDown: Bool
    let toggle: () -> Void
    let beginRename: () -> Void
    let commitRename: () -> Void
    let setReminder: (Date?) -> Void
    let move: (Int) -> Void
    let delete: () -> Void
    @Environment(\.notchControls) private var controls
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    private var overdue: Bool { TodoReminderPlanner.isOverdue(item, now: now) }

    var body: some View {
        HStack(spacing: 9) {
            Button(action: toggle) {
                Image(systemName: item.done ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(item.done ? Color.accentColor : Color.white.opacity(0.55))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 22, height: 22)
                    .contentShape(Circle())
            }
            .buttonStyle(NotchControlStyle(shape: .circle))
            .disabled(controls.previewOnly)
            .accessibilityLabel(L(item.done ? "todo.reopen" : "todo.complete"))
            title
            Spacer(minLength: 4)
            if hovered && !controls.previewOnly && !editing {
                reminderMenu
                NotchIconButton(symbol: "trash", label: L("todo.delete"), size: 22, iconSize: 10, action: delete)
            } else if let remindAt = item.remindAt, !item.done {
                NotchTodoReminderChip(date: remindAt, now: now, overdue: overdue, locale: store.locale)
            }
        }
        .padding(.horizontal, 6)
        .frame(height: NotchTodoModule.rowHeight - 2)
        .background(Color.white.opacity(hovered || editing ? 0.07 : 0), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .onHover { hovering in withAnimation(.snappy(duration: 0.15)) { hovered = hovering } }
        .contextMenu { if !controls.previewOnly { menuItems } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.title)
        .accessibilityValue(accessibilityValue)
        .accessibilityAddTraits(item.done ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { toggle() }
        .accessibilityAction(named: Text(L("todo.rename"))) { beginRename() }
        .accessibilityAction(named: Text(L("todo.delete"))) { delete() }
        .accessibilityAction(named: Text(L("todo.moveUp"))) { if canMoveUp { move(-1) } }
        .accessibilityAction(named: Text(L("todo.moveDown"))) { if canMoveDown { move(1) } }
    }

    @ViewBuilder private var title: some View {
        if editing {
            TextField("", text: $renameDraft)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.white)
                .focused(focus, equals: .rename(item.id))
                .onSubmit(commitRename)
                .accessibilityLabel(L("todo.rename"))
        } else {
            Text(item.title)
                .font(.system(size: 12.5, weight: .medium))
                .lineLimit(1)
                .foregroundStyle(Color.white.opacity(item.done ? 0.4 : 0.9))
                // A drawn line sweeps across when checked; text strikethrough would only pop.
                .overlay(alignment: .leading) {
                    Rectangle().fill(Color.white.opacity(0.55)).frame(height: 1.2)
                        .scaleEffect(x: item.done ? 1 : 0, anchor: .leading)
                        .accessibilityHidden(true)
                }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: item.done)
                .onTapGesture(count: 2) { if !controls.previewOnly { beginRename() } }
                .help(item.title)
        }
    }

    private var reminderMenu: some View {
        Menu { reminderItems } label: {
            Image(systemName: item.remindAt == nil ? "bell" : "bell.fill")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(Color.white.opacity(0.1), in: Circle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(L("todo.reminder"))
        .help(L("todo.reminder"))
    }

    @ViewBuilder private var reminderItems: some View {
        let calendar = Calendar.autoupdatingCurrent
        let morning = store.document.todo.defaultReminderHour
        ForEach(TodoReminderPreset.allCases, id: \.self) { preset in
            if let date = preset.date(now: Date(), calendar: calendar, morningHour: morning) {
                Button { setReminder(date) } label: {
                    Label(Self.presetTitle(preset, date: date, locale: store.locale), systemImage: Self.presetSymbol(preset))
                }
            }
        }
        if item.remindAt != nil {
            Divider()
            Button(role: .destructive) { setReminder(nil) } label: { Label(L("todo.reminder.remove"), systemImage: "bell.slash") }
        }
    }

    @ViewBuilder private var menuItems: some View {
        Button(action: toggle) {
            Label(L(item.done ? "todo.reopen" : "todo.complete"), systemImage: item.done ? "circle" : "checkmark.circle")
        }
        Button(action: beginRename) { Label(L("todo.rename"), systemImage: "pencil") }
        if !item.done {
            Menu { reminderItems } label: { Label(L("todo.reminder"), systemImage: "bell") }
            Divider()
            Button { move(-1) } label: { Label(L("todo.moveUp"), systemImage: "arrow.up") }.disabled(!canMoveUp)
            Button { move(1) } label: { Label(L("todo.moveDown"), systemImage: "arrow.down") }.disabled(!canMoveDown)
        }
        Divider()
        Button(role: .destructive, action: delete) { Label(L("todo.delete"), systemImage: "trash") }
    }

    private var accessibilityValue: String {
        var parts: [String] = []
        if item.done { parts.append(L("todo.done")) }
        if let remindAt = item.remindAt, !item.done {
            parts.append(NotchTodoReminderChip.text(remindAt, now: now, locale: store.locale))
            if overdue { parts.append(L("todo.overdue")) }
        }
        return parts.joined(separator: ", ")
    }

    static func presetSymbol(_ preset: TodoReminderPreset) -> String {
        switch preset {
        case .in15Minutes: "clock"
        case .in1Hour: "clock.arrow.circlepath"
        case .thisEvening: "moon"
        case .tomorrowMorning: "sunrise"
        }
    }

    static func presetTitle(_ preset: TodoReminderPreset, date: Date, locale: Locale) -> String {
        let time = date.formatted(.dateTime.hour().minute().locale(locale))
        switch preset {
        case .in15Minutes: return L("todo.preset.15min")
        case .in1Hour: return L("todo.preset.1hour")
        case .thisEvening: return L("todo.preset.evening") + " · " + time
        case .tomorrowMorning: return L("todo.tomorrow") + " · " + time
        }
    }
}

/// Bell and time of a reminder: time only today, "Tomorrow 09:00", then weekday or date.
struct NotchTodoReminderChip: View {
    let date: Date
    let now: Date
    let overdue: Bool
    let locale: Locale

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: overdue ? "bell.badge.fill" : "bell.fill").font(.system(size: 8.5, weight: .bold))
            Text(Self.text(date, now: now, locale: locale)).font(.system(size: 10.5, weight: .semibold)).monospacedDigit()
                .lineLimit(1)
        }
        .foregroundStyle(overdue ? Color.orange : Color.white.opacity(0.65))
        .padding(.horizontal, 6)
        .frame(height: 18)
        .background((overdue ? Color.orange : Color.white).opacity(0.12), in: Capsule())
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("todo.reminder"))
        .accessibilityValue(Self.text(date, now: now, locale: locale))
    }

    static func text(_ date: Date, now: Date, locale: Locale) -> String {
        let calendar = Calendar.autoupdatingCurrent
        let time = date.formatted(.dateTime.hour().minute().locale(locale))
        if calendar.isDate(date, inSameDayAs: now) { return time }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow) {
            return L("todo.tomorrow") + " " + time
        }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
        if (2...6).contains(days) { return date.formatted(.dateTime.weekday(.abbreviated).hour().minute().locale(locale)) }
        return date.formatted(.dateTime.day().month(.abbreviated).hour().minute().locale(locale))
    }
}
