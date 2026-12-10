import SwiftUI

/// Shared wording, marks and colors for AI sessions on every surface.
@MainActor enum AgentStyle {
    static func color(_ state: AgentActivityState) -> Color {
        switch state {
        case .awaitingApproval, .awaitingInput: Color(red: 0.96, green: 0.62, blue: 0.1)
        case .working: Color(red: 0.4, green: 0.64, blue: 1)
        case .completed: Color(red: 0.3, green: 0.76, blue: 0.45)
        case .failed: Color(red: 1, green: 0.36, blue: 0.33)
        case .idle, .unknown, .ended: .secondary
        }
    }
    /// Asset catalog template images, used nominatively next to the product names.
    static func mark(_ provider: AgentProviderKind) -> String {
        switch provider {
        case .claude: "ClaudeMark"
        case .codex: "CodexMark"
        case .cursor: "CursorMark"
        case .antigravity: "AntigravityMark"
        }
    }
    static func provider(mark: String) -> AgentProviderKind? {
        AgentProviderKind.allCases.first { self.mark($0) == mark }
    }
    /// Claude terracotta; Antigravity blue; Codex and Cursor follow the text color (near-white on dark, near-black on light).
    static func brand(_ provider: AgentProviderKind) -> Color {
        switch provider {
        case .claude: Color(red: 0xD9 / 255, green: 0x77 / 255, blue: 0x57 / 255)
        case .antigravity: Color(red: 0.36, green: 0.52, blue: 0.98)
        case .codex, .cursor: .primary
        }
    }
    /// Colored marks sit on a stronger tint than text-colored ones.
    static func tileOpacity(_ provider: AgentProviderKind) -> Double {
        provider == .claude || provider == .antigravity ? 0.16 : 0.09
    }
    static func name(_ provider: AgentProviderKind) -> String {
        // Product names are not translated.
        switch provider {
        case .claude: "Claude Code"
        case .codex: "Codex"
        case .cursor: "Cursor"
        case .antigravity: "Antigravity"
        }
    }
    /// "Session 2": tells apart sessions whose title and project are hidden or unknown.
    static func ordinalName(_ ordinal: Int) -> String { String(format: L("ai.sessionNumber"), ordinal) }
    /// "3 sessions ready".
    static func readySummary(_ count: Int) -> String { String.localizedStringWithFormat(L("ai.sessionsReady"), count) }
    /// The project folder when the hook reports it; otherwise the tool name.
    static func title(_ session: AgentSnapshot) -> String {
        session.label == name(session.provider) ? L("ai.session") : session.label
    }
    /// Conversation title, else project, else the product name.
    static func headline(_ session: AgentSnapshot) -> String {
        session.title ?? (session.label == name(session.provider) ? name(session.provider) : session.label)
    }
    /// Project shown under a conversation title; nil when the headline already is the project.
    static func project(_ session: AgentSnapshot) -> String? {
        session.title != nil && session.label != name(session.provider) ? session.label : nil
    }
    /// Observer tool kinds (`shell`, `files`, `mcp`); a generic tool has no name worth showing.
    static func toolName(_ tool: String?) -> String? {
        switch tool {
        case "shell": "Terminal"
        case "files": L("ai.toolKind.files")
        case "mcp": "MCP"
        default: nil
        }
    }
    /// Step verbs: "Edit", "Run", …
    static func stepVerb(_ kind: AgentStep.Kind) -> String { L("ai.action." + kind.rawValue) }
    static func stepSymbol(_ kind: AgentStep.Kind) -> String {
        switch kind {
        case .edit: "pencil"
        case .read: "doc.text"
        case .run: "terminal"
        case .search: "magnifyingglass"
        case .web: "globe"
        case .mcp: "puzzlepiece.extension"
        case .agent: "person.2"
        case .tool: "wrench.and.screwdriver"
        }
    }
    /// "Edit Hero.swift"; nil when the step has no name to show.
    static func stepText(_ step: AgentStep, isPrivate: Bool) -> String? {
        guard !isPrivate, let name = step.name else { return nil }
        return stepVerb(step.kind) + " " + name
    }
    /// Done, failed, running, or left open by a turn that ended.
    static func stepStatus(_ step: AgentStep, state: AgentActivityState) -> (symbol: String, color: Color, label: String) {
        if step.failed == true { return ("xmark", color(.failed), L("ai.state.failed")) }
        if step.duration != nil { return ("checkmark", color(.completed), L("ai.notice.done")) }
        if step.isRunning(in: state) { return ("play.fill", color(.working), L("ai.state.working")) }
        return ("minus", .secondary, L("ai.state.unknown"))
    }
    /// Running clock: m:ss, or h:mm:ss past an hour.
    static func clock(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded(.down))
        let pattern: Duration.TimeFormatStyle.Pattern = total >= 3600 ? .hourMinuteSecond : .minuteSecond
        return Duration.seconds(total).formatted(.time(pattern: pattern))
    }
    static func relative(_ date: Date, now: Date, locale: Locale) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = locale
        formatter.unitsStyle = .short
        return now.timeIntervalSince(date) < 30 ? L("ai.justNow") : formatter.localizedString(for: date, relativeTo: now)
    }
    static func duration(_ seconds: TimeInterval, locale: Locale) -> String {
        let style = Duration.UnitsFormatStyle(allowedUnits: [.hours, .minutes, .seconds], width: .abbreviated, maximumUnitCount: 1)
        return Duration.seconds(Int(seconds.rounded())).formatted(style.locale(locale))
    }
    static func cost(_ value: Double, locale: Locale) -> String {
        value.formatted(.currency(code: "USD").locale(locale))
    }
    static func resetTime(_ date: Date, now: Date, locale: Locale) -> String {
        let style: Date.FormatStyle = Calendar.current.isDate(date, inSameDayAs: now)
            ? Date.FormatStyle(locale: locale).hour().minute()
            : Date.FormatStyle(locale: locale).weekday(.abbreviated).hour().minute()
        return date.formatted(style)
    }

    /// One notch notice line: what the session needs or how its turn ended.
    static func noticeDetail(_ session: AgentSnapshot, locale: Locale) -> String {
        switch session.state {
        case .awaitingApproval:
            if let tool = toolName(session.tool) { return String(format: L("ai.notice.approvalFor"), tool) }
            return L("ai.state.awaitingApproval")
        case .awaitingInput:
            return L("ai.state.awaitingInput")
        case .completed:
            guard let duration = session.turnDuration, duration >= 1 else { return L("ai.notice.done") }
            return L("ai.notice.done") + " · " + Self.duration(duration, locale: locale)
        case .failed, .working, .idle, .unknown, .ended:
            return L("ai.state." + session.state.rawValue)
        }
    }
    /// The notice line without the session or tool: what happened, safe for a private notch.
    static func privateNoticeDetail(_ session: AgentSnapshot) -> String {
        session.state == .completed ? L("ai.notice.done") : L("ai.state." + session.state.rawValue)
    }
}

/// The provider's mark, tinted with its brand color.
struct AgentMark: View {
    var provider: AgentProviderKind
    var size: CGFloat
    var body: some View {
        Image(AgentStyle.mark(provider))
            .renderingMode(.template)
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .frame(width: size, height: size)
            .foregroundStyle(AgentStyle.brand(provider))
            .accessibilityLabel(AgentStyle.name(provider))
    }
}

/// Mark on a soft brand-tinted tile.
struct AgentMarkTile: View {
    var provider: AgentProviderKind
    var side: CGFloat = 32

    var body: some View {
        AgentMark(provider: provider, size: side * 0.56)
            .frame(width: side, height: side)
            .background(AgentStyle.brand(provider).opacity(AgentStyle.tileOpacity(provider)),
                        in: RoundedRectangle(cornerRadius: side * 0.3, style: .continuous))
            .accessibilityHidden(true)
    }
}

struct AgentStatePill: View {
    var state: AgentActivityState
    /// A working turn without recent events: "Quiet · 7 min" in a dimmed working color.
    var quietSince: Date? = nil
    var now: Date = .now
    var locale: Locale = .current
    var body: some View {
        let quiet = state == .idle || state == .unknown || state == .ended
        let color = AgentStyle.color(state).opacity(quietSince == nil ? 1 : 0.6)
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 5, height: 5)
            Text(label).lineLimit(1)
        }
        .font(.system(size: 10.5, weight: .semibold))
        .foregroundStyle(quiet ? Color.secondary : color)
        .padding(.horizontal, 7).frame(height: 19)
        .background(quiet ? Color.primary.opacity(0.07) : color.opacity(0.15), in: Capsule())
        .fixedSize()
    }
    private var label: String {
        guard let quietSince else { return L("ai.state." + state.rawValue) }
        return L("ai.state.quiet") + " · " + AgentStyle.duration(now.timeIntervalSince(quietSince), locale: locale)
    }
}

/// Keeps Codex limits current while this AI surface is on screen (read on appear, then every 5 min).
struct CodexLimitsVisibility: ViewModifier {
    let provider: CodexLimitsProvider
    let active: Bool
    @State private var id = UUID()

    func body(content: Content) -> some View {
        content
            .onAppear { if active { provider.surfaceAppeared(id) } }
            .onDisappear { provider.surfaceDisappeared(id) }
            .onChange(of: active) { _, isActive in
                if isActive { provider.surfaceAppeared(id) } else { provider.surfaceDisappeared(id) }
            }
    }
}

extension View {
    @MainActor func codexLimitsVisibility(_ store: AppStore) -> some View {
        modifier(CodexLimitsVisibility(provider: store.codexLimits, active: store.document.integrations.aiEnabled))
    }
}

/// Session row: mark, title, state, then project, tool, time and cost.
struct AgentSessionRow: View {
    var session: AgentSnapshot
    var now: Date
    var locale: Locale
    var isPrivate = false
    /// Narrow widgets: a state dot replaces the pill and the time drops the cost.
    var compact = false
    /// Shown as "Session N" when the title and project are hidden or unknown.
    var ordinal: Int? = nil

    var body: some View {
        // A stale record no longer proves activity; it reads as idle, not "unknown".
        let state: AgentActivityState = session.state == .unknown ? .idle : session.state
        let quiet = session.isQuiet(at: now)
        HStack(spacing: 10) {
            AgentMarkTile(provider: session.provider, side: compact ? 28 : 32)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(headline)
                        .font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Spacer(minLength: 0)
                    if compact {
                        Circle().fill(AgentStyle.color(state).opacity(quiet ? 0.6 : 1)).frame(width: 7, height: 7)
                            .accessibilityLabel(L(quiet ? "ai.state.quiet" : "ai.state." + state.rawValue))
                    } else {
                        AgentStatePill(state: state, quietSince: quiet ? session.activityUpdatedAt : nil, now: now, locale: locale)
                    }
                }
                HStack(spacing: 8) {
                    if compact && !isPrivate {
                        // Narrow rows drop the lower-priority part instead of cutting both mid-word.
                        ViewThatFits(in: .horizontal) {
                            Text(detail).lineLimit(1)
                            Text(compactEssential).lineLimit(1)
                        }
                    } else if !detail.isEmpty {
                        Text(detail).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer(minLength: 0)
                    if !compact { Text(trailing).monospacedDigit().lineLimit(1).fixedSize() }
                }
                .font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// Private rows never show the title or project; identical names get an ordinal instead.
    private var headline: String {
        let generic = isPrivate || AgentStyle.headline(session) == AgentStyle.name(session.provider)
        guard generic else { return AgentStyle.headline(session) }
        return ordinal.map(AgentStyle.ordinalName) ?? AgentStyle.name(session.provider)
    }

    private var detail: String {
        guard !isPrivate else {
            return compact ? AgentStyle.relative(session.activityUpdatedAt, now: now, locale: locale) : AgentStyle.name(session.provider)
        }
        var parts: [String] = []
        if compact { return [AgentStyle.project(session) ?? AgentStyle.name(session.provider), AgentStyle.relative(session.activityUpdatedAt, now: now, locale: locale)].joined(separator: " · ") }
        if let project = AgentStyle.project(session) { parts.append(project) }
        if session.state == .working || session.needsUser {
            // The step in progress ("Run swift") says more than the tool family.
            if let text = session.runningStep.flatMap({ AgentStyle.stepText($0, isPrivate: false) }) { parts.append(text) }
            else if let tool = AgentStyle.toolName(session.tool) { parts.append(tool) }
        }
        if parts.isEmpty { parts.append(AgentStyle.name(session.provider)) }
        return parts.joined(separator: " · ")
    }

    /// The project when the headline is a conversation title; otherwise the activity time.
    private var compactEssential: String {
        AgentStyle.project(session) ?? AgentStyle.relative(session.activityUpdatedAt, now: now, locale: locale)
    }

    private var trailing: String {
        var parts = [AgentStyle.relative(session.activityUpdatedAt, now: now, locale: locale)]
        if !isPrivate, let cost = session.costUSD, cost > 0 { parts.append(AgentStyle.cost(cost, locale: locale)) }
        return parts.joined(separator: " · ")
    }
}

/// Ready sessions folded into one line: their tools' marks, how many, and the latest activity.
struct AgentReadySummaryRow: View {
    var sessions: [AgentSnapshot]
    var providers: [AgentProviderKind]
    var now: Date
    var locale: Locale
    var compact = false

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: -5) {
                ForEach(providers, id: \.self) { provider in
                    AgentMarkTile(provider: provider, side: compact ? 22 : 24)
                }
            }
            ViewThatFits(in: .horizontal) {
                Text(AgentStyle.readySummary(sessions.count))
                Text(L("ai.state.idle") + " · \(sessions.count)")
            }
            .font(.system(size: 12, weight: .semibold)).lineLimit(1)
            Spacer(minLength: 0)
            if let latest = sessions.map(\.activityUpdatedAt).max(), !compact {
                Text(AgentStyle.relative(latest, now: now, locale: locale))
                    .font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary).lineLimit(1).fixedSize()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(AgentStyle.readySummary(sessions.count))
        .accessibilityValue(providers.map(AgentStyle.name).joined(separator: ", "))
    }
}

struct AgentWidgetView: View {
    @Bindable var store: AppStore
    var size: CGSize
    @Environment(\.widgetPalette) private var palette
    @Environment(\.widgetLivePreview) private var livePreview

    private var groups: AgentSessionGroups { AgentSessionGroups(store.agents.snapshots, now: store.now) }

    var body: some View {
        Group {
            if !store.document.integrations.aiEnabled {
                WidgetEmptyState(kind: .ai, status: L("provider.disconnected"), size: size)
            } else if store.agents.snapshots.isEmpty && AgentLimitGroup.all(store).isEmpty {
                WidgetEmptyState(kind: .ai, status: L(store.agents.statusKey ?? "ai.status.noSessions"), size: size)
            } else {
                content
            }
        }
        .codexLimitsVisibility(store)
    }

    private var content: some View {
        let limits = AgentLimitGroup.all(store)
        // Without any reading or Claude activity, one quiet line says so instead of empty or invented rings.
        let noLimits = !limits.contains { $0.hasData || $0.activityOnly }
        let caption: CGFloat = size.height >= 110 ? 26 : 0
        // Limits share one line when they fit; otherwise one line per tool.
        let narrow = size.width < 260
        let chip: CGFloat = narrow ? 70 : 150
        let lineWidth: CGFloat = limits.reduce(CGFloat(0)) { total, group in
            if group.activityOnly { return total + (narrow ? 130 : 290) }
            let note: CGFloat = group.chips.isEmpty || narrow ? 0 : 90
            let age: CGFloat = group.stale ? (narrow ? 16 : 70) : 0
            return total + 27 + CGFloat(max(1, narrow ? group.planRows.count : group.rows.count)) * chip + note + age
        }
        let oneLine = lineWidth <= size.width
        let lines = size.height >= 150 ? (noLimits || oneLine ? 1 : limits.count) : 0
        let limitHeight = lines == 0 ? 0 : CGFloat(lines) * 30 + 12
        let carded = size.width >= 260
        let rowHeight: CGFloat = carded ? 50 : 38
        let groups = groups
        let summaryHeight: CGFloat = carded ? 36 : 28
        let space = size.height - caption - limitHeight + 6
        // The ready line yields to an active row when only one of them fits.
        let summary = !groups.ready.isEmpty && (groups.active.isEmpty || space - summaryHeight - 6 >= rowHeight + 6)
        let rows = max(groups.active.isEmpty ? 0 : 1, min(5, Int((space - (summary ? summaryHeight + 6 : 0)) / (rowHeight + 6))))
        return VStack(alignment: .leading, spacing: 6) {
            if caption > 0 {
                WidgetCaption(title: L("widget.ai"), symbol: "sparkles", tint: .purple, trailing: groups.isEmpty ? nil : "\(groups.count)")
                    .padding(.bottom, 4)
            }
            ForEach(groups.active.prefix(rows)) { session in
                AgentSessionRow(session: session, now: store.now, locale: store.locale, compact: narrow, ordinal: groups.ordinals[session.id])
                    .padding(.horizontal, carded ? 10 : 0).frame(height: rowHeight)
                    .background(carded ? palette.chip.opacity(0.6) : .clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .agentJumpOnTap(session)
            }
            if summary {
                AgentReadySummaryRow(sessions: groups.ready, providers: groups.readyProviders, now: store.now, locale: store.locale, compact: narrow)
                    .padding(.horizontal, carded ? 10 : 0).frame(height: summaryHeight)
                    .background(carded ? palette.chip.opacity(0.6) : .clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            if groups.isEmpty {
                Text(L("ai.status.noSessions")).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if lines > 0 {
                Group {
                    if noLimits {
                        AgentLimitsNone(provider: nil, hint: limits.contains(where: \.hint))
                    } else if oneLine {
                        HStack(spacing: 18) { ForEach(limits) { line($0, compact: narrow) } }
                    } else {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(limits) { group in
                                // A line too wide for the widget falls back to the compact chips.
                                ViewThatFits(in: .horizontal) {
                                    line(group, compact: narrow)
                                    line(group, compact: true)
                                }
                            }
                        }
                    }
                }
                .padding(.top, 6)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func line(_ group: AgentLimitGroup, compact: Bool) -> AgentLimitLine {
        AgentLimitLine(group: group, now: store.now, locale: store.locale, compact: compact,
                       today: store.agents.activity.totals(on: store.now, provider: group.provider),
                       installStatusLine: livePreview ? { [store] in AgentStatusLineSetup.confirmAndInstall(store) } : nil)
    }
}
