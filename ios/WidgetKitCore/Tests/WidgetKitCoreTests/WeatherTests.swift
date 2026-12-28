import Foundation
import Testing
@testable import WidgetKitCore

private func fixture(_ name: String) throws -> Data {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
    return try Data(contentsOf: url)
}

private func tempCache() throws -> DataCache {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("DataCache-\(UUID().uuidString)", isDirectory: true)
    return DataCache(directory: url)
}

/// 2026-12-28 11:00 Cairo (UTC+2), the first hour of the fixture.
private let start = Date(timeIntervalSince1970: 1_798_448_400)
private let cairo = TimeZone(identifier: "Africa/Cairo") ?? .current

private func report(_ unit: AppSettings.TemperatureUnit = .celsius, at date: Date = start) throws -> WeatherReport {
    try MetNorway.parse(try fixture("met-norway-cairo"), fetched: date, latitude: 30.04, longitude: 31.24, unit: unit, zone: cairo)
}

/// MET Norway parsing and caching (ADR-016, ADR-051). The fixture is a real response for Cairo.
struct WeatherTests {
    @Test func parsesTheRealResponse() throws {
        let report = try WidgetKitCoreTests.report()
        #expect(report.temperature == 16.9 && report.code == 0 && report.isDay)
        #expect(report.humidity == 48.8 && report.uv == 3.2 && report.feelsLike == 16.9)
        #expect(abs((report.wind ?? 0) - 17.28) < 0.01)   // 4.8 m/s in km/h
        #expect(report.timeZone == "Africa/Cairo" && report.days.count == 7)
        #expect(report.days[0] == WeatherReport.Day(date: "2026-12-28", code: 0, high: 19, low: 12.4))
        #expect(report.days[1].date == "2026-12-29" && report.days[1].high == 19.5 && report.days[1].low == 9.7)
        #expect(report.hours?.count == 30 && report.hours?.first?.time == "2026-12-28T11:00")
        // Between two hours the temperature is between them; Fahrenheit is converted here.
        #expect(abs(try Self.halfPast().temperature - 17.5) < 0.001)
        #expect(abs(try WidgetKitCoreTests.report(.fahrenheit).temperature - 62.42) < 0.001)
    }

    private static func halfPast() throws -> WeatherReport { try WidgetKitCoreTests.report(at: start.addingTimeInterval(1800)) }

    /// The service has no chance of rain here: "--", never 0 %.
    @Test func missingChanceOfRainStaysMissing() throws {
        let spec = try TemplateLibrary.load(id: "mono.weather.temp").get()
        var data = DataSnapshot()
        data.weather = try report().snapshot(now: start, city: nil)
        let resolver = BindingResolver(spec: spec, context: RenderContext(date: start, language: "en", data: data))
        #expect(resolver.render("{{weather.rainChance}}") == BindingResolver.missing)
        #expect(resolver.render("{{weather.rainNext}}") == "No rain in the next 2 hours")
    }

    /// By the evening the forecast no longer holds the day's warmest hour; the earlier report does.
    @Test func todayKeepsItsRange() throws {
        var evening = try report()
        evening.days[0].high = 15
        #expect(evening.keepingToday(of: try report()).days[0].high == 19)
        #expect(evening.keepingToday(of: nil).days[0].high == 15)
        #expect(evening.keepingToday(of: try report(.fahrenheit)).days[0].high == 15)
        var elsewhere = try report()
        elsewhere.latitude = 31.2
        #expect(evening.keepingToday(of: elsewhere).days[0].high == 15)
    }

    @Test func sunriseAndSunset() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = cairo
        let sun = try #require(SolarDay.times(on: start, latitude: 30.04, longitude: 31.24, calendar: calendar))
        #expect(abs(sun.rise.timeIntervalSince1970 - 1_798_433_390) < 180)   // 06:49
        #expect(abs(sun.set.timeIntervalSince1970 - 1_798_470_195) < 180)    // 17:03
        #expect(SolarDay.isDay(at: start, latitude: 30.04, longitude: 31.24))
        #expect(!SolarDay.isDay(at: sun.set.addingTimeInterval(600), latitude: 30.04, longitude: 31.24))
        // Polar night has neither.
        #expect(SolarDay.times(on: start, latitude: 78, longitude: 15, calendar: calendar) == nil)
        #expect(try report().sunrise?.first?.hasPrefix("2026-12-28T06:") == true)
    }

    @Test func symbolsBecomeCodes() {
        let names = ["clearsky_day": 0, "fair_night": 1, "partlycloudy_day": 2, "cloudy": 3, "fog": 45, "lightrain": 61, "rainshowers_day": 63,
                     "heavyrain": 65, "sleet": 66, "lightsnow": 71, "snowshowers_night": 73, "heavysnow": 75, "heavyrainandthunder": 95]
        for (name, code) in names { #expect(MetNorway.code(name) == code, "\(name)") }
    }

    @Test func snapshotStartsToday() throws {
        let report = try WidgetKitCoreTests.report()
        let weather = report.snapshot(now: start, city: .localized(en: "Cairo", ar: "القاهرة"))
        #expect(weather.temperature == 16.9 && weather.high == 19 && weather.low == 12.4)
        #expect(weather.symbol == "sun.max.fill" && weather.condition == .localized(en: "Clear", ar: "صافٍ"))
        #expect(weather.forecast.count == 7)
        // Two days later the forecast starts at the 30th.
        #expect(report.snapshot(now: start.addingTimeInterval(2 * 86_400), city: nil).forecast.count == 5)
    }

    /// ADR-049: entries after the measurement follow the hourly forecast, not the old number.
    @Test func laterEntriesFollowTheHours() throws {
        var report = try WidgetKitCoreTests.report()
        func hour(_ time: String, _ temperature: Double, _ code: Int, day: Bool = true) -> WeatherReport.Hour {
            .init(time: "2026-12-28T" + time, code: code, temperature: temperature, rainChance: 0, rain: 0, isDay: day)
        }
        report.temperature = 24
        report.code = 3
        report.days[0].high = 27
        report.hours = [hour("11:00", 23, 3), hour("12:00", 26, 61), hour("13:00", 29, 0), hour("14:00", 20, 0, day: false)]
        func at(_ minutes: Double) -> DataSnapshot.Weather { report.snapshot(now: report.fetched.addingTimeInterval(minutes * 60), city: nil) }
        #expect(at(0).temperature == 24 && at(0).symbol == "cloud.fill")
        #expect(at(15).temperature == 24.5 && at(15).symbol == "cloud.fill")
        #expect(at(45).temperature == 25.5 && at(45).symbol == "cloud.rain.fill")
        #expect(at(60).temperature == 26)
        // The range holds the number shown, and the last hour stays once the forecast ends.
        #expect(at(120).temperature == 29 && at(120).high == 29 && at(120).symbol == "sun.max.fill")
        #expect(at(600).temperature == 20 && at(600).symbol == "moon.fill")
        report.hours = nil
        #expect(at(45).temperature == 24)
    }

    @Test func unreadableResponsesThrow() {
        #expect(throws: MetNorway.Failure.unreadable) {
            try MetNorway.parse(Data("{\"error\":true}".utf8), fetched: start, latitude: 0, longitude: 0, unit: .celsius)
        }
        #expect(throws: MetNorway.Failure.unreadable) {
            try MetNorway.parse(Data("{\"properties\":{\"timeseries\":[]}}".utf8), fetched: start, latitude: 0, longitude: 0, unit: .celsius)
        }
    }

    @Test func requestURL() throws {
        let url = try #require(MetNorway.url(latitude: 30.044419, longitude: 31.235712))
        // ~1 km: coarse location (M6); more than four decimals is refused.
        #expect(url.absoluteString == "https://api.met.no/weatherapi/locationforecast/2.0/complete?lat=30.04&lon=31.24")
        #expect(MetNorway.userAgent.contains("https://"))
    }

    @Test func freshnessByAgePlaceAndUnit() throws {
        let report = try WidgetKitCoreTests.report()
        #expect(report.isFresh(now: start.addingTimeInterval(50 * 60), latitude: 30.04, longitude: 31.24, unit: .celsius))
        #expect(!report.isFresh(now: start.addingTimeInterval(60 * 60), latitude: 30.04, longitude: 31.24, unit: .celsius))
        #expect(!report.isFresh(now: start, latitude: 31.2, longitude: 29.9, unit: .celsius))   // Alexandria
        #expect(!report.isFresh(now: start, latitude: 30.04, longitude: 31.24, unit: .fahrenheit))
    }

    @Test func cacheRoundTrip() throws {
        let cache = try tempCache()
        let report = try WidgetKitCoreTests.report()
        try cache.write(report, WeatherReport.cacheName)
        #expect(cache.read(WeatherReport.self, WeatherReport.cacheName) == report)
        cache.remove(WeatherReport.cacheName)
        #expect(cache.read(WeatherReport.self, WeatherReport.cacheName) == nil)
    }

    @Test func everyCodeMapsToAWhitelistedSymbol() {
        for code in [0, 1, 2, 3, 45, 48, 51, 53, 55, 56, 57, 61, 63, 65, 66, 67, 71, 73, 75, 77, 80, 81, 82, 85, 86, 95, 96, 99, 123] {
            for isDay in [true, false] {
                #expect(Icons.isAllowed(WeatherCode.describe(code, isDay: isDay).symbol), "\(code)")
            }
        }
    }

    @Test func settingsDefaultsAndPartialFiles() throws {
        let cache = try tempCache()
        #expect(AppSettings.load(cache) == AppSettings())
        var settings = AppSettings()
        settings.temperatureUnit = .fahrenheit
        settings.prayerMethod = "ummAlQura"
        try settings.save(cache)
        #expect(AppSettings.load(cache) == settings)
        try FileManager.default.createDirectory(at: cache.directory, withIntermediateDirectories: true)
        try Data("{\"stepGoal\":10000}".utf8).write(to: cache.url(AppSettings.cacheName))
        let partial = AppSettings.load(cache)
        #expect(partial.stepGoal == 10000 && partial.temperatureUnit == .celsius && partial.prayerMethod == "egyptian")
    }

    @Test func distanceBetweenCairoAndAlexandria() {
        let cairo = StoredLocation(latitude: 30.0444, longitude: 31.2357, altitude: nil, updated: start)
        #expect(abs(cairo.distance(toLatitude: 31.2001, longitude: 29.9187) - 179) < 5)
    }
}
