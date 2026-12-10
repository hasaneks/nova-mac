import Foundation

public enum SceneAccent: String, Codable, CaseIterable, Sendable { case blue, purple, mint, orange }
public enum SceneBackground: String, Codable, CaseIterable, Sendable { case landscape, gradient, solid }

public struct SceneAppearance: Codable, Equatable, Sendable {
    public var accent: SceneAccent
    public var background: SceneBackground
    public var cornerRadius: Double
    public var textScale: Double
    public var wallpaperID: UUID?
    public var wallpaperDim: Double
    public init(accent: SceneAccent = .blue, background: SceneBackground = .gradient,
                cornerRadius: Double = 22, textScale: Double = 1, wallpaperID: UUID? = nil, wallpaperDim: Double = 0.2) {
        self.accent = accent; self.background = background
        self.cornerRadius = cornerRadius; self.textScale = textScale
        self.wallpaperID = wallpaperID; self.wallpaperDim = wallpaperDim
    }
    private enum CodingKeys: String, CodingKey { case accent, background, cornerRadius, textScale, wallpaperID, wallpaperDim }
    public init(from decoder: Decoder) throws {
        let v = try decoder.container(keyedBy: CodingKeys.self)
        accent = try v.decode(SceneAccent.self, forKey: .accent)
        background = try v.decode(SceneBackground.self, forKey: .background)
        cornerRadius = try v.decode(Double.self, forKey: .cornerRadius)
        textScale = try v.decode(Double.self, forKey: .textScale)
        wallpaperID = try v.decodeIfPresent(UUID.self, forKey: .wallpaperID)
        wallpaperDim = v.contains(.wallpaperDim) ? try v.decode(Double.self, forKey: .wallpaperDim) : 0.2
        try validate()
    }
    public func validate() throws {
        guard cornerRadius.isFinite, textScale.isFinite, wallpaperDim.isFinite, (0...0.8).contains(wallpaperDim),
              (0...40).contains(cornerRadius), (0.8...1.4).contains(textScale) else {
            throw DocumentError.invalid
        }
    }
}

public struct Scene: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var nameKey: String?
    public var layouts: [String: DisplayLayout]
    public var appearance: SceneAppearance
    public init(id: UUID = UUID(), name: String = "", nameKey: String? = "scene.main",
                layouts: [String: DisplayLayout] = [:], appearance: SceneAppearance = .init()) {
        self.id = id; self.name = name; self.nameKey = nameKey
        self.layouts = layouts; self.appearance = appearance
    }
    public mutating func validate() throws {
        try appearance.validate()
        guard name.count <= 100, !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
              (nameKey?.count ?? 0) <= 256, layouts.count <= 32 else {
            throw DocumentError.invalid
        }
        for key in layouts.keys {
            guard !key.isEmpty, key.count <= 256,
                  !key.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
                  var layout = layouts[key], layout.widgets.count <= 100,
                  Set(layout.widgets.map(\.id)).count == layout.widgets.count else { throw DocumentError.invalid }
            for index in layout.widgets.indices {
                try layout.widgets[index].clock.validate()
                if let id = layout.widgets[index].appleNoteID,
                   id.count > 512 || id.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) {
                    throw DocumentError.invalid
                }
                layout.widgets[index].constrain()
            }
            layouts[key] = layout
        }
    }
}
