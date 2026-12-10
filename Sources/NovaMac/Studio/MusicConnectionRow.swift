import AppKit
import SwiftUI

/// One installed player: icon, name, status chip and the single action that moves it toward Ready.
struct MusicPlayerConnectionRow: View {
    let music: MusicProvider
    let row: MusicProvider.PlayerRow
    /// The scene's accent, for the one prominent action.
    var accent: Color = .accentColor
    @State private var showsHelp = false
    @State private var confirmsLaunch = false

    var body: some View {
        HStack(spacing: 12) {
            icon
            VStack(alignment: .leading, spacing: 1) {
                Text(row.player.displayName).font(.system(size: 13, weight: .semibold))
                if music.activePlayer == row.player, let track = music.snapshot?.title, !track.isEmpty {
                    Text(track).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            chip
            action.frame(minWidth: 96, alignment: .trailing)
        }
        .padding(.vertical, 2)
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: row)
        .accessibilityElement(children: .contain)
        .confirmationDialog(L("music.player.launchTitle").replacingOccurrences(of: "%@", with: row.player.displayName),
                            isPresented: $confirmsLaunch, titleVisibility: .visible) {
            Button(L("music.player.launchAndAllow")) { music.launchAndRequestAccess(row.player) }
            Button(L("action.cancel"), role: .cancel) {}
        }
    }

    private var icon: some View {
        Group {
            if let url = MusicProvider.applicationURL(row.player) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable()
            } else {
                Image(systemName: "music.note").foregroundStyle(.secondary)
            }
        }
        .frame(width: 30, height: 30)
        .shadow(color: .black.opacity(0.12), radius: 2, y: 1)
        .accessibilityHidden(true)
    }

    private var statusText: String {
        let base = L("music.player.status." + row.status.key)
        if case .failed(let reason) = row.status { return base + " · " + L("music.player.reason." + reason.rawValue) }
        return base
    }

    private var tint: Color {
        switch row.status {
        case .ready: .green
        case .permissionRequired, .javaScriptOff: .orange
        case .denied, .failed: .red
        case .unknown, .notRunning: .secondary
        }
    }

    private var level: IntegrationHealth.Level {
        switch row.status {
        case .ready: .connected
        case .permissionRequired, .javaScriptOff, .denied, .failed: .attention
        case .unknown, .notRunning: .off
        }
    }

    private var chip: some View {
        IntegrationStatusPill(health: .init(level: row.isBusy ? .waiting : level, label: statusText,
                                                     tint: level == .attention ? tint : nil))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(row.player.displayName + ", " + statusText)
    }

    @ViewBuilder private var action: some View {
        if row.isBusy {
            ProgressView().controlSize(.small).accessibilityLabel(L("provider.connecting"))
        } else {
            switch row.status {
            case .unknown, .permissionRequired:
                Button(L("music.player.allow")) {
                    let player = row.player
                    PermissionCenter.shared.prime(.automation, request: { music.requestAccess(player) })
                }
                .buttonStyle(.novaProminent(accent, large: false))
            case .notRunning:
                Button(L("music.player.allow")) { confirmsLaunch = true }
                    .buttonStyle(NovaCapsuleButtonStyle(kind: .glass, large: false))
            case .denied:
                Button(L("music.player.openSettings")) { music.openAutomationSettings() }
                    .buttonStyle(NovaCapsuleButtonStyle(kind: .glass, large: false))
            case .javaScriptOff:
                Button(L("music.player.how")) { showsHelp = true }
                    .buttonStyle(NovaCapsuleButtonStyle(kind: .glass, large: false))
                    .popover(isPresented: $showsHelp, arrowEdge: .bottom) { JavaScriptSteps(player: row.player) }
            case .ready:
                Image(systemName: "checkmark.circle.fill").font(.system(size: 18)).foregroundStyle(.green)
                    .symbolEffect(.bounce, value: row.status)
                    .accessibilityHidden(true)
            case .failed(.notScriptable):
                EmptyView()
            case .failed:
                Button { music.refresh() } label: { Label(L("action.refresh"), systemImage: "arrow.clockwise") }
                    .buttonStyle(NovaCircleButtonStyle(size: 30))
                    .accessibilityLabel(L("action.refresh"))
            }
        }
    }
}

/// Exact menu path that turns on "Allow JavaScript from Apple Events" for this browser.
private struct JavaScriptSteps: View {
    let player: MusicPlayer

    private var steps: [String] {
        switch player.family {
        case .safari: [L("music.howto.safari.1"), L("music.howto.safari.2")]
        default: [L("music.howto.chromium")]
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(L("music.howto.title"), systemImage: "curlybraces").font(.headline)
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(String(index + 1)).font(.caption.weight(.semibold)).frame(width: 18, height: 18)
                        .background(.tint.opacity(0.15), in: Circle())
                        .accessibilityHidden(true)
                    Text(step).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(16)
        .frame(width: 320, alignment: .leading)
    }
}
