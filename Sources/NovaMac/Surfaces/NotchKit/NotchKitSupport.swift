import SwiftUI

/// A scroll view on the live notch; a clipped stack in previews and gallery renders,
/// which cannot draw AppKit-backed scroll views.
struct NotchScroll<Content: View>: View {
    var axis: Axis = .vertical
    @ViewBuilder var content: Content
    @Environment(\.notchControls) private var controls
    /// A horizontal strip wider than its frame; while it is, the panel's tab swipe leaves it alone.
    @State private var overflows = false

    var body: some View {
        if controls.previewOnly {
            content
                .fixedSize(horizontal: axis == .horizontal, vertical: axis == .vertical)
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
                .clipped()
        } else if axis == .horizontal {
            ScrollView(.horizontal) { content }
                .scrollIndicators(.never)
                .onScrollGeometryChange(for: Bool.self) { geometry in
                    geometry.contentSize.width > geometry.containerSize.width + 1
                } action: { _, overflowing in
                    overflows = overflowing
                }
                .background(NotchHorizontalScrollClaim(active: overflows).accessibilityHidden(true))
        } else {
            ScrollView(.vertical) { content }
                .scrollIndicators(.automatic)
        }
    }
}

extension View {
    /// File drops on the live notch only; previews never accept drops.
    @ViewBuilder func notchFileDrop(_ active: Bool, perform: @escaping ([URL]) -> Bool,
                                    targeted: @escaping (Bool) -> Void) -> some View {
        if active {
            dropDestination(for: URL.self) { urls, _ in
                let files = urls.filter(\.isFileURL)
                return files.isEmpty ? false : perform(files)
            } isTargeted: { targeted($0) }
        } else {
            self
        }
    }
}
