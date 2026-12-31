import Foundation

/// A weather report from MET Norway (`MetNorway`, no API key; ADR-051), as cached (ADR-016).
public struct WeatherReport: Codable, Sendable, Equatable {
    public struct Day: Codable, Sendable, Equatable {
        /// "yyyy-MM-dd" in the report's time zone.
        public var date: String
        public var code: Int
        public var high: Double
        public var low: Double
    }

    public var fetched: Date
    public var latitude: Double
    public var longitude: Double
    public var unit: AppSettings.TemperatureUnit
    public var timeZone: String
    public var temperature: Double
    public var code: Int
    public var isDay: Bool
    public var days: [Day]
    /// Optional: reports cached before ADR-027 don't have them.
    public var humidity: Double?
    public var wind: Double?
    public var feelsLike: Double?
    /// Local "yyyy-MM-ddTHH:mm" per day, in `timeZone`.
    public var sunrise: [String]?
    public var sunset: [String]?
    /// ADR-029: the next hours, the UV index and the air quality (optional: older caches lack them).
    public var hours: [Hour]?
    public var uv: Double?
    public var aqi: Double?

    public struct Hour: Codable, Sendable, Equatable {
        /// Local "yyyy-MM-ddTHH:mm" in `timeZone`.
        public var time: String
        public var code: Int
        public var temperature: Double
        /// Percent; nil where the source gives none (MET Norway has it for the Nordic countries only).
        public var rainChance: Double?
        public var rain: Double
        public var isDay: Bool
    }

    public static let cacheName = "weather-met"
    /// Refreshed hourly (ADR-051): the forecast has a value for every hour, so entries stay right in between.
    public static let maxAge: TimeInterval = SourcePolicy.fresh("weather", else: 55 * 60)
    /// How old a report may be and still be shown while a new one is on its way, or offline.
    public static let usableAge: TimeInterval = SourcePolicy.keep("weather", else: 6 * 3600)

    /// Fresh enough for `now` at this place and unit (moved less than 5 km).
    public func isFresh(now: Date, latitude lat: Double, longitude lon: Double, unit wanted: AppSettings.TemperatureUnit, maximumAge: TimeInterval = WeatherReport.maxAge) -> Bool {
        let place = StoredLocation(latitude: latitude, longitude: longitude, altitude: nil, updated: fetched)
        return now.timeIntervalSince(fetched) < maximumAge && now >= fetched && unit == wanted
            && place.distance(toLatitude: lat, longitude: lon) < 5
    }

    /// The extra values as catalog bindings (ADR-027).
    public func liveValues(now: Date) -> [String: BindingResolver.Value] {
        var live: [String: BindingResolver.Value] = [:]
        func number(_ value: Double?, _ id: String) {
            if let value { live[id] = .number(value, display: String(Int(value.rounded()))) }
        }
        number(humidity, "weather.humidity")
        number(wind, "weather.wind")
        number(feelsLike, "weather.feels")
        let zone = TimeZone(identifier: timeZone) ?? .current
        let today = FormatterCache.date("yyyy-MM-dd", locale: "en_US_POSIX", zone: zone).string(from: now)
        let parser = FormatterCache.date("yyyy-MM-dd'T'HH:mm", locale: "en_US_POSIX", zone: zone)
        if let text = sunrise?.first(where: { $0.hasPrefix(today) }), let date = parser.date(from: text) { live["weather.sunrise"] = .date(date) }
        if let text = sunset?.first(where: { $0.hasPrefix(today) }), let date = parser.date(from: text) { live["weather.sunset"] = .date(date) }
        return live
    }

    /// The weather at `now` (ADR-049). A timeline lives for hours and iOS may delay its reload, so entries after the
    /// measurement follow the hourly forecast: the temperature moves between the points, the condition is the nearest one's.
    func reading(at now: Date) -> (temperature: Double, code: Int, isDay: Bool) {
        let measured = (temperature: temperature, code: code, isDay: isDay)
        let zone = TimeZone(identifier: timeZone) ?? .current
        let parser = FormatterCache.date("yyyy-MM-dd'T'HH:mm", locale: "en_US_POSIX", zone: zone)
        let ahead = (hours ?? []).compactMap { hour in parser.date(from: hour.time).map { (date: $0, hour: hour) } }
            .filter { $0.date > fetched }.sorted { $0.date < $1.date }
        guard now > fetched, let last = ahead.last else { return measured }
        guard let index = ahead.firstIndex(where: { $0.date > now }) else {
            return (last.hour.temperature, last.hour.code, last.hour.isDay)
        }
        let next = ahead[index]
        let from = index == 0 ? (date: fetched, temperature: temperature, code: code, isDay: isDay)
            : (date: ahead[index - 1].date, temperature: ahead[index - 1].hour.temperature, code: ahead[index - 1].hour.code,
               isDay: ahead[index - 1].hour.isDay)
        let share = now.timeIntervalSince(from.date) / max(next.date.timeIntervalSince(from.date), 1)
        let value = from.temperature + (next.hour.temperature - from.temperature) * share
        return share < 0.5 ? (value, from.code, from.isDay) : (value, next.hour.code, next.hour.isDay)
    }

    /// The renderer's weather: today's high/low and the days from today on.
    public func snapshot(now: Date, city: LocalizedText?) -> DataSnapshot.Weather {
        let zone = TimeZone(identifier: timeZone) ?? .current
        let today = FormatterCache.date("yyyy-MM-dd", locale: "en_US_POSIX", zone: zone).string(from: now)
        let upcoming = days.filter { $0.date >= today }
        let first = upcoming.first ?? days.last
        let current = reading(at: now)
        let condition = WeatherCode.describe(current.code, isDay: current.isDay)
        let parser = FormatterCache.date("yyyy-MM-dd'T'HH:mm", locale: "en_US_POSIX", zone: zone)
        var weather = DataSnapshot.Weather(
            // The day's range always holds the temperature shown.
            temperature: current.temperature, high: max(first?.high ?? current.temperature, current.temperature),
            low: min(first?.low ?? current.temperature, current.temperature),
            condition: condition.text, symbol: condition.symbol, city: city ?? .plain(""),
            forecast: upcoming.compactMap { day in
                guard let date = FormatterCache.date("yyyy-MM-dd", locale: "en_US_POSIX", zone: zone).date(from: day.date) else {
                    return nil
                }
                return DataSnapshot.DayForecast(date: date, symbol: WeatherCode.describe(day.code, isDay: true).symbol,
                                                high: day.high, low: day.low)
            }
        )
        weather.hourly = (hours ?? []).compactMap { hour in
            parser.date(from: hour.time).map {
                DataSnapshot.HourForecast(date: $0, symbol: WeatherCode.describe(hour.code, isDay: hour.isDay).symbol,
                                          temperature: hour.temperature, rainChance: hour.rainChance, rain: hour.rain)
            }
        }
        weather.uv = uv
        weather.aqi = aqi
        return weather
    }
}

/// WMO weather interpretation codes → whitelisted SF Symbol and ar/en text.
public enum WeatherCode {
    public static func describe(_ code: Int, isDay: Bool) -> (symbol: String, text: LocalizedText) {
        switch code {
        case 0: return (isDay ? "sun.max.fill" : "moon.fill", .localized(en: "Clear", ar: "صافٍ"))
        case 1: return (isDay ? "sun.max.fill" : "moon.stars.fill", .localized(en: "Mainly clear", ar: "صافٍ غالبًا"))
        case 2: return (isDay ? "cloud.sun.fill" : "cloud.moon.fill", .localized(en: "Partly cloudy", ar: "غائم جزئيًا"))
        case 3: return ("cloud.fill", .localized(en: "Overcast", ar: "غائم"))
        case 45, 48: return ("cloud.fog.fill", .localized(en: "Fog", ar: "ضباب"))
        case 51, 53, 55, 56, 57: return ("cloud.drizzle.fill", .localized(en: "Drizzle", ar: "رذاذ"))
        case 61, 63, 66, 80, 81: return ("cloud.rain.fill", .localized(en: "Rain", ar: "مطر"))
        case 65, 67, 82: return ("cloud.heavyrain.fill", .localized(en: "Heavy rain", ar: "مطر غزير"))
        case 71, 73, 75, 77, 85, 86: return ("cloud.snow.fill", .localized(en: "Snow", ar: "ثلج"))
        case 95, 96, 99: return ("cloud.bolt.rain.fill", .localized(en: "Thunderstorm", ar: "عاصفة رعدية"))
        default: return ("cloud.fill", .localized(en: "Cloudy", ar: "غائم"))
        }
    }
}

extension Array {
    /// The element at `index`, or nil past the end.
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
