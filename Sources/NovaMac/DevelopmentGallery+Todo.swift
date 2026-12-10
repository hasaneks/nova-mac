#if DEBUG
import AppKit
import SwiftUI

/// Debug gallery only: the To-do tab with fixture items in a store that never persists or schedules,
/// written as `notch-expanded-todo*.png` (empty, list, private).
@MainActor enum TodoGallery {
    static func render(store: AppStore, shot: (String, Bool, Bool, NotchTab?, Date?, Bool, Bool) -> Void) {
        let original = store.document.notch
        let live = TodoStore.shared
        var notch = original
        notch.enabledContents.append(.todo)
        store.setNotchPreferences(notch)
        TodoStore.shared = TodoStore(fixture: TodoList())
        shot("notch-expanded-todo-empty", true, false, .module(.todo), nil, false, false)
        let now = Date()
        var list = TodoList()
        let calendar = Calendar.autoupdatingCurrent
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))
            .flatMap { calendar.date(bySettingHour: 9, minute: 0, second: 0, of: $0) }
        if let done = list.add(title: "Faturayı öde", now: now.addingTimeInterval(-3600)) { list.toggle(id: done.id, now: now) }
        list.add(title: "Ali'yi ara", remindAt: now.addingTimeInterval(-10 * 60), now: now.addingTimeInterval(-7200))
        list.add(title: "Rapor gönder", remindAt: tomorrow, now: now.addingTimeInterval(-60))
        list.add(title: "Spor salonu", remindAt: now.addingTimeInterval(2 * 3600), now: now.addingTimeInterval(-30))
        list.add(title: "Su iç", now: now)
        TodoStore.shared = TodoStore(fixture: list)
        shot("notch-expanded-todo", true, false, .module(.todo), nil, false, false)
        var hidden = notch
        hidden.hideSensitiveData = true
        store.setNotchPreferences(hidden)
        shot("notch-expanded-todo-private", true, false, .module(.todo), nil, false, false)
        TodoStore.shared = live
        store.setNotchPreferences(original)
    }
}
#endif
