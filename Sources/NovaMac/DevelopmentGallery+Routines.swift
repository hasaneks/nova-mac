#if DEBUG
import SwiftUI
import AppKit

/// Debug gallery only: the break-session content (not the panel) for eye, water and breathing over a
/// stand-in for the blurred desktop, written as `routine-session-<kind>.png`.
@MainActor enum RoutineSessionGallery {
    static func render(into folder: URL) {
        let start = Date()
        let samples: [(String, RoutineSessionModel, TimeInterval)] = [
            ("eye", RoutineSessionModel(kind: .eye, start: start, end: start.addingTimeInterval(20), breathOrigin: start), 6.4),
            ("water", RoutineSessionModel(kind: .water, start: start, end: start.addingTimeInterval(30), breathOrigin: start, snoozeMinutes: 10), 4.2),
            ("breathing", RoutineSessionModel(kind: .breathing, start: start, end: start.addingTimeInterval(120), breathOrigin: start), 2.6),
            ("pomodoro", RoutineSessionModel(kind: .pomodoroBreak(.shortBreak), start: start, end: start.addingTimeInterval(300), breathOrigin: start), 75)
        ]
        let actions = RoutineSessionActions(skip: {}, snooze: {}, acknowledge: {})
        for (name, model, offset) in samples {
            let view = ZStack {
                BlurredDesktopStandIn()
                RoutineSessionContent(model: model, actions: actions, fixedDate: start.addingTimeInterval(offset))
            }
            .frame(width: 1200, height: 780)
            .environment(\.colorScheme, .dark)
            .environment(\.locale, Localization.shared.locale)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            if let image = renderer.nsImage, let tiff = image.tiffRepresentation,
               let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                try? png.write(to: folder.appendingPathComponent("routine-session-\(name).png"))
            }
        }
        let secondary = ZStack {
            BlurredDesktopStandIn()
            RoutineSessionSecondary(model: samples[0].1, fixedDate: start.addingTimeInterval(6.4))
                .frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, 64)
        }
        .frame(width: 800, height: 500).environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: secondary)
        renderer.scale = 2
        if let image = renderer.nsImage, let tiff = image.tiffRepresentation,
           let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            try? png.write(to: folder.appendingPathComponent("routine-session-secondary.png"))
        }
    }
}

/// Debug gallery only: the notch focus timer (ruler, running ring, stopwatch, end, ruler over a running timer)
/// and its compact wings, written as `notch-expanded-focus-*.png` / `notch-compact-focus-*.png`.
@MainActor enum FocusGallery {
    static func shots(_ store: AppStore, shot: (String, Bool, NotchTab?) -> Void) {
        let now = Date()
        let tab = NotchTab.module(.routines)
        // The Pomodoro started earlier in the gallery claims nothing here: focus runs take the wings first.
        store.routines.galleryFocusFixture(FocusTimer(minutes: 25), at: now, draft: 25)
        shot("notch-expanded-focus-set", true, tab)
        var countdown = FocusTimer(minutes: 25, purpose: .pomodoro)
        countdown.start(at: now.addingTimeInterval(-8 * 60 - 21))
        store.routines.galleryFocusFixture(countdown, at: now)
        shot("notch-expanded-focus-running", true, tab)
        shot("notch-compact-focus", false, nil)
        store.routines.galleryFocusFixture(countdown, at: now, editing: true, draft: 17)
        shot("notch-expanded-focus-edit", true, tab)
        var watch = FocusTimer.stopwatch()
        watch.start(at: now.addingTimeInterval(-754))
        store.routines.galleryFocusFixture(watch, at: now)
        shot("notch-expanded-focus-stopwatch", true, tab)
        shot("notch-compact-focus-stopwatch", false, nil)
        // Long readouts in the fixed wing: an hour-plus countdown and a stopwatch late in its run drop the seconds.
        var long = FocusTimer(minutes: 120)
        long.start(at: now.addingTimeInterval(-55 * 60))
        store.routines.galleryFocusFixture(long, at: now)
        shot("notch-compact-focus-1h05", false, nil)
        var lateWatch = FocusTimer.stopwatch()
        lateWatch.start(at: now.addingTimeInterval(-(23 * 60 + 59)))
        store.routines.galleryFocusFixture(lateWatch, at: now)
        shot("notch-compact-focus-stopwatch-23m59", false, nil)
        lateWatch = FocusTimer.stopwatch()
        lateWatch.start(at: now.addingTimeInterval(-(23 * 3600 + 59 * 60 + 12)))
        store.routines.galleryFocusFixture(lateWatch, at: now)
        shot("notch-compact-focus-stopwatch-23h59", false, nil)
        // A paused focus timer stays the overview's featured routine.
        var paused = FocusTimer(minutes: 10)
        paused.start(at: now.addingTimeInterval(-200))
        paused.pause(at: now)
        store.routines.galleryFocusFixture(paused, at: now)
        let pomodoroWasRunning = store.routines.pomodoroRunning
        if pomodoroWasRunning { store.routines.togglePomodoro() }
        shot("notch-expanded-overview-focus-paused", true, nil)
        if pomodoroWasRunning { store.routines.togglePomodoro() }
        store.routines.galleryFocusFixture(watch, at: now)
        var finished = FocusTimer(minutes: 25, purpose: .pomodoro)
        finished.start(at: now.addingTimeInterval(-26 * 60))
        finished.refresh(at: now)
        store.routines.galleryFocusFixture(finished, at: now)
        shot("notch-expanded-focus-finished", true, tab)
        store.routines.galleryFocusFixture(FocusTimer(minutes: 25), at: now, draft: 25)
    }
}

extension NotchMotionGallery {
    /// Tap the running timer → the ruler opens → a drag moves it minute by minute → apply; and set → drag → start.
    static var focusScenarios: [Scenario] {
        [
            Scenario(name: "40-focus-tap-ruler-drag-apply", duration: 2.4, tab: .module(.routines), prepare: { store, interaction in
                interaction.pinned = true
                var timer = FocusTimer(minutes: 25, purpose: .pomodoro)
                timer.start(at: Date().addingTimeInterval(-8 * 60))
                store.routines.galleryFocusFixture(timer, at: Date())
            }) { store, _ in
                Task { @MainActor in
                    withAnimation(NotchFocusPanel.motion) {
                        store.routines.focusDraftMinutes = 17
                        store.routines.focusEditing = true
                    }
                    try? await Task.sleep(for: .milliseconds(600))
                    await drag(store, to: 30)
                    try? await Task.sleep(for: .milliseconds(250))
                    withAnimation(NotchFocusPanel.motion) { store.routines.applyFocusDraft() }
                }
            },
            Scenario(name: "41-focus-set-drag-start", duration: 2.0, tab: .module(.routines), prepare: { store, interaction in
                interaction.pinned = true
                store.routines.galleryFocusFixture(FocusTimer(minutes: 25), at: Date(), draft: 25)
            }) { store, _ in
                Task { @MainActor in
                    await drag(store, to: 40)
                    try? await Task.sleep(for: .milliseconds(250))
                    withAnimation(NotchFocusPanel.motion) { store.routines.startFocus(minutes: store.routines.focusDraftMinutes) }
                    try? await Task.sleep(for: .milliseconds(1200))
                    store.routines.resetFocus()
                }
            }
        ]
    }

    /// Steps the ruler a minute at a time, as a steady drag would.
    private static func drag(_ store: AppStore, to target: Int) async {
        while store.routines.focusDraftMinutes != target {
            let step = store.routines.focusDraftMinutes < target ? 1 : -1
            withAnimation(.spring(response: 0.2, dampingFraction: 0.9)) { store.routines.focusDraftMinutes += step }
            try? await Task.sleep(for: .milliseconds(45))
        }
    }
}

/// Soft colour fields under a dark dim, standing in for the window server's blur.
private struct BlurredDesktopStandIn: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.16, green: 0.20, blue: 0.30), Color(red: 0.10, green: 0.12, blue: 0.16)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Circle().fill(Color(red: 0.35, green: 0.45, blue: 0.62)).frame(width: 520).offset(x: -360, y: -220).blur(radius: 120)
            Circle().fill(Color(red: 0.55, green: 0.38, blue: 0.40)).frame(width: 420).offset(x: 420, y: 260).blur(radius: 120)
            Color.black.opacity(0.38)
        }
    }
}
#endif
