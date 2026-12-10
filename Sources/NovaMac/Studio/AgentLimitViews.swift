import SwiftUI
import AppKit

// MARK: - Wording and color

extension AgentStyle {
    /// Catalog text, with an English fallback until the key is in the catalog.
    static func text(_ key: String, _ english: String) -> String {
        let value = L(key)
        return value == key ? english : value
    }
    /// Green while half or more is left, amber below half, red below a fifth.
    static func remainingColor(_ left: Double) -> Color {
        if left < 20 { return color(.failed) }
        if left < 50 { return color(.awaitingApproval) }
        return color(.completed)
    }
    /// "2 sa. 14 dk. sonra", "3 gün 2 sa. sonra"; under a minute reads as one minute.
    static func countdown(to date: Date, now: Date, locale: Locale) -> String {
        let seconds = max(60, date.timeIntervalSince(now))
        let units: Set<Duration.UnitsFormatStyle.Unit> = seconds >= 86400 ? [.days, .hours] : [.hours, .minutes]
        let style = Duration.UnitsFormatStyle(allowedUnits: units, width: .condensedAbbreviated, maximumUnitCount: 2)
        let amount = Duration.seconds(Int(seconds.rounded())).formatted(style.locale(locale))
        return String(format: text("ai.limit.resetIn", "in %@"), amount)
    }
    /// "5 sa", "7 g": a window labelled by its length.
    static func windowShort(_ minutes: Int?) -> String {
        switch PlanWindowLength(minutes: minutes) {
        case .hours(let hours): String(format: text("ai.window.hoursShort", "%dh"), hours)
        case .days(let days): String(format: text("ai.window.daysShort", "%dd"), days)
        case .minutes(let value): "\(value) " + L("unit.minutes")
        case .unknown: L("ai.limit")
        }
    }
    /// "5 saat", "7 gün": the spoken window name.
    static func windowSpoken(_ minutes: Int?) -> String {
        switch PlanWindowLength(minutes: minutes) {
        case .hours(let hours): String(format: L("ai.hours"), hours)
        case .days(let days): String(format: L("ai.days"), days)
        case .minutes(let value): "\(value) " + L("unit.minutes")
        case .unknown: L("ai.limit")
        }
    }
    static var renewedText: String { text("ai.limit.renewed", "Renewed") }
    static var leftWord: String { text("ai.limit.leftWord", "left") }
}

// MARK: - Model

/// Plan limits per tool: Claude from its status line, Codex from its app server. A window whose reset passed reads
/// fully available ("renewed"); readings older than 15 min are stale and older than an hour are gone.
struct AgentLimitGroup: Identifiable {
    struct Row: Identifiable {
        /// Position in the group: two windows without a length share `short`, so the id also carries the order.
        var order = 0
        var id: String { "\(name ?? "")|\(short)|\(order)" }
        /// "5 sa"
        var short: String
        /// "5 saat"
        var spoken: String
        var used: Double
        var resetsAt: Date?
        /// The reset time passed: everything is available again.
        var renewed: Bool
        /// A named model quota ("Spark"), shown before the window.
        var name: String? = nil
        var left: Double { max(0, min(100, 100 - used)) }
    }
    struct Chip: Identifiable {
        var id: String { symbol }
        var symbol: String
        var text: String
        var label: String
    }
    var provider: AgentProviderKind
    var plan: String? = nil
    var rows: [Row]
    var chips: [Chip] = []
    var readAt: Date?
    var stale = false
    /// Claude without a limit reading: today's activity, where limits come from, and the status line's state.
    var activityOnly = false
    /// Claude's status line runs Nova's observer.
    var statusLineInstalled = false
    /// The status line (Claude's only limit source) is not Nova's.
    var hint: Bool { activityOnly && !statusLineInstalled }
    /// The provider says a limit is reached.
    var reached = false
    var id: String { provider.rawValue }
    var hasData: Bool { !rows.isEmpty || !chips.isEmpty }
    /// The plan windows (not named model quotas).
    var planRows: [Row] { rows.filter { $0.name == nil } }

    @MainActor static func all(_ store: AppStore) -> [AgentLimitGroup] {
        let now = store.now
        var groups: [AgentLimitGroup] = []
        let claudeUsage = store.agents.planUsage[.claude]?.planWindows(at: now)
        let claudeFreshness = claudeUsage.flatMap { PlanLimitReading.freshness(readAt: $0.updatedAt, now: now) }
        let claudeCard = ClaudeUsageCard.decide(hasLimits: claudeFreshness != nil,
                                                hasSessions: store.agents.snapshots.contains { $0.provider == .claude },
                                                hasActivity: store.agents.activity.hasActivity(.claude),
                                                statusLineMissing: store.agents.claudeStatusLineMissing)
        if claudeCard == .limits, let usage = claudeUsage, let freshness = claudeFreshness {
            var rows: [Row] = []
            if let five = usage.fiveHourUsedPercent {
                rows.append(row(minutes: 300, used: five, resetsAt: usage.fiveHourResetsAt, now: now))
            }
            if let seven = usage.sevenDayUsedPercent {
                rows.append(row(minutes: 10080, used: seven, resetsAt: usage.sevenDayResetsAt, now: now))
            }
            groups.append(.init(provider: .claude, rows: indexed(rows), readAt: usage.updatedAt, stale: freshness == .stale))
        } else if claudeCard == .activity {
            groups.append(.init(provider: .claude, rows: [], activityOnly: true, statusLineInstalled: store.agents.claudeStatusLineInstalled))
        }
        if let limits = store.codexLimits.shown(at: now), let freshness = PlanLimitReading.freshness(readAt: limits.readAt, now: now) {
            var rows = limits.windows.compactMap { window -> Row? in
                guard let used = PlanLimitReading.usedPercent(window.usedPercent, resetsAt: window.resetsAt, now: now) else { return nil }
                return row(minutes: window.windowMinutes, used: used, resetsAt: window.resetsAt, now: now)
            }
            for bucket in limits.extraBuckets.prefix(2) {
                for window in bucket.windows {
                    guard let used = PlanLimitReading.usedPercent(window.usedPercent, resetsAt: window.resetsAt, now: now) else { continue }
                    var extra = row(minutes: window.windowMinutes, used: used, resetsAt: window.resetsAt, now: now)
                    extra.name = bucket.name ?? bucket.id
                    rows.append(extra)
                }
            }
            var chips: [Chip] = []
            if limits.unlimitedCredits {
                chips.append(.init(symbol: "infinity", text: L("ai.creditsUnlimited"), label: L("ai.creditsUnlimited")))
            } else if let balance = limits.creditBalance {
                let amount = AgentStyle.compactCount(Int(balance.rounded(.down)), locale: store.locale)
                chips.append(.init(symbol: "circle.hexagongrid.fill", text: String(format: AgentStyle.text("ai.credits.amount", "%@ credits"), amount),
                                   label: L("ai.credits") + " " + balance.formatted(.number.precision(.fractionLength(0)).locale(store.locale))))
            }
            if limits.resetCreditsAvailable > 0 {
                let text = String(format: L("ai.resetCredits"), limits.resetCreditsAvailable)
                chips.append(.init(symbol: "arrow.counterclockwise", text: "\(limits.resetCreditsAvailable)", label: text))
            }
            if !rows.isEmpty || !chips.isEmpty {
                groups.append(.init(provider: .codex, plan: limits.planName, rows: indexed(rows), chips: chips, readAt: limits.readAt,
                                    stale: freshness == .stale || store.codexLimits.lastReadFailed,
                                    reached: limits.limitReachedShown(at: now)))
            }
        }
        return groups
    }

    private static func indexed(_ rows: [Row]) -> [Row] {
        rows.enumerated().map { index, row in var row = row; row.order = index; return row }
    }

    @MainActor private static func row(minutes: Int?, used: Double, resetsAt: Date?, now: Date) -> Row {
        let renewed = PlanLimitReading.didReset(resetsAt, now: now)
        return Row(short: AgentStyle.windowShort(minutes), spoken: AgentStyle.windowSpoken(minutes), used: used,
                   resetsAt: renewed ? nil : resetsAt, renewed: renewed)
    }

    @MainActor static var noneText: String { AgentStyle.text("ai.limits.none", "No limit info") }
    @MainActor static var statusLineHint: String { AgentStyle.text("ai.limits.statusLineHint", "Claude status line not connected") }
    /// Where Claude's limits come from.
    @MainActor static var terminalOnlyText: String { AgentStyle.text("ai.limits.terminalOnly", "Limits: Claude Code in terminal") }
    /// "Updated 12 min ago".
    @MainActor static func updatedText(_ date: Date, now: Date, locale: Locale) -> String {
        String(format: AgentStyle.text("ai.limits.updated", "Updated %@"), AgentStyle.relative(date, now: now, locale: locale))
    }
    /// "%59 kaldı, 2 sa. 14 dk. sonra" or "%100 kaldı, Yenilendi": the row's spoken value.
    @MainActor static func spokenValue(_ row: Row, now: Date, locale: Locale) -> String {
        let percent = (row.left / 100).formatted(.percent.precision(.fractionLength(0)).locale(locale))
        let when = row.renewed ? AgentStyle.renewedText : row.resetsAt.map { AgentStyle.countdown(to: $0, now: now, locale: locale) }
        return [String(format: L("ai.left"), percent), when].compactMap { $0 }.joined(separator: ", ")
    }
}

// MARK: - Notch card

/// One tool's plan usage: mark, name and plan, a ring per window with what is left and when it resets,
/// credits, and today's activity. A stale reading is dimmed and shows its age.
struct AgentUsageCard: View {
    var group: AgentLimitGroup
    var today: AgentDayTotals
    var now: Date
    var locale: Locale
    var isPrivate: Bool
    /// Installs Claude's status line after confirmation; nil in previews.
    var installStatusLine: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            header
            if group.activityOnly {
                VStack(alignment: .leading, spacing: 8) {
                    AgentTerminalOnlyLabel()
                    if !group.statusLineInstalled { AgentStatusLineBadge(installed: false, install: installStatusLine) }
                }
            } else if group.hasData {
                if !group.planRows.isEmpty {
                    VStack(alignment: .leading, spacing: 9) {
                        ForEach(group.planRows) { row in
                            AgentLimitBar(row: row, now: now, locale: locale, stale: group.stale)
                        }
                    }
                    .opacity(group.stale ? 0.55 : 1)
                }
                let extras = group.rows.filter { $0.name != nil }
                if !extras.isEmpty || !group.chips.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(extras) { row in AgentLimitBadge(row: row, now: now, locale: locale, stale: group.stale) }
                        ForEach(group.chips) { AgentLimitChipLabel(chip: $0) }
                    }
                    .opacity(group.stale ? 0.55 : 1)
                }
            } else {
                HStack(spacing: 6) {
                    Image(systemName: group.hint ? "info.circle" : "gauge.with.dots.needle.33percent")
                        .font(.system(size: 11, weight: .semibold))
                    Text(group.hint ? AgentLimitGroup.statusLineHint : AgentLimitGroup.noneText).lineLimit(1)
                }
                .font(.system(size: 11.5, weight: .medium)).foregroundStyle(.secondary)
                .accessibilityElement(children: .combine)
            }
            Spacer(minLength: 0)
            AgentTodayLine(totals: today, locale: locale, isPrivate: isPrivate, showsIdle: group.activityOnly)
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            AgentMarkTile(provider: group.provider, side: 24)
            Text(AgentStyle.name(group.provider)).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                .fixedSize().layoutPriority(2)
            if let plan = group.plan {
                Text(plan).font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary)
                    .padding(.horizontal, 6).frame(height: 17)
                    .background(Color.white.opacity(0.1), in: Capsule())
                    .fixedSize()
            }
            Spacer(minLength: 4)
            if group.reached {
                Image(systemName: "exclamationmark.octagon.fill").font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(AgentStyle.color(.failed))
                    .help(AgentStyle.text("ai.limit.reached", "Limit reached"))
                    .accessibilityLabel(AgentStyle.text("ai.limit.reached", "Limit reached"))
            }
            if group.stale, let readAt = group.readAt {
                ViewThatFits(in: .horizontal) {
                    AgentLimitAge(readAt: readAt, now: now, locale: locale, stale: true)
                    AgentLimitAge(readAt: readAt, now: now, locale: locale, stale: true, compact: true)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// A window as a bar of what is left: the window and the amount above it, the reset under it.
struct AgentLimitBar: View {
    var row: AgentLimitGroup.Row
    var now: Date
    var locale: Locale
    var stale: Bool

    var body: some View {
        let color = AgentStyle.remainingColor(row.left)
        let percent = (row.left / 100).formatted(.percent.precision(.fractionLength(0)).locale(locale))
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(row.short).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Text(percent).font(.system(size: 17, weight: .bold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(row.left < 20 ? color : Color.primary)
                Text(AgentStyle.leftWord).font(.system(size: 10.5, weight: .medium)).foregroundStyle(.secondary)
            }
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.1))
                    Capsule().fill(color)
                        .frame(width: row.left <= 0 ? 0 : max(6, proxy.size.width * row.left / 100))
                }
            }
            .frame(height: 6)
            Group {
                if row.renewed {
                    Label(AgentStyle.renewedText, systemImage: "arrow.clockwise")
                        .foregroundStyle(AgentStyle.color(.completed))
                } else if let resetsAt = row.resetsAt {
                    Label(AgentStyle.countdown(to: resetsAt, now: now, locale: locale), systemImage: "arrow.clockwise")
                        .foregroundStyle(.secondary)
                }
            }
            .font(.system(size: 10.5, weight: .medium)).monospacedDigit()
            .labelStyle(AgentCompactLabelStyle())
        }
        .lineLimit(1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.spoken)
        .accessibilityValue(AgentLimitGroup.spokenValue(row, now: now, locale: locale))
    }
}

struct AgentCompactLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) { configuration.icon.font(.system(size: 9, weight: .bold)); configuration.title }
    }
}

/// A named model quota as a small capsule: name, window and what is left.
struct AgentLimitBadge: View {
    var row: AgentLimitGroup.Row
    var now: Date
    var locale: Locale
    var stale: Bool

    var body: some View {
        let percent = (row.left / 100).formatted(.percent.precision(.fractionLength(0)).locale(locale))
        HStack(spacing: 4) {
            Circle().fill(AgentStyle.remainingColor(row.left)).frame(width: 6, height: 6)
            Text([row.name, row.short].compactMap { $0 }.joined(separator: " · ") + " " + percent)
        }
        .font(.system(size: 10.5, weight: .semibold)).monospacedDigit().lineLimit(1)
        .padding(.horizontal, 7).frame(height: 20)
        .background(Color.white.opacity(0.08), in: Capsule())
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([row.name, row.spoken].compactMap { $0 }.joined(separator: " "))
        .accessibilityValue(AgentLimitGroup.spokenValue(row, now: now, locale: locale))
    }
}

/// Credits or reset rights as a small capsule.
struct AgentLimitChipLabel: View {
    var chip: AgentLimitGroup.Chip
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: chip.symbol).font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
            Text(chip.text).lineLimit(1)
        }
        .font(.system(size: 10.5, weight: .semibold)).monospacedDigit()
        .padding(.horizontal, 7).frame(height: 20)
        .background(Color.primary.opacity(0.08), in: Capsule())
        .fixedSize()
        .help(chip.label)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(chip.label)
    }
}

// MARK: - Widget line

/// One plan-limit window in a line: a ring of what is left, the amount, the window and its reset. A stale reading is dimmed.
struct AgentLimitChip: View {
    var row: AgentLimitGroup.Row
    var now: Date
    var locale: Locale
    var compact = false
    var stale = false
    /// Spoken with the value: how old the reading is.
    var age: String? = nil

    var body: some View {
        let left = row.left
        let color = AgentStyle.remainingColor(left)
        let percent = (left / 100).formatted(.percent.precision(.fractionLength(0)).locale(locale))
        let when: String? = row.renewed ? AgentStyle.renewedText
            : row.resetsAt.map { AgentStyle.countdown(to: $0, now: now, locale: locale) }
        HStack(spacing: compact ? 5 : 7) {
            NovaRing(progress: left / 100, color: color, lineWidth: 3.5)
                .frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 0) {
                Text(compact ? percent : percent + " " + AgentStyle.leftWord)
                    .font(.system(size: 12, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(left < 20 ? color : .primary)
                Text(compact ? row.short : [row.short, when].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 10)).monospacedDigit()
                    .foregroundStyle(row.renewed && !compact ? AgentStyle.color(.completed) : .secondary)
            }
            .lineLimit(1)
        }
        .opacity(stale ? 0.55 : 1)
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([row.name, row.spoken].compactMap { $0 }.joined(separator: " "))
        .accessibilityValue([AgentLimitGroup.spokenValue(row, now: now, locale: locale), age].compactMap { $0 }.joined(separator: ", "))
    }
}

/// A tool's limits on one line: mark, then a chip per window; a stale reading adds its age.
struct AgentLimitLine: View {
    var group: AgentLimitGroup
    var now: Date
    var locale: Locale
    var compact = false
    /// Claude without a reading: today's activity instead of chips.
    var today = AgentDayTotals()
    var isPrivate = false
    var installStatusLine: (() -> Void)? = nil
    var body: some View {
        if group.activityOnly {
            AgentActivityLimitLine(provider: group.provider, today: today, locale: locale, compact: compact, isPrivate: isPrivate,
                                   statusLineInstalled: group.statusLineInstalled, install: installStatusLine)
        } else if !group.hasData {
            AgentLimitsNone(provider: group.provider, hint: group.hint)
        } else {
            let age = group.readAt.map { AgentLimitGroup.updatedText($0, now: now, locale: locale) }
            HStack(spacing: compact ? 8 : 12) {
                AgentMark(provider: group.provider, size: 15)
                ForEach(compact ? group.planRows : group.rows) { row in
                    AgentLimitChip(row: row, now: now, locale: locale, compact: compact, stale: group.stale, age: age)
                }
                if !compact, let chip = group.chips.first {
                    AgentLimitChipLabel(chip: chip).opacity(group.stale ? 0.55 : 1)
                }
                if group.stale, let readAt = group.readAt {
                    AgentLimitAge(readAt: readAt, now: now, locale: locale, stale: true, compact: compact)
                }
            }
            .accessibilityElement(children: .contain)
        }
    }
}

// MARK: - Shared bits

/// When a tool's limits were read: a clock, and the age unless compact.
struct AgentLimitAge: View {
    var readAt: Date
    var now: Date
    var locale: Locale
    var stale: Bool
    /// "Updated 12 min ago" instead of the bare age.
    var labelled = false
    var compact = false

    var body: some View {
        let updated = AgentLimitGroup.updatedText(readAt, now: now, locale: locale)
        HStack(spacing: 3) {
            Image(systemName: "clock").font(.system(size: 9, weight: .semibold))
            if !compact { Text(labelled ? updated : AgentStyle.relative(readAt, now: now, locale: locale)).lineLimit(1) }
        }
        .font(.system(size: 10, weight: .medium)).monospacedDigit()
        .foregroundStyle(stale ? AgentStyle.color(.awaitingApproval) : .secondary)
        .fixedSize()
        .help(updated)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(updated)
    }
}

/// "No limit info", with a hint when Claude's status line (its limit source) is not connected.
struct AgentLimitsNone: View {
    var provider: AgentProviderKind?
    var hint: Bool

    var body: some View {
        HStack(spacing: 6) {
            if let provider { AgentMark(provider: provider, size: 15).accessibilityHidden(true) }
            else { Image(systemName: "gauge.with.dots.needle.33percent").font(.system(size: 11, weight: .semibold)) }
            Text(AgentLimitGroup.noneText).lineLimit(1)
            if hint { AgentStatusLineHint() }
        }
        .font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

/// Info mark whose tooltip says Claude's status line is not Nova's.
struct AgentStatusLineHint: View {
    var body: some View {
        Image(systemName: "info.circle").font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.secondary)
            .help(AgentLimitGroup.statusLineHint)
            .accessibilityLabel(AgentLimitGroup.statusLineHint)
    }
}

/// Terminal mark and "Limits: Claude Code in terminal"; compact keeps the mark with the text as its tooltip.
/// "No limit info": Claude reports limits only to the terminal's status line, so desktop sessions bring none.
struct AgentTerminalOnlyLabel: View {
    var compact = false
    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "gauge.with.dots.needle.0percent").font(.system(size: 10, weight: .semibold))
            if !compact { Text(AgentLimitGroup.noneText).lineLimit(1) }
        }
        .font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
        .fixedSize()
        .help(AgentLimitGroup.terminalOnlyText)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(AgentLimitGroup.noneText)
        .accessibilityValue(AgentLimitGroup.terminalOnlyText)
    }
}

/// "Status line: Installed", or "Status line" with an Install button that runs the hook installer after confirmation.
struct AgentStatusLineBadge: View {
    var installed: Bool
    var install: (() -> Void)?
    var compact = false

    var body: some View {
        let name = AgentStyle.text("ai.statusLine", "Status line")
        let installedText = AgentStyle.text("ai.statusLine.installed", "Installed")
        HStack(spacing: 5) {
            if !compact { Text(name).foregroundStyle(.secondary).accessibilityHidden(true) }
            if installed {
                HStack(spacing: 3) {
                    Image(systemName: "checkmark").font(.system(size: 8.5, weight: .bold))
                    if !compact { Text(installedText) }
                }
                .foregroundStyle(AgentStyle.color(.completed))
                .padding(.horizontal, compact ? 5 : 7).frame(height: 19)
                .background(AgentStyle.color(.completed).opacity(0.15), in: Capsule())
                .help(name + " · " + installedText)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(name)
                .accessibilityValue(installedText)
            } else {
                Button { install?() } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.down.circle.fill").font(.system(size: 9, weight: .bold))
                        if !compact { Text(L("ai.install")) }
                    }
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, compact ? 5 : 8).frame(height: 19)
                    .background(Color.accentColor, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help(name + " · " + L("ai.install"))
                .accessibilityLabel(name + ", " + L("ai.install"))
            }
        }
        .font(.system(size: 10.5, weight: .semibold)).lineLimit(1)
        .fixedSize()
    }
}

/// Claude in the widget's limit line without a reading: mark, today's turns, time and cost, the limit source, the status line.
struct AgentActivityLimitLine: View {
    var provider: AgentProviderKind
    var today: AgentDayTotals
    var locale: Locale
    var compact: Bool
    var isPrivate: Bool
    var statusLineInstalled: Bool
    var install: (() -> Void)?

    var body: some View {
        let cost = isPrivate ? nil : today.costUSD.flatMap { $0 > 0 ? AgentStyle.cost($0, locale: locale) : nil }
        HStack(spacing: compact ? 7 : 10) {
            AgentMark(provider: provider, size: 15)
            if today.isActive {
                HStack(spacing: 7) {
                    item("text.bubble.fill", today.turns.formatted())
                    if !compact { item("hammer.fill", today.steps.formatted()) }
                    item("clock.fill", AgentStyle.activeTime(minutes: today.minutes, locale: locale))
                    if !compact, let cost { item("dollarsign.circle.fill", cost) }
                }
                .font(.system(size: 11, weight: .semibold)).monospacedDigit().lineLimit(1)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(L("ai.today"))
                .accessibilityValue([L("ai.unit.turns") + " " + today.turns.formatted(), L("ai.unit.steps") + " " + today.steps.formatted(),
                                     AgentStyle.activeTime(minutes: today.minutes, locale: locale), cost].compactMap { $0 }.joined(separator: ", "))
            }
            if !compact { AgentTerminalOnlyLabel(compact: today.isActive) }
            // Installed but silent (desktop sessions) needs no badge; only the install action earns one.
            if !statusLineInstalled { AgentStatusLineBadge(installed: false, install: install, compact: compact) }
        }
        .fixedSize()
        .accessibilityElement(children: .contain)
    }

    private func item(_ symbol: String, _ value: String) -> some View {
        HStack(spacing: 3) {
            Image(systemName: symbol).font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
            Text(value)
        }
    }
}

/// The Install button: asks first, like the settings page, then runs the existing installer and rereads.
@MainActor enum AgentStatusLineSetup {
    /// `collapse`: closes the notch panel first (it sits above alert level), so the alert is never hidden
    /// behind it. Focus goes back to the app that was in front once the alert closes.
    static func confirmAndInstall(_ store: AppStore, collapse: (() -> Void)? = nil) {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let previous = NSWorkspace.shared.frontmostApplication.flatMap { $0.processIdentifier == ownPID ? nil : $0 }
        collapse?()
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = L("ai.installConfirm")
        alert.informativeText = L("ai.installConfirmDetail")
        alert.addButton(withTitle: L("ai.installAndConnect"))
        alert.addButton(withTitle: L("action.cancel"))
        // Above the notch panel (status bar + 8) in case it is still open on another display.
        alert.window.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 9)
        let confirmed = alert.runModal() == .alertFirstButtonReturn
        if confirmed {
            store.installAgentSetup(tool: "claude")
            store.agents.refresh()
        }
        if let previous, !previous.isTerminated {
            NSApp.yieldActivation(to: previous)
            previous.activate(from: .current, options: [])
        }
    }
}
