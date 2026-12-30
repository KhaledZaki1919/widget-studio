import CoreLocation
import Foundation
import WidgetKitCore

/// The widget extension's own data pipeline (ADR-016): without an App Group nothing comes from
/// the app, so each timeline gets what its template needs. Location from a fix of its own
/// (cached, with the city name), weather from MET Norway (cached, hourly), steps and sleep from
/// HealthKit, battery from the device, counter and stopwatch from its own files. Every source's
/// outcome goes to `SourceStatus` (the large check widget shows it) and to `WidgetLog`.
enum WidgetData {
    /// Inputs for a spec that reads `groups`, fetching what's missing or stale.
    static func inputs(for wanted: Set<Bindings.Group>, tickers wantedTickers: [String] = [], feeds wantedFeeds: [String] = [], now: Date = .now) async -> LiveInputs {
        // ADR-053: a paused source isn't asked at all.
        let controls = RemoteControls.current()
        let groups = wanted.subtracting(controls.pausedGroups)
        let tickers = controls.isOn(.markets) ? wantedTickers : []
        let feeds = controls.isOn(.feeds) ? wantedFeeds : []
        let cache = DataCache()
        let settings = AppSettings.load(cache)
        var inputs = LiveInputs(settings: settings)
        inputs.paused = controls.pausedGroups
        // Independent reads overlap a location fix and weather request. Empty
        // inputs must never trigger network, HealthKit, or cache writes.
        // Every wait has a limit (ADR-051): iOS shows gray bars until the timeline is here.
        async let healthResult: (Result<HealthSummary, HealthIssue>, SourceStatus.Entry, late: Bool)? = groups.contains(.health) ? Self.health(cache: cache, now: now) : nil
        async let prices: [String: MarketData.Quote]? = tickers.isEmpty ? [:]
            : Deadline.value(within: 6) { await MarketData.refresh(tickers, cache: cache, now: now) }
        async let articles: [String: FeedData.Feed]? = feeds.isEmpty ? [:]
            : Deadline.value(within: 6) { await FeedData.refresh(feeds, cache: cache, now: now) }
        var status: [SourceStatus.Source: SourceStatus.Entry] = [:]
        var late = false

        if !groups.isDisjoint(with: [.weather, .prayer, .location]) {
            let (location, entry, isLate) = await location(cache: cache, now: now)
            late = late || isLate
            inputs.location = location
            status[.location] = entry
            if groups.contains(.prayer) {
                status[.prayer] = location == nil
                    ? .init(ok: false, detail: "no location", updated: nil, checked: now)
                    : .init(ok: true, detail: "computed (\(settings.prayerMethod))", updated: now, checked: now)
            }
        }
        if groups.contains(.weather), let location = inputs.location {
            let (weather, entry, isLate) = await weather(at: location, unit: settings.temperatureUnit, cache: cache, now: now)
            late = late || isLate
            inputs.weather = weather
            status[.weather] = entry
        } else if groups.contains(.weather) {
            status[.weather] = .init(ok: false, detail: "no location", updated: nil, checked: now)
        }
        if let (health, entry, isLate) = await healthResult {
            late = late || isLate
            inputs.health = health
            status[.health] = entry
        }
        // ADR-029: prices of the spec's ticker fields.
        if !tickers.isEmpty {
            let quotes = await prices
            late = late || quotes == nil
            inputs.device.live.merge(MarketData.values(quotes ?? [:])) { _, new in new }
        }
        // ADR-034: custom data from the URLs in the design's url fields.
        if !feeds.isEmpty {
            let found = await articles
            late = late || found == nil
            inputs.device.live.merge(FeedData.values(found ?? [:])) { _, new in new }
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
            inputs.states = WidgetStates.load(cache)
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
        if let location = inputs.location, now.timeIntervalSince(location.updated) > 3600 {
            inputs.fallbackDate = min(inputs.fallbackDate ?? location.updated, location.updated)
        }
        // The late answer is in the cache in a moment: one early reload fetches it. Not more than twice an hour, or a
        // phone that never gets a fix would spend the day's reloads on it.
        let lastLate = cache.read(Date.self, "late-reload") ?? .distantPast
        if late, now.timeIntervalSince(lastLate) > 1800 {
            try? cache.write(now, "late-reload")
            inputs.isLate = true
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
        inputs.states = WidgetStates.load(cache)
        inputs.paused = RemoteControls.current().pausedGroups
        let groups = DataRequirements.groups(for: spec).subtracting(inputs.paused)
        inputs.device = await DeviceData.read(groups: groups, language: RenderContext.preferredLanguage)
        inputs.battery = inputs.device.battery?.level
        if let place = inputs.location, !(0..<86400).contains(Date.now.timeIntervalSince(place.updated)) {
            inputs.location = nil
        }
        if inputs.location == nil { inputs.weather = nil }
        if let place = inputs.location, let report = inputs.weather,
           !report.isFresh(now: .now, latitude: place.latitude, longitude: place.longitude, unit: inputs.settings.temperatureUnit,
                           maximumAge: WeatherReport.usableAge) {
            inputs.weather = nil
        }
        if let health, !(0..<10800).contains(Date.now.timeIntervalSince(health.fetched)) { inputs.health = nil }
        return inputs
    }

    // MARK: Sources

    static func location(cache: DataCache, now: Date) async -> (StoredLocation?, SourceStatus.Entry, late: Bool) {
        let cached = cache.read(StoredLocation.self, StoredLocation.cacheName)
        // Weather and prayer times don't change within a few streets: a fix of the last quarter hour
        // (the app's, or another widget's) is used without starting a slow request.
        if let cached, (0..<900).contains(now.timeIntervalSince(cached.updated)) {
            return (cached, .init(ok: true, detail: "recent fix", updated: cached.updated, checked: now), false)
        }
        let usable = cached.flatMap { (0..<86400).contains(now.timeIntervalSince($0.updated)) ? $0 : nil }
        let answer = await Deadline.value(within: usable == nil ? 8 : 1.5) { () -> (authorized: Bool, location: StoredLocation?) in
            let (authorized, fix) = await WidgetProbes.fix()
            guard let fix else { return (authorized, nil) }
            if usable == nil {
                // Coordinates are enough to start with; the place's name can take longer. One second older, so the
                // named one replaces it.
                _ = cache.publish(StoredLocation(latitude: fix.coordinate.latitude, longitude: fix.coordinate.longitude, altitude: nil,
                                                 updated: min(fix.timestamp, now).addingTimeInterval(-1)), StoredLocation.cacheName, by: \.updated)
            }
            let location = await PlaceNames.store(fix, previous: cached, now: now)
            return (authorized, cache.publish(location, StoredLocation.cacheName, by: \.updated))
        }
        if let found = answer?.location {
            return (found, .init(ok: true, detail: "fix", updated: found.updated, checked: .now), false)
        }
        let isLate = answer == nil
        let stored = usable ?? (isLate ? cache.read(StoredLocation.self, StoredLocation.cacheName) : nil)
        if let stored, (0..<86400).contains(now.timeIntervalSince(stored.updated)) {
            let detail = isLate ? "fix on its way, cached" : answer?.authorized == true ? "no fix, cached" : "not authorized for widget, cached"
            return (stored, .init(ok: true, detail: detail, updated: stored.updated, checked: now), isLate)
        }
        let detail = isLate ? "fix on its way" : answer?.authorized == true ? "no fix" : "not authorized for widget"
        return (nil, .init(ok: false, detail: detail, updated: nil, checked: now), isLate)
    }

    static func weather(at location: StoredLocation, unit: AppSettings.TemperatureUnit, cache: DataCache,
                        now: Date) async -> (WeatherReport?, SourceStatus.Entry, late: Bool) {
        let cached = cache.read(WeatherReport.self, WeatherReport.cacheName)
        func isFresh(_ report: WeatherReport, _ age: TimeInterval) -> Bool {
            report.isFresh(now: now, latitude: location.latitude, longitude: location.longitude, unit: unit, maximumAge: age)
        }
        if let cached, isFresh(cached, WeatherReport.maxAge) {
            return (cached, .init(ok: true, detail: "cached \(Int(now.timeIntervalSince(cached.fetched) / 60)) min",
                                  updated: cached.fetched, checked: now), false)
        }
        // The stored forecast covers the next hours, so it is right for now while the new one comes.
        let usable = cached.flatMap { isFresh($0, WeatherReport.usableAge) ? $0 : nil }
        let answer = await Deadline.value(within: usable == nil ? 8 : 2) { () -> Result<WeatherReport, Error> in
            do {
                let report = try await MetNorway.fetch(latitude: location.latitude, longitude: location.longitude, unit: unit,
                                                       previous: cached, now: now)
                let latest = cache.publish(report, WeatherReport.cacheName, by: \.fetched)
                let fits = latest.isFresh(now: .now, latitude: location.latitude, longitude: location.longitude, unit: unit)
                return .success(fits ? latest : report)
            } catch {
                return .failure(error)
            }
        }
        if case .success(let report)? = answer {
            return (report, .init(ok: true, detail: "fetched", updated: report.fetched, checked: .now), false)
        }
        var problem = "download on its way"
        if case .failure(let error)? = answer { problem = "fetch failed: \(error.localizedDescription)" }
        return (usable, .init(ok: usable != nil, detail: usable == nil ? problem : problem + ", cached", updated: cached?.fetched, checked: now),
                answer == nil)
    }

    static func health(cache: DataCache, now: Date) async -> (Result<HealthSummary, HealthIssue>, SourceStatus.Entry, late: Bool) {
        // Locked devices can't read HealthKit; a recent copy (under 3 h) is still real data.
        let cached = cache.read(HealthSummary.self, HealthSummary.cacheName).flatMap {
            (0..<10800).contains(now.timeIntervalSince($0.fetched)) ? $0 : nil
        }
        let answer = await Deadline.value(within: cached == nil ? 6 : 2.5) { () -> Result<HealthSummary, HealthIssue> in
            let result = await HealthReader.read(now: now)
            guard case .success(let summary) = result else { return result }
            return .success(cache.publish(summary, HealthSummary.cacheName, by: \.fetched))
        }
        let isLate = answer == nil
        let result = answer ?? .failure(.error)
        switch result {
        case .success(let summary):
            return (result, .init(ok: true, detail: "read \(summary.steps.count) days", updated: now, checked: now), false)
        case .failure(let issue):
            if issue == .error, let cached {
                return (.success(cached), .init(ok: true, detail: isLate ? "read on its way, cached" : "read failed, cached",
                                                updated: cached.fetched, checked: now), isLate)
            }
            return (result, .init(ok: false, detail: issue.rawValue, updated: nil, checked: now), isLate)
        }
    }
}
