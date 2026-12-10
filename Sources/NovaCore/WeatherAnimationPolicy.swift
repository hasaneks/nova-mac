import Foundation

public enum WeatherAnimationKind: String, Equatable, Sendable { case none, rain, snow }

public enum WeatherAnimationPolicy {
    public static func kind(condition: String, weatherEnabled: Bool, animationsEnabled: Bool,
                            hasFreshData: Bool, reduceMotion: Bool, reduceTransparency: Bool,
                            lowPower: Bool, viewVisible: Bool, windowVisible: Bool, windowOccluded: Bool) -> WeatherAnimationKind {
        guard weatherEnabled, animationsEnabled, hasFreshData, !reduceMotion, !reduceTransparency,
              !lowPower, viewVisible, windowVisible, !windowOccluded else { return .none }
        switch condition {
        case "rain", "drizzle", "heavyRain", "freezingRain", "freezingDrizzle", "sunShowers": return .rain
        case "snow", "flurries", "heavySnow", "blowingSnow", "blizzard", "sunFlurries": return .snow
        default: return .none
        }
    }
}
