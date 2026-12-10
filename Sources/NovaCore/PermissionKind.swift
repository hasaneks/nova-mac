import Foundation

/// Every macOS privacy grant Nova may ask for. Each one is requested only from a user action,
/// after Nova's own primer explains it (see `PermissionPrimer`).
public enum PermissionKind: String, CaseIterable, Codable, Sendable {
    case notifications, location, calendar, reminders, accessibility, inputMonitoring, camera, bluetooth, localNetwork, automation

    /// The grants Nova asks for today. Reminders stays decodable but is not offered until to-do sync exists.
    public static let offered: [PermissionKind] = allCases.filter { $0 != .reminders }

    public var symbol: String {
        switch self {
        case .notifications: "bell.badge"
        case .location: "location"
        case .calendar: "calendar"
        case .reminders: "checklist"
        case .accessibility: "accessibility"
        case .inputMonitoring: "keyboard"
        case .camera: "camera"
        case .bluetooth: "dot.radiowaves.left.and.right"
        case .localNetwork: "network"
        case .automation: "gearshape.2"
        }
    }

    /// Localization key of the short name ("Notifications").
    public var titleKey: String { "permission.\(rawValue).title" }
    /// Localization keys of the two or three short reasons the primer lists.
    public var reasonKeys: [String] { (1...2).map { "permission.\(rawValue).reason\($0)" } }

    /// Accessibility and Input Monitoring cannot show a system prompt; macOS only lists Nova
    /// in System Settings, where the user turns the switch on.
    public var grantedInSystemSettings: Bool { self == .accessibility || self == .inputMonitoring }

    public var settingsURL: URL {
        let anchor: String
        switch self {
        case .notifications: return URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!
        case .location: anchor = "Privacy_LocationServices"
        case .calendar: anchor = "Privacy_Calendars"
        case .reminders: anchor = "Privacy_Reminders"
        case .accessibility: anchor = "Privacy_Accessibility"
        case .inputMonitoring: anchor = "Privacy_ListenEvent"
        case .camera: anchor = "Privacy_Camera"
        case .bluetooth: anchor = "Privacy_Bluetooth"
        case .localNetwork: anchor = "Privacy_LocalNetwork"
        case .automation: anchor = "Privacy_Automation"
        }
        return URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)")!
    }
}

public enum PermissionState: String, Codable, Sendable {
    case notDetermined, granted, denied, restricted

    /// A request can still show the system prompt (or, for System Settings grants, open the pane).
    public var canRequest: Bool { self == .notDetermined }
    /// Only System Settings can change it now.
    public var needsSystemSettings: Bool { self == .denied || self == .restricted }
}

/// What the primer's buttons lead to. Kept pure so the flow is testable without TCC.
public enum PermissionPrimerStep: Equatable, Sendable {
    /// Already granted: nothing to show.
    case done
    /// Show the primer; "Allow" then asks macOS.
    case prime
    /// Denied earlier: the primer offers System Settings instead of a prompt that macOS would not show.
    case openSettings

    public static func resolve(_ state: PermissionState) -> PermissionPrimerStep {
        switch state {
        case .granted: .done
        case .notDetermined: .prime
        case .denied, .restricted: .openSettings
        }
    }
}
