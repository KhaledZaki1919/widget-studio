import CoreLocation
import Foundation
import WidgetKitCore

/// The widget extension's own data pipeline (ADR-016): without an App Group nothing comes from
/// the app, so each timeline gets what its template needs. Location from a fix of its own
/// (cached, with the city name), weather from Open-Meteo (cached, hourly), steps and sleep from
/// HealthKit, battery from the device, counter and stopwatch from its own files. Every source's
/// outcome goes to `SourceStatus` (the large check widget shows it) and to `WidgetLog`.
enum WidgetData {
    /// Inputs for a spec that reads `groups`, fetching what's missing or stale.
    static func inputs(for groups: Set<Bindings.Group>, tickers: [String] = [], feeds: [String] = [], now: Date = .now) async -> LiveInputs {
        let cache = DataCache()
        let settings = AppSettings.load(cache)
        var inputs = LiveInputs(settings: settings)
        // Independent reads overlap a location fix and weather request. Empty
        // inputs must never trigger network, HealthKit, or cache writes.
        async let healthResult: (Result<HealthSummary, HealthIssue>, SourceStatus.Entry)? = groups.contains(.health) ? Self.health(cache: cache, now: now) : nil
        async let prices: [String: MarketData.Quote] = tickers.isEmpty ? [:] : MarketData.refresh(tickers, cache: cache, now: now)
        async let articles: [String: FeedData.Feed] = feeds.isEmpty ? [:] : FeedData.refresh(feeds, cache: cache, now: now)
        var status: [SourceStatus.Source: SourceStatus.Entry] = [:]

        if !groups.isDisjoint(with: [.weather, .prayer, .location]) {
            let (location, entry) = await location(cache: cache, now: now)
            inputs.location = location
            status[.location] = entry
            if groups.contains(.prayer) {
                status[.prayer] = location == nil
                    ? .init(ok: false, detail: "no location", updated: nil, checked: now)
                    : .init(ok: true, detail: "computed (\(settings.prayerMethod))", updated: now, checked: now)
            }
        }
        if groups.contains(.weather), let location = inputs.location {
            let (weather, entry) = await weather(at: location, unit: settings.temperatureUnit, cache: cache, now: now)
            inputs.weather = weather
            status[.weather] = entry
        } else if groups.contains(.weather) {
            status[.weather] = .init(ok: false, detail: "no location", updated: nil, checked: now)
        }
        if let (health, entry) = await healthResult {
            inputs.health = health
            status[.health] = entry
        }
        // ADR-029: prices of the spec's ticker fields.
        if !tickers.isEmpty {
            inputs.device.live.merge(MarketData.values(await prices)) { _, new in new }
        }
        // ADR-034: custom data from the URLs in the design's url fields.
        if !feeds.isEmpty {
            inputs.device.live.merge(FeedData.values(await articles)) { _, new in new }
        }
        // Sample volatile state last, after slow network and location work.
        let device = await DeviceData.read(groups: groups, language: RenderContext.preferredLanguage)
        let extras = inputs.device.live
        inputs.device = device
        inputs.device.live.merge(extras) { _, new in new }
        inputs.battery = device.battery?.level
        if groups.contains(.device) {
            let detail = inputs.battery.map { "\(Int(($0 * 100).rounded()))%" } ?? "unknown"
            status[.battery] = .init(ok: inputs.battery != nil, detail: device.batteryCached ? "cached " + detail : detail,
                                     updated: device.battery?.levelMeasured, checked: .now)
        }
        if groups.contains(.app) {
            inputs.counter = CounterState.load(cache)
            inputs.stopwatch = StopwatchState.load(cache)
            inputs.timer = TimerState.load(cache)
            status[.counter] = .init(ok: true, detail: "\(inputs.counter.value)", updated: inputs.counter.updated, checked: now)
            status[.stopwatch] = .init(ok: true, detail: inputs.stopwatch.isRunning ? "running" : "stopped",
                                       updated: inputs.stopwatch.start ?? inputs.stopwatch.sessions.last?.end, checked: now)
        }
        if let weather = inputs.weather, now.timeIntervalSince(weather.fetched) >= WeatherReport.maxAge {
            inputs.fallbackDate = weather.fetched
        }
        if case .success(let health)? = inputs.health, health.fetched < now {
            inputs.fallbackDate = min(inputs.fallbackDate ?? health.fetched, health.fetched)
        }
        if let location = inputs.location, now.timeIntervalSince(location.updated) > 900 {
            inputs.fallbackDate = min(inputs.fallbackDate ?? location.updated, location.updated)
        }
        SourceStatus.record(status, cache: cache)
        WidgetLog.add("data " + status.sorted { $0.key.rawValue < $1.key.rawValue }
            .map { "\($0.key.rawValue)=\($0.value.ok ? "ok" : "no"):\($0.value.detail)" }.joined(separator: " "))
        return inputs
    }

    /// What's cached, without fixes or downloads (gallery previews must answer fast).
    static func cachedInputs(for spec: WidgetSpec) async -> LiveInputs {
        let cache = DataCache()
        let health = cache.read(HealthSummary.self, HealthSummary.cacheName)
        var inputs = LiveInputs(location: cache.read(StoredLocation.self, StoredLocation.cacheName),
                          weather: cache.read(WeatherReport.self, WeatherReport.cacheName),
                          health: health.map { .success($0) }, counter: CounterState.load(cache),
                          stopwatch: StopwatchState.load(cache), timer: TimerState.load(cache), settings: AppSettings.load(cache))
        let groups = DataRequirements.groups(for: spec)
        inputs.device = await DeviceData.read(groups: groups, language: RenderContext.preferredLanguage)
        inputs.battery = inputs.device.battery?.level
        if let place = inputs.location, !(0..<86400).contains(Date.now.timeIntervalSince(place.updated)) {
            inputs.location = nil
        }
        if inputs.location == nil { inputs.weather = nil }
        if let place = inputs.location, let report = inputs.weather,
           !report.isFresh(now: .now, latitude: place.latitude, longitude: place.longitude, unit: inputs.settings.temperatureUnit) {
            inputs.weather = nil
        }
        if let health, !(0..<10800).contains(Date.now.timeIntervalSince(health.fetched)) { inputs.health = nil }
        return inputs
    }

    // MARK: Sources

    static func location(cache: DataCache, now: Date) async -> (StoredLocation?, SourceStatus.Entry) {
        let cached = cache.read(StoredLocation.self, StoredLocation.cacheName)
        // Multiple widgets frequently run together after activation. Reuse the
        // app's recent fix before starting another potentially slow request.
        if let cached, (0..<60).contains(now.timeIntervalSince(cached.updated)) {
            return (cached, .init(ok: true, detail: "recent fix", updated: cached.updated, checked: now))
        }
        let (authorized, fix) = await WidgetProbes.fix()
        guard let fix else {
            if let cached, (0..<86400).contains(now.timeIntervalSince(cached.updated)) {
                let detail = authorized ? "no fix, cached" : "not authorized for widget, cached"
                return (cached, .init(ok: true, detail: detail, updated: cached.updated, checked: now))
            }
            return (nil, .init(ok: false, detail: authorized ? "no fix" : "not authorized for widget", updated: nil, checked: now))
        }
        let location = await PlaceNames.store(fix, previous: cached, now: now)
        let latestLocation = cache.publish(location, StoredLocation.cacheName, by: \.updated)
        return (latestLocation, .init(ok: true, detail: "fix ±\(Int(fix.horizontalAccuracy)) m", updated: latestLocation.updated, checked: .now))
    }

    static func weather(at location: StoredLocation, unit: AppSettings.TemperatureUnit, cache: DataCache,
                        now: Date) async -> (WeatherReport?, SourceStatus.Entry) {
        let cached = cache.read(WeatherReport.self, WeatherReport.cacheName)
        if let cached, cached.isFresh(now: now, latitude: location.latitude, longitude: location.longitude, unit: unit) {
            return (cached, .init(ok: true, detail: "cached \(Int(now.timeIntervalSince(cached.fetched) / 60)) min",
                                  updated: cached.fetched, checked: now))
        }
        do {
            let report = try await OpenMeteo.fetch(latitude: location.latitude, longitude: location.longitude, unit: unit, now: now)
            let latestReport = cache.publish(report, WeatherReport.cacheName, by: \.fetched)
            guard latestReport.isFresh(now: .now, latitude: location.latitude, longitude: location.longitude, unit: unit) else {
                return (report, .init(ok: true, detail: "fetched", updated: report.fetched, checked: .now))
            }
            return (latestReport, .init(ok: true, detail: "fetched", updated: latestReport.fetched, checked: .now))
        } catch {
            // A stale report (same unit, under 6 h) beats nothing while offline.
            if let cached, cached.isFresh(now: now, latitude: location.latitude, longitude: location.longitude, unit: unit, maximumAge: 6 * 3600) {
                return (cached, .init(ok: true, detail: "fetch failed, cached", updated: cached.fetched, checked: now))
            }
            return (nil, .init(ok: false, detail: "fetch failed: \(error.localizedDescription)", updated: cached?.fetched, checked: now))
        }
    }

    static func health(cache: DataCache, now: Date) async -> (Result<HealthSummary, HealthIssue>, SourceStatus.Entry) {
        let result = await HealthReader.read(now: now)
        switch result {
        case .success(let summary):
            let latestSummary = cache.publish(summary, HealthSummary.cacheName, by: \.fetched)
            return (.success(latestSummary), .init(ok: true, detail: "read \(summary.steps.count) days", updated: now, checked: now))
        case .failure(let issue):
            // Locked devices can't read HealthKit; a recent copy (under 3 h) is still real data.
            if issue == .error, let cached = cache.read(HealthSummary.self, HealthSummary.cacheName),
               (0..<10800).contains(now.timeIntervalSince(cached.fetched)) {
                return (.success(cached), .init(ok: true, detail: "read failed, cached", updated: cached.fetched, checked: now))
            }
            return (result, .init(ok: false, detail: issue.rawValue, updated: nil, checked: now))
        }
    }
}
