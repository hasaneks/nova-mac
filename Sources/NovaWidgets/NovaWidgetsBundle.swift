import SwiftUI
import WidgetKit

/// Nova's native macOS widgets. Live and editable surfaces (music, notes, AI) stay Nova panels; these show
/// what the app writes into the shared App Group container and send taps back as queued commands.
@main
struct NovaWidgetsBundle: WidgetBundle {
    var body: some Widget {
        NovaClockWidget()
        NovaPrayerWidget()
        NovaWeatherWidget()
        NovaSystemWidget()
        NovaTodoWidget()
        NovaRoutinesWidget()
        NovaHomeWidget()
        NovaHomeDeviceWidget()
        NovaHomeRoomWidget()
        NovaHomeScenesWidget()
    }
}

struct NovaClockWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: NativeWidgetKind.clock.kind, provider: NovaProvider(kind: .clock)) { ClockWidgetView(entry: $0) }
            .configurationDisplayName(LocalizedStringKey("widget.clock"))
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct NovaPrayerWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: NativeWidgetKind.prayer.kind, provider: NovaProvider(kind: .prayer)) { PrayerWidgetView(entry: $0) }
            .configurationDisplayName(LocalizedStringKey("widget.prayer"))
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct NovaWeatherWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: NativeWidgetKind.weather.kind, provider: NovaProvider(kind: .weather)) { WeatherWidgetView(entry: $0) }
            .configurationDisplayName(LocalizedStringKey("widget.weather"))
            .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct NovaSystemWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: NativeWidgetKind.system.kind, provider: NovaProvider(kind: .system)) { SystemWidgetView(entry: $0) }
            .configurationDisplayName(LocalizedStringKey("widget.system"))
            .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct NovaTodoWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: NativeWidgetKind.todo.kind, provider: NovaProvider(kind: .todo)) { TodoWidgetView(entry: $0) }
            .configurationDisplayName(LocalizedStringKey("widget.todo"))
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct NovaRoutinesWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: NativeWidgetKind.routines.kind, provider: NovaProvider(kind: .routines)) { RoutinesWidgetView(entry: $0) }
            .configurationDisplayName(LocalizedStringKey("widgetkit.routines"))
            .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct NovaHomeWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: NativeWidgetKind.home.kind, provider: NovaProvider(kind: .home)) { HomeFavoritesWidgetView(entry: $0) }
            .configurationDisplayName(LocalizedStringKey("widgetkit.home.favorites"))
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct NovaHomeDeviceWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: NativeWidgetKind.homeDevice.kind, intent: SelectHomeDeviceIntent.self, provider: HomeDeviceProvider()) {
            HomeDeviceWidgetView(entry: $0.base, deviceID: $0.selection)
        }
        .configurationDisplayName(LocalizedStringKey("widgetkit.home.device"))
        .supportedFamilies([.systemSmall])
    }
}

struct NovaHomeRoomWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: NativeWidgetKind.homeRoom.kind, intent: SelectHomeRoomIntent.self, provider: HomeRoomProvider()) {
            HomeRoomWidgetView(entry: $0.base, room: $0.selection)
        }
        .configurationDisplayName(LocalizedStringKey("widgetkit.home.room"))
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}

struct NovaHomeScenesWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: NativeWidgetKind.homeScenes.kind, provider: NovaProvider(kind: .homeScenes)) { HomeScenesWidgetView(entry: $0) }
            .configurationDisplayName(LocalizedStringKey("widgetkit.home.scenes"))
            .supportedFamilies([.systemSmall, .systemMedium])
    }
}
