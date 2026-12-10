import SwiftUI

/// Each window owns its demand independently; closing one cannot release an
/// image still displayed by another Studio, Settings, or Ambient window.
private struct NovaBackdropDemandModifier: ViewModifier {
    var store: AppStore
    var presentation: PresentationProviderDemand
    /// False for windows that never draw the scene wallpaper (Settings): only presentation sampling is asked for.
    var backdrop: Bool
    @State private var consumerID = UUID()
    @State private var isVisible = false

    func body(content: Content) -> some View {
        content.background {
            NovaBackdropWindowVisibility { [store, consumerID, presentation, backdrop] visible in
                isVisible = visible
                if backdrop { store.setBackdropConsumer(consumerID, visible: visible) }
                store.setPresentationConsumer(consumerID, demand: visible ? presentation : nil)
            }
            .accessibilityHidden(true)
        }
        .onChange(of: presentation) { [store, consumerID] _, demand in
            store.setPresentationConsumer(consumerID, demand: isVisible ? demand : nil)
        }
    }
}

extension View {
    func novaBackdropDemand(
        store: AppStore,
        presentation: PresentationProviderDemand = .init(),
        backdrop: Bool = true
    ) -> some View {
        modifier(NovaBackdropDemandModifier(store: store, presentation: presentation, backdrop: backdrop))
    }
}
