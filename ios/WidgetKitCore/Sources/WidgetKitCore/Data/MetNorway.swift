import Foundation

/// The weather source (ADR-051): MET Norway's Locationforecast 2.0. Free worldwide without a key, under CC BY 4.0,
/// which also covers paid apps (Open-Meteo's free service doesn't). Its terms ask for an identifying User-Agent,
/// at most four decimals in coordinates (we send two, about 1 km), and no request before `Expires`: the session's
/// cache answers those, and sends `If-Modified-Since` afterwards.
public enum MetNorway {
    public enum Failure: Error, Equatable {
        case badURL
        case http(Int)
        case unreadable
    }

    static let userAgent = "WidgetStudio/1.0 https://khaledzaki1919.github.io/widget-studio/support.html"

    public static func url(latitude: Double, longitude: Double) -> URL? {
        URL(string: String(format: "https://api.met.no/weatherapi/locationforecast/2.0/complete?lat=%.2f&lon=%.2f", latitude, longitude))
    }

    /// Its own cache: a response is about 60 KB, and URLCache keeps only what is under 5% of its size.
    public static let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.urlCache = URLCache(memoryCapacity: 512 * 1024, diskCapacity: 6 * 1024 * 1024)
        configuration.requestCachePolicy = .useProtocolCachePolicy
        configuration.timeoutIntervalForRequest = 15
        return URLSession(configuration: configuration)
    }()

    /// Downloads a report. `previous` keeps today's high and low: the forecast only starts now, so by the evening
    /// it no longer holds the warmest hour.
    public static func fetch(latitude: Double, longitude: Double, unit: AppSettings.TemperatureUnit, previous: WeatherReport? = nil,
                             session: URLSession = MetNorway.session, now: Date = .now) async throws -> WeatherReport {
        guard let url = url(latitude: latitude, longitude: longitude) else { throw Failure.badURL }
        var request = URLRequest(url: url)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) { throw Failure.http(http.statusCode) }
        return try parse(data, fetched: now, latitude: latitude, longitude: longitude, unit: unit).keepingToday(of: previous)
    }

    // MARK: Response

    struct Response: Decodable {
        struct Properties: Decodable { let timeseries: [Step] }
        struct Step: Decodable {
            let time: String
            let data: Values
        }
        struct Values: Decodable {
            let instant: Instant
            let hour: Period?
            let sixHours: Period?
            let twelveHours: Period?

            enum CodingKeys: String, CodingKey {
                case instant, hour = "next_1_hours", sixHours = "next_6_hours", twelveHours = "next_12_hours"
            }
        }
        struct Instant: Decodable { let details: Details }
        struct Period: Decodable {
            struct Summary: Decodable {
                let symbol: String?
                enum CodingKeys: String, CodingKey { case symbol = "symbol_code" }
            }
            let summary: Summary?
            let details: Details?
        }
        struct Details: Decodable {
            let temperature: Double?
            let feelsLike: Double?
            let humidity: Double?
            let wind: Double?
            let uv: Double?
            let high: Double?
            let low: Double?
            let rain: Double?
            let rainChance: Double?

            enum CodingKeys: String, CodingKey {
                case temperature = "air_temperature", feelsLike = "apparent_air_temperature", humidity = "relative_humidity",
                     wind = "wind_speed", uv = "ultraviolet_index_clear_sky", high = "air_temperature_max", low = "air_temperature_min",
                     rain = "precipitation_amount", rainChance = "probability_of_precipitation"
            }
        }

        let properties: Properties
    }

    /// A step with its time read.
    private struct Point {
        let date: Date
        let temperature: Double
        let values: Response.Values
        var symbol: String? { (values.hour ?? values.sixHours ?? values.twelveHours)?.summary?.symbol }
    }

    /// Times come in UTC; days and hours are written in `zone`, the phone's, because the place is where the phone is.
    public static func parse(_ data: Data, fetched: Date, latitude: Double, longitude: Double, unit: AppSettings.TemperatureUnit,
                             zone: TimeZone = .current) throws -> WeatherReport {
        guard let response = try? JSONDecoder().decode(Response.self, from: data) else { throw Failure.unreadable }
        let utc = FormatterCache.date("yyyy-MM-dd'T'HH:mm:ss'Z'", locale: "en_US_POSIX", zone: TimeZone(identifier: "UTC") ?? .current)
        let points = response.properties.timeseries.compactMap { step -> Point? in
            guard let date = utc.date(from: step.time), let temperature = step.data.instant.details.temperature else { return nil }
            return Point(date: date, temperature: temperature, values: step.data)
        }.sorted { $0.date < $1.date }
        let index = points.lastIndex { $0.date <= fetched } ?? 0
        guard points.indices.contains(index) else { throw Failure.unreadable }

        func degrees(_ celsius: Double) -> Double { unit == .fahrenheit ? celsius * 9 / 5 + 32 : celsius }
        func isDay(_ symbol: String?, _ date: Date) -> Bool {
            if let symbol, symbol.hasSuffix("_day") { return true }
            if let symbol, symbol.hasSuffix("_night") { return false }
            return SolarDay.isDay(at: date, latitude: latitude, longitude: longitude)
        }

        let base = points[index]
        var temperature = base.temperature
        if let next = points[safe: index + 1], fetched > base.date {
            let share = fetched.timeIntervalSince(base.date) / max(next.date.timeIntervalSince(base.date), 1)
            temperature += (next.temperature - temperature) * min(share, 1)
        }
        let current = base.values.instant.details
        var report = WeatherReport(
            fetched: fetched, latitude: latitude, longitude: longitude, unit: unit, timeZone: zone.identifier,
            temperature: degrees(temperature), code: code(base.symbol), isDay: isDay(base.symbol, fetched),
            days: days(points, zone: zone, degrees: degrees),
            // km/h, as the catalog says.
            humidity: current.humidity, wind: current.wind.map { $0 * 3.6 }, feelsLike: current.feelsLike.map(degrees)
        )
        report.uv = current.uv
        let minutes = FormatterCache.date("yyyy-MM-dd'T'HH:mm", locale: "en_US_POSIX", zone: zone)
        report.hours = points[index...].filter { $0.values.hour != nil }.prefix(30).map { point -> WeatherReport.Hour in
            let hour = point.values.hour
            return WeatherReport.Hour(time: minutes.string(from: point.date), code: code(hour?.summary?.symbol),
                                      temperature: degrees(point.temperature), rainChance: hour?.details?.rainChance,
                                      rain: hour?.details?.rain ?? 0, isDay: isDay(hour?.summary?.symbol, point.date))
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let sun = (0..<max(report.days.count, 1)).compactMap { calendar.date(byAdding: .day, value: $0, to: fetched) }.compactMap {
            SolarDay.times(on: $0, latitude: latitude, longitude: longitude, calendar: calendar)
        }
        report.sunrise = sun.map { minutes.string(from: $0.rise) }
        report.sunset = sun.map { minutes.string(from: $0.set) }
        return report
    }

    /// High, low and the midday condition of each local day. A six-hour range counts only when it ends within the day.
    private static func days(_ points: [Point], zone: TimeZone, degrees: (Double) -> Double) -> [WeatherReport.Day] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let key = FormatterCache.date("yyyy-MM-dd", locale: "en_US_POSIX", zone: zone)
        let groups = Dictionary(grouping: points) { calendar.startOfDay(for: $0.date) }.sorted { $0.key < $1.key }
        return groups.enumerated().compactMap { offset, group -> WeatherReport.Day? in
            // The last day is usually cut off after its first hours.
            guard offset == 0 || group.value.count >= 3, let end = calendar.date(byAdding: .day, value: 1, to: group.key) else { return nil }
            var temperatures = group.value.map(\.temperature)
            for point in group.value where point.date.addingTimeInterval(6 * 3600) <= end {
                temperatures += [point.values.sixHours?.details?.high, point.values.sixHours?.details?.low].compactMap { $0 }
            }
            guard let high = temperatures.max(), let low = temperatures.min() else { return nil }
            let midday = group.key.addingTimeInterval(13 * 3600)
            // The symbol of the period whose middle is nearest to midday; the longer one on a tie.
            var closest = Double.infinity
            var symbol: String?
            for point in group.value {
                let periods: [(Response.Period?, Double)] = [(point.values.twelveHours, 6), (point.values.sixHours, 3), (point.values.hour, 0.5)]
                for (period, center) in periods {
                    guard let name = period?.summary?.symbol else { continue }
                    let distance = abs(point.date.addingTimeInterval(center * 3600).timeIntervalSince(midday))
                    if distance < closest {
                        closest = distance
                        symbol = name
                    }
                }
            }
            guard let symbol else { return nil }
            return WeatherReport.Day(date: key.string(from: group.key), code: code(symbol), high: degrees(high), low: degrees(low))
        }.prefix(7).map { $0 }
    }

    /// MET Norway's symbol ("lightrainshowers_day") → the WMO code `WeatherCode` describes.
    static func code(_ symbol: String?) -> Int {
        let name = symbol?.split(separator: "_").first.map(String.init) ?? ""
        if name.contains("thunder") { return 95 }
        if name.contains("sleet") { return 66 }
        if name.contains("snow") { return name.hasPrefix("light") ? 71 : name.hasPrefix("heavy") ? 75 : 73 }
        if name.contains("rain") { return name.hasPrefix("light") ? 61 : name.hasPrefix("heavy") ? 65 : 63 }
        switch name {
        case "clearsky": return 0
        case "fair": return 1
        case "partlycloudy": return 2
        case "fog": return 45
        default: return 3
        }
    }
}

extension WeatherReport {
    /// Today's range widened by an earlier report of the same day, place and unit.
    func keepingToday(of previous: WeatherReport?) -> WeatherReport {
        guard let previous, previous.unit == unit, previous.timeZone == timeZone, let today = days.first,
              let before = previous.days.first(where: { $0.date == today.date }),
              StoredLocation(latitude: latitude, longitude: longitude, altitude: nil, updated: fetched)
                  .distance(toLatitude: previous.latitude, longitude: previous.longitude) < 5 else { return self }
        var report = self
        report.days[0].high = max(today.high, before.high)
        report.days[0].low = min(today.low, before.low)
        return report
    }
}

/// Sunrise and sunset from the date and place (NOAA's equations, within a minute or two); nil during polar day and night.
enum SolarDay {
    static func times(on date: Date, latitude: Double, longitude: Double, calendar: Calendar) -> (rise: Date, set: Date)? {
        let noon = calendar.startOfDay(for: date).addingTimeInterval(12 * 3600)
        let sun = position(at: noon)
        let lat = latitude * .pi / 180
        let cosine = cos(90.833 * .pi / 180) / (cos(lat) * cos(sun.declination)) - tan(lat) * tan(sun.declination)
        guard cosine.isFinite, (-1...1).contains(cosine) else { return nil }
        // The local day's solar noon, in seconds after its UTC midnight.
        let transit = (720 - 4 * longitude - sun.equation) * 60
        let day = (noon.timeIntervalSince1970 - transit) / 86400
        let middle = day.rounded() * 86400 + transit
        let half = acos(cosine) * 180 / .pi * 240
        return (Date(timeIntervalSince1970: middle - half), Date(timeIntervalSince1970: middle + half))
    }

    static func isDay(at date: Date, latitude: Double, longitude: Double) -> Bool {
        let sun = position(at: date)
        let lat = latitude * .pi / 180
        let minutes = date.timeIntervalSince1970.truncatingRemainder(dividingBy: 86400) / 60 + sun.equation + 4 * longitude
        let hour = (minutes / 4 - 180) * .pi / 180
        return sin(lat) * sin(sun.declination) + cos(lat) * cos(sun.declination) * cos(hour) > sin(-0.833 * .pi / 180)
    }

    /// The sun's declination (radians) and the equation of time (minutes).
    private static func position(at date: Date) -> (declination: Double, equation: Double) {
        let centuries = (date.timeIntervalSince1970 / 86400 + 2_440_587.5 - 2_451_545) / 36525
        let radians = Double.pi / 180
        let longitude = (280.46646 + 36000.76983 * centuries).truncatingRemainder(dividingBy: 360) * radians
        let anomaly = (357.52911 + 35999.05029 * centuries) * radians
        let center: Double = 1.914602 * sin(anomaly) + 0.019993 * sin(2 * anomaly)
        let apparent = longitude + center * radians
        let tilt = 23.4393 * radians
        let eccentricity = 0.016709
        let y = pow(tan(tilt / 2), 2)
        let first: Double = y * sin(2 * longitude) - 2 * eccentricity * sin(anomaly)
        let second: Double = 4 * eccentricity * y * sin(anomaly) * cos(2 * longitude) - y * y / 2 * sin(4 * longitude)
        return (asin(sin(tilt) * sin(apparent)), 4 * (first + second) / radians)
    }
}
