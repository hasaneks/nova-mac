import Foundation

public struct HealthAlertPreferences: Codable, Equatable, Sendable {
    public var notificationEnabled: Bool
    public var notchEnabled: Bool
    public var soundEnabled: Bool
    public init(notificationEnabled: Bool = false, notchEnabled: Bool = true, soundEnabled: Bool = false) {
        self.notificationEnabled = notificationEnabled; self.notchEnabled = notchEnabled; self.soundEnabled = soundEnabled
    }
    private enum CodingKeys: String, CodingKey { case notificationEnabled, notchEnabled, soundEnabled }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        notificationEnabled = c.contains(.notificationEnabled) ? try c.decode(Bool.self, forKey: .notificationEnabled) : false
        notchEnabled = c.contains(.notchEnabled) ? try c.decode(Bool.self, forKey: .notchEnabled) : true
        soundEnabled = c.contains(.soundEnabled) ? try c.decode(Bool.self, forKey: .soundEnabled) : false
    }
}
