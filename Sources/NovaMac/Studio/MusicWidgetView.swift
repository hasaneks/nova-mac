import SwiftUI

struct MusicWidgetView: View {
    @Bindable var store: AppStore
    var size: CGSize

    var body: some View {
        if let snapshot = store.music.snapshot, store.music.status == .ready {
            switch WidgetSizeClass(size) {
            case .tiny:
                artwork(side: min(size.width, size.height))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .help(snapshot.title + " · " + snapshot.artist)
            case .small:
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        artwork(side: 34)
                        titles(snapshot, titleSize: 13)
                    }
                    if size.height >= 80 { controls(snapshot, scale: 0.8) }
                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            case .medium where size.width < size.height * 1.35, .large where size.width < size.height * 1.35:
                // Square card: cover and play on top, titles and position under them.
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .top) {
                        artwork(side: size.height >= 250 ? size.height * 0.5 : min(84, size.height * 0.48))
                        Spacer(minLength: 8)
                        if snapshot.canControl {
                            Button { store.music.control(.playPause) } label: {
                                Image(systemName: snapshot.isPlaying ? "pause.fill" : "play.fill")
                                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(.black)
                                    .frame(width: 34, height: 34).background(.white, in: Circle())
                            }
                            .buttonStyle(.widgetPress)
                            .accessibilityLabel(L(snapshot.isPlaying ? "music.pause" : "music.play"))
                        }
                    }
                    Spacer(minLength: 0)
                    titles(snapshot, titleSize: 15)
                    MusicLiveTime(snapshot: snapshot, fallback: store.now) { now in
                        if let duration = snapshot.duration, duration > 0, let position = snapshot.position(at: now) {
                            ProgressBar(value: position / duration, color: .white, height: 4).padding(.top, 4)
                        }
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            case .medium, .large:
                let side = max(56, min(size.height - 8, size.width * 0.42, 190))
                HStack(spacing: 16) {
                    artwork(side: side)
                    VStack(alignment: .leading, spacing: 10) {
                        Text(store.music.playerName)
                            .font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                        titles(snapshot, titleSize: min(22, max(15, side * 0.14)))
                        Spacer(minLength: 0)
                        if side >= 90 { progress(snapshot) }
                        controls(snapshot, scale: 1)
                    }.frame(maxWidth: .infinity, maxHeight: side, alignment: .leading)
                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
        } else {
            WidgetEmptyState(kind: .music, status: L(store.music.status == .ready ? "music.noTrack" : "provider." + store.music.status.rawValue), size: size)
        }
    }

    private func progress(_ snapshot: MusicSnapshot) -> some View {
        MusicLiveTime(snapshot: snapshot, fallback: store.now) { now in progressBar(snapshot, now: now) }
    }

    @ViewBuilder private func progressBar(_ snapshot: MusicSnapshot, now: Date) -> some View {
        if let duration = snapshot.duration, duration > 0, let position = snapshot.position(at: now) {
            VStack(spacing: 4) {
                ProgressBar(value: position / duration, color: .white, height: 4)
                HStack {
                    Text(Self.clock(position)); Spacer(); Text("-" + Self.clock(max(0, duration - position)))
                }
                .font(.system(size: 10, weight: .medium)).monospacedDigit().foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(L("music.progress"))
            .accessibilityValue(Self.clock(position) + " / " + Self.clock(duration))
        }
    }

    private static func clock(_ seconds: TimeInterval) -> String {
        let value = Int(seconds.rounded(.down))
        return String(format: "%d:%02d", value / 60, value % 60)
    }

    private func titles(_ snapshot: MusicSnapshot, titleSize: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(snapshot.title).font(.system(size: titleSize, weight: .semibold)).lineLimit(2)
            Text(snapshot.artist).font(.system(size: max(11, titleSize * 0.66))).foregroundStyle(.secondary).lineLimit(1)
        }
    }

    @ViewBuilder private func controls(_ snapshot: MusicSnapshot, scale: CGFloat) -> some View {
        if snapshot.canControl { playerButtons(snapshot, scale: scale) } else { BrowserControlHint() }
    }

    private func playerButtons(_ snapshot: MusicSnapshot, scale: CGFloat) -> some View {
        HStack(spacing: 22 * scale) {
            Button { store.music.control(.previous) } label: {
                Image(systemName: "backward.fill").font(.system(size: 17 * scale)).frame(width: 30, height: 30).contentShape(Rectangle())
            }.accessibilityLabel(L("music.previous"))
            Button { store.music.control(.playPause) } label: {
                Image(systemName: snapshot.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 17 * scale, weight: .semibold))
                    .foregroundStyle(.black)
                    .frame(width: 40 * scale, height: 40 * scale)
                    .background(.white, in: Circle())
            }.accessibilityLabel(L(snapshot.isPlaying ? "music.pause" : "music.play"))
            Button { store.music.control(.next) } label: {
                Image(systemName: "forward.fill").font(.system(size: 17 * scale)).frame(width: 30, height: 30).contentShape(Rectangle())
            }.accessibilityLabel(L("music.next"))
        }.buttonStyle(.widgetPress)
    }

    @ViewBuilder private func artwork(side: CGFloat) -> some View {
        Group {
            if let image = store.music.artworkImage {
                Image(decorative: image, scale: 1).resizable().scaledToFill()
            } else {
                LinearGradient(colors: [Color(red: 0.94, green: 0.58, blue: 0.66), Color(red: 0.54, green: 0.36, blue: 0.96)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                    .overlay(Image(systemName: "music.note").font(.system(size: side * 0.32)).foregroundStyle(.white.opacity(0.85)))
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: side * 0.14))
        .shadow(color: .black.opacity(0.25), radius: side * 0.06, y: side * 0.03)
        .accessibilityHidden(true)
    }
}

/// Artwork-derived backdrop: the cover, heavily blurred and darkened, fills the card.
struct MusicBackdrop: View {
    var image: CGImage?
    var cornerRadius: Double
    var body: some View {
        ZStack {
            Color(red: 0.14, green: 0.11, blue: 0.27)
            if let image {
                Image(decorative: image, scale: 1).resizable().scaledToFill()
                    .blur(radius: 40).saturation(1.3).opacity(0.85)
            } else {
                LinearGradient(colors: [Color(red: 0.23, green: 0.16, blue: 0.42), Color(red: 0.09, green: 0.07, blue: 0.16)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            }
            Color.black.opacity(0.28)
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
        .accessibilityHidden(true)
    }
}

extension MusicSource {
    /// Product names are not translated.
    var displayName: String {
        MusicPlayer(source: self)?.displayName ?? ""
    }
}

/// Browser playback is readable without extra setup; controls need the browser's JavaScript-from-Apple-Events
/// setting. The exact menu path lives in Settings › connections ("How?").
struct BrowserControlHint: View {
    var body: some View {
        Label(L("music.player.status.javaScriptOff"), systemImage: "hand.tap")
            .font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).lineLimit(1)
            .help(L("music.howto.title"))
            .accessibilityHint(L("music.howto.title"))
    }
}
