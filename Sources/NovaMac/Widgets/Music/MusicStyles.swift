import SwiftUI

/// Music family entry: picks the style stored on the widget.
struct MusicStyledWidget: View {
    var widget: WidgetInstance
    @Bindable var store: AppStore
    var size: CGSize
    var accent: Color

    var body: some View {
        if let snapshot = store.music.snapshot, store.music.status == .ready {
            switch widget.resolvedStyle {
            case "vinyl": VinylMusicWidget(store: store, snapshot: snapshot, size: size)
            case "compact": CompactMusicWidget(store: store, snapshot: snapshot, size: size)
            default: MusicWidgetView(store: store, size: size)
            }
        } else {
            MusicWidgetView(store: store, size: size)
        }
    }
}

// MARK: - Shared pieces

/// Square cover art; a tinted note when the player gives no artwork.
struct MusicArtwork: View {
    var image: CGImage?
    var side: CGFloat
    var cornerRadius: CGFloat
    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: 1).resizable().scaledToFill()
            } else {
                LinearGradient(colors: [Color(red: 0.94, green: 0.58, blue: 0.66), Color(red: 0.54, green: 0.36, blue: 0.96)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                    .overlay(Image(systemName: "music.note").font(.system(size: side * 0.36)).foregroundStyle(.white.opacity(0.85)))
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .accessibilityHidden(true)
    }
}

/// Play/pause, with previous/next when there is room; the browser hint when the player cannot be controlled.
private struct MusicTransport: View {
    @Bindable var store: AppStore
    var snapshot: MusicSnapshot
    var diameter: CGFloat
    var skips: Bool

    var body: some View {
        if snapshot.canControl {
            HStack(spacing: diameter * 0.45) {
                if skips { skip("backward.fill", control: .previous, key: "music.previous") }
                Button { store.music.control(.playPause) } label: {
                    Image(systemName: snapshot.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: diameter * 0.4, weight: .semibold))
                        .foregroundStyle(.black)
                        .frame(width: diameter, height: diameter)
                        .background(.white, in: Circle())
                        .contentShape(Circle())
                }
                .accessibilityLabel(L(snapshot.isPlaying ? "music.pause" : "music.play"))
                if skips { skip("forward.fill", control: .next, key: "music.next") }
            }
            .buttonStyle(.widgetPress)
        } else if skips {
            BrowserControlHint()
        }
    }

    private func skip(_ symbol: String, control: MusicControl, key: String) -> some View {
        Button { store.music.control(control) } label: {
            Image(systemName: symbol).font(.system(size: diameter * 0.4)).frame(width: 30, height: 30).contentShape(Rectangle())
        }
        .accessibilityLabel(L(key))
    }
}

/// Redraws its content every second while a track plays on a visible, live surface; otherwise once with
/// `fallback`. The store's shared clock may tick only once a minute, which froze the position.
struct MusicLiveTime<Content: View>: View {
    var snapshot: MusicSnapshot
    var fallback: Date
    @ViewBuilder var content: (Date) -> Content
    @Environment(\.surfaceOnScreen) private var onScreen
    @Environment(\.widgetLivePreview) private var live

    var body: some View {
        if snapshot.isPlaying && snapshot.duration != nil && onScreen && live {
            TimelineView(.periodic(from: .now, by: 1)) { context in content(context.date) }
        } else {
            content(fallback)
        }
    }
}

/// Thin track-position bar; hidden when the player does not report a duration.
private struct MusicProgress: View {
    var snapshot: MusicSnapshot
    var now: Date
    var times: Bool

    var body: some View {
        MusicLiveTime(snapshot: snapshot, fallback: now) { date in bar(at: date) }
    }

    @ViewBuilder private func bar(at now: Date) -> some View {
        if let duration = snapshot.duration, duration > 0, let position = snapshot.position(at: now) {
            VStack(spacing: 4) {
                ProgressBar(value: position / duration, color: .white, height: 4)
                if times {
                    HStack {
                        Text(Self.clock(position)); Spacer(); Text("-" + Self.clock(max(0, duration - position)))
                    }
                    .font(.system(size: 10, weight: .medium)).monospacedDigit().foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(L("music.progress"))
            .accessibilityValue(Self.clock(position) + " / " + Self.clock(duration))
        }
    }

    static func clock(_ seconds: TimeInterval) -> String {
        let value = Int(seconds.rounded(.down))
        return String(format: "%d:%02d", value / 60, value % 60)
    }
}

private struct MusicTitles: View {
    var snapshot: MusicSnapshot
    var titleSize: CGFloat
    var lines: Int = 1
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(snapshot.title).font(.system(size: titleSize, weight: .semibold)).lineLimit(lines)
            Text(snapshot.artist).font(.system(size: max(11, titleSize * 0.72), weight: .medium))
                .foregroundStyle(.secondary).lineLimit(1)
        }
    }
}

// MARK: - Vinyl

/// A record on the platter: the cover is the center label; it turns at 33⅓ rpm only while playing.
private struct VinylMusicWidget: View {
    @Bindable var store: AppStore
    var snapshot: MusicSnapshot
    var size: CGSize

    var body: some View {
        let sizeClass = WidgetSizeClass(size)
        Group {
            switch sizeClass {
            case .tiny:
                record(side: min(size.width, size.height)).frame(maxWidth: .infinity, maxHeight: .infinity)
            case .small:
                VStack(spacing: 6) {
                    record(side: max(30, min(size.width, size.height - (size.height >= 90 ? 30 : 0))))
                    if size.height >= 90 {
                        Text(snapshot.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            case .medium, .large:
                if size.width > size.height * 1.35 { wide } else { square }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("widget.music"))
        .accessibilityValue(snapshot.title + ", " + snapshot.artist)
    }

    /// Record left (with the tonearm), titles and controls right.
    private var wide: some View {
        let side = min(size.height, size.width * 0.5)
        return HStack(spacing: 18) {
            record(side: side, tonearm: true)
            VStack(alignment: .leading, spacing: 8) {
                if !store.music.playerName.isEmpty {
                    Text(store.music.playerName).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).lineLimit(1)
                }
                MusicTitles(snapshot: snapshot, titleSize: min(22, max(15, side * 0.12)), lines: 2)
                Spacer(minLength: 0)
                MusicProgress(snapshot: snapshot, now: store.now, times: size.width >= 400)
                MusicTransport(store: store, snapshot: snapshot, diameter: 36, skips: true)
            }
            .frame(maxWidth: .infinity, maxHeight: side, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    /// The record fills the top, half out of its sleeve; titles and play under it.
    private var square: some View {
        let side = max(60, min(size.width, size.height - 42))
        return VStack(alignment: .leading, spacing: 8) {
            record(side: side, tonearm: true).frame(maxWidth: .infinity)
            HStack(spacing: 8) {
                MusicTitles(snapshot: snapshot, titleSize: 14)
                Spacer(minLength: 4)
                MusicTransport(store: store, snapshot: snapshot, diameter: 30, skips: false)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func record(side: CGFloat, tonearm: Bool = false) -> some View {
        VinylRecord(image: store.music.artworkImage, playing: snapshot.isPlaying, side: side, tonearm: tonearm)
    }
}

struct VinylRecord: View {
    var image: CGImage?
    var playing: Bool
    var side: CGFloat
    var tonearm: Bool = false
    @Environment(\.ambientAnimation) private var ambient
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let spinning = playing && AnimationGate(environment: ambient, reduceMotion: reduceMotion).allowed
        let disc = tonearm ? side * 0.9 : side
        ZStack(alignment: .leading) {
            Group {
                if spinning {
                    TimelineView(.animation(minimumInterval: 1 / 30)) { timeline in
                        let _ = RenderProbe.tick("music.vinyl")
                        // 33⅓ rpm: one turn every 1.8 s.
                        platter(disc, angle: timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.8) / 1.8 * 360)
                    }
                } else {
                    platter(disc, angle: 0)
                }
            }
            if tonearm { Tonearm(engaged: playing).frame(width: side, height: side).allowsHitTesting(false) }
        }
        .frame(width: side, height: side, alignment: .leading)
        .accessibilityHidden(true)
    }

    private func platter(_ disc: CGFloat, angle: Double) -> some View {
        ZStack {
            Circle().fill(RadialGradient(colors: [Color(white: 0.16), Color(white: 0.07), Color(white: 0.03)],
                                         center: .center, startRadius: disc * 0.15, endRadius: disc * 0.5))
            Grooves().stroke(Color.white.opacity(0.07), lineWidth: max(0.5, disc * 0.004))
            ZStack {
                MusicArtwork(image: image, side: disc * 0.38, cornerRadius: 0).clipShape(Circle())
                // A printed edge on the label so the turn stays visible on flat artwork.
                Circle().strokeBorder(Color.black.opacity(0.35), lineWidth: max(1, disc * 0.008)).frame(width: disc * 0.38)
                Capsule().fill(Color.white.opacity(0.35)).frame(width: disc * 0.012, height: disc * 0.06).offset(y: -disc * 0.15)
            }
            .rotationEffect(.degrees(angle))
            // Fixed light catching the vinyl; it does not turn with the record.
            Circle().fill(AngularGradient(colors: [.clear, .white.opacity(0.13), .clear, .clear, .white.opacity(0.09), .clear],
                                          center: .center, angle: .degrees(-30)))
                .mask(Circle().strokeBorder(lineWidth: disc * 0.31))
            Circle().fill(Color(white: 0.85)).frame(width: max(3, disc * 0.035))
                .overlay(Circle().fill(Color.black.opacity(0.6)).frame(width: max(1.5, disc * 0.015)))
        }
        .frame(width: disc, height: disc)
        .shadow(color: .black.opacity(0.4), radius: disc * 0.05, y: disc * 0.025)
    }
}

/// Concentric grooves between the label and the lead-in edge.
private struct Grooves: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let radius = min(rect.width, rect.height) / 2
        let center = CGPoint(x: rect.midX, y: rect.midY)
        var r = radius * 0.22
        var step = 0
        while r < radius * 0.96 {
            path.addEllipse(in: CGRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r))
            // Uneven spacing reads as separate tracks.
            r += radius * (step % 7 == 6 ? 0.045 : 0.024)
            step += 1
        }
        return path
    }
}

/// Tonearm pivoting from the top-right corner; it rests off the record when paused.
private struct Tonearm: View {
    var engaged: Bool
    var body: some View {
        GeometryReader { geometry in
            let side = min(geometry.size.width, geometry.size.height)
            let pivot = CGPoint(x: side * 0.95, y: side * 0.08)
            ZStack(alignment: .topLeading) {
                Path { path in
                    path.move(to: pivot)
                    path.addLine(to: CGPoint(x: pivot.x, y: pivot.y + side * 0.5))
                    path.addLine(to: CGPoint(x: pivot.x - side * 0.1, y: pivot.y + side * 0.66))
                }
                .stroke(LinearGradient(colors: [Color(white: 0.92), Color(white: 0.62)], startPoint: .top, endPoint: .bottom),
                        style: StrokeStyle(lineWidth: max(1.5, side * 0.022), lineCap: .round, lineJoin: .round))
                RoundedRectangle(cornerRadius: side * 0.01)
                    .fill(Color(white: 0.8))
                    .frame(width: side * 0.05, height: side * 0.08)
                    .rotationEffect(.degrees(32))
                    .position(x: pivot.x - side * 0.11, y: pivot.y + side * 0.68)
                Circle().fill(Color(white: 0.75)).frame(width: side * 0.09)
                    .overlay(Circle().fill(Color(white: 0.45)).frame(width: side * 0.035))
                    .position(pivot)
            }
            .rotationEffect(.degrees(engaged ? 0 : -16), anchor: UnitPoint(x: pivot.x / side, y: pivot.y / side))
            .animation(NovaMotion.gentle, value: engaged)
            .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
        }
    }
}

// MARK: - Compact

/// One row: cover, titles, position and play/pause; it stacks the bar under the row when narrow.
private struct CompactMusicWidget: View {
    @Bindable var store: AppStore
    var snapshot: MusicSnapshot
    var size: CGSize

    var body: some View {
        let sizeClass = WidgetSizeClass(size)
        Group {
            switch sizeClass {
            case .tiny:
                MusicTransport(store: store, snapshot: snapshot, diameter: min(28, max(16, size.height * 0.6)), skips: false)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .small:
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        MusicArtwork(image: store.music.artworkImage, side: 32, cornerRadius: 7)
                        MusicTitles(snapshot: snapshot, titleSize: 12)
                    }
                    if size.height >= 80 {
                        HStack(spacing: 8) {
                            MusicProgress(snapshot: snapshot, now: store.now, times: false)
                            MusicTransport(store: store, snapshot: snapshot, diameter: 24, skips: false)
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            case .medium, .large:
                if size.width >= 300 { row } else { stacked }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("widget.music"))
        .accessibilityValue(snapshot.title + ", " + snapshot.artist)
    }

    private var art: CGFloat { min(64, max(40, size.height * 0.36)) }

    private var row: some View {
        HStack(spacing: 14) {
            MusicArtwork(image: store.music.artworkImage, side: art, cornerRadius: art * 0.2)
                .shadow(color: .black.opacity(0.3), radius: 6, y: 3)
            MusicTitles(snapshot: snapshot, titleSize: 15)
                .frame(maxWidth: .infinity, alignment: .leading)
            MusicProgress(snapshot: snapshot, now: store.now, times: false)
                .frame(width: min(200, size.width * 0.3))
            MusicTransport(store: store, snapshot: snapshot, diameter: 34, skips: false)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var stacked: some View {
        VStack(alignment: .leading, spacing: 14) {
            Spacer(minLength: 0)
            HStack(spacing: 12) {
                MusicArtwork(image: store.music.artworkImage, side: art, cornerRadius: art * 0.2)
                    .shadow(color: .black.opacity(0.3), radius: 6, y: 3)
                MusicTitles(snapshot: snapshot, titleSize: 14, lines: 2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 12) {
                MusicProgress(snapshot: snapshot, now: store.now, times: false)
                MusicTransport(store: store, snapshot: snapshot, diameter: 32, skips: false)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
