import CoreLocation
import Foundation
import WidgetKitCore

/// The widget extension's own data pipeline (ADR-016): without an App Group nothing comes from
/// the app, so each timeline gets what its template needs. Location from a fix of its own
/// (cached, with the city name), weather from MET Norway (cached, hourly), steps and sleep from
/// HealthKit, battery from the device, counter and stopwatch from its own files. Every source's
/// outcome goes to `SourceStatus` (the large check widget shows it) and to `WidgetLog`.
enum WidgetData {
    /// Why the data is read, which decides how long the widget may wait for it (ADR-068).
    enum Pace {
        /// iOS asked for the next timeline: what is missing or old is fetched, within limits.
        case planned
        /// The widget was tapped a moment ago and its answer must show now: what is stored is used, nothing is waited for.
        case answering
        /// The user pressed the refresh button: everything is asked for again.
        case asked
    }

    /// What one widget reads: its design's sources, its record, its address and ticker fields.
    struct Wanted {
        var groups: Set<Bindings.Group>
        var names: Set<String>?
        var tickers: [String] = []
        var feeds: [String] = []
        /// Whose variables it shows; nil for every record.
        var scope: String?

        init(spec: WidgetSpec, design: SavedDesign? = nil) {
            groups = DataRequirements.groups(for: spec)
            names = DataRequirements.names(in: spec)
            let values = design?.fieldValues ?? [:]
            tickers = MarketData.tickers(in: spec, fieldValues: values)
            feeds = FeedData.urls(in: spec, fieldValues: values)
            scope = design?.stateScope ?? spec.id
        }

        init(_ request: RefreshRequest) {
            groups = request.groups
            tickers = request.tickers
            feeds = request.feeds
        }
    }

    /// The widget's data for its next timeline. `mode`: a design the user set to manual reads only what is stored, until a
    /// tap on refresh or the app brings something new.
    static func timeline(_ wanted: Wanted, kind: String, mode: RefreshMode = .smart, now: Date) async -> (inputs: LiveInputs, pace: Pace) {
        let pace: Pace = TapTrace.isAnswering(kind, now: now) || mode == .manual ? .answering : .planned
        var inputs = await Self.inputs(for: wanted, pace: pace, now: now)
        // A refresh a moment ago says what came of it.
        if let report = RefreshReport.latest(kind, now: now) { inputs.measured.problem = report.outcome }
        if mode == .manual { inputs.isLate = false }
        return (inputs, pace)
    }

    /// Inputs for what a widget reads, fetching what's missing or stale.
    static func inputs(for reading: Wanted, pace: Pace = .planned, now: Date = .now) async -> LiveInputs {
        let wanted = reading.groups, wantedTickers = reading.tickers, wantedFeeds = reading.feeds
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
        let isAsked = pace == .asked, isAnswering = pace == .answering
        async let healthResult: (Result<HealthSummary, HealthIssue>, SourceStatus.Entry, late: Bool)? = groups.contains(.health) ? Self.health(cache: cache, pace: pace, now: now) : nil
        async let prices: [String: MarketData.Quote]? = tickers.isEmpty || isAnswering ? [:]
            : Deadline.value(within: 6) { await MarketData.refresh(tickers, asked: isAsked, cache: cache, now: now) }
        async let articles: [String: FeedData.Feed]? = feeds.isEmpty || isAnswering ? [:]
            : Deadline.value(within: 6) { await FeedData.refresh(feeds, asked: isAsked, cache: cache, now: now) }
        var status: [SourceStatus.Source: SourceStatus.Entry] = [:]
        var late = false

        if !groups.isDisjoint(with: [.weather, .prayer, .location]) {
            let (location, entry, isLate) = await location(cache: cache, pace: pace, now: now)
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
            let (weather, entry, isLate) = await weather(at: location, unit: settings.temperatureUnit, cache: cache, pace: pace, now: now)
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
        // ADR-029: prices of the spec's ticker fields. ADR-034: custom data from the URLs in the design's url fields. When no
        // answer comes, the last one stays, with its own time (ADR-068).
        if !tickers.isEmpty {
            let answer = await prices
            late = late || answer == nil
            let quotes = isAnswering || answer == nil ? MarketData.stored(tickers, cache: cache, now: now) : answer ?? [:]
            inputs.device.live.merge(MarketData.values(quotes)) { _, new in new }
            inputs.measured.dates["market"] = quotes.values.map(\.fetched).min()
            if quotes.isEmpty { inputs.measured.problem = .unavailable }
        }
        if !feeds.isEmpty {
            let answer = await articles
            late = late || answer == nil
            let found = isAnswering || answer == nil ? FeedData.stored(feeds, cache: cache, now: now) : answer ?? [:]
            inputs.device.live.merge(FeedData.values(found)) { _, new in new }
            let oldest = [inputs.measured.dates["market"], found.values.map(\.fetched).min()].compactMap { $0 }.min()
            inputs.measured.dates["market"] = oldest
            if found.isEmpty { inputs.measured.problem = .unavailable }
        }
        // Sample volatile state last, after slow network and location work.
        let device = await DeviceData.read(groups: groups, names: reading.names, language: RenderContext.preferredLanguage)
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
            inputs.states = reading.scope.map { StateStore(cache).load([$0]) } ?? StateStore(cache).load()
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
        await measure(&inputs, groups: groups, tickers: tickers, feeds: feeds, pace: pace, now: now)
        // An answer from old values: the new ones are fetched by the next timeline, which is asked for soon.
        if isAnswering, inputs.measured.isStale(at: now) || !groups.isDisjoint(with: [.weather, .location]) && inputs.location == nil { late = true }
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

    /// When each source on the widget was measured, and what is wrong with the ones that gave nothing (ADR-068).
    private static func measure(_ inputs: inout LiveInputs, groups: Set<Bindings.Group>, tickers: [String], feeds: [String], pace: Pace, now: Date) async {
        var dates = inputs.measured.dates
        if groups.contains(.weather) { dates["weather"] = inputs.weather?.fetched }
        if groups.contains(.location) { dates["location"] = inputs.location?.updated }
        if groups.contains(.device) { dates["device"] = inputs.device.battery?.levelMeasured }
        if groups.contains(.health), case .success(let health)? = inputs.health { dates["health"] = health.fetched }
        // Read from the phone a moment ago.
        for (group, prefix) in [(Bindings.Group.calendar, "calendar."), (.reminders, "reminders."), (.tasks, "tasks."), (.media, "media."), (.audio, "volume."),
                                (.system, "system.")] where groups.contains(group) && inputs.device.live.keys.contains(where: { $0.hasPrefix(prefix) }) {
            dates[group.rawValue] = now
        }
        inputs.measured.dates = dates
        if !groups.isDisjoint(with: [.weather, .prayer, .location]), inputs.location == nil {
            inputs.measured.problem = await WidgetProbes.mayLocate ? .unavailable : .permission
        } else if groups.contains(.weather), inputs.weather == nil {
            inputs.measured.problem = .unavailable
        } else if groups.contains(.tasks), inputs.device.noTasks {
            inputs.measured.problem = .permission
        }
        let usesNetwork = groups.contains(.weather) || !tickers.isEmpty || !feeds.isEmpty
        // Only when something came out old or empty: asking takes a moment.
        if usesNetwork, pace == .asked, inputs.measured.problem == .unavailable || inputs.measured.isStale(at: now) || (inputs.weather?.fetched ?? now) < now,
           await !DeviceData.isOnline() {
            inputs.measured.problem = .offline
        }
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

    static func location(cache: DataCache, pace: Pace = .planned, now: Date) async -> (StoredLocation?, SourceStatus.Entry, late: Bool) {
        let cached = cache.read(StoredLocation.self, StoredLocation.cacheName)
        // Weather and prayer times don't change within a few streets: a fix of the last quarter hour
        // (the app's, or another widget's) is used without starting a slow request.
        let fresh: TimeInterval = pace == .asked ? 60 : 900
        if let cached, (0..<fresh).contains(now.timeIntervalSince(cached.updated)) {
            return (cached, .init(ok: true, detail: "recent fix", updated: cached.updated, checked: now), false)
        }
        let usable = cached.flatMap { (0..<86400).contains(now.timeIntervalSince($0.updated)) ? $0 : nil }
        // The widget was just tapped: the place can wait for the next timeline.
        if pace == .answering {
            return (usable, .init(ok: usable != nil, detail: usable == nil ? "no fix yet" : "cached, answering a tap", updated: usable?.updated, checked: now), false)
        }
        let answer = await Deadline.value(within: usable == nil ? 8 : pace == .asked ? 4 : 1.5) { () -> (authorized: Bool, location: StoredLocation?) in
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
                        pace: Pace = .planned, now: Date) async -> (WeatherReport?, SourceStatus.Entry, late: Bool) {
        let cached = cache.read(WeatherReport.self, WeatherReport.cacheName)
        func isFresh(_ report: WeatherReport, _ age: TimeInterval) -> Bool {
            report.isFresh(now: now, latitude: location.latitude, longitude: location.longitude, unit: unit, maximumAge: age)
        }
        // MET Norway asks not to be called again for a forecast that can't be new yet: ten minutes also for the user's own tap.
        if let cached, isFresh(cached, pace == .asked ? 600 : WeatherReport.maxAge) {
            return (cached, .init(ok: true, detail: "cached \(Int(now.timeIntervalSince(cached.fetched) / 60)) min",
                                  updated: cached.fetched, checked: now), false)
        }
        // The stored forecast covers the next hours, so it is right for now while the new one comes.
        let usable = cached.flatMap { isFresh($0, WeatherReport.usableAge) ? $0 : nil }
        let paused = pace == .planned && Downloads.isPaused("weather", cache: cache, now: now)
        if pace == .answering || paused {
            return (usable, .init(ok: usable != nil, detail: paused ? "failed lately, cached" : "cached, answering a tap", updated: cached?.fetched, checked: now), false)
        }
        let answer = await Deadline.value(within: usable == nil ? 8 : pace == .asked ? 6 : 2) { () -> Result<WeatherReport, Error> in
            do {
                let report = try await MetNorway.fetch(latitude: location.latitude, longitude: location.longitude, unit: unit,
                                                       previous: cached, now: now)
                Downloads.finished("weather", ok: true, cache: cache, now: now)
                let latest = cache.publish(report, WeatherReport.cacheName, by: \.fetched)
                let fits = latest.isFresh(now: .now, latitude: location.latitude, longitude: location.longitude, unit: unit)
                return .success(fits ? latest : report)
            } catch {
                Downloads.finished("weather", ok: false, cache: cache, now: now)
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

    static func health(cache: DataCache, pace: Pace = .planned, now: Date) async -> (Result<HealthSummary, HealthIssue>, SourceStatus.Entry, late: Bool) {
        // Locked devices can't read HealthKit; a recent copy (under 3 h) is still real data.
        let cached = cache.read(HealthSummary.self, HealthSummary.cacheName).flatMap {
            (0..<10800).contains(now.timeIntervalSince($0.fetched)) ? $0 : nil
        }
        if pace == .answering, let cached {
            return (.success(cached), .init(ok: true, detail: "cached, answering a tap", updated: cached.fetched, checked: now), false)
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
