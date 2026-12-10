import SwiftUI

struct WallpaperSettingsView: View {
    @Bindable var store: AppStore
    @State private var choosing: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.06))
                    if let image = store.wallpaperImage {
                        Image(nsImage: image).resizable().scaledToFill().frame(width: 84, height: 52)
                            .overlay(.black.opacity(store.sceneAppearance.wallpaperDim))
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    } else if store.wallpaperLoading {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "photo").foregroundStyle(.secondary)
                    }
                }.frame(width: 84, height: 52).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 8) {
                    Button {
                        choosing?.cancel()
                        choosing = Task { await store.chooseWallpaper() }
                    } label: { Label(L("wallpaper.choose"), systemImage: "folder").labelStyle(.titleAndIcon) }
                        .buttonStyle(NovaCapsuleButtonStyle(kind: .glass, large: false))
                        .disabled(store.wallpaperLoading)
                    if store.sceneAppearance.wallpaperID != nil {
                        Button { store.removeWallpaper() } label: { Label(L("wallpaper.remove"), systemImage: "xmark.circle").labelStyle(.titleAndIcon) }
                            .buttonStyle(.novaPlain(.red))
                            .disabled(store.wallpaperLoading)
                    }
                }
                Spacer(minLength: 0)
            }
            if store.sceneAppearance.wallpaperID != nil {
                HStack {
                    Text(L("wallpaper.dim")).font(.caption)
                    Spacer()
                    Text(store.sceneAppearance.wallpaperDim.formatted(.percent.locale(store.locale).precision(.fractionLength(0))))
                        .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                }
                Slider(value: Binding(get: { store.sceneAppearance.wallpaperDim }, set: { value in
                    var appearance = store.sceneAppearance; appearance.wallpaperDim = value
                    store.updateSceneAppearance(appearance)
                }), in: 0...0.8, step: 0.05).accessibilityLabel(L("wallpaper.dim"))
            }
            if let status = store.wallpaperStatus {
                HStack {
                    Text(status).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    if store.sceneAppearance.wallpaperID != nil {
                        Button { store.wallpapers.refresh() } label: { Image(systemName: "arrow.clockwise") }
                            .accessibilityLabel(L("action.refresh")).help(L("action.refresh"))
                            .disabled(store.wallpaperLoading)
                    }
                }
            } else if store.sceneAppearance.wallpaperID == nil {
                Text(L("wallpaper.empty")).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
        .onDisappear { choosing?.cancel(); choosing = nil }
    }
}
