import AppKit
import UniformTypeIdentifiers

/// Invoke only from an explicit import/export UI action. Never changes AppStore/document state.
@MainActor
enum LayoutTemplateIO {
    static func chooseImport() async throws -> LayoutTemplate? {
        let panel = NSOpenPanel()
        panel.title = L("template.import")
        panel.allowedContentTypes = [.json]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        let response = await withCheckedContinuation { continuation in
            panel.begin { continuation.resume(returning: $0) }
        }
        guard response == .OK, let url = panel.url else { return nil }
        return try await Task.detached(priority: .userInitiated) {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            return try LayoutTemplateCodec.read(from: url)
        }.value
    }
    static func chooseExport(mode: Mode) async throws -> Bool {
        // Validate and redact before presenting the save panel, and before touching a destination.
        let data = try await Task.detached(priority: .userInitiated) {
            try LayoutTemplateCodec.export(mode: mode)
        }.value
        let panel = NSSavePanel()
        panel.title = L("template.export")
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "Nova.novalayout.json"
        let response = await withCheckedContinuation { continuation in
            panel.begin { continuation.resume(returning: $0) }
        }
        guard response == .OK, let url = panel.url else { return false }
        try await Task.detached(priority: .userInitiated) {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            try data.write(to: url, options: .atomic)
        }.value
        return true
    }
}
