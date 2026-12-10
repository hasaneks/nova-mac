import Foundation

public enum LayoutTemplateError: Error, Equatable, Sendable {
    case tooLarge, malformed, unsupportedSchema, invalidLayout, invalidDisplayBindings
}
public struct TemplateWidget: Codable, Equatable, Sendable {
    public let id: UUID
    public let kind: WidgetKind
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double
    public let opacity: Double
    public let theme: Theme?
    public var clock: ClockPreferences? = nil
    public var presentation: WidgetPresentation? = nil
}
public struct TemplateDisplayLayout: Codable, Equatable, Sendable {
    public let widgets: [TemplateWidget]
    public let privacyEnabled: Bool
}
public struct TemplateScene: Codable, Equatable, Sendable {
    public let id: UUID
    public let name: String
    public let nameKey: String?
    public let layouts: [String: TemplateDisplayLayout]
    public let appearance: SceneAppearance
}
public struct LayoutTemplate: Codable, Equatable, Sendable {
    public let format: String
    public let schemaVersion: Int
    public let name: String
    public let nameKey: String?
    public let theme: Theme
    public let scenes: [TemplateScene]
    public let selectedSceneID: UUID
    public var displaySlots: [String] { Set(scenes.flatMap { $0.layouts.keys }).sorted() }

    public func validate() throws {
        guard format == "nova-layout", schemaVersion == 1 else { throw LayoutTemplateError.unsupportedSchema }
        guard validLabel(name), validKey(nameKey), !scenes.isEmpty, scenes.count <= 100,
              Set(scenes.map(\.id)).count == scenes.count,
              scenes.contains(where: { $0.id == selectedSceneID }), displaySlots.count <= 32 else {
            throw LayoutTemplateError.invalidLayout
        }
        var widgetIDs = Set<UUID>()
        for scene in scenes {
            guard validLabel(scene.name), validKey(scene.nameKey), scene.layouts.count <= 32 else {
                throw LayoutTemplateError.invalidLayout
            }
            do { try scene.appearance.validate() } catch { throw LayoutTemplateError.invalidLayout }
            guard scene.appearance.wallpaperID == nil else { throw LayoutTemplateError.invalidLayout }
            for (slot, layout) in scene.layouts {
                guard (1...32).contains(Int(slot.dropFirst(8)) ?? 0),
                      slot == "display-\(Int(slot.dropFirst(8)) ?? 0)", layout.widgets.count <= 100 else {
                    throw LayoutTemplateError.invalidLayout
                }
                for widget in layout.widgets {
                    if let clock = widget.clock { do { try clock.validate() } catch { throw LayoutTemplateError.invalidLayout } }
                    guard widgetIDs.insert(widget.id).inserted,
                          [widget.x, widget.y, widget.width, widget.height, widget.opacity].allSatisfy(\.isFinite),
                          (0.12...1).contains(widget.width), (0.12...1).contains(widget.height),
                          (0...1 - widget.width).contains(widget.x), (0...1 - widget.height).contains(widget.y),
                          (0.2...1).contains(widget.opacity) else { throw LayoutTemplateError.invalidLayout }
                }
            }
        }
    }
    /// Every anonymous slot must be explicitly mapped to a distinct, user-chosen display.
    /// No screen lookup, default display, provider configuration or document mutation occurs here.
    public func instantiate(displayBindings: [String: String]) throws -> Mode {
        try validate()
        guard Set(displayBindings.keys) == Set(displaySlots),
              Set(displayBindings.values).count == displayBindings.count,
              displayBindings.values.allSatisfy({ !$0.isEmpty && $0.count <= 256 &&
                  !$0.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) }) else {
            throw LayoutTemplateError.invalidDisplayBindings
        }
        var selected: UUID?
        let rebound = scenes.map { source -> Scene in
            let newID = UUID()
            if source.id == selectedSceneID { selected = newID }
            let layouts = Dictionary(uniqueKeysWithValues: source.layouts.map { slot, layout in
                (displayBindings[slot]!, DisplayLayout(widgets: layout.widgets.map { widget in
                    WidgetInstance(kind: widget.kind, x: widget.x, y: widget.y,
                                   width: widget.width, height: widget.height,
                                   opacity: widget.opacity, theme: widget.theme, presentation: widget.presentation ?? .card, clock: widget.clock ?? .init())
                }, privacyEnabled: layout.privacyEnabled))
            })
            return Scene(id: newID, name: source.name, nameKey: source.nameKey,
                         layouts: layouts, appearance: source.appearance)
        }
        var mode = Mode(name: name, nameKey: nameKey, theme: theme,
                        accent: rebound.first(where: { $0.id == selected })?.appearance.accent.rawValue ?? "blue",
                        scenes: rebound, selectedSceneID: selected)
        try mode.validate()
        return mode
    }
    private func validLabel(_ value: String) -> Bool {
        value.count <= 100 && !value.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
    }
    private func validKey(_ value: String?) -> Bool {
        value == nil || (value!.count <= 256 && !value!.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains))
    }
}
public enum LayoutTemplateCodec {
    public static let maximumBytes = 5_000_000
    public static func export(mode: Mode) throws -> Data {
        var checked = mode
        try checked.validate()
        let sourceDisplays = Set(checked.scenes.flatMap { $0.layouts.keys }).sorted()
        guard sourceDisplays.count <= 32 else { throw LayoutTemplateError.invalidLayout }
        let slots = Dictionary(uniqueKeysWithValues: sourceDisplays.enumerated().map { ($0.element, "display-\($0.offset + 1)") })
        var selected: UUID?
        let scenes = checked.scenes.map { scene -> TemplateScene in
            let id = UUID()
            if scene.id == checked.selectedSceneID { selected = id }
            let layouts = Dictionary(uniqueKeysWithValues: scene.layouts.map { display, layout in
                (slots[display]!, TemplateDisplayLayout(widgets: layout.widgets.map { widget in
                    TemplateWidget(id: UUID(), kind: widget.kind, x: widget.x, y: widget.y,
                                   width: widget.width, height: widget.height, opacity: widget.opacity, theme: widget.theme, clock: widget.kind == .clock ? widget.clock : nil, presentation: widget.presentation)
                }, privacyEnabled: layout.privacyEnabled))
            })
            var appearance = scene.appearance; appearance.wallpaperID = nil
            return TemplateScene(id: id, name: scene.name, nameKey: scene.nameKey, layouts: layouts, appearance: appearance)
        }
        let template = LayoutTemplate(format: "nova-layout", schemaVersion: 1, name: checked.name,
                                      nameKey: checked.nameKey, theme: checked.theme, scenes: scenes, selectedSceneID: selected!)
        try template.validate()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(template)
        guard data.count <= maximumBytes else { throw LayoutTemplateError.tooLarge }
        return data
    }
    public static func decode(_ data: Data) throws -> LayoutTemplate {
        guard data.count <= maximumBytes else { throw LayoutTemplateError.tooLarge }
        do {
            try rejectDuplicateObjectKeys(data)
            // Reject unknown keys rather than letting Codable silently discard sensitive/config fields.
            try checkShape(JSONSerialization.jsonObject(with: data))
            let template = try JSONDecoder().decode(LayoutTemplate.self, from: data)
            try template.validate()
            return template
        } catch let error as LayoutTemplateError { throw error }
        catch { throw LayoutTemplateError.malformed }
    }
    public static func read(from url: URL) throws -> LayoutTemplate {
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard values.isRegularFile == true else { throw LayoutTemplateError.malformed }
        if let size = values.fileSize, size > maximumBytes { throw LayoutTemplateError.tooLarge }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var data = Data()
        while let chunk = try handle.read(upToCount: min(65_536, maximumBytes - data.count + 1)), !chunk.isEmpty {
            data.append(chunk)
            guard data.count <= maximumBytes else { throw LayoutTemplateError.tooLarge }
        }
        return try decode(data)
    }
    private static func dictionary(_ value: Any, allowed: Set<String>) throws -> [String: Any] {
        guard let object = value as? [String: Any], Set(object.keys).isSubset(of: allowed) else {
            throw LayoutTemplateError.malformed
        }
        return object
    }
    private struct ObjectScope {
        let isObject: Bool
        var expectingKey: Bool
        var keys: Set<String> = []
    }
    /// Foundation parses syntax afterward; this lexical pass rejects repeated object keys,
    /// including escaped spellings, so different JSON decoders cannot choose different values.
    private static func rejectDuplicateObjectKeys(_ data: Data) throws {
        let bytes = Array(data)
        let decoder = JSONDecoder()
        var scopes: [ObjectScope] = []
        var index = 0
        while index < bytes.count {
            switch bytes[index] {
            case 0x7B, 0x5B: // { [
                guard scopes.count < 512 else { throw LayoutTemplateError.malformed }
                let object = bytes[index] == 0x7B
                scopes.append(.init(isObject: object, expectingKey: object))
            case 0x7D, 0x5D: // } ]
                guard let scope = scopes.popLast(), scope.isObject == (bytes[index] == 0x7D) else {
                    throw LayoutTemplateError.malformed
                }
            case 0x2C: // ,
                if let last = scopes.indices.last, scopes[last].isObject { scopes[last].expectingKey = true }
            case 0x22: // quoted key or value
                let start = index
                index += 1
                while index < bytes.count && bytes[index] != 0x22 {
                    if bytes[index] == 0x5C { index += 1 }
                    index += 1
                }
                guard index < bytes.count else { throw LayoutTemplateError.malformed }
                if let last = scopes.indices.last, scopes[last].isObject, scopes[last].expectingKey {
                    let key = try decoder.decode(String.self, from: Data(bytes[start...index]))
                    guard scopes[last].keys.insert(key).inserted else { throw LayoutTemplateError.malformed }
                    scopes[last].expectingKey = false
                }
            default: break
            }
            index += 1
        }
        guard scopes.isEmpty else { throw LayoutTemplateError.malformed }
    }
    private static func checkShape(_ value: Any) throws {
        let root = try dictionary(value, allowed: ["format", "schemaVersion", "name", "nameKey", "theme", "scenes", "selectedSceneID"])
        guard let scenes = root["scenes"] as? [Any], scenes.count <= 100 else { throw LayoutTemplateError.malformed }
        for value in scenes {
            let scene = try dictionary(value, allowed: ["id", "name", "nameKey", "layouts", "appearance"])
            _ = try dictionary(scene["appearance"] ?? NSNull(), allowed: ["accent", "background", "cornerRadius", "textScale", "wallpaperDim"])
            guard let layouts = scene["layouts"] as? [String: Any], layouts.count <= 32 else { throw LayoutTemplateError.malformed }
            for value in layouts.values {
                let layout = try dictionary(value, allowed: ["widgets", "privacyEnabled"])
                guard let widgets = layout["widgets"] as? [Any], widgets.count <= 100 else { throw LayoutTemplateError.malformed }
                for widget in widgets {
                    let fields = try dictionary(widget, allowed: ["id", "kind", "x", "y", "width", "height", "opacity", "theme", "clock", "presentation", "style"])
                    if let clock = fields["clock"], !(clock is NSNull) {
                        _ = try dictionary(clock, allowed: ["format", "timezoneIdentifier", "showDate", "showSeconds", "typography", "weight", "sizeScale", "worldZones"])
                    }
                }
            }
        }
    }
}
