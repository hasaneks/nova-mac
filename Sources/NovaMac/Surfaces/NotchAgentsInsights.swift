import SwiftUI

// MARK: - Formatting

extension AgentStyle {
    /// "1 h 12 min", "25 min", "0 min".
    static func activeTime(minutes: Int, locale: Locale) -> String {
        let style = Duration.UnitsFormatStyle(allowedUnits: [.hours, .minutes], width: .abbreviated, maximumUnitCount: 2)
        return Duration.seconds(max(0, minutes) * 60).formatted(style.locale(locale))
    }
    /// "1.2M", "84K", "512".
    static func compactCount(_ value: Int, locale: Locale) -> String {
        value.formatted(.number.notation(.compactName).precision(.fractionLength(0...1)).locale(locale))
    }
    /// "1 day", "3 days", "3 gün": Foundation's own plural rules for the app language.
    static func dayCount(_ value: Int, locale: Locale) -> String {
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .full
        formatter.allowedUnits = [.day]
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        formatter.calendar = calendar
        return formatter.string(from: DateComponents(day: max(0, value))) ?? value.formatted()
    }
    static let heatColor = Color(red: 0.4, green: 0.64, blue: 1)
    static let streakColor = Color(red: 1, green: 0.58, blue: 0.2)
}

// MARK: - Digest

/// The log's derived numbers, recomputed only when the log or the local day changes rather than on every 1 s redraw.
@MainActor final class AgentActivityDigest {
    static let shared = AgentActivityDigest()
    private var log: AgentActivityLog?
    private var dayKey = ""
    private var cachedToday: AgentDayTotals?
    private var cachedStreak: Int?
    private var cachedLongest: Int?
    private var cachedMonth: AgentDayTotals?
    private var cachedProviders: [(AgentProviderKind, AgentDayTotals)]?
    private var cachedHeatmap: AgentHeatmap?

    private func sync(_ log: AgentActivityLog, _ now: Date) {
        let key = AgentActivityLog.dayKey(now)
        guard key != dayKey || log != self.log else { return }
        self.log = log; dayKey = key
        cachedToday = nil; cachedStreak = nil; cachedLongest = nil; cachedMonth = nil; cachedProviders = nil; cachedHeatmap = nil
    }
    private func memo<T>(_ slot: ReferenceWritableKeyPath<AgentActivityDigest, T?>, _ make: () -> T) -> T {
        if let value = self[keyPath: slot] { return value }
        let value = make()
        self[keyPath: slot] = value
        return value
    }
    func today(_ log: AgentActivityLog, now: Date) -> AgentDayTotals { sync(log, now); return memo(\.cachedToday) { log.totals(on: now) } }
    func streak(_ log: AgentActivityLog, now: Date) -> Int { sync(log, now); return memo(\.cachedStreak) { log.currentStreak(at: now) } }
    func longest(_ log: AgentActivityLog, now: Date) -> Int { sync(log, now); return memo(\.cachedLongest) { log.longestStreak() } }
    func month(_ log: AgentActivityLog, now: Date) -> AgentDayTotals {
        sync(log, now); return memo(\.cachedMonth) { log.totals(lastDays: 30, endingAt: now) }
    }
    func providers(_ log: AgentActivityLog, now: Date) -> [(AgentProviderKind, AgentDayTotals)] {
        sync(log, now); return memo(\.cachedProviders) { log.providers(lastDays: 30, endingAt: now) }
    }
    func heatmap(_ log: AgentActivityLog, now: Date) -> AgentHeatmap {
        sync(log, now); return memo(\.cachedHeatmap) { AgentHeatmap(log: log, endingAt: now, weeks: 53) }
    }
}

// MARK: - Today summary

/// Beside the tabs: the streak, today's turns and active time. Hidden until the observer has counted anything.
struct AgentTodaySummary: View {
    var log: AgentActivityLog
    var now: Date
    var locale: Locale

    var body: some View {
        let digest = AgentActivityDigest.shared
        let today = digest.today(log, now: now)
        let streak = digest.streak(log, now: now)
        if !log.isEmpty {
            HStack(spacing: 10) {
                if streak > 0 {
                    chip("flame.fill", "\(streak)", tint: AgentStyle.streakColor)
                        .accessibilityLabel(L("ai.stat.streak"))
                        .accessibilityValue(AgentStyle.dayCount(streak, locale: locale))
                }
                chip("text.bubble.fill", "\(today.turns)")
                    .accessibilityLabel(L("ai.stat.turns"))
                    .accessibilityValue("\(today.turns)")
                chip("clock.fill", AgentStyle.activeTime(minutes: today.minutes, locale: locale))
                    .accessibilityLabel(L("ai.stat.active"))
                    .accessibilityValue(AgentStyle.activeTime(minutes: today.minutes, locale: locale))
            }
            .accessibilityElement(children: .contain)
        }
    }

    private func chip(_ symbol: String, _ value: String, tint: Color = .secondary) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).font(.system(size: 9.5, weight: .semibold)).foregroundStyle(tint)
            Text(value).font(.system(size: 11, weight: .semibold)).monospacedDigit().foregroundStyle(Color.white.opacity(0.82))
        }
        .lineLimit(1).fixedSize()
        .accessibilityElement(children: .ignore)
    }
}

// MARK: - Session meta and jump

/// The lead card's footer: model, context share, cost and the app that runs the session.
struct AgentSessionMeta: View {
    var session: AgentSnapshot
    var context: Double?
    var locale: Locale
    var isPrivate: Bool

    var body: some View {
        let cost = isPrivate ? nil : session.costUSD.flatMap { $0 > 0 ? $0 : nil }
        let model = session.model
        let jump = !session.needsUser && AgentAppLauncher.url(for: session.app) != nil
        if model != nil || context != nil || cost != nil || jump {
            HStack(spacing: 10) {
                if let model {
                    Text(model).font(.system(size: 10.5, weight: .semibold)).lineLimit(1)
                        .padding(.horizontal, 6).frame(height: 18)
                        .background(Color.white.opacity(0.08), in: Capsule())
                        .accessibilityLabel(model)
                }
                if let context {
                    AgentContextBar(percent: context)
                }
                if let cost {
                    Text(AgentStyle.cost(cost, locale: locale)).font(.system(size: 10.5, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(.secondary).lineLimit(1).fixedSize()
                        .accessibilityLabel(L("ai.stat.cost"))
                        .accessibilityValue(AgentStyle.cost(cost, locale: locale))
                }
                Spacer(minLength: 0)
                // While approval waits, the banner carries the same button.
                if !session.needsUser {
                    AgentJumpButton(session: session, prominent: false)
                }
            }
            .padding(.top, 2)
        }
    }
}

/// "Context ▬▬▭ 34 %": the share of the model's window in use; amber past 80 %.
struct AgentContextBar: View {
    var percent: Double

    var body: some View {
        let value = min(100, max(0, percent))
        let tint = value >= 80 ? NotchLive.awaitingYellow : Color.white.opacity(0.75)
        HStack(spacing: 5) {
            Text(L("ai.context")).foregroundStyle(.secondary)
            Capsule().fill(Color.white.opacity(0.12)).frame(width: 46, height: 4)
                .overlay(alignment: .leading) { Capsule().fill(tint).frame(width: 46 * value / 100, height: 4) }
            Text(value.formatted(.number.precision(.fractionLength(0))) + "%").monospacedDigit()
        }
        .font(.system(size: 10.5, weight: .semibold))
        .lineLimit(1).fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("ai.context"))
        .accessibilityValue((value / 100).formatted(.percent.precision(.fractionLength(0))))
    }
}

/// The terminal or editor's icon and name; opens the session's conversation, or brings that app to the front.
/// Nothing when the app is unknown or not installed.
struct AgentJumpButton: View {
    var session: AgentSnapshot
    var prominent: Bool
    @Environment(\.notchControls) private var controls

    var body: some View {
        let bundleID = session.app
        if let name = AgentAppLauncher.name(for: bundleID) {
            Button { if !controls.previewOnly { AgentAppLauncher.open(session) } } label: {
                HStack(spacing: 4) {
                    if let icon = AgentAppLauncher.icon(for: bundleID) {
                        Image(nsImage: icon).resizable().interpolation(.high).frame(width: 14, height: 14)
                    }
                    Text(name).lineLimit(1)
                    Image(systemName: "arrow.up.forward").font(.system(size: 8.5, weight: .bold))
                }
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(prominent ? NotchLive.awaitingYellow : Color.white.opacity(0.85))
                .padding(.horizontal, 7).frame(height: 20)
                .background((prominent ? NotchLive.awaitingYellow.opacity(0.18) : Color.white.opacity(0.08)), in: Capsule())
                .contentShape(Capsule())
                .fixedSize()
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(format: L("ai.jump"), name))
        }
    }
}

// MARK: - History

/// Year heatmap of active minutes, then today, streak, the last 30 days and each tool's share.
struct AgentHistoryView: View {
    var log: AgentActivityLog
    var now: Date
    var locale: Locale
    var isPrivate: Bool

    var body: some View {
        if log.isEmpty {
            NotchUnavailable(symbol: "square.grid.3x3", title: L("ai.tab.history"), status: L("ai.history.empty")).notchCard()
        } else {
            let digest = AgentActivityDigest.shared
            let today = digest.today(log, now: now)
            let month = digest.month(log, now: now)
            let streak = digest.streak(log, now: now)
            VStack(spacing: 8) {
                AgentHeatmapCard(map: digest.heatmap(log, now: now), locale: locale)
                HStack(alignment: .top, spacing: 8) {
                    tile(L("ai.today")) {
                        HStack(alignment: .top, spacing: 14) {
                            stat(today.turns.formatted(), L("ai.stat.turns"))
                            stat(today.steps.formatted(), L("ai.stat.steps"))
                            stat(AgentStyle.activeTime(minutes: today.minutes, locale: locale), L("ai.stat.active"))
                        }
                    } footer: { costLine(today) }
                    tile(L("ai.stat.streak")) {
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Image(systemName: "flame.fill").font(.system(size: 13, weight: .semibold)).foregroundStyle(AgentStyle.streakColor)
                            Text(streak.formatted()).font(.system(size: 20, weight: .bold)).monospacedDigit()
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(L("ai.stat.streak"))
                        .accessibilityValue(AgentStyle.dayCount(streak, locale: locale))
                    } footer: {
                        Text(L("ai.history.longest") + " · " + AgentStyle.dayCount(digest.longest(log, now: now), locale: locale))
                            .font(.system(size: 10.5, weight: .medium)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .frame(width: 112)
                    tile(L("ai.history.last30")) {
                        HStack(alignment: .top, spacing: 14) {
                            stat(month.turns.formatted(), L("ai.stat.turns"))
                            stat(AgentStyle.activeTime(minutes: month.minutes, locale: locale), L("ai.stat.active"))
                        }
                    } footer: { costLine(month) }
                    providers.frame(width: 170)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// Each tool's active minutes over 30 days as a bar.
    private var providers: some View {
        let list = AgentActivityDigest.shared.providers(log, now: now)
        let top = max(1, list.map(\.1.minutes).max() ?? 1)
        return VStack(alignment: .leading, spacing: 6) {
            ForEach(list.prefix(4), id: \.0) { provider, totals in
                HStack(spacing: 6) {
                    AgentMark(provider: provider, size: 11)
                    GeometryReader { proxy in
                        Capsule().fill(AgentStyle.brand(provider).opacity(provider == .codex || provider == .cursor ? 0.55 : 0.85))
                            .frame(width: max(4, proxy.size.width * Double(totals.minutes) / Double(top)))
                    }
                    .frame(height: 5)
                    Text(AgentStyle.activeTime(minutes: totals.minutes, locale: locale))
                        .font(.system(size: 10, weight: .semibold)).monospacedDigit().foregroundStyle(.secondary)
                        .lineLimit(1).fixedSize()
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(AgentStyle.name(provider))
                .accessibilityValue(AgentStyle.activeTime(minutes: totals.minutes, locale: locale))
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(NotchCardBackground(radius: 14))
    }

    @ViewBuilder private func costLine(_ totals: AgentDayTotals) -> some View {
        let parts = [isPrivate ? nil : totals.costUSD.flatMap { $0 > 0 ? AgentStyle.cost($0, locale: locale) : nil },
                     totals.tokens.flatMap { $0 > 0 ? AgentStyle.compactCount($0, locale: locale) + " " + L("ai.stat.tokens") : nil }]
            .compactMap { $0 }
        if !parts.isEmpty {
            Text(parts.joined(separator: " · ")).font(.system(size: 10.5, weight: .medium)).monospacedDigit()
                .foregroundStyle(.secondary).lineLimit(1)
        }
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value).font(.system(size: 15, weight: .semibold)).monospacedDigit()
            Text(label).font(.system(size: 10.5)).foregroundStyle(.secondary)
        }
        .lineLimit(1).fixedSize()
        .accessibilityElement(children: .combine)
    }

    private func tile<Content: View, Footer: View>(_ title: String, @ViewBuilder content: () -> Content,
                                                   @ViewBuilder footer: () -> Footer) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.secondary).lineLimit(1)
            content()
            Spacer(minLength: 0)
            footer()
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(NotchCardBackground(radius: 14))
        .accessibilityElement(children: .contain)
    }
}

/// The year grid drawn in one Canvas (no per-day views), month initials above, today ringed.
struct AgentHeatmapCard: View {
    var map: AgentHeatmap
    var locale: Locale
    private let cell: CGFloat = 8.5
    private let gap: CGFloat = 2

    var body: some View {
        let pitch = cell + gap
        let width = CGFloat(map.weeks.count) * pitch - gap
        let height = 7 * pitch - gap
        let activeDays = map.weeks.joined().filter { $0.value > 0 }.count
        VStack(alignment: .leading, spacing: 4) {
            ZStack(alignment: .topLeading) {
                ForEach(map.monthStarts(), id: \.column) { start in
                    Text(start.date.formatted(Date.FormatStyle(locale: locale).month(.abbreviated)))
                        .font(.system(size: 9, weight: .medium)).foregroundStyle(.secondary).fixedSize()
                        .offset(x: CGFloat(start.column) * pitch)
                }
            }
            .frame(width: width, height: 11, alignment: .topLeading)
            .clipped()
            Canvas { context, _ in
                for (column, week) in map.weeks.enumerated() {
                    for (row, day) in week.enumerated() where !day.isFuture {
                        let rect = CGRect(x: CGFloat(column) * pitch, y: CGFloat(row) * pitch, width: cell, height: cell)
                        let path = Path(roundedRect: rect, cornerRadius: 2)
                        context.fill(path, with: .color(Self.color(day.level)))
                    }
                }
                if let last = map.weeks.last, let index = last.lastIndex(where: { !$0.isFuture }) {
                    let rect = CGRect(x: CGFloat(map.weeks.count - 1) * pitch - 1, y: CGFloat(index) * pitch - 1, width: cell + 2, height: cell + 2)
                    context.stroke(Path(roundedRect: rect, cornerRadius: 2.5), with: .color(.white.opacity(0.85)), lineWidth: 1)
                }
            }
            .frame(width: width, height: height)
            HStack(spacing: 3) {
                Spacer(minLength: 0)
                Text(L("ai.history.less"))
                ForEach(0..<5) { level in
                    RoundedRectangle(cornerRadius: 2).fill(Self.color(level)).frame(width: cell, height: cell)
                }
                Text(L("ai.history.more"))
            }
            .font(.system(size: 9, weight: .medium)).foregroundStyle(.secondary)
            .frame(width: width)
            .accessibilityHidden(true)
        }
        .padding(.horizontal, 14).padding(.top, 8).padding(.bottom, 6)
        .frame(maxWidth: .infinity)
        .background(NotchCardBackground(radius: 16))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("ai.tab.history"))
        .accessibilityValue(AgentStyle.dayCount(activeDays, locale: locale))
    }

    static func color(_ level: Int) -> Color {
        switch level {
        case 0: Color.white.opacity(0.07)
        case 1: AgentStyle.heatColor.opacity(0.32)
        case 2: AgentStyle.heatColor.opacity(0.55)
        case 3: AgentStyle.heatColor.opacity(0.78)
        default: AgentStyle.heatColor
        }
    }
}

// MARK: - Servers

/// Listening local servers with a quick HTTP check; off until turned on, scanned only while shown.
struct AgentServersView: View {
    var monitor: DevServerMonitor
    var isPrivate: Bool
    @Environment(\.notchControls) private var controls

    var body: some View {
        Group {
            if !monitor.enabled {
                HStack(spacing: 12) {
                    Image(systemName: "server.rack").font(.system(size: 18, weight: .semibold)).foregroundStyle(.secondary)
                        .frame(width: 34, height: 34).background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .accessibilityHidden(true)
                    Text(L("ai.servers.title")).font(.system(size: 13, weight: .semibold))
                    Spacer(minLength: 8)
                    pill(L("ai.servers.enable"), symbol: "dot.radiowaves.left.and.right", prominent: true) { monitor.setEnabled(true) }
                }
                .notchCard(padding: 14)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Text(L("ai.servers.title")).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                        if !monitor.servers.isEmpty {
                            Text(monitor.servers.count.formatted()).font(.system(size: 11, weight: .semibold)).monospacedDigit()
                                .padding(.horizontal, 6).frame(height: 16).background(Color.white.opacity(0.1), in: Capsule())
                        }
                        Spacer(minLength: 4)
                        iconButton("arrow.clockwise", L("ai.servers.refresh")) { monitor.refresh() }
                        iconButton("power", L("ai.servers.off")) { monitor.setEnabled(false) }
                    }
                    if monitor.servers.isEmpty {
                        HStack(spacing: 8) {
                            Image(systemName: monitor.scanned ? "moon.zzz" : "magnifyingglass").foregroundStyle(.secondary)
                            Text(L(monitor.scanned ? "ai.servers.none" : "ai.servers.scanning")).foregroundStyle(.secondary)
                        }
                        .font(.system(size: 12, weight: .medium))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(NotchCardBackground(radius: 12))
                    } else {
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                            ForEach(monitor.servers.prefix(8)) { server in
                                AgentServerRow(server: server, probe: monitor.probes[server.port], isPrivate: isPrivate) {
                                    if !controls.previewOnly { monitor.open(server) }
                                }
                            }
                        }
                    }
                }
            }
        }
        // Previews (Settings, gallery) never start or stop the live scan.
        .onAppear { if !controls.previewOnly { monitor.setVisible(true) } }
        .onDisappear { if !controls.previewOnly { monitor.setVisible(false) } }
    }

    private func pill(_ title: String, symbol: String, prominent: Bool, action: @escaping () -> Void) -> some View {
        Button { if !controls.previewOnly { action() } } label: {
            HStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 10, weight: .bold))
                Text(title)
            }
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(prominent ? Color.black.opacity(0.85) : Color.white.opacity(0.9))
            .padding(.horizontal, 12).frame(height: 26)
            .background(prominent ? Color.white.opacity(0.92) : Color.white.opacity(0.1), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    private func iconButton(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button { if !controls.previewOnly { action() } } label: {
            Image(systemName: symbol).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(Color.white.opacity(0.75))
                .frame(width: 22, height: 22).background(Color.white.opacity(0.08), in: Circle()).contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }
}

/// ":5173  Vite · node   12 ms  200  ↗".
struct AgentServerRow: View {
    var server: DevServer
    var probe: DevServerProbe?
    var isPrivate: Bool
    var open: () -> Void

    var body: some View {
        let health = server.speaksHTTP ? probe?.health : nil
        HStack(spacing: 8) {
            Circle().fill(color(health)).frame(width: 7, height: 7)
            Text(":" + String(server.port)).font(.system(size: 12.5, weight: .semibold, design: .monospaced)).lineLimit(1).fixedSize()
            Text(detail).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
            if !server.loopbackOnly {
                Image(systemName: "network").font(.system(size: 9.5, weight: .semibold)).foregroundStyle(NotchLive.awaitingYellow)
                    .help(L("ai.servers.lan")).accessibilityLabel(L("ai.servers.lan"))
            }
            Spacer(minLength: 4)
            if let probe, server.speaksHTTP {
                if let latency = probe.latency, probe.status != nil {
                    Text(Self.latency(latency)).font(.system(size: 10.5, weight: .medium)).monospacedDigit().foregroundStyle(.secondary)
                        .lineLimit(1).fixedSize()
                }
                Text(probe.status.map(String.init) ?? L("ai.servers.noResponse"))
                    .font(.system(size: 10.5, weight: .bold)).monospacedDigit().foregroundStyle(color(probe.health))
                    .lineLimit(1).fixedSize()
            }
            if server.speaksHTTP {
                Button(action: open) {
                    Image(systemName: "arrow.up.forward.square").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.white.opacity(0.8))
                        .frame(width: 20, height: 20).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("ai.servers.open") + " :" + String(server.port))
            }
        }
        .padding(.horizontal, 10).frame(height: 34)
        .background(NotchCardBackground(radius: 11))
        .accessibilityElement(children: .combine)
    }

    private var detail: String {
        [server.kind, server.kind == nil || !isPrivate ? server.process : nil].compactMap { $0 }
            .reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }.joined(separator: " · ")
    }

    private func color(_ health: DevServerProbe.Health?) -> Color {
        switch health {
        case .ok, .redirect: AgentStyle.color(.completed)
        case .clientError: NotchLive.awaitingYellow
        case .serverError, .noResponse: AgentStyle.color(.failed)
        case nil: Color.white.opacity(0.4)
        }
    }

    static func latency(_ seconds: TimeInterval) -> String {
        seconds < 1 ? "\(Int((seconds * 1000).rounded())) ms" : String(format: "%.1f s", seconds)
    }
}

/// A session opens its conversation (or brings its terminal or editor forward) on click; the accessibility action does the same.
private struct AgentJumpOnTap: ViewModifier {
    var session: AgentSnapshot
    @Environment(\.notchControls) private var controls

    func body(content: Content) -> some View {
        if let name = AgentAppLauncher.name(for: session.app) {
            content
                .contentShape(Rectangle())
                .onTapGesture { if !controls.previewOnly { AgentAppLauncher.open(session) } }
                .accessibilityAction(named: String(format: L("ai.jump"), name)) { if !controls.previewOnly { AgentAppLauncher.open(session) } }
                .help(String(format: L("ai.jump"), name))
        } else {
            content
        }
    }
}

extension View {
    func agentJumpOnTap(_ session: AgentSnapshot) -> some View { modifier(AgentJumpOnTap(session: session)) }
}

/// Under a tool's usage card: today's turns, steps, active time and (Claude) cost and tokens from Nova's own count.
struct AgentTodayLine: View {
    var totals: AgentDayTotals
    var locale: Locale
    var isPrivate: Bool
    /// Shown even on a day without work (Claude's card without limits carries it).
    var showsIdle = false

    var body: some View {
        if totals.isActive || showsIdle {
            let cost = isPrivate ? nil : totals.costUSD.flatMap { $0 > 0 ? AgentStyle.cost($0, locale: locale) : nil }
            let tokens = totals.tokens.flatMap { $0 > 0 ? AgentStyle.compactCount($0, locale: locale) : nil }
            // Narrow cards move cost and tokens to a second line instead of dropping them.
            ViewThatFits(in: .horizontal) {
                line(cost: cost, tokens: tokens)
                VStack(alignment: .leading, spacing: 5) {
                    line(cost: nil, tokens: nil)
                    if cost != nil || tokens != nil { extra(cost: cost, tokens: tokens) }
                }
            }
            .padding(.top, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .top) { Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(L("ai.today"))
            .accessibilityValue([L("ai.unit.turns") + " " + totals.turns.formatted(), L("ai.unit.steps") + " " + totals.steps.formatted(),
                                 AgentStyle.activeTime(minutes: totals.minutes, locale: locale), cost,
                                 tokens.map { $0 + " " + L("ai.stat.tokens") }].compactMap { $0 }.joined(separator: ", "))
        }
    }

    private func line(cost: String?, tokens: String?) -> some View {
        HStack(spacing: 9) {
            Text(L("ai.today")).foregroundStyle(.secondary)
            item("text.bubble.fill", totals.turns.formatted())
            item("hammer.fill", totals.steps.formatted())
            item("clock.fill", AgentStyle.activeTime(minutes: totals.minutes, locale: locale))
            if let cost { item("dollarsign.circle.fill", cost) }
            if let tokens { item("number", tokens) }
        }
        .font(.system(size: 11, weight: .semibold)).monospacedDigit().lineLimit(1)
        .fixedSize()
    }

    private func extra(cost: String?, tokens: String?) -> some View {
        HStack(spacing: 9) {
            if let cost { item("dollarsign.circle.fill", cost) }
            if let tokens { item("number", tokens + " " + L("ai.stat.tokens")) }
        }
        .font(.system(size: 11, weight: .semibold)).monospacedDigit().lineLimit(1)
        .fixedSize()
    }

    private func item(_ symbol: String, _ value: String) -> some View {
        HStack(spacing: 3) {
            Image(systemName: symbol).font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
            Text(value)
        }
    }
}
