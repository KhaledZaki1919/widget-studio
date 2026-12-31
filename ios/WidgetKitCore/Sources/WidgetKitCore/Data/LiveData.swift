import Foundation

/// The data groups a spec reads (brief §4.5), so a widget knows what it must have before it can
/// draw real numbers (ADR-016).
public enum DataRequirements {
    public static func groups(for spec: WidgetSpec) -> Set<Bindings.Group> {
        var groups: Set<Bindings.Group> = spec.allLayers.contains { if case .forecastRow = $0.content { true } else { false } } ? [.weather] : []
        for name in bindingNames(in: spec) {
            if let parsed = Bindings.Name(name) { groups.insert(parsed.group) }
        }
        return groups
    }

    /// Whether the spec shows the Qibla direction (a tap then opens the live compass in the app).
    public static func showsQibla(_ spec: WidgetSpec) -> Bool {
        bindingNames(in: spec).contains { $0.hasPrefix("qibla.") }
    }

    /// Every binding name, without the spaces some designs write around them.
    public static func names(in spec: WidgetSpec) -> Set<String> {
        Set(bindingNames(in: spec).map { $0.trimmingCharacters(in: .whitespaces) })
    }

    /// Every binding name in the spec's layers.
    static func bindingNames(in spec: WidgetSpec) -> [String] {
        spec.allLayers.flatMap { bindingNames(in: $0) }
    }

    static func bindingNames(in layer: Layer) -> [String] {
        var strings: [String] = []
        strings += [layer.when, layer.rotation].compactMap { $0 }
        switch layer.content {
        case .text(let text):
            strings += text.value.allValues + [text.live?.target].compactMap { $0 }
            strings += (text.spans ?? []).flatMap(\.text.allValues)
        case .icon(let icon): strings.append(icon.symbol)
        case .dotGrid(let grid): strings += [grid.values] + (grid.mask == .weather ? ["{{weather.kind}}", "{{time.isDay}}"] : [])
        case .dotBars(let bars): strings += [bars.values] + (bars.labels?.allValues ?? [])
        case .ring(let ring): strings.append(ring.progress)
        case .forecastRow: break
        case .analogClock(let clock): strings += [clock.timezone].compactMap { $0 }
        case .button(let button): strings += [button.arg].compactMap { $0 }
        case .list(let list):
            for item in list.items {
                strings += item.title.allValues
                strings += item.detail?.allValues ?? []
                strings += item.subtitle?.allValues ?? []
                strings += item.detail2?.allValues ?? []
                strings += [item.done, item.color, item.icon].compactMap { $0 }
            }
        case .progressBar(let bar): strings += [bar.progress, bar.markers].compactMap { $0 }
        case .image(let image): strings.append(image.source)
        case .states(let states): strings += states.expanded.compactMap(\.when) + [states.value].compactMap { $0 }
        case .chart(let chart):
            strings += [chart.values, chart.baseline].compactMap { $0 } + (chart.xLabels?.allValues ?? []) + (chart.yLabels?.allValues ?? [])
        case .shape(let shape): strings += [shape.progress].compactMap { $0 }
        case .calendarMonth, .stack, .spacer, .unknown: break
        }
        return strings.flatMap(Bindings.names(in:))
    }
}

/// Why a data group has nothing real to show (the widget then shows a message).
public enum DataGap: String, Codable, Sendable {
    /// No location yet (permission or no fix): weather, prayer and coordinates need it.
    case noLocation
    /// Location known, but no weather could be fetched yet.
    case noWeather
    /// Steps and sleep can't be read here (`HealthIssue`).
    case noHealth
    case noBattery
    /// Reminders access isn't granted, and tasks live there on iOS.
    case noTasks
    /// The source is switched off for now from the dashboard (ADR-053).
    case paused
}

/// Everything real the renderer can use at one moment (ADR-016).
public struct LiveInputs: Sendable {
    public var fallbackDate: Date?
    /// A source was still on its way when the timeline was due (`Deadline`): reload soon.
    public var isLate = false
    /// Sources the dashboard switched off.
    public var paused: Set<Bindings.Group> = []
    public var location: StoredLocation?
    public var weather: WeatherReport?
    public var health: Result<HealthSummary, HealthIssue>?
    /// 0…1, nil when unknown.
    public var battery: Double?
    public var counter: CounterState
    public var stopwatch: StopwatchState
    public var timer: TimerState
    /// ADR-058: the widgets' own variables.
    public var states = WidgetStates()
    public var settings: AppSettings
    /// Catalog bindings read from the device (`DeviceData`, ADR-027).
    public var device = DeviceValues()
    /// When each source on the widget was measured, and what went wrong (ADR-068).
    public var measured = Measurements()

    public init(location: StoredLocation? = nil, weather: WeatherReport? = nil, health: Result<HealthSummary, HealthIssue>? = nil,
                battery: Double? = nil, counter: CounterState = CounterState(), stopwatch: StopwatchState = StopwatchState(),
                timer: TimerState = TimerState(), settings: AppSettings = AppSettings()) {
        self.location = location
        self.weather = weather
        self.health = health
        self.battery = battery
        self.counter = counter
        self.stopwatch = stopwatch
        self.timer = timer
        self.settings = settings
    }
}

public enum LiveData {
    /// Real data only: whatever is missing stays nil (renders "--" or triggers a `DataGap`).
    public static func snapshot(_ inputs: LiveInputs, now: Date, calendar: Calendar = .current, language: String = RenderContext.preferredLanguage) -> DataSnapshot {
        var data = DataSnapshot()
        let zone = calendar.timeZone
        if let location = inputs.location {
            data.latitude = location.latitude
            data.longitude = location.longitude
            data.altitude = location.altitude
            data.prayer = PrayerCalculator.prayer(latitude: location.latitude, longitude: location.longitude, date: now,
                                                  timeZone: zone, method: inputs.settings.prayerMethod)
            data.qiblaBearing = PrayerCalculator.qibla(latitude: location.latitude, longitude: location.longitude)
            data.place = location.city
        }
        data.live = inputs.device.live
        // A timeline may outlive the next appointment. Re-evaluate the
        // preloaded rows for every dated entry, even without another query.
        if case .date(let start)? = data.live["calendar.next.time"], start < now {
            let next = (1...4).first { index in
                guard case .date(let date)? = data.live["calendar.\(index).time"] else { return false }
                return date >= now
            }
            for field in ["title", "time", "location", "end"] {
                data.live["calendar.next." + field] = next.flatMap { inputs.device.live["calendar.\($0).\(field)"] }
            }
        }
        data.media = inputs.device.media
        data.timer = inputs.timer
        data.states = inputs.states
        if let weather = inputs.weather {
            data.weather = weather.snapshot(now: now, city: inputs.location?.city)
            data.live.merge(weather.liveValues(now: now)) { _, new in new }
        }
        if case .success(let health)? = inputs.health {
            let goal = Double(inputs.settings.stepGoal)
            data.stepsToday = health.stepsToday(now: now, calendar: calendar)
            data.stepsStreak = Double(health.streak(now: now, goal: goal, calendar: calendar))
            data.stepsMonthGrid = health.monthLevels(now: now, goal: goal, calendar: calendar)
            data.stepsMonth = health.monthTotal(now: now, calendar: calendar)
            data.sleepLastNight = health.sleepLastNight(now: now, calendar: calendar).map(HealthSummary.duration(minutes:))
            data.sleepWeek = health.sleepWeek(now: now, calendar: calendar)
            if goal > 0 {
                let share = min(health.stepsToday(now: now, calendar: calendar) / goal, 1)
                data.live["steps.progress"] = .number(share, display: String(Int((share * 100).rounded())))
            }
            if let window = health.sleepWindow(now: now, calendar: calendar) {
                data.live["sleep.bedtime"] = .date(window.start)
                data.live["sleep.wake"] = .date(window.end)
            }
            // ADR-029: heart, stress, energy, activity, stages and steps per hour.
            let extras = health.extras ?? HealthExtras()
            data.live.merge(extras.values(now: now, calendar: calendar, sleepMinutes: health.sleepLastNight(now: now, calendar: calendar))) { _, new in new }
        }
        // Level, icon, charger and age come from one reading, so they can't disagree (ADR-068).
        if let battery = inputs.device.battery {
            data.batteryLevel = battery.level
            data.live.merge(battery.live(at: now)) { _, new in new }
        } else {
            data.batteryLevel = inputs.battery
        }
        data.live["data.lastUpdated"] = .date(inputs.measured.oldest ?? now)
        data.live["data.isStale"] = DeviceFormat.bool(inputs.measured.isStale(at: now))
        data.live["data.status"] = .text((inputs.measured.problem ?? .updated).text(language))
        data.counter = Double(inputs.counter.count(in: inputs.settings.dhikrList))
        data.dhikr = inputs.counter.dhikr(in: inputs.settings.dhikrList)
        data.stopwatchStart = inputs.stopwatch.start
        data.focusToday = HealthSummary.duration(minutes: inputs.stopwatch.minutes(on: now, now: now, calendar: calendar))
        data.focusWeek = inputs.stopwatch.week(now: now, calendar: calendar)
        return data
    }

    private static func bindingNamesNeedLevel(_ spec: WidgetSpec) -> Bool {
        DataRequirements.bindingNames(in: spec).contains { $0 == "battery.level" || $0 == "battery.symbol" }
    }

    /// The first group the spec needs that has no real data, if any.
    public static func gap(for spec: WidgetSpec, _ inputs: LiveInputs) -> DataGap? {
        // A widget with a record of its own keeps counting offline and without a permission; what is missing shows "--" (ADR-064).
        if spec.state?.isEmpty == false { return nil }
        let groups = DataRequirements.groups(for: spec)
        // Without music the design still draws, with "--"; a widget made of weather or health data has nothing to show.
        if !groups.isDisjoint(with: inputs.paused.intersection([.weather, .health])) { return .paused }
        if !groups.isDisjoint(with: [.weather, .prayer, .location]), inputs.location == nil { return .noLocation }
        if groups.contains(.weather), inputs.weather == nil { return .noWeather }
        if groups.contains(.health) {
            guard case .success? = inputs.health else { return .noHealth }
        }
        if groups.contains(.device), inputs.battery == nil,
           bindingNamesNeedLevel(spec) { return .noBattery }
        if groups.contains(.tasks), inputs.device.noTasks { return .noTasks }
        return nil
    }
}
