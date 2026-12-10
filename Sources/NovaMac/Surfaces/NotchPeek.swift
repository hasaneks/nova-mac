import SwiftUI

/// Hover intent and notification moments open the notch to this one-row size first:
/// the live activity grows out of the compact wing; a longer hover or a click opens the full panel.
struct NotchPeekRow: View {
    let store: AppStore
    let activity: NotchCompactActivity
    let isPrivate: Bool
    /// Notice text when a notification moment drives the peek.
    let notice: (symbol: String, title: String, text: String)?
    /// No live activity (or only keep awake), but a paused track: the hover peek keeps it with its play control.
    var pausedMusic = false
    let namespace: Namespace.ID
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.notchControls) private var controls
    /// The lead glyph morphs out of the wing at once; the text and controls follow it in.
    @State private var entered = false
    private var animated: Bool { !reduceMotion && !controls.stillFrame }
    private var shown: Bool { entered || !animated }

    static let height: CGFloat = 64
    static let width: CGFloat = 460
    /// A text-only notice sizes the peek to its content within these bounds.
    static let minNoticeWidth: CGFloat = 340

    /// A volume or brightness HUD moment drives the peek; it uses the slim HUD row.
    static func showsHUD(_ store: AppStore) -> Bool { store.moments.current?.kind == .hud }
    private var hud: Bool { notice != nil && Self.showsHUD(store) }

    /// Hover over a playing (or paused) track while a moment shows: the track keeps its row, the moment
    /// takes a second one below it.
    var stacked = false
    static let secondRowHeight: CGFloat = 44

    var body: some View {
        if stacked, let notice {
            VStack(spacing: 0) {
                HStack(spacing: 12) { activityRow }
                    .frame(height: Self.height - 6)
                NotchMomentLine(store: store, isPrivate: isPrivate, notice: notice)
                    .notchStagger(shown, index: 3, animated: animated)
                    .frame(height: Self.secondRowHeight, alignment: .top)
            }
            .padding(.horizontal, 14 + NotchMetrics.expandedEar)
            .frame(height: Self.stackedHeight)
            .onAppear { if animated { entered = true } }
        } else {
            HStack(spacing: 12) {
                if let notice { noticeRow(notice) } else { activityRow }
            }
            .padding(.horizontal, (hud ? 8 : 14) + NotchMetrics.expandedEar)
            .padding(.bottom, hud ? 6 : 4)
            .frame(height: hud ? NotchHUDRow.height : Self.height)
            .onAppear { if animated { entered = true } }
        }
    }

    /// The peek's height for a stacked track and moment.
    static var stackedHeight: CGFloat { height - 6 + secondRowHeight }

    // MARK: Notice

    /// A notice without level or controls: what its row shows, private-aware.
    enum TextNotice {
        case agent(AgentProviderKind, title: String, detail: String?)
        case symbol(String, title: String, text: String)
    }

    /// Nil when the moment draws its own row (HUD, device, level).
    @MainActor static func textNotice(store: AppStore, isPrivate: Bool,
                                      notice: (symbol: String, title: String, text: String)) -> TextNotice? {
        if let moment = store.moments.current, moment.drawsOwnRow { return nil }
        let privateText = store.moments.current?.privateText
        if let image = store.notchNoticeImage, let provider = AgentStyle.provider(mark: image) {
            // Private keeps the tool and the state, hiding the session title and the tool it asked for.
            return .agent(provider, title: isPrivate ? AgentStyle.name(provider) : notice.title,
                          detail: isPrivate ? privateText : notice.text)
        }
        // Private shows the moment's non-sensitive line or a generic label, never the notice text.
        return .symbol(notice.symbol, title: notice.title,
                       text: isPrivate ? (privateText ?? L("notch.privateNotice")) : notice.text)
    }

    /// Natural width of a text notice row, padding included.
    @MainActor static func textNoticeWidth(_ notice: TextNotice) -> CGFloat {
        func width(_ text: String?, _ size: CGFloat, _ weight: NSFont.Weight) -> CGFloat {
            guard let text, !text.isEmpty else { return 0 }
            return ceil((text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: weight)]).width)
        }
        let content: CGFloat = switch notice {
        case .agent(_, let title, let detail): 34 + 12 + max(width(title, 14, .semibold), width(detail, 12, .regular))
        case .symbol(_, let title, let text): 38 + 12 + max(width(title, 11, .semibold), width(text, 14, .medium))
        }
        // Padding on both sides plus slack for glyph overhang and pixel rounding.
        return content + 2 * (14 + NotchMetrics.expandedEar) + 24
    }

    @ViewBuilder private func noticeRow(_ notice: (symbol: String, title: String, text: String)) -> some View {
        switch Self.textNotice(store: store, isPrivate: isPrivate, notice: notice) {
        case .agent(let provider, let title, let detail): agentNoticeRow(provider, title: title, detail: detail)
        case .symbol(let symbol, let title, let text): symbolNoticeRow(symbol: symbol, title: title, text: text)
        case nil:
            if let moment = store.moments.current {
                if moment.kind == .hud {
                    NotchHUDRow(moment: moment, namespace: namespace)
                } else if moment.kind == .music {
                    // A new track: the live row, so artwork fades in when it arrives and the controls work.
                    musicRow
                } else if moment.isCharging {
                    // Each moment animates in on its own, even when it replaces one of the same kind.
                    NotchChargingMomentRow(moment: moment, locale: store.locale, namespace: namespace)
                        .id(moment.id)
                } else {
                    NotchDeviceMomentRow(moment: moment, isPrivate: isPrivate, locale: store.locale, namespace: namespace)
                        .id(moment.id)
                }
            }
        }
    }

    /// AI notice: the tool's mark, the session and one detail line.
    private func agentNoticeRow(_ provider: AgentProviderKind, title: String, detail: String?) -> some View {
        HStack(spacing: 12) {
            AgentMarkTile(provider: provider, side: 34)
                .matchedGeometryEffect(id: "notch-lead", in: namespace)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                if let detail, !detail.isEmpty {
                    Text(detail).font(.system(size: 12)).foregroundStyle(Color.white.opacity(0.6)).lineLimit(1)
                }
            }
            .notchStagger(shown, index: 1, animated: animated)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    private func symbolNoticeRow(symbol: String, title: String, text: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.tint)
                .frame(width: 38, height: 38)
                .background(Color.accentColor.opacity(0.2), in: Circle())
                .matchedGeometryEffect(id: "notch-lead", in: namespace)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.white.opacity(0.55)).lineLimit(1)
                Text(text).font(.system(size: 14, weight: .medium)).lineLimit(1)
            }
            .notchStagger(shown, index: 1, animated: animated)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Live activity

    @ViewBuilder private var activityRow: some View {
        switch activity.primary {
        case .music: musicRow
        case .routine: routineRow
        case .health: healthRow
        case .agent: agentRow
        case .keepAwake: if pausedMusic { musicRow } else { keepAwakeRow }
        case .download: downloadRow
        case nil: if pausedMusic { musicRow }
        }
    }

    @ViewBuilder private var musicRow: some View {
        if let snapshot = store.music.snapshot {
            let tint = ArtworkTint.color(for: isPrivate ? nil : store.music.artworkImage)
            let track = isPrivate ? nil : NotchTrackKey(snapshot)
            let artwork = isPrivate ? nil : store.music.artworkImage
            // Keyed on the artwork too: a cover that loads after the row appeared cross-fades in.
            NotchSwap(key: NotchArtworkKey(track: track, loaded: artwork != nil), transition: .opacity) {
                if let image = artwork {
                    Image(decorative: image, scale: 1).resizable().scaledToFill()
                } else {
                    Color.white.opacity(0.12).overlay(Image(systemName: "music.note").font(.system(size: 15, weight: .semibold)).foregroundStyle(tint))
                }
            }
            .frame(width: 40, height: 40)
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .matchedGeometryEffect(id: "notch-lead", in: namespace)
            .accessibilityHidden(true)
            NotchSwap(key: track, transition: .push(from: .bottom)) {
                VStack(alignment: .leading, spacing: 1) {
                  if isPrivate {
                      // Hidden on purpose: the state and the player, with the privacy mark.
                      Label(L(snapshot.isPlaying ? "notch.musicPlaying" : "notch.musicPaused"), systemImage: "eye.slash")
                          .labelStyle(NotchPrivateTitleStyle())
                          .font(.system(size: 14, weight: .semibold)).lineLimit(1)
                  } else {
                      Text(snapshot.title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                  }
                  Text(isPrivate ? store.music.playerName : snapshot.artist).font(.system(size: 12))
                      .foregroundStyle(Color.white.opacity(0.6)).lineLimit(1)
                }
            }
            .notchStagger(shown, index: 1, animated: animated)
            Spacer(minLength: 4)
            NotchWaveform(playing: snapshot.isPlaying, color: tint, height: 14)
                .matchedGeometryEffect(id: "notch-trail", in: namespace)
            if snapshot.canControl {
                HStack(spacing: 12) {
                    NotchIconButton(symbol: snapshot.isPlaying ? "pause.fill" : "play.fill",
                                    label: L(snapshot.isPlaying ? "music.pause" : "music.play"),
                                    size: 32, iconSize: 13, fill: .white, foreground: .black) { store.music.control(.playPause) }
                    NotchIconButton(symbol: "forward.fill", label: L("music.next"), size: 30, iconSize: 12, fill: nil) {
                        store.music.control(.next)
                    }
                }
                .notchStagger(shown, index: 2, animated: animated)
            }
        }
    }

    @ViewBuilder private var routineRow: some View {
        if let routine = NotchLive.activeRoutine(store) {
            NovaRing(progress: routine.progress, color: routine.color, lineWidth: 3.5) {
                Image(systemName: routine.symbol).font(.system(size: 13, weight: .bold)).foregroundStyle(routine.color)
            }
            .frame(width: 38, height: 38)
            .matchedGeometryEffect(id: "notch-lead", in: namespace)
            VStack(alignment: .leading, spacing: 1) {
                Text(routine.name).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                Text(routine.phase).font(.system(size: 12)).foregroundStyle(Color.white.opacity(0.6)).lineLimit(1)
            }
            .notchStagger(shown, index: 1, animated: animated)
            Spacer(minLength: 4)
            Text(routine.duration)
                .font(.system(size: 22, weight: .semibold, design: .rounded)).monospacedDigit()
                .foregroundStyle(routine.color)
                .contentTransition(.numericText(countsDown: !routine.countsUp))
                .matchedGeometryEffect(id: "notch-trail", in: namespace)
            NotchRoutineActions(store: store, routine: routine, compact: true)
                .notchStagger(shown, index: 2, animated: animated)
        }
    }

    @ViewBuilder private var healthRow: some View {
        let down = NotchLive.downEndpoints(store)
        Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 17, weight: .semibold))
            .foregroundStyle(NotchLive.alertRed)
            .frame(width: 38, height: 38)
            .background(NotchLive.alertRed.opacity(0.16), in: Circle())
            .matchedGeometryEffect(id: "notch-lead", in: namespace)
            .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 1) {
            Text(L("widget.health")).font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.white.opacity(0.55))
            Text(isPrivate ? L("notch.privateNotice") : down.map(\.name).joined(separator: ", "))
                .font(.system(size: 14, weight: .semibold)).lineLimit(1)
        }
        Spacer(minLength: 0)
    }

    @ViewBuilder private var agentRow: some View {
        let session = NotchLive.agentSessions(store).first { AgentSessionGroups.needsUser($0.effectiveState(at: store.now)) }
        Image(systemName: "sparkles").font(.system(size: 16, weight: .semibold))
            .foregroundStyle(NotchLive.awaitingYellow)
            .frame(width: 38, height: 38)
            .background(NotchLive.awaitingYellow.opacity(0.16), in: Circle())
            .matchedGeometryEffect(id: "notch-lead", in: namespace)
            .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 1) {
            Text(L("widget.ai")).font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.white.opacity(0.55))
            Text(isPrivate ? L("notch.privateNotice") : (session?.title ?? session?.label ?? L("widget.ai")))
                .font(.system(size: 14, weight: .semibold)).lineLimit(1)
        }
        Spacer(minLength: 0)
        Circle().fill(NotchLive.awaitingYellow).frame(width: 8, height: 8)
            .matchedGeometryEffect(id: "notch-trail", in: namespace)
    }

    @ViewBuilder private var downloadRow: some View {
        let tint = NotchLive.downloadBlue
        let downloads = DownloadMonitor.shared.state
        Image(systemName: "arrow.down.circle.fill").font(.system(size: 17, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: 38, height: 38)
            .background(tint.opacity(0.16), in: Circle())
            .matchedGeometryEffect(id: "notch-lead", in: namespace)
            .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 1) {
            Text(L("download.title")).font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.white.opacity(0.55))
            Text(isPrivate ? L("notch.privateNotice") : downloads.latest?.name ?? "")
                .font(.system(size: 14, weight: .semibold)).lineLimit(1).truncationMode(.middle)
        }
        .notchStagger(shown, index: 1, animated: animated)
        Spacer(minLength: 4)
        Text(NotchDownloadText.amount(downloads, locale: store.locale))
            .font(.system(size: 22, weight: .semibold, design: .rounded)).monospacedDigit()
            .foregroundStyle(tint)
            .matchedGeometryEffect(id: "notch-trail", in: namespace)
            .accessibilityHidden(true)
    }

    @ViewBuilder private var keepAwakeRow: some View {
        let tint = NotchSystemPalette.coffee
        Image(systemName: "cup.and.saucer.fill").font(.system(size: 15, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: 38, height: 38)
            .background(tint.opacity(0.16), in: Circle())
            .matchedGeometryEffect(id: "notch-lead", in: namespace)
            .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 1) {
            Text(L("keepAwake.title")).font(.system(size: 14, weight: .semibold)).lineLimit(1)
            Text(NotchKeepAwakeText.detail(store)).font(.system(size: 12)).foregroundStyle(Color.white.opacity(0.6)).lineLimit(1)
        }
        .notchStagger(shown, index: 1, animated: animated)
        Spacer(minLength: 4)
        Group {
            if let countdown = NotchKeepAwakeText.countdown(store) { Text(countdown) } else { Image(systemName: "infinity") }
        }
        .font(.system(size: 22, weight: .semibold, design: .rounded)).monospacedDigit()
        .foregroundStyle(tint)
        .matchedGeometryEffect(id: "notch-trail", in: namespace)
        .accessibilityHidden(true)
        NotchIconButton(symbol: "stop.fill", label: L("keepAwake.stop"), size: 30, iconSize: 11) { store.keepAwake.stop() }
            .notchStagger(shown, index: 2, animated: animated)
    }
}

/// Title with a small trailing privacy mark, so hidden details read as intentional.
struct NotchPrivateTitleStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.title
            configuration.icon
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.45))
                .accessibilityHidden(true)
        }
    }
}
