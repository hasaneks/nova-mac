import AppKit
import SwiftUI

// Building blocks of the Connections page: the status strip's cards, status pills, the live
// now-playing card and the weather preview.

/// The page's four connections, in page order; also the scroll targets of the status strip.
enum IntegrationSection: String, CaseIterable, Identifiable {
    case music, notes, ai, weather
    var id: String { rawValue }
    var titleKey: String {
        switch self {
        case .music: "widget.music"
        case .notes: "notes.appleNotes"
        case .ai: "widget.ai"
        case .weather: "widget.weather"
        }
    }
    var symbol: String {
        switch self {
        case .music: "music.note"
        case .notes: "note.text"
        case .ai: "sparkles"
        case .weather: "cloud.sun.fill"
        }
    }
    var color: Color {
        switch self {
        case .music: .pink
        case .notes: Color(red: 0.98, green: 0.72, blue: 0.08)
        case .ai: .purple
        case .weather: .blue
        }
    }
}

/// How far a connection is from working, with the short label shown next to its dot.
struct IntegrationHealth: Equatable {
    enum Level { case connected, waiting, attention, off }
    var level: Level
    var label: String
    /// Overrides the level's color (a denied player reads red, not orange).
    var tint: Color? = nil

    var color: Color {
        if let tint { return tint }
        return switch level {
        case .connected: Color.green
        case .waiting: Color.blue
        case .attention: Color.orange
        case .off: Color.secondary
        }
    }
}

/// A colored dot that breathes while the connection is still on its way.
struct IntegrationStatusDot: View {
    var health: IntegrationHealth
    var size: CGFloat = 8
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulse = false

    var body: some View {
        Circle().fill(health.color)
            .frame(width: size, height: size)
            .background {
                if health.level != .off {
                    Circle().fill(health.color.opacity(0.35))
                        .scaleEffect(pulse && health.level == .waiting ? 2.2 : 1.7)
                        .opacity(pulse && health.level == .waiting ? 0 : 0.6)
                }
            }
            .onAppear(perform: startPulse)
            .onChange(of: health.level) { _, _ in startPulse() }
            .accessibilityHidden(true)
    }

    private func startPulse() {
        pulse = false
        guard health.level == .waiting, !reduceMotion else { return }
        withAnimation(.easeOut(duration: 1.4).repeatForever(autoreverses: false)) { pulse = true }
    }
}

/// Dot and short label in a tinted capsule, like a status badge in iOS Settings.
struct IntegrationStatusPill: View {
    var health: IntegrationHealth
    var body: some View {
        HStack(spacing: 5) {
            IntegrationStatusDot(health: health, size: 6)
            Text(health.label).lineLimit(1)
                .contentTransition(.interpolate)
        }
        .font(.system(size: 11.5, weight: .medium))
        .foregroundStyle(health.level == .off ? Color.secondary : health.color)
        .padding(.horizontal, 9).frame(height: 22)
        .background(Capsule().fill((health.level == .off ? Color.primary : health.color).opacity(health.level == .off ? 0.06 : 0.12)))
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: health)
    }
}

/// One card of the top strip: the connection's tile, its name and its state. A click jumps to its card.
struct IntegrationStatusCard: View {
    var section: IntegrationSection
    var health: IntegrationHealth
    var theme: Theme
    var action: () -> Void
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top) {
                    NovaIconTile(symbol: section.symbol, color: section.color, size: 30)
                    Spacer(minLength: 4)
                    IntegrationStatusDot(health: health)
                        .padding(.top, 4)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(L(section.titleKey)).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                        .foregroundStyle(.primary)
                    Text(health.label).font(.system(size: 11.5, weight: .medium)).lineLimit(1)
                        .foregroundStyle(health.level == .off ? Color.secondary : health.color)
                        .contentTransition(.interpolate)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background { NovaCardSurface(theme: theme, cornerRadius: 16) }
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(health.color.opacity(health.level == .off ? 0 : (hovering ? 0.5 : 0.22)), lineWidth: 1)
            }
            .scaleEffect(hovering && !reduceMotion ? 1.025 : 1)
            .shadow(color: .black.opacity(hovering ? 0.12 : 0), radius: 10, y: 4)
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(IntegrationPressStyle())
        .onHover { hovering = $0 }
        .animation(.spring(response: 0.3, dampingFraction: 0.75), value: hovering)
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: health)
        .accessibilityLabel(L(section.titleKey))
        .accessibilityValue(health.label)
    }
}

/// Shrinks a little while pressed.
private struct IntegrationPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(response: 0.22, dampingFraction: 0.7), value: configuration.isPressed)
            .focusEffectDisabled()
    }
}

/// The track a player reports now: artwork, title, artist and the player, with a live waveform while it plays.
struct IntegrationNowPlayingCard: View {
    var music: MusicProvider
    var snapshot: MusicSnapshot
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 12) {
            artwork
            VStack(alignment: .leading, spacing: 2) {
                Text(snapshot.title.isEmpty ? L("music.noTrack") : snapshot.title)
                    .font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    .contentTransition(.opacity)
                Text(snapshot.artist).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                    .contentTransition(.opacity)
            }
            Spacer(minLength: 8)
            if !music.playerName.isEmpty {
                Text(music.playerName).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).lineLimit(1)
                    .padding(.horizontal, 8).frame(height: 20)
                    .background(Capsule().fill(Color.primary.opacity(0.06)))
            }
            Image(systemName: snapshot.isPlaying ? "waveform" : "pause.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(IntegrationSection.music.color)
                .symbolEffect(.variableColor.iterative.dimInactiveLayers, isActive: snapshot.isPlaying && !reduceMotion)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 22)
                .accessibilityLabel(L(snapshot.isPlaying ? "music.play" : "music.pause"))
        }
        .padding(10)
        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(LinearGradient(colors: [IntegrationSection.music.color.opacity(0.14), IntegrationSection.music.color.opacity(0.04)],
                                     startPoint: .leading, endPoint: .trailing))
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: snapshot.title)
        .accessibilityElement(children: .combine)
    }

    private var artwork: some View {
        Group {
            if let image = music.artworkImage {
                Image(decorative: image, scale: 1).resizable().scaledToFill()
            } else {
                LinearGradient(colors: [.pink, .orange], startPoint: .topLeading, endPoint: .bottomTrailing)
                    .overlay(Image(systemName: "music.note").font(.system(size: 18, weight: .semibold)).foregroundStyle(.white))
            }
        }
        .frame(width: 44, height: 44)
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .shadow(color: .black.opacity(0.15), radius: 4, y: 2)
        .accessibilityHidden(true)
    }
}

/// The weather card exactly as the desktop shows it, on a sky backdrop; empty states stay empty.
struct IntegrationWeatherPreview: View {
    @Bindable var store: AppStore

    var body: some View {
        // The card at a medium desktop size, floating on a sky backdrop.
        WeatherWidgetView(store: store, size: CGSize(width: 340, height: 160))
            .padding(16)
            .frame(width: 340, height: 160)
            .background {
                RoundedRectangle(cornerRadius: 20, style: .continuous).fill(.black.opacity(0.22))
                    .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(.white.opacity(0.16), lineWidth: 0.75))
            }
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .shadow(color: .black.opacity(0.25), radius: 14, y: 6)
            .frame(maxWidth: .infinity)
            .frame(height: 200)
            .background {
                LinearGradient(colors: [Color(red: 0.24, green: 0.45, blue: 0.86), Color(red: 0.42, green: 0.32, blue: 0.78)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.14), lineWidth: 0.75))
            .environment(\.colorScheme, .dark)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(L("widget.preview"))
    }
}
