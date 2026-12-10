import AppKit

#if DEBUG
/// Debug-only: `Nova --install-face-model <AuraFace-v1.mlpackage.zip>` runs the same verified install as the
/// download (pinned SHA-256, unpack, on-device compile) from a local archive, then quits.
@MainActor enum FaceModelProbe {
    static let flag = "--install-face-model"
    static var archive: URL? {
        guard let index = CommandLine.arguments.firstIndex(of: flag), index + 1 < CommandLine.arguments.count else { return nil }
        return URL(fileURLWithPath: CommandLine.arguments[index + 1])
    }

    static func run(_ archive: URL) {
        Task { @MainActor in
            do {
                try await FaceModelStore.shared.install(archive: archive)
                print("face model installed at \(FaceModelStore.compiledURL.path)")
                exit(0)
            } catch {
                print("face model install failed: \(error)")
                exit(1)
            }
        }
    }
}
#endif
