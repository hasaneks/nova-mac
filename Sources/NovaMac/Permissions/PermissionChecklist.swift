import AppKit
import SwiftUI

/// One row per grant: the grant's tile, name and first reason, and the one action its state allows
/// ("Allow" opens the primer, a refused grant opens System Settings, a granted one shows a check).
/// Put it inside a `NovaCard`; rows are separated by hairlines.
struct PermissionChecklist: View {
    let kinds: [PermissionKind]
    var tint: Color = .accentColor
    private var center: PermissionCenter { .shared }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(kinds.enumerated()), id: \.element) { index, kind in
                if index > 0 { Divider().padding(.leading, 50) }
                PermissionRow(kind: kind, state: center.state(for: kind), tint: tint)
                    .novaRiseIn(index)
            }
        }
        .task { await center.refresh(kinds) }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await center.refresh(kinds) }
        }
    }
}

private struct PermissionRow: View {
    let kind: PermissionKind
    let state: PermissionState
    let tint: Color
    private var center: PermissionCenter { .shared }

    var body: some View {
        HStack(spacing: 14) {
            NovaIconTile(symbol: kind.symbol, color: kind.tint, size: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(L(kind.titleKey)).font(.system(size: 13.5, weight: .semibold))
                Text(L(kind.reasonKeys[0])).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            trailing
                .animation(.spring(response: 0.4, dampingFraction: 0.7), value: state)
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var trailing: some View {
        switch PermissionPrimerStep.resolve(state) {
        case .done:
            Label(L("permission.granted"), systemImage: "checkmark.circle.fill")
                .labelStyle(.titleAndIcon)
                .font(.system(size: 12, weight: .semibold)).foregroundStyle(.green)
                .symbolEffect(.bounce, value: state)
                .transition(.scale.combined(with: .opacity))
        case .prime:
            Button(L("permission.allow")) { center.prime(kind) }
                .buttonStyle(.novaProminent(tint, large: false))
                .transition(.scale.combined(with: .opacity))
        case .openSettings:
            Button { NSWorkspace.shared.open(kind.settingsURL) } label: {
                Label(L("permission.settingsShort"), systemImage: "arrow.up.forward")
            }
            .buttonStyle(NovaCapsuleButtonStyle(kind: .glass, large: false))
            .transition(.scale.combined(with: .opacity))
        }
    }
}
