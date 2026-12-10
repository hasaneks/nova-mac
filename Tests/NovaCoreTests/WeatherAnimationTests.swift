import Foundation
import Testing
import NovaCore

private struct WeatherAnimationFlags {
    var weatherEnabled = true
    var animationsEnabled = true
    var fresh = true
    var reduceMotion = false
    var reduceTransparency = false
    var lowPower = false
    var viewVisible = true
    var windowVisible = true
    var windowOccluded = false
    func kind(_ condition: String) -> WeatherAnimationKind {
        WeatherAnimationPolicy.kind(condition: condition, weatherEnabled: weatherEnabled, animationsEnabled: animationsEnabled,
            hasFreshData: fresh, reduceMotion: reduceMotion, reduceTransparency: reduceTransparency,
            lowPower: lowPower, viewVisible: viewVisible, windowVisible: windowVisible, windowOccluded: windowOccluded)
    }
}

@Test func weatherAnimationUsesOnlyExplicitRealRainOrSnowConditions() {
    let flags = WeatherAnimationFlags()
    for condition in ["rain", "drizzle", "heavyRain", "freezingRain", "freezingDrizzle", "sunShowers"] { #expect(flags.kind(condition) == .rain) }
    for condition in ["snow", "flurries", "heavySnow", "blowingSnow", "blizzard", "sunFlurries"] { #expect(flags.kind(condition) == .snow) }
    // Cloud, temperature and storm names do not by themselves prove precipitation type.
    for condition in ["", "unknown", "indoor", "clear", "mostlyClear", "partlyCloudy", "cloudy", "windy", "hot", "thunderstorms", "hurricane", "sleet", "wintryMix", "RAIN"] {
        #expect(flags.kind(condition) == .none)
    }
}

@Test func weatherAnimationStopsForEachIndependentAccessVisibilityEnergyAndAccessibilityGate() {
    let disablingChanges: [(inout WeatherAnimationFlags) -> Void] = [
        { $0.weatherEnabled = false }, { $0.animationsEnabled = false }, { $0.fresh = false },
        { $0.reduceMotion = true }, { $0.reduceTransparency = true }, { $0.lowPower = true },
        { $0.viewVisible = false }, { $0.windowVisible = false }, { $0.windowOccluded = true }
    ]
    for disable in disablingChanges {
        var flags = WeatherAnimationFlags(); disable(&flags)
        #expect(flags.kind("rain") == .none)
        #expect(flags.kind("snow") == .none)
    }
}

@Test func weatherAnimationDoesNotResumeUntilBothViewAndWindowAreVisibleAndUnoccluded() {
    var flags = WeatherAnimationFlags()
    flags.windowVisible = false; flags.windowOccluded = true
    #expect(flags.kind("rain") == .none)
    flags.windowVisible = true
    #expect(flags.kind("rain") == .none)
    flags.windowOccluded = false; flags.viewVisible = false
    #expect(flags.kind("rain") == .none)
    flags.viewVisible = true
    #expect(flags.kind("rain") == .rain)
}

@Test func weatherAnimationRequiresFreshDataAgainAfterStaleAndLowPowerTransitions() {
    var flags = WeatherAnimationFlags()
    flags.lowPower = true
    #expect(flags.kind("snow") == .none)
    flags.fresh = false; flags.lowPower = false
    #expect(flags.kind("snow") == .none)
    flags.fresh = true
    #expect(flags.kind("snow") == .snow)
}
