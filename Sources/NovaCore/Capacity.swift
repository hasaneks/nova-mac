import Foundation

public enum QuotaDecision: Equatable, Sendable {
    case allowed
    case limitReached(Int)
    case invalidCount
    public var isAllowed: Bool { self == .allowed }
}

/// Technical upper bounds that keep the document and its providers responsive. Every feature is open;
/// these only gate additions, and existing data over a bound stays editable and loadable.
public enum Capacity {
    public static let modes = 100
    public static let scenesPerMode = 100
    public static let healthEndpoints = 20

    public static func canCreateMode(in document: NovaDocument) -> QuotaDecision {
        decision(existingCount: document.modes.count, adding: 1, limit: modes)
    }
    public static func canCreateScene(in mode: Mode) -> QuotaDecision {
        decision(existingCount: mode.scenes.count, adding: 1, limit: scenesPerMode)
    }
    public static func canAddEndpoint(in document: NovaDocument) -> QuotaDecision {
        decision(existingCount: document.healthEndpoints.count, adding: 1, limit: healthEndpoints)
    }
    public static func canImport(_ template: LayoutTemplate, into document: NovaDocument) -> QuotaDecision {
        let modeGate = canCreateMode(in: document)
        guard modeGate.isAllowed else { return modeGate }
        return decision(existingCount: 0, adding: template.scenes.count, limit: scenesPerMode)
    }
    private static func decision(existingCount: Int, adding: Int, limit: Int) -> QuotaDecision {
        guard existingCount >= 0, adding > 0 else { return .invalidCount }
        return existingCount <= limit - adding ? .allowed : .limitReached(limit)
    }
}
