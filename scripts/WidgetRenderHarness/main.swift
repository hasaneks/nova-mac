import AppKit
import SwiftUI
import WidgetKit

// Renders every NovaWidgets view offscreen for design review. Built and run by scripts/render_widgets.sh, which
// compiles this file with the extension's view sources (minus its @main bundle) and the NovaCore files they share.
//
// usage: WidgetRenderHarness <output-dir> <tr|en> [-AppleLanguages "(tr)"]
//
// Each widget is drawn at the macOS desktop widget sizes (small 170×170, medium 364×170, large 364×382 pt) inside
// WidgetKit's standard 16 pt content margins and a continuous 22 pt corner, for four looks:
//   light / dark            full color on the widget's own container background
//   vibrant-dark / -light   the monochrome desktop style: the container background is removed and the content is
//                           reduced to its luminance over a frosted panel on a wallpaper (an approximation of macOS)
// Output: <dir>/<kind>/<fixture>-<lang>-<family>-<look>.png per tile, <dir>/sheet-<kind>-<lang>-<look>.png contact
// sheets, and <dir>/report-<lang>.txt listing tiles whose content spills into the margins (overflow).

// MARK: - Fixtures

let istanbul = TimeZone(identifier: "Europe/Istanbul")!
let istanbulCalendar: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = istanbul; return c }()
@MainActor func ist(_ day: Int, _ hour: Int, _ minute: Int, _ second: Int = 0) -> Date {
    istanbulCalendar.date(from: DateComponents(year: 2026, month: 10, day: day, hour: hour, minute: minute, second: second))!
}
let afternoon = ist(20, 14, 58, 21)

@MainActor func prayerDays(_ days: [Int]) -> [WidgetSnapshot.PrayerMoment] {
    days.flatMap { day -> [WidgetSnapshot.PrayerMoment] in
        let shift = day - 20
        return [("Fajr", 6, 2), ("sunrise", 7, 29), ("Dhuhr", 12, 58), ("Asr", 16, 1), ("Maghrib", 18, 17), ("Isha", 19, 42)].map {
            WidgetSnapshot.PrayerMoment(name: $0.0, date: ist(day, $0.1, $0.2 + shift))
        }
    }
}

@MainActor func snapshot(_ lang: String, accent: String = "blue", generatedAt: Date = afternoon, clock: WidgetSnapshot.ClockSection = .init(),
              prayer: WidgetSnapshot.PrayerSection? = nil, weather: WidgetSnapshot.WeatherSection? = nil,
              system: WidgetSnapshot.SystemSection? = nil, todos: WidgetSnapshot.TodoSection? = nil,
              routines: WidgetSnapshot.RoutineSection? = nil, home: WidgetSnapshot.HomeSection? = nil) -> SnapshotState {
    .ready(WidgetSnapshot(generatedAt: generatedAt, language: lang, accent: accent, clock: clock, prayer: prayer, weather: weather,
                          system: system, todos: todos, routines: routines, home: home))
}

/// A snapshot an older Nova wrote, decoded the way the extension reads it (bypassing today's initializers).
@MainActor func decodedPrayer(_ lang: String, placeName: String) -> SnapshotState {
    let moments = prayerDays([20, 21]).map { #"{"name":"\#($0.name)","date":\#($0.date.timeIntervalSince1970)}"# }.joined(separator: ",")
    let json = #"{"version":1,"generatedAt":\#(afternoon.timeIntervalSince1970),"language":"\#(lang)","accent":"purple","#
        + #""prayer":{"placeName":"\#(placeName)","timeZoneIdentifier":"Europe/Istanbul","moments":[\#(moments)]}}"#
    guard case .snapshot(let value) = WidgetSnapshot.decode(Data(json.utf8)) else { fatalError("fixture") }
    return .ready(value)
}

struct Fixture {
    var name: String
    var date: Date
    var state: SnapshotState
    /// The configured device or room of a home widget.
    var selection: String? = nil
}

@MainActor func weatherHours(from start: Date, temps: [Double], symbols: [String]) -> [WidgetSnapshot.WeatherHour] {
    let hour = Date(timeIntervalSince1970: (start.timeIntervalSince1970 / 3600).rounded(.down) * 3600)
    return temps.enumerated().map { .init(date: hour.addingTimeInterval(Double($0.offset + 1) * 3600), temperatureCelsius: $0.element,
                                          symbolName: symbols[$0.offset % symbols.count]) }
}

@MainActor func fixtures(_ kind: NativeWidgetKind, _ lang: String) -> [Fixture] {
    let tr = lang == "tr"
    switch kind {
    case .clock:
        return [
            Fixture(name: "local", date: afternoon, state: snapshot(lang)),
            Fixture(name: "world-seconds", date: afternoon, state: snapshot(lang, accent: "purple", clock: .init(
                showSeconds: true, use24Hour: true, worldZones: ["Europe/London", "America/New_York", "Asia/Tokyo"]))),
            Fixture(name: "12h-one-city", date: ist(20, 21, 7), state: snapshot(lang, accent: "orange", clock: .init(
                use24Hour: false, worldZones: ["America/Los_Angeles"]))),
            Fixture(name: "missing", date: afternoon, state: .missing),
        ]
    case .prayer:
        return [
            Fixture(name: "afternoon", date: afternoon, state: snapshot(lang, prayer: .init(
                placeName: "İstanbul", timeZoneIdentifier: "Europe/Istanbul", moments: prayerDays([20, 21])))),
            Fixture(name: "night-bursa-dup", date: ist(20, 23, 40), state: decodedPrayer(lang, placeName: "Bursa Bursa")),
            Fixture(name: "dawn-longplace", date: ist(20, 5, 10), state: snapshot(lang, accent: "mint", prayer: .init(
                placeName: "Kahramanmaraş Onikişubat, Kahramanmaraş", timeZoneIdentifier: "Europe/Istanbul", moments: prayerDays([20, 21])))),
            Fixture(name: "asr-now", date: ist(20, 16, 3), state: snapshot(lang, accent: "orange", prayer: .init(
                placeName: "Bursa, Bursa", timeZoneIdentifier: "Europe/Istanbul", moments: prayerDays([20, 21])))),
            Fixture(name: "no-location", date: afternoon, state: snapshot(lang)),
            Fixture(name: "newer", date: afternoon, state: .newer),
        ]
    case .weather:
        return [
            Fixture(name: "clear-day", date: afternoon, state: snapshot(lang, weather: .init(
                city: "İstanbul", temperatureCelsius: 21.4, highCelsius: 24, lowCelsius: 15, condition: "mostlyClear",
                symbolName: "sun.max.fill", isDay: true, fahrenheit: false, updatedAt: afternoon, expiresAt: afternoon.addingTimeInterval(1800),
                hours: weatherHours(from: afternoon, temps: [22, 22, 21, 19, 17, 16], symbols: ["sun.max.fill", "cloud.sun.fill", "sun.haze.fill", "sunset.fill", "moon.stars.fill", "cloud.moon.fill"]),
                timeZoneIdentifier: "Europe/Istanbul"))),
            Fixture(name: "rain-night-stale", date: ist(20, 22, 30), state: snapshot(lang, weather: .init(
                city: "Kahramanmaraş Onikişubat", temperatureCelsius: -3.6, highCelsius: 2, lowCelsius: -11, condition: "scatteredThunderstorms",
                symbolName: "cloud.bolt.rain.fill", isDay: false, fahrenheit: false, updatedAt: ist(20, 18, 5), expiresAt: ist(20, 18, 35),
                hours: weatherHours(from: ist(20, 22, 30), temps: [-4, -5, -7, -9, -10, -11], symbols: ["cloud.bolt.rain.fill", "cloud.rain.fill", "cloud.sleet.fill", "cloud.snow.fill"]),
                timeZoneIdentifier: "Europe/Istanbul"))),
            Fixture(name: "fahrenheit-cloudy", date: afternoon, state: snapshot(lang, weather: .init(
                city: "New York", temperatureCelsius: 37.8, highCelsius: 40, lowCelsius: 29, condition: "partlyCloudy",
                symbolName: "cloud.sun.fill", isDay: true, fahrenheit: true, updatedAt: afternoon, expiresAt: afternoon.addingTimeInterval(1800),
                hours: weatherHours(from: afternoon, temps: [38, 39, 40, 38, 35, 33], symbols: ["cloud.sun.fill", "sun.max.fill"]),
                timeZoneIdentifier: "America/New_York"))),
            Fixture(name: "not-configured", date: afternoon, state: snapshot(lang)),
        ]
    case .system:
        return [
            Fixture(name: "charging", date: afternoon, state: snapshot(lang, system: .init(
                cpuPercent: 37, memoryPercent: 68, batteryPercent: 82, charging: true, sampledAt: afternoon))),
            Fixture(name: "low-battery", date: afternoon, state: snapshot(lang, system: .init(
                cpuPercent: 100, memoryPercent: 94, batteryPercent: 9, charging: false, sampledAt: afternoon))),
            Fixture(name: "desktop-stale", date: afternoon, state: snapshot(lang, system: .init(
                cpuPercent: nil, memoryPercent: 41, batteryPercent: nil, charging: nil, sampledAt: afternoon.addingTimeInterval(-900)))),
            Fixture(name: "missing", date: afternoon, state: .missing),
        ]
    case .todo:
        let titles = tr
            ? ["Çarşamba sunumu için müşteri geri bildirimlerini derle ve özetle", "Süt al", "Diş hekimi randevusunu yeniden planla",
               "Kira", "Kitap kulübü: 'Kürk Mantolu Madonna' son bölümleri oku", "Vergi beyannamesi", "Annemi ara", "Bisiklet lastiği", "Faturalar"]
            : ["Compile and summarize client feedback for Wednesday's presentation", "Buy milk", "Reschedule the dentist appointment",
               "Rent", "Book club: finish the last chapters", "Tax return", "Call mom", "Bike tyre", "Bills"]
        let items = titles.enumerated().map { index, title in
            WidgetSnapshot.TodoEntry(id: UUID(), title: title, done: index == 1,
                                     remindAt: index == 0 ? afternoon.addingTimeInterval(-3600) : index == 2 ? ist(21, 9, 30) : index == 4 ? ist(24, 20, 0) : nil)
        }
        return [
            Fixture(name: "many", date: afternoon, state: snapshot(lang, accent: "orange", todos: .init(openCount: 14, items: items))),
            Fixture(name: "few", date: afternoon, state: snapshot(lang, todos: .init(openCount: 3, items: [items[1], items[3], items[6]].map {
                var item = $0; item.done = false; return item }))),
            Fixture(name: "empty", date: afternoon, state: snapshot(lang, accent: "mint", todos: .init(openCount: 0, items: []))),
            Fixture(name: "missing", date: afternoon, state: .missing),
        ]
    case .routines:
        let running = WidgetSnapshot.RoutineTimer(state: .running, endDate: afternoon.addingTimeInterval(18 * 60 + 24), remaining: 0, duration: 25 * 60)
        return [
            Fixture(name: "both", date: afternoon, state: snapshot(lang, routines: .init(
                pomodoro: .init(phase: "work", completedSessions: 2, timer: running),
                water: .init(state: .paused, endDate: nil, remaining: 22 * 60 + 5, duration: 45 * 60)))),
            Fixture(name: "break-only", date: afternoon, state: snapshot(lang, routines: .init(
                pomodoro: .init(phase: "longBreak", completedSessions: 4,
                                timer: .init(state: .running, endDate: afternoon.addingTimeInterval(14 * 60 + 9), remaining: 0, duration: 15 * 60)),
                water: nil))),
            Fixture(name: "water-idle", date: afternoon, state: snapshot(lang, accent: "mint", routines: .init(
                pomodoro: nil, water: .init(state: .idle, endDate: nil, remaining: 3600, duration: 3600)))),
            Fixture(name: "off", date: afternoon, state: snapshot(lang, routines: .init(pomodoro: nil, water: nil))),
            Fixture(name: "missing", date: afternoon, state: .missing),
        ]
    case .home, .homeDevice, .homeRoom, .homeScenes:
        return homeFixtures(kind, lang)
    }
}

// MARK: - Rendering

enum Look: String, CaseIterable {
    case light, dark, vibrantDark = "vibrant-dark", vibrantLight = "vibrant-light"
    var dark: Bool { self == .dark || self == .vibrantDark }
    var vibrant: Bool { self == .vibrantDark || self == .vibrantLight }
}

extension WidgetFamily {
    var size: CGSize {
        switch self {
        case .systemSmall: CGSize(width: 170, height: 170)
        case .systemMedium: CGSize(width: 364, height: 170)
        default: CGSize(width: 364, height: 382)
        }
    }
    var label: String { self == .systemSmall ? "small" : self == .systemMedium ? "medium" : "large" }
}

let families: [NativeWidgetKind: [WidgetFamily]] = [
    .clock: [.systemSmall, .systemMedium, .systemLarge], .prayer: [.systemSmall, .systemMedium, .systemLarge],
    .weather: [.systemSmall, .systemMedium], .system: [.systemSmall, .systemMedium],
    .todo: [.systemSmall, .systemMedium, .systemLarge], .routines: [.systemSmall, .systemMedium],
    .home: [.systemSmall, .systemMedium, .systemLarge], .homeDevice: [.systemSmall],
    .homeRoom: [.systemMedium, .systemLarge], .homeScenes: [.systemSmall, .systemMedium],
]

let margin = WidgetHarnessMetrics.contentMargin
let corner: CGFloat = 22
let scale: CGFloat = 2

@MainActor func widgetView(_ kind: NativeWidgetKind, _ entry: NovaEntry, selection: String? = nil) -> AnyView {
    switch kind {
    case .clock: AnyView(ClockWidgetView(entry: entry))
    case .prayer: AnyView(PrayerWidgetView(entry: entry))
    case .weather: AnyView(WeatherWidgetView(entry: entry))
    case .system: AnyView(SystemWidgetView(entry: entry))
    case .todo: AnyView(TodoWidgetView(entry: entry))
    case .routines: AnyView(RoutinesWidgetView(entry: entry))
    case .home: AnyView(HomeFavoritesWidgetView(entry: entry))
    case .homeDevice: AnyView(HomeDeviceWidgetView(entry: entry, deviceID: selection))
    case .homeRoom: AnyView(HomeRoomWidgetView(entry: entry, room: selection))
    case .homeScenes: AnyView(HomeScenesWidgetView(entry: entry))
    }
}

/// The widget inside its margins, at the widget's full size; the container background only in full color.
@MainActor func widgetBody(_ kind: NativeWidgetKind, _ entry: NovaEntry, _ family: WidgetFamily, _ look: Look,
                           selection: String? = nil) -> some View {
    let size = family.size
    return widgetView(kind, entry, selection: selection)
        .frame(width: size.width - 2 * margin, height: size.height - 2 * margin)
        .padding(margin)
        .environment(\.novaWidgetOverrides, WidgetRenderOverrides(family: family))
        .environment(\.widgetRenderingMode, look.vibrant ? .vibrant : .fullColor)
        .environment(\.colorScheme, look.dark ? .dark : .light)
        .containerShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
}

@MainActor func render<V: View>(_ view: V) -> CGImage {
    let renderer = ImageRenderer(content: view)
    renderer.scale = scale
    renderer.isOpaque = false
    guard let image = renderer.cgImage else { fatalError("render failed") }
    return image
}

struct Pixels {
    var width: Int, height: Int
    var data: [UInt8]   // RGBA, premultiplied

    init(_ image: CGImage) {
        width = image.width; height = image.height
        data = [UInt8](repeating: 0, count: width * height * 4)
        let context = CGContext(data: &data, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    }

    func image() -> CGImage {
        var copy = data
        let context = CGContext(data: &copy, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        return context.makeImage()!
    }

    /// The monochrome desktop style: luminance becomes opacity (light content reads on dark, dark on light).
    func vibrant(dark: Bool) -> Pixels {
        var out = self
        for i in stride(from: 0, to: data.count, by: 4) {
            let a = Double(data[i + 3]) / 255
            guard a > 0 else { continue }
            let r = Double(data[i]) / 255 / a, g = Double(data[i + 1]) / 255 / a, b = Double(data[i + 2]) / 255 / a
            let luminance = min(1, 0.2126 * r + 0.7152 * g + 0.0722 * b)
            let alpha = a * (dark ? luminance : 1 - luminance)
            let value: Double = dark ? 1 : 0
            out.data[i] = UInt8(value * alpha * 255); out.data[i + 1] = UInt8(value * alpha * 255); out.data[i + 2] = UInt8(value * alpha * 255)
            out.data[i + 3] = UInt8(alpha * 255)
        }
        return out
    }

    /// Visible pixels inside the content margins' outer band: content that spilled past its frame.
    func spill(band points: CGFloat) -> Int {
        let band = Int(points * scale)
        var count = 0
        for y in 0..<height {
            for x in 0..<width where x < band || y < band || x >= width - band || y >= height - band {
                if data[(y * width + x) * 4 + 3] > 60 { count += 1 }
            }
        }
        return count
    }
}

struct Wallpaper: View {
    var dark: Bool
    var body: some View {
        LinearGradient(colors: dark ? [Color(red: 0.16, green: 0.2, blue: 0.42), Color(red: 0.42, green: 0.18, blue: 0.36)]
                                    : [Color(red: 0.62, green: 0.76, blue: 0.93), Color(red: 0.93, green: 0.78, blue: 0.84)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

@MainActor func tile(_ kind: NativeWidgetKind, _ entry: NovaEntry, _ family: WidgetFamily, _ look: Look,
                     selection: String? = nil) -> (CGImage, Int) {
    let size = family.size
    let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
    // Without the background: the spill check and the vibrant look use the bare content.
    let bare = Pixels(render(widgetBody(kind, entry, family, look.vibrant ? look : .vibrantDark, selection: selection)))
    let spill = bare.spill(band: margin - 3)
    let view: AnyView
    if look.vibrant {
        let content = bare.vibrant(dark: look.dark).image()
        view = AnyView(ZStack {
            Wallpaper(dark: look.dark)
            shape.fill(look.dark ? Color.white.opacity(0.1) : Color.white.opacity(0.4)).padding(14)
            Image(decorative: content, scale: scale).padding(14)
        }.frame(width: size.width + 28, height: size.height + 28))
    } else {
        view = AnyView(ZStack {
            Color(white: look.dark ? 0.22 : 0.86)
            widgetBody(kind, entry, family, look, selection: selection)
                .clipShape(shape)
                .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
                .padding(14)
        }.frame(width: size.width + 28, height: size.height + 28))
    }
    return (render(view), spill)
}

@MainActor func writePNG(_ image: CGImage, to url: URL) {
    let rep = NSBitmapImageRep(cgImage: image)
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try! rep.representation(using: .png, properties: [:])!.write(to: url)
}

// MARK: - Main

let arguments = CommandLine.arguments
guard arguments.count >= 3 else {
    print("usage: WidgetRenderHarness <output-dir> <tr|en>")
    exit(2)
}
let output = URL(fileURLWithPath: arguments[1], isDirectory: true)
let language = arguments[2]
// "home" renders the four home widgets; any other kind only itself.
let onlyKind = arguments.count > 3 && !arguments[3].hasPrefix("-") ? arguments[3] : nil
func wanted(_ kind: NativeWidgetKind) -> Bool {
    guard let onlyKind else { return true }
    return onlyKind == "home" ? kind.isHome : kind.rawValue == onlyKind
}

MainActor.assumeIsolated {
    var report: [String] = []
    for kind in NativeWidgetKind.allCases where wanted(kind) {
        let cases = fixtures(kind, language)
        for look in Look.allCases {
            var rows: [(String, [CGImage])] = []
            for fixture in cases {
                var images: [CGImage] = []
                for family in families[kind]! {
                    let entry = NovaEntry(date: fixture.date, state: fixture.state)
                    let (image, spill) = tile(kind, entry, family, look, selection: fixture.selection)
                    images.append(image)
                    let name = "\(fixture.name)-\(language)-\(family.label)-\(look.rawValue)"
                    writePNG(image, to: output.appendingPathComponent(kind.rawValue).appendingPathComponent(name + ".png"))
                    if spill > 0 && look == .light { report.append("OVERFLOW \(kind.rawValue)/\(name): \(spill) px in the margins") }
                }
                rows.append((fixture.name, images))
            }
            let sheet = VStack(alignment: .leading, spacing: 6) {
                Text("\(kind.rawValue) · \(language) · \(look.rawValue)").font(.system(size: 15, weight: .bold))
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    HStack(alignment: .top, spacing: 4) {
                        Text(row.0).font(.system(size: 11, weight: .semibold, design: .monospaced)).frame(width: 90, alignment: .leading)
                        ForEach(Array(row.1.enumerated()), id: \.offset) { _, image in Image(decorative: image, scale: scale) }
                    }
                }
            }
            .padding(10)
            .background(Color.white)
            .environment(\.colorScheme, .light)
            writePNG(render(sheet), to: output.appendingPathComponent("sheet-\(kind.rawValue)-\(language)-\(look.rawValue).png"))
        }
    }
    let text = report.isEmpty ? "No overflow.\n" : report.joined(separator: "\n") + "\n"
    try? text.write(to: output.appendingPathComponent("report-\(language).txt"), atomically: true, encoding: .utf8)
    print(text, terminator: "")
}
