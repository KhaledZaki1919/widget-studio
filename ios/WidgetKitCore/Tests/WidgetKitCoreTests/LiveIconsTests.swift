import Foundation
import Testing
@testable import WidgetKitCore

/// Weather and battery icons with their own colors, and the battery filled to its real level (ADR-049).
struct LiveIconsTests {
    @Test func theBatteryFillsToItsLevel() {
        #expect(BatteryIcon.filled(level: 0, inside: 100) == 0)
        #expect(BatteryIcon.filled(level: 0.01, inside: 100) == 6)
        #expect(BatteryIcon.filled(level: 0.87, inside: 100) == 87)
        #expect(BatteryIcon.filled(level: 1.2, inside: 100) == 100)
    }

    @Test func batteryColorsOnlyWhenAsked() {
        #expect(BatteryIcon.fill(level: 0.1, charging: false, color: "#FFFFFF", style: nil) == "#FFFFFF")
        #expect(BatteryIcon.fill(level: 0.2, charging: false, color: "#FFFFFF", style: .color) == BatteryIcon.low)
        #expect(BatteryIcon.fill(level: 0.21, charging: false, color: "#FFFFFF", style: .color) == "#FFFFFF")
        #expect(BatteryIcon.fill(level: 0.1, charging: true, color: "#FFFFFF", style: .color) == BatteryIcon.full)
    }

    @Test func everyWeatherConditionHasItsColors() {
        for code in [0, 1, 2, 51, 61, 65, 71, 95] {
            for isDay in [true, false] {
                let symbol = WeatherCode.describe(code, isDay: isDay).symbol
                #expect((WeatherIconColors.palette(for: symbol, base: "#FFFFFF")?.count ?? 0) >= 2, "\(symbol)")
            }
        }
        #expect(WeatherIconColors.palette(for: "cloud.sun.fill", base: "#111111") == ["#111111", WeatherIconColors.sun])
        #expect(WeatherIconColors.palette(for: "cloud.fill", base: "#111111") == nil)
        #expect(WeatherIconColors.palette(for: "star.fill", base: "#111111") == nil)
    }

    @Test func repliesFromTheAIKeepTheTwoOldStyles() {
        #expect(IconStyle.forAI == [.fill, .outline])
    }
}
