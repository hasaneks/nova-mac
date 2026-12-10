import Foundation
import Darwin

/// Debug-only native acceptance sessions use an explicit, disposable document.
/// Release never redirects the user's persistence directory through launch arguments.
@MainActor enum DevelopmentPreview {
    static func makeStore() -> AppStore {
        #if DEBUG
        if let flag = CommandLine.arguments.firstIndex(of: "--preview-document") {
            guard flag + 1 < CommandLine.arguments.count else { preconditionFailure("Missing preview document") }
            let url = URL(fileURLWithPath: CommandLine.arguments[flag + 1])
            let parent = url.deletingLastPathComponent()
            guard parent.deletingLastPathComponent().path == "/private/tmp",
                  parent.lastPathComponent.hasPrefix("NovaPreview-"),
                  UUID(uuidString: String(parent.lastPathComponent.dropFirst("NovaPreview-".count))) != nil,
                  url.lastPathComponent == "layouts.json" else { preconditionFailure("Unsafe preview path") }
            let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
            let parentAttributes = try? FileManager.default.attributesOfItem(atPath: parent.path)
            guard attributes?[.type] as? FileAttributeType == .typeRegular,
                  (attributes?[.posixPermissions] as? NSNumber)?.intValue == 0o600,
                  (attributes?[.ownerAccountID] as? NSNumber)?.uint32Value == geteuid(),
                  (attributes?[.referenceCount] as? NSNumber)?.intValue == 1,
                  parentAttributes?[.type] as? FileAttributeType == .typeDirectory,
                  (parentAttributes?[.posixPermissions] as? NSNumber)?.intValue == 0o700,
                  (parentAttributes?[.ownerAccountID] as? NSNumber)?.uint32Value == geteuid() else { preconditionFailure("Invalid preview document") }
            return AppStore(repository: DocumentRepository(url: url))
        }
        if Bundle.main.bundleIdentifier == "com.novamac.preview" { preconditionFailure("Preview document required") }
        #endif
        return AppStore()
    }
}
