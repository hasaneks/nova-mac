import SwiftUI

/// The AI module's views: what the agents are doing, plan usage, the activity history and local servers.
enum AgentPanelView: String, CaseIterable, Sendable {
    case progress, usage, history, servers
    var symbol: String {
        switch self {
        case .progress: "list.bullet"
        case .usage: "gauge.with.dots.needle.33percent"
        case .history: "square.grid.3x3.fill"
        case .servers: "server.rack"
        }
    }
}

struct NotchAgentsModule: View {
    let store: AppStore
    let isPrivate: Bool
    @Environment(\.notchControls) private var controls
    /// The ready summary is open as one row per session.
    @State private var readyExpanded = false
    var body: some View {
        let groups = AgentSessionGroups(NotchLive.agentSessions(store), now: store.now)
        let limits = AgentLimitGroup.all(store)
        Group {
            if !store.document.integrations.aiEnabled && groups.isEmpty && limits.isEmpty {
                NotchUnavailable(symbol: "sparkles", title: L("widget.ai"), status: L("status.notConfigured")).notchCard()
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        AgentPanelTabs(selection: store.agents.panelView,
                                       attention: groups.active.contains(where: \.needsUser)) { store.agents.panelView = $0 }
                        Spacer(minLength: 4)
                        AgentTodaySummary(log: store.agents.activity, now: store.now, locale: store.locale)
                    }
                    switch store.agents.panelView {
                    case .progress: progress(groups)
                    case .usage: usage(groups, limits: limits)
                    case .history: AgentHistoryView(log: store.agents.activity, now: store.now, locale: store.locale, isPrivate: isPrivate)
                    case .servers: AgentServersView(monitor: store.agents.devServers, isPrivate: isPrivate)
                    }
                }
                .environment(\.colorScheme, .dark)
            }
        }
        .codexLimitsVisibility(store)
    }

    /// The most urgent session in full (steps, running command); the others as compact rows beside it.
    @ViewBuilder private func progress(_ groups: AgentSessionGroups) -> some View {
        if let lead = groups.active.first {
            // An open ready summary takes the side column's rows; the summary stays as its header.
            let expanded = readyExpanded && !groups.ready.isEmpty
            let others = expanded ? [] : Array(groups.active.dropFirst().prefix(groups.ready.isEmpty ? 4 : 3))
            HStack(alignment: .top, spacing: 8) {
                AgentFocusCard(session: lead, now: store.now, locale: store.locale, isPrivate: isPrivate,
                               ordinal: groups.ordinals[lead.id], context: store.agents.contextPercent[lead.id])
                    .agentJumpOnTap(lead)
                    .frame(maxWidth: .infinity)
                if !others.isEmpty || !groups.ready.isEmpty {
                    VStack(spacing: 6) {
                        ForEach(others) { session in
                            row(session, groups: groups)
                        }
                        if !groups.ready.isEmpty {
                            readySummary(groups, compact: true)
                                .padding(.horizontal, 10).frame(height: 36)
                                .background(NotchCardBackground(radius: 12))
                        }
                        if expanded {
                            ForEach(groups.ready.prefix(3)) { session in
                                row(session, groups: groups)
                            }
                        }
                    }
                    .frame(width: 230)
                }
            }
        } else if !groups.ready.isEmpty {
            // Without an active turn the ready sessions are the content: up to three rows, the rest in the summary.
            let shown = Array(groups.ready.prefix(groups.ready.count > 3 ? 2 : 3))
            let rest = Array(groups.ready.dropFirst(shown.count))
            VStack(spacing: 6) {
                HStack(spacing: 6) {
                    ForEach(shown) { session in
                        row(session, groups: groups).frame(maxWidth: .infinity)
                    }
                }
                if !rest.isEmpty {
                    AgentReadySummaryRow(sessions: rest, providers: AgentSessionGroups(rest, now: store.now).readyProviders,
                                         now: store.now, locale: store.locale)
                        .padding(.horizontal, 12).frame(height: 36)
                        .background(NotchCardBackground(radius: 12))
                }
            }
        } else {
            NotchUnavailable(symbol: "sparkles", title: L("widget.ai"), status: L("ai.status.noSessions")).notchCard()
        }
    }

    private func row(_ session: AgentSnapshot, groups: AgentSessionGroups) -> some View {
        AgentSessionRow(session: session, now: store.now, locale: store.locale, isPrivate: isPrivate,
                        compact: true, ordinal: groups.ordinals[session.id])
            .padding(.horizontal, 10).frame(height: 44)
            .background(NotchCardBackground(radius: 14))
            .overlay { if session.needsUser { AgentApprovalOutline(radius: 14) } }
            .agentJumpOnTap(session)
    }

    /// The ready line opens into one row per session and closes again.
    private func readySummary(_ groups: AgentSessionGroups, compact: Bool) -> some View {
        Button { if !controls.previewOnly { readyExpanded.toggle() } } label: {
            HStack(spacing: 6) {
                AgentReadySummaryRow(sessions: groups.ready, providers: groups.readyProviders,
                                     now: store.now, locale: store.locale, compact: compact)
                Image(systemName: readyExpanded ? "chevron.up" : "chevron.down")
                    .font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(readyExpanded ? L("ai.expanded") : L("ai.collapsed"))
    }

    /// Plan limits from official sources (Claude status line, Codex app server); tools without one show activity only.
    @ViewBuilder private func usage(_ groups: AgentSessionGroups, limits: [AgentLimitGroup]) -> some View {
        let activity = AgentActivityOnly.all(groups)
        if limits.isEmpty && activity.isEmpty {
            AgentLimitsNone(provider: nil, hint: false)
                .notchCard(padding: 14)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            HStack(alignment: .top, spacing: 8) {
                ForEach(limits) { group in
                    AgentUsageCard(group: group, today: store.agents.activity.totals(on: store.now, provider: group.provider),
                                   now: store.now, locale: store.locale, isPrivate: isPrivate,
                                   installStatusLine: controls.previewOnly ? nil : { [actions = controls.actions] in
                                       AgentStatusLineSetup.confirmAndInstall(store, collapse: actions?.collapse)
                                   })
                        .notchCard(padding: 14)
                }
                if !activity.isEmpty {
                    // Tools without an official limit source stay minimal: one small card each in a side column.
                    VStack(spacing: 8) {
                        ForEach(activity) { item in
                            AgentActivityOnlyView(item: item, today: store.agents.activity.totals(on: store.now, provider: item.provider),
                                                  now: store.now, locale: store.locale)
                                .padding(12)
                                .background(NotchCardBackground(radius: 16))
                        }
                    }
                    .frame(width: limits.isEmpty ? nil : 150)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// "Progress | Usage" segment buttons. A waiting approval marks Progress while Usage is shown.
struct AgentPanelTabs: View {
    var selection: AgentPanelView
    var attention: Bool
    var select: (AgentPanelView) -> Void
    @Environment(\.notchControls) private var controls

    var body: some View {
        HStack(spacing: 2) {
            ForEach(AgentPanelView.allCases, id: \.self) { view in
                let selected = view == selection
                Button { if !controls.previewOnly { select(view) } } label: {
                    HStack(spacing: 5) {
                        Image(systemName: view.symbol)
                            .font(.system(size: 10, weight: .semibold))
                        Text(L("ai.tab." + view.rawValue))
                        if view == .progress && attention && !selected {
                            Circle().fill(NotchLive.awaitingYellow).frame(width: 6, height: 6)
                        }
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(selected ? 0.95 : 0.55))
                    .padding(.horizontal, 9).frame(height: 22)
                    .background(selected ? Color.white.opacity(0.16) : .clear, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("ai.tab." + view.rawValue))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Color.white.opacity(0.07), in: Capsule())
        .fixedSize()
    }
}

/// Strong outline for a session waiting for approval.
struct AgentApprovalOutline: View {
    var radius: CGFloat
    var body: some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .strokeBorder(NotchLive.awaitingYellow.opacity(0.85), lineWidth: 1.5)
            .accessibilityHidden(true)
    }
}

/// The lead session: live mark, title and state, then the running command and the turn's last steps.
struct AgentFocusCard: View {
    var session: AgentSnapshot
    var now: Date
    var locale: Locale
    var isPrivate: Bool
    var ordinal: Int?
    /// The session's last reported context share.
    var context: Double? = nil

    var body: some View {
        let awaiting = session.needsUser
        // The step in progress has its own card, or the approval banner while it waits; the list shows what came before it.
        let open = session.runningStep
        let running = awaiting ? nil : open
        let steps = session.recentSteps.filter { open == nil || $0 != open }
        let listed = Array(steps.suffix(open == nil ? 4 : 3))
        VStack(alignment: .leading, spacing: 9) {
            header
            if awaiting {
                AgentApprovalBanner(session: session, step: open, isPrivate: isPrivate, locale: locale)
            }
            if let running {
                AgentRunningCard(step: running, isPrivate: isPrivate, color: AgentStyle.color(session.state))
            }
            if !listed.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(listed.enumerated()), id: \.offset) { _, step in
                        AgentStepRow(step: step, state: session.state, isPrivate: isPrivate, locale: locale)
                    }
                }
            }
            AgentSessionMeta(session: session, context: context, locale: locale, isPrivate: isPrivate)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background {
            ZStack {
                NotchCardBackground(radius: 18)
                if awaiting {
                    RoundedRectangle(cornerRadius: 18, style: .continuous).fill(NotchLive.awaitingYellow.opacity(0.1))
                }
            }
        }
        .overlay { if awaiting { AgentApprovalOutline(radius: 18) } }
        .accessibilityElement(children: .contain)
    }

    private var header: some View {
        HStack(spacing: 10) {
            AgentLiveMark(provider: session.provider, state: session.state)
            VStack(alignment: .leading, spacing: 2) {
                Text(headline).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text(subtitle).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 3) {
                AgentStatePill(state: session.state, quietSince: session.isQuiet(at: now) ? session.activityUpdatedAt : nil,
                               now: now, locale: locale)
                if let started = session.turnStartedAt, session.state == .working || session.needsUser {
                    AgentClock(since: started).font(.system(size: 10.5, weight: .medium)).foregroundStyle(.secondary)
                } else if session.state == .completed, let duration = session.turnDuration, duration >= 1 {
                    Text(AgentStyle.duration(duration, locale: locale))
                        .font(.system(size: 10.5, weight: .medium)).monospacedDigit().foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var headline: String {
        let generic = isPrivate || AgentStyle.headline(session) == AgentStyle.name(session.provider)
        guard generic else { return AgentStyle.headline(session) }
        return ordinal.map(AgentStyle.ordinalName) ?? AgentStyle.name(session.provider)
    }

    private var subtitle: String {
        if isPrivate { return AgentStyle.name(session.provider) }
        return [AgentStyle.project(session), AgentStyle.name(session.provider)].compactMap { $0 }.joined(separator: " · ")
    }
}

/// Provider mark ringed in the state color: the live activity's identity.
struct AgentLiveMark: View {
    var provider: AgentProviderKind
    var state: AgentActivityState
    var side: CGFloat = 34

    var body: some View {
        let active = state == .working || AgentSessionGroups.needsUser(state)
        AgentMarkTile(provider: provider, side: side)
            .overlay {
                if active {
                    RoundedRectangle(cornerRadius: side * 0.3 + 3, style: .continuous)
                        .strokeBorder(AgentStyle.color(state).opacity(0.9), lineWidth: 1.5)
                        .padding(-3)
                }
            }
            .padding(3)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(AgentStyle.name(provider))
    }
}

/// "Approval needed · Terminal" in the approval color, with the waiting command when known.
struct AgentApprovalBanner: View {
    var session: AgentSnapshot
    var step: AgentStep?
    var isPrivate: Bool
    var locale: Locale

    var body: some View {
        let target = isPrivate ? nil : step?.name
        HStack(spacing: 7) {
            Image(systemName: session.state == .awaitingInput ? "questionmark.bubble.fill" : "hand.raised.fill")
                .font(.system(size: 11, weight: .bold))
            Text(AgentStyle.noticeDetail(session, locale: locale)).lineLimit(1)
            if let target, let step {
                Text("·").opacity(0.6)
                Text(target).font(.system(size: 12, weight: .semibold, design: step.kind == .run ? .monospaced : .default))
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 0)
            // Approve or deny where the tool asks: Nova brings that app forward, it never decides.
            AgentJumpButton(session: session, prominent: true)
        }
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(NotchLive.awaitingYellow)
        .padding(.horizontal, 10).frame(height: 28)
        .background(NotchLive.awaitingYellow.opacity(0.16), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// The step in progress: icon, command or file, a running clock and an indeterminate bar.
struct AgentRunningCard: View {
    var step: AgentStep
    var isPrivate: Bool
    var color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Image(systemName: AgentStyle.stepSymbol(step.kind)).font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(color).frame(width: 16)
                Text(AgentStyle.stepVerb(step.kind)).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                if let name = isPrivate ? nil : step.name {
                    Text(name).font(.system(size: 12, weight: .semibold, design: step.kind == .run ? .monospaced : .default))
                        .lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 4)
                AgentClock(since: step.startedAt).font(.system(size: 11, weight: .semibold))
            }
            AgentIndeterminateBar(color: color)
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(AgentStyle.stepText(step, isPrivate: isPrivate) ?? AgentStyle.stepVerb(step.kind))
        .accessibilityValue(L("ai.state.working"))
    }
}

/// One finished, failed or running step: "✓ Edit Hero.swift   3 s".
struct AgentStepRow: View {
    var step: AgentStep
    var state: AgentActivityState
    var isPrivate: Bool
    var locale: Locale

    var body: some View {
        let status = AgentStyle.stepStatus(step, state: state)
        HStack(spacing: 7) {
            Image(systemName: status.symbol).font(.system(size: 9, weight: .bold))
                .foregroundStyle(status.color).frame(width: 14)
            Text(AgentStyle.stepVerb(step.kind)).foregroundStyle(.secondary)
            if let name = isPrivate ? nil : step.name {
                Text(name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 4)
            if let duration = step.duration, duration >= 1 {
                Text(AgentStyle.duration(duration, locale: locale)).monospacedDigit().foregroundStyle(.secondary)
            }
        }
        .font(.system(size: 11.5))
        .frame(height: 18)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(AgentStyle.stepText(step, isPrivate: isPrivate) ?? AgentStyle.stepVerb(step.kind))
        .accessibilityValue(status.label)
    }
}

/// Elapsed time since `since` as m:ss (h:mm:ss past an hour), ticking each second while shown.
struct AgentClock: View {
    var since: Date
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            Text(AgentStyle.clock(max(0, context.date.timeIntervalSince(since)))).monospacedDigit()
        }
    }
}

/// A sliding segment for work of unknown length; still under Reduce Motion.
struct AgentIndeterminateBar: View {
    var color: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.ambientAnimation) private var ambient
    @State private var forward = false

    private var sliding: Bool { !reduceMotion && ambient }

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            Capsule().fill(Color.white.opacity(0.12))
                .overlay(alignment: .leading) {
                    Capsule().fill(color).frame(width: width * 0.3)
                        .offset(x: !sliding ? width * 0.35 : forward ? width * 0.7 : 0)
                }
                .clipShape(Capsule())
        }
        .frame(height: 3)
        // Stops with the notch window (hidden for full screen or covered) instead of repeating unseen.
        .onChange(of: sliding, initial: true) { _, sliding in
            forward = false
            guard sliding else { return }
            withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) { forward = true }
        }
        .accessibilityHidden(true)
    }
}

/// A tool seen in this panel's sessions that has no official limit source: activity only, never a quota.
struct AgentActivityOnly: Identifiable {
    var provider: AgentProviderKind
    var sessions: Int
    var lastActivity: Date
    var id: String { provider.rawValue }

    static func all(_ groups: AgentSessionGroups) -> [AgentActivityOnly] {
        let sessions = groups.active + groups.ready
        return AgentProviderKind.allCases.filter { !$0.reportsLimits }.compactMap { provider in
            let mine = sessions.filter { $0.provider == provider }
            guard let last = mine.map(\.activityUpdatedAt).max() else { return nil }
            return AgentActivityOnly(provider: provider, sessions: mine.count, lastActivity: last)
        }
    }
}

struct AgentActivityOnlyView: View {
    var item: AgentActivityOnly
    var today: AgentDayTotals
    var now: Date
    var locale: Locale

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                AgentMarkTile(provider: item.provider, side: 20)
                Text(AgentStyle.name(item.provider)).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 0)
            }
            HStack(spacing: 4) {
                Image(systemName: "waveform.path").font(.system(size: 9.5, weight: .semibold))
                Text(L("ai.activityOnly")).lineLimit(1)
            }
            .font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.secondary)
            HStack(spacing: 4) {
                Image(systemName: "clock").font(.system(size: 9, weight: .semibold))
                Text(AgentStyle.relative(item.lastActivity, now: now, locale: locale)).lineLimit(1)
                if today.turns > 0 {
                    Text("·")
                    Image(systemName: "text.bubble.fill").font(.system(size: 9, weight: .semibold))
                    Text("\(today.turns)")
                }
            }
            .font(.system(size: 10.5, weight: .medium)).monospacedDigit().foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(AgentStyle.name(item.provider))
        .accessibilityValue([L("ai.activityOnly"), L("ai.tool.lastActivity") + " " + AgentStyle.relative(item.lastActivity, now: now, locale: locale),
                             today.turns > 0 ? L("ai.stat.turns") + " \(today.turns)" : nil].compactMap { $0 }.joined(separator: ", "))
    }
}
