import AVFAudio
import CoreLocation
import MediaPlayer
import Network
import Observation
import UIKit
import WidgetKit
import WidgetKitCore

/// The app's real data for previews (ADR-016), from the same providers the widget uses: location,
/// MET Norway (same cache format), prayer times, HealthKit, battery, and the app's own counter and
/// stopwatch. It also owns the settings and records its own `SourceStatus` ("app-status").
@MainActor
@Observable
final class LiveDataModel: NSObject, CLLocationManagerDelegate {
    private(set) var inputs = LiveInputs()
    private(set) var status = SourceStatus()
    private(set) var authorization: CLAuthorizationStatus = .notDetermined
    private(set) var isRefreshing = false
    private(set) var settings = AppSettings()

    /// Saves changed settings and refreshes previews; with an App Group the widget reads them too.
    func update(_ change: (inout AppSettings) -> Void) {
        var next = settings
        change(&next)
        guard next != settings else { return }
        settings = next
        try? next.save(cache)
        inputs.settings = next
        AppReloads.all("settings changed")
        Task { await refresh() }
    }

    static let appStatusName = "app-status"

    @ObservationIgnored private let cache = DataCache()
    @ObservationIgnored private let manager = CLLocationManager()
    @ObservationIgnored private var fixContinuation: CheckedContinuation<CLLocation?, Never>?
    @ObservationIgnored private var fixToken = UUID()

    override init() {
        super.init()
        let settings = AppSettings.load(cache)
        self.settings = settings
        inputs = LiveInputs(location: cache.read(StoredLocation.self, StoredLocation.cacheName),
                            weather: cache.read(WeatherReport.self, WeatherReport.cacheName),
                            counter: CounterState.load(cache), stopwatch: StopwatchState.load(cache), settings: settings)
        inputs.states = WidgetStates.load(cache)
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
        authorization = manager.authorizationStatus
    }

    /// Real data for previews at `now` (missing sources stay empty: previews show "--"). App Store
    /// screenshots (`-uiTestingSampleData`) use the sample data, since the Simulator has no
    /// location or Health data.
    func snapshot(now: Date) -> DataSnapshot {
        if Self.usesSampleData { return .sample(now: now) }
        return LiveData.snapshot(inputs, now: now)
    }

    #if DEBUG
    static let usesSampleData = ProcessInfo.processInfo.arguments.contains("-uiTestingSampleData")
    #else
    static let usesSampleData = false
    #endif

    @ObservationIgnored private var observingMusic = false
    @ObservationIgnored private var pending = Set<Bindings.Group>()
    @ObservationIgnored private var eventTask: Task<Void, Never>?
    @ObservationIgnored private var generation = 0

    func observeMusic(_ active: Bool) {
        let enabled = active && MediaControl.isAuthorized
        guard observingMusic != enabled else { return }
        observingMusic = enabled
        let player = MPMusicPlayerController.systemMusicPlayer
        if enabled { player.beginGeneratingPlaybackNotifications() }
        else { player.endGeneratingPlaybackNotifications() }
    }

    /// Something on the phone changed while the app is open: read that source again, show it, and reload the widgets that read
    /// it. Several events in a moment (level and charger change together) are one reading.
    func deviceEvent(_ group: Bindings.Group) {
        pending.insert(group)
        guard eventTask == nil else { return }
        eventTask = Task {
            try? await Task.sleep(for: .milliseconds(120))
            let groups = pending.subtracting(RemoteModel.shared.controls.pausedGroups)
            pending.removeAll()
            eventTask = nil
            // A battery or track change must never block on EventKit or a network path.
            show(await DeviceData.read(groups: groups, language: RenderContext.preferredLanguage), groups: groups)
            await RefreshEngine.changed(groups, reason: "device event")
        }
    }

    private static let prefixes: [Bindings.Group: [String]] = [
        .device: ["battery."], .media: ["media."], .audio: ["volume."], .system: ["system."], .calendar: ["calendar."], .reminders: ["reminders."], .tasks: ["tasks."],
    ]

    /// Puts a reading of `groups` in place of the one before. Every value of a group goes together, and an older battery
    /// reading (a slow one that started first) never replaces a newer one (ADR-068).
    private func show(_ fresh: DeviceValues, groups: Set<Bindings.Group>) {
        for prefix in groups.flatMap({ Self.prefixes[$0] ?? [] }) { inputs.device.live = inputs.device.live.filter { !$0.key.hasPrefix(prefix) } }
        inputs.device.live.merge(fresh.live) { _, new in new }
        if groups.contains(.device), (fresh.battery?.measured ?? .now) >= (inputs.device.battery?.measured ?? .distantPast) {
            inputs.device.battery = fresh.battery
            inputs.device.batteryCached = fresh.batteryCached
            inputs.battery = fresh.battery?.level
            inputs.measured.dates["device"] = fresh.battery?.levelMeasured
            recordBattery(fresh)
        }
        if groups.contains(.media) {
            inputs.device.media = fresh.media
            inputs.device.artwork = fresh.artwork
        }
        if groups.contains(.tasks) { inputs.device.noTasks = fresh.noTasks }
    }

    private func updateDevice(_ changes: Set<Bindings.Group>) async {
        let allowed = RemoteModel.shared.controls.pausedGroups
        // The battery first: calendars and reminders can take a second, and must not hold it up.
        show(await DeviceData.read(groups: Set([.device, .media, .audio]).subtracting(allowed), language: RenderContext.preferredLanguage),
             groups: Set([.device, .media, .audio]).subtracting(allowed))
        generation += 1
        let token = generation
        let slow = Set<Bindings.Group>([.system, .calendar, .reminders, .tasks]).subtracting(allowed)
        let device = await DeviceData.read(groups: slow, language: RenderContext.preferredLanguage)
        guard token == generation else { return }
        show(device, groups: slow)
        await RefreshEngine.changed(changes, reason: "active")
    }

    /// What the phone tells about while the app is on screen, without asking again and again: low-power mode, the clock, the
    /// time zone, the network and the volume. The battery and the player have their own notifications. Nothing of it runs
    /// in the background.
    func watchDevice(_ active: Bool) {
        guard active != (pathMonitor != nil) else { return }
        for watch in watches { NotificationCenter.default.removeObserver(watch) }
        watches = []
        pathMonitor?.cancel()
        pathMonitor = nil
        volume = nil
        guard active else { return }
        func watch(_ name: Notification.Name, _ change: @escaping @MainActor (LiveDataModel) -> Void) {
            watches.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    if let self { change(self) }
                }
            })
        }
        watch(.NSProcessInfoPowerStateDidChange) { $0.deviceEvent(.system) }
        for name in [Notification.Name.NSSystemTimeZoneDidChange, .NSSystemClockDidChange, UIApplication.significantTimeChangeNotification] {
            // Every prepared entry has the old clock in it.
            watch(name) { _ in AppReloads.all("clock or time zone changed") }
        }
        let monitor = NWPathMonitor()
        knowsNetwork = false
        monitor.pathUpdateHandler = { [weak self] _ in
            Task { @MainActor [weak self] in self?.networkChanged() }
        }
        monitor.start(queue: .global(qos: .utility))
        pathMonitor = monitor
        volume = AVAudioSession.sharedInstance().observe(\.outputVolume) { [weak self] _, _ in
            Task { @MainActor [weak self] in self?.deviceEvent(.audio) }
        }
    }

    @ObservationIgnored private var watches: [any NSObjectProtocol] = []
    @ObservationIgnored private var pathMonitor: NWPathMonitor?
    @ObservationIgnored private var volume: NSKeyValueObservation?
    @ObservationIgnored private var knowsNetwork = false

    /// Wi-Fi or mobile data came or went. Back online, what is old is fetched again.
    private func networkChanged() {
        // The monitor starts by saying how things are.
        guard knowsNetwork else {
            knowsNetwork = true
            return
        }
        deviceEvent(.system)
        guard inputs.weather.map({ Date.now.timeIntervalSince($0.fetched) >= WeatherReport.maxAge }) ?? (inputs.location != nil) else { return }
        Task { await refresh() }
    }

    private func recordBattery(_ device: DeviceValues) {
        let detail = inputs.battery.map { "\(Int(($0 * 100).rounded()))%" } ?? "unknown"
        let entry = SourceStatus.Entry(ok: inputs.battery != nil, detail: device.batteryCached ? "cached " + detail : detail,
                                       updated: device.battery?.levelMeasured, checked: .now)
        status.entries[.battery] = entry
        SourceStatus.record([.battery: entry], cache: cache, name: Self.appStatusName)

    }

    var isLocationAllowed: Bool { authorization == .authorizedWhenInUse || authorization == .authorizedAlways }

    func requestLocation() {
        manager.requestWhenInUseAuthorization()
    }

    func requestHealth() async {
        try? await HealthReader.requestAuthorization()
        UserDefaults.standard.set(true, forKey: Self.healthAskedKey)
        healthAsked = true
        await refresh()
    }

    /// iOS never says whether Health *read* access was granted, only that we asked; whether steps
    /// can be read (`isHealthReadable`) is the real answer.
    private(set) var healthAsked = UserDefaults.standard.bool(forKey: LiveDataModel.healthAskedKey)
    static let healthAskedKey = "healthAsked"

    var isHealthReadable: Bool {
        if case .success? = inputs.health { return true }
        return false
    }

    /// Re-reads every source. Cheap when caches are fresh.
    /// ADR-034: prices and custom data for a design shown in the app (the widget fetches its own).
    func loadExtras(for spec: WidgetSpec, fieldValues: [String: LocalizedText]) async {
        let tickers = MarketData.tickers(in: spec, fieldValues: fieldValues)
        let feeds = FeedData.urls(in: spec, fieldValues: fieldValues)
        guard !tickers.isEmpty || !feeds.isEmpty else { return }
        var live: [String: BindingResolver.Value] = [:]
        let controls = RemoteModel.shared.controls
        if !tickers.isEmpty, controls.isOn(.markets) { live.merge(MarketData.values(await MarketData.refresh(tickers, cache: cache))) { _, new in new } }
        if !feeds.isEmpty, controls.isOn(.feeds) { live.merge(FeedData.values(await FeedData.refresh(feeds, cache: cache))) { _, new in new } }
        inputs.device.live.merge(live) { _, new in new }
    }

    func refresh() async {
        inputs.timer = TimerState.load(cache)
        inputs.states = WidgetStates.load(cache)
        await updateDevice([.device, .media, .audio, .system, .tasks, .calendar, .reminders, .app])
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        let now = Date.now
        var updates: [SourceStatus.Source: SourceStatus.Entry] = [:]
        inputs.counter = CounterState.load(cache)
        inputs.stopwatch = StopwatchState.load(cache)

        if let location = inputs.location, !isLocationAllowed || !(0..<86400).contains(now.timeIntervalSince(location.updated)) {
            inputs.location = nil
            inputs.weather = nil
        }
        if isLocationAllowed, let fix = await oneFix() {
            let stored = await PlaceNames.store(fix, previous: inputs.location, now: now)
            guard isLocationAllowed else { return }
            let latestLocation = cache.publish(stored, StoredLocation.cacheName, by: \.updated)
            inputs.location = latestLocation
            updates[.location] = .init(ok: true, detail: "fix ±\(Int(fix.horizontalAccuracy)) m", updated: now, checked: now)
        } else {
            updates[.location] = .init(ok: inputs.location != nil, detail: isLocationAllowed ? "no fix" : "no permission",
                                       updated: inputs.location?.updated, checked: now)
        }

        if let location = inputs.location {
            updates[.prayer] = .init(ok: true, detail: "computed (\(settings.prayerMethod))", updated: now, checked: now)
            if !RemoteModel.shared.controls.isOn(.weather) {
                inputs.weather = nil
                updates[.weather] = .init(ok: false, detail: "paused", updated: nil, checked: now)
            } else if let cached = inputs.weather,
               cached.isFresh(now: now, latitude: location.latitude, longitude: location.longitude, unit: settings.temperatureUnit) {
                updates[.weather] = .init(ok: true, detail: "cached", updated: cached.fetched, checked: now)
            } else {
                do {
                    let report = try await MetNorway.fetch(latitude: location.latitude, longitude: location.longitude,
                                                           unit: settings.temperatureUnit, previous: inputs.weather, now: now)
                    guard isLocationAllowed else { return }
                    let latestReport = cache.publish(report, WeatherReport.cacheName, by: \.fetched)
                    inputs.weather = latestReport.isFresh(now: .now, latitude: location.latitude,
                                                           longitude: location.longitude, unit: settings.temperatureUnit) ? latestReport : nil
                    updates[.weather] = .init(ok: true, detail: "fetched", updated: now, checked: now)
                    await RefreshEngine.changed([.weather], reason: "weather fetched")
                } catch {
                    if inputs.weather?.isFresh(now: now, latitude: location.latitude, longitude: location.longitude,
                                               unit: settings.temperatureUnit, maximumAge: WeatherReport.usableAge) != true { inputs.weather = nil }
                    updates[.weather] = .init(ok: inputs.weather != nil, detail: "fetch failed", updated: inputs.weather?.fetched,
                                              checked: now)
                }
            }
        } else {
            updates[.prayer] = .init(ok: false, detail: "no location", updated: nil, checked: now)
            updates[.weather] = .init(ok: false, detail: "no location", updated: nil, checked: now)
        }

        // Paused from the dashboard (ADR-053): Health isn't asked.
        var health: Result<HealthSummary, HealthIssue> = .failure(.unavailable)
        if RemoteModel.shared.controls.isOn(.health) { health = await HealthReader.read(now: now) }
        inputs.health = health
        switch health {
        case .success(let summary):
            let latestSummary = cache.publish(summary, HealthSummary.cacheName, by: \.fetched)
            inputs.health = .success(latestSummary)
            updates[.health] = .init(ok: true, detail: "read \(summary.steps.count) days", updated: now, checked: now)
        case .failure(let issue):
            updates[.health] = .init(ok: false, detail: issue.rawValue, updated: nil, checked: now)
        }

        updates[.counter] = .init(ok: true, detail: "\(inputs.counter.value) (app)", updated: inputs.counter.updated, checked: now)
        updates[.stopwatch] = .init(ok: true, detail: inputs.stopwatch.isRunning ? "running (app)" : "stopped (app)",
                                    updated: inputs.stopwatch.start, checked: now)

        SourceStatus.record(updates, cache: cache, name: Self.appStatusName)
        status = SourceStatus.load(cache: cache, name: Self.appStatusName) ?? SourceStatus(entries: updates)
    }

    /// When the app last read a source (catalog group); nil when it couldn't.
    func measured(_ source: String) -> Date? {
        switch source {
        case "weather": inputs.weather?.fetched
        case "location": inputs.location?.updated
        case "device": inputs.device.battery?.levelMeasured
        case "health": if case .success(let health)? = inputs.health { health.fetched } else { nil }
        case "prayer": inputs.location == nil ? nil : .now
        case "time", "app": .now
        default: status.entries[.battery]?.checked
        }
    }

    /// The widget's own status: readable only when app and widget share a container (App Group).
    var widgetStatus: SourceStatus? {
        SourceStatus.load(cache: cache)
    }

    // MARK: Location

    private func oneFix() async -> CLLocation? {
        await withCheckedContinuation { continuation in
            finishFix(nil)
            let token = UUID()
            fixToken = token
            fixContinuation = continuation
            manager.requestLocation()
            Task {
                try? await Task.sleep(nanoseconds: 10_000_000_000)
                if self.fixToken == token { self.finishFix(nil) }
            }
        }
    }

    private func finishFix(_ location: CLLocation?) {
        fixContinuation?.resume(returning: location)
        fixContinuation = nil
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let location = locations.last
        Task { @MainActor in self.finishFix(location) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in self.finishFix(nil) }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            self.authorization = status
            if status == .denied || status == .restricted {
                self.inputs.location = nil
                self.inputs.weather = nil
                self.cache.remove(StoredLocation.cacheName)
                self.cache.remove(WeatherReport.cacheName)
            }
            if status == .authorizedWhenInUse || status == .authorizedAlways { await self.refresh() }
            AppReloads.all("location access changed")
        }
    }
}
