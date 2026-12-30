import CoreGraphics
import Foundation
#if os(iOS)
import AVFAudio
import EventKit
import MediaPlayer
import Network
import UIKit
#endif

/// Catalog bindings read from the device for one timeline (ADR-027).
public struct BatteryReading: Codable, Equatable, Sendable {
    public let level: Double
    public let charging: Bool?
    /// When the device itself was read: orders readings and expires the cache.
    public let measured: Date
    /// When the precise level this reading borrows was sent (ADR-047); nil for the device's own level.
    public var sampled: Date?
    /// The level the Shortcuts app gave (1% steps). `UIDevice` rounds to 5% since iOS 17 (ADR-042).
    public var exact: Bool?

    public init?(level: Double, charging: Bool?, measured: Date, exact: Bool? = nil, sampled: Date? = nil) {
        self.exact = exact
        self.sampled = sampled
        guard (0...1).contains(level) else { return nil }
        self.level = level
        self.charging = charging
        self.measured = measured
    }

    public func usable(at now: Date) -> Bool {
        (0...1).contains(level) && (0..<900).contains(now.timeIntervalSince(measured))
            && (sampled.map { (0..<Self.exactLifetime).contains(now.timeIntervalSince($0)) } ?? true)
    }

    /// The age of the number shown: a later rounded reading never makes a precise one look newer.
    public var levelMeasured: Date { sampled ?? measured }

    /// How long a precise level may refine the device's rounded one.
    public static let exactLifetime: TimeInterval = 7200

    public static let cacheName = "battery-v1"
    /// The last level sent by the user's Shortcuts automation.
    public static let exactCacheName = "battery-exact-v1"
    static let step = 0.05

    /// A level as Shortcuts sends it: `87` or a share (`0.87`); 1 means 1%.
    public static func exact(shortcut value: Double, charging: Bool?, measured: Date) -> BatteryReading? {
        guard value.isFinite, value >= 0, value <= 100 else { return nil }
        return BatteryReading(level: value < 1 ? value : value / 100, charging: charging, measured: measured, exact: true)
    }

    /// The device's rounded reading, or the exact one while it still agrees with it: within one
    /// rounding step, on the same side of the charger and under two hours old. So the number shown is
    /// never further off than the device's own. The precise level keeps its own time in `sampled`.
    public func refined(by exact: BatteryReading?) -> BatteryReading {
        guard let exact, abs(exact.level - level) < Self.step - 0.0001,
              (0..<Self.exactLifetime).contains(measured.timeIntervalSince(exact.measured)),
              exact.charging == nil || charging == nil || exact.charging == charging else { return self }
        return BatteryReading(level: exact.level, charging: charging ?? exact.charging, measured: measured, exact: true,
                              sampled: exact.measured) ?? self
    }
}

public struct DeviceValues: Sendable {
    public var battery: BatteryReading?
    public var batteryCached = false
    public var live: [String: BindingResolver.Value] = [:]
    public var media: MediaPlayback?
    public var artwork: CGImage?
    /// A widget that needs tasks can't read Reminders here.
    public var noTasks = false

    public init() {}
}

/// The actions a widget tap performs without leaving the home screen. `CapabilityDriftTests`
/// fails when a catalog action marked native on iOS is neither here nor in `AppActions`.
public enum NativeActions {
    public static let widgetExtension: Set<String> = [
        "counter.increment", "counter.reset", "counter.next", "stopwatch.toggle",
        "timer.toggle", "timer.add", "timer.reset", "media.playPause", "media.next", "media.previous", "task.toggle",
        // ADR-058: the widget's own variables.
        "state.run",
    ]
    /// Opened by the app when the widget's link arrives.
    public static let app: Set<String> = [
        "open.app", "open.url", "open.deeplink", "call.dial", "message.open", "calendar.open", "reminders.open",
        "compass.open", "weather.open", "media.open", "task.add",
        // ADR-029: the system apps, by their URL schemes.
        "alarm.open", "clock.open", "health.open",
        // ADR-044: opened or done by the app itself, no Shortcut needed.
        "camera.open", "qr.scan", "assistant.open", "system.toggle.torch", "brightness.up", "brightness.down",
    ]
}

/// Pure pieces of the readers, so the unit tests cover them on any host.
public enum DeviceFormat {
    static func bool(_ value: Bool) -> BindingResolver.Value { .text(value ? "1" : "0") }

    static func share(_ value: Double) -> BindingResolver.Value {
        .number(value, display: String(Int((min(max(value, 0), 1) * 100).rounded())))
    }

    public static func batterySymbol(_ level: Double) -> String {
        switch level {
        case ..<0.125: "battery.0"
        case ..<0.375: "battery.25"
        case ..<0.625: "battery.50"
        case ..<0.875: "battery.75"
        default: "battery.100"
        }
    }

    public static func volumeSymbol(_ level: Double) -> String {
        switch level {
        case ..<0.01: "speaker.slash.fill"
        case ..<0.5: "speaker.wave.2.fill"
        default: "speaker.wave.3.fill"
        }
    }

    public static func volumeValues(_ level: Double) -> [String: BindingResolver.Value] {
        ["volume.level": share(level), "volume.muted": bool(level < 0.01), "volume.symbol": .text(volumeSymbol(level))]
    }

    /// Up to `limit` upcoming events as `calendar.N.*`, plus `calendar.next.*` and the count of today's.
    public static func events(_ events: [(title: String, start: Date, location: String?)], now: Date,
                              calendar: Calendar) -> [String: BindingResolver.Value] {
        var live: [String: BindingResolver.Value] = [:]
        let upcoming = events.filter { $0.start >= now }.sorted { $0.start < $1.start }
        live["calendar.count"] = .number(Double(events.filter { calendar.isDate($0.start, inSameDayAs: now) }.count),
                                         display: String(events.filter { calendar.isDate($0.start, inSameDayAs: now) }.count))
        if let next = upcoming.first {
            live["calendar.next.title"] = .text(next.title)
            live["calendar.next.time"] = .date(next.start)
            live["calendar.next.location"] = .text(next.location ?? "")
        }
        for (index, event) in upcoming.prefix(4).enumerated() {
            live["calendar.\(index + 1).title"] = .text(event.title)
            live["calendar.\(index + 1).time"] = .date(event.start)
            live["calendar.\(index + 1).location"] = .text(event.location ?? "")
        }
        return live
    }

    public struct CalendarDetails: Sendable {
        public let start: Date
        public let end: Date
        public let calendar: String
        public let color: String
    }

    /// ADR-029: `calendar.N.end`, `.calendar`, `.color` and `calendar.next.end`, in the order of `events`.
    public static func eventExtras(_ events: [CalendarDetails], now: Date,
                                   calendar: Calendar) -> [String: BindingResolver.Value] {
        var live: [String: BindingResolver.Value] = [:]
        let upcoming = events.filter { $0.start >= now }.sorted { $0.start < $1.start }
        if let next = upcoming.first { live["calendar.next.end"] = .date(next.end) }
        for (index, event) in upcoming.prefix(4).enumerated() {
            live["calendar.\(index + 1).end"] = .date(event.end)
            live["calendar.\(index + 1).calendar"] = .text(event.calendar)
            live["calendar.\(index + 1).color"] = .text(event.color)
        }
        return live
    }

    public static func reminders(_ titles: [String]) -> [String: BindingResolver.Value] {
        var live: [String: BindingResolver.Value] = ["reminders.count": .number(Double(titles.count), display: String(titles.count))]
        for (index, title) in titles.prefix(4).enumerated() { live["reminders.\(index + 1).title"] = .text(title) }
        return live
    }

    /// When nothing plays (or the app has no access), the title says so instead of "--".
    public static func nothingPlaying(language: String) -> BindingResolver.Value {
        .text(language.hasPrefix("ar") ? "لا يوجد تشغيل" : "Not playing")
    }
}

public enum DeviceData {
    /// Reads only what `groups` needs. Anything iOS won't give stays absent and renders "--"
    /// (or the off look of a switch); the catalog says which.
    @MainActor
    public static func read(groups: Set<Bindings.Group>, language: String, now: Date = .now) async -> DeviceValues {
        var values = DeviceValues()
        #if os(iOS)
        if groups.contains(.audio) {
            values.live.merge(DeviceFormat.volumeValues(Double(AVAudioSession.sharedInstance().outputVolume))) { _, new in new }
        }
        if groups.contains(.system) {
            values.live["system.lowPower"] = DeviceFormat.bool(ProcessInfo.processInfo.isLowPowerModeEnabled)
            values.live["system.darkMode"] = DeviceFormat.bool(UITraitCollection.current.userInterfaceStyle == .dark)
            if let path = await currentPath() {
                values.live["system.wifi"] = DeviceFormat.bool(path.usesInterfaceType(.wifi))
                values.live["system.mobileData"] = DeviceFormat.bool(path.usesInterfaceType(.cellular))
            }
        }
        if groups.contains(.calendar) {
            let events = await calendarValues(now: now)
            values.live.merge(events) { _, new in new }
        }
        if groups.contains(.reminders) {
            let reminders = await reminderValues()
            values.live.merge(reminders) { _, new in new }
        }
        if groups.contains(.tasks) {
            values.noTasks = !TaskStore.isAuthorized
            let tasks = await TaskStore().load()
            values.live.merge(TaskFormat.values(tasks, now: now, calendar: .current, language: language)) { _, new in new }
        }
        if groups.contains(.device) {
            let sample = await batterySample()
            let charging = sample.charging
            let cache = DataCache()
            let key = BatteryReading.cacheName
            if let sample = BatteryReading(level: sample.level, charging: charging, measured: .now) {
                let exact = cache.read(BatteryReading.self, BatteryReading.exactCacheName)
                values.battery = cache.publish(sample.refined(by: exact), key, by: \.measured)
            } else if let cached = cache.read(BatteryReading.self, key), cached.usable(at: .now) {
                values.battery = cached
                values.batteryCached = true
            }
            if let level = values.battery?.level { values.live["battery.symbol"] = .text(DeviceFormat.batterySymbol(level)) }
            if let charging = charging ?? values.battery?.charging { values.live["battery.charging"] = DeviceFormat.bool(charging) }
        }
        if groups.contains(.media) { readMedia(into: &values, language: language, now: .now) }
        #endif
        return values
    }

    #if os(iOS)
    /// The battery now. iOS keeps a suspended widget process between timelines, and `UIDevice` only
    /// updates through notifications that process never got, so there monitoring restarts for every
    /// read. The app stays subscribed: restarting it would post the change it is reacting to.
    @MainActor
    static func batterySample() async -> (level: Double, charging: Bool?) {
        let device = UIDevice.current
        if Bundle.main.bundlePath.hasSuffix(".appex") { device.isBatteryMonitoringEnabled = false }
        device.isBatteryMonitoringEnabled = true
        // The first values can arrive a moment after monitoring starts.
        for _ in 0..<5 where device.batteryLevel < 0 || device.batteryState == .unknown {
            try? await Task.sleep(for: .milliseconds(60))
        }
        let state = device.batteryState
        return (Double(device.batteryLevel), state == .unknown ? nil : state == .charging || state == .full)
    }

    /// Stores the level a Shortcuts automation sent (1% steps); false when it isn't a level.
    @MainActor
    public static func recordExactBattery(_ value: Double) async -> Bool {
        let charging = await batterySample().charging
        guard let reading = BatteryReading.exact(shortcut: value, charging: charging, measured: .now) else { return false }
        return (try? DataCache().write(reading, BatteryReading.exactCacheName)) != nil
    }

    /// The network path after its first update, or nil after a second.
    private static func currentPath() async -> NWPath? {
        await withCheckedContinuation { (continuation: CheckedContinuation<NWPath?, Never>) in
            let monitor = NWPathMonitor()
            let once = ResumeOnce()
            monitor.pathUpdateHandler = { path in
                monitor.cancel()
                if once.claim() { continuation.resume(returning: path) }
            }
            monitor.start(queue: .global(qos: .utility))
            DispatchQueue.global().asyncAfter(deadline: .now() + 1) {
                monitor.cancel()
                if once.claim() { continuation.resume(returning: nil) }
            }
        }
    }

    /// `MPMusicPlayerController` covers Apple Music only: iOS has no API for other players'
    /// now playing (ADR-027).
    private static func readMedia(into values: inout DeviceValues, language: String, now: Date) {
        guard MediaControl.isAuthorized else {
            values.live["media.title"] = .text(language.hasPrefix("ar") ? "يلزم إذن الموسيقى" : "Music access required")
            return
        }
        let player = MPMusicPlayerController.systemMusicPlayer
        guard let item = player.nowPlayingItem else {
            values.live["media.symbol"] = .text("play.fill")
            values.live["media.playing"] = .text("0")
            values.live["media.title"] = DeviceFormat.nothingPlaying(language: language)
            return
        }
        values.live["media.title"] = .text(item.title ?? BindingResolver.missing)
        values.live["media.artist"] = .text(item.artist ?? BindingResolver.missing)
        values.live["media.album"] = .text(item.albumTitle ?? "")
        values.live["media.app"] = .text(language.hasPrefix("ar") ? "الموسيقى" : "Music")
        let elapsed = player.currentPlaybackTime
        let playing = player.playbackState == .playing
        values.live["media.playing"] = .text(playing ? "1" : "0")
        values.live["media.symbol"] = .text(playing ? "pause.fill" : "play.fill")
        if elapsed.isFinite, elapsed >= 0, item.playbackDuration.isFinite, item.playbackDuration > 0 {
            values.media = MediaPlayback(elapsed: elapsed, duration: item.playbackDuration, playing: playing, at: now)
        }
        values.artwork = item.artwork?.image(at: CGSize(width: 300, height: 300))?.cgImage
    }

    private static func calendarValues(now: Date) async -> [String: BindingResolver.Value] {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return [:] }
        let store = EKEventStore()
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: now)
        guard let end = calendar.date(byAdding: .day, value: 7, to: start) else { return [:] }
        let found = store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: nil)).filter { !$0.isAllDay }
        let events = found.map { (title: $0.title ?? "", start: $0.startDate ?? now, location: $0.location) }
        // ADR-029: end time, calendar name and color.
        let extras = found.map { event in
            DeviceFormat.CalendarDetails(start: event.startDate ?? now, end: event.endDate ?? now, calendar: event.calendar?.title ?? "",
             color: event.calendar.flatMap { HexColor.hex($0.cgColor) } ?? "#8E8E93")
        }
        return DeviceFormat.events(events, now: now, calendar: calendar)
            .merging(DeviceFormat.eventExtras(extras, now: now, calendar: calendar)) { _, new in new }
    }

    private static func reminderValues() async -> [String: BindingResolver.Value] {
        guard EKEventStore.authorizationStatus(for: .reminder) == .fullAccess else { return [:] }
        let store = EKEventStore()
        let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
        let titles: [String] = await withCheckedContinuation { continuation in
            store.fetchReminders(matching: predicate) { reminders in
                continuation.resume(returning: (reminders ?? []).compactMap(\.title))
            }
        }
        return DeviceFormat.reminders(titles)
    }
    #endif
}

#if os(iOS)
/// One resume for a continuation raced by a callback and a timeout.
private final class ResumeOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false

    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if done { return false }
        done = true
        return true
    }
}
#endif

/// Apple Music controls from the widget extension (ADR-027).
public enum MediaControl {
    /// Use the same transport registry for imported, built-in and saved layouts.
    public static func isTransport(_ id: String) -> Bool {
        Capabilities.action(id)?.group == "media" && NativeActions.widgetExtension.contains(id)
    }

    public static var isAuthorized: Bool {
        #if os(iOS)
        MPMediaLibrary.authorizationStatus() == .authorized
        #else
        false
        #endif
    }

    /// MediaPlayer commands may return before the system player has changed.
    /// Yield only for a user command and stop as soon as its effect is visible.
    @MainActor
    public static func send(_ command: String) async -> Bool {
        #if os(iOS)
        guard isAuthorized else { return false }
        let player = MPMusicPlayerController.systemMusicPlayer
        let item = player.nowPlayingItem?.persistentID
        let state = player.playbackState
        let position = player.currentPlaybackTime
        guard perform(command) else { return false }
        for delay in [20, 40, 80, 160] {
            if player.nowPlayingItem?.persistentID != item ||
                (command == "media.playPause" && player.playbackState != state) ||
                (command == "media.previous" && player.currentPlaybackTime < position) { break }
            if Task.isCancelled { break }
            try? await Task.sleep(for: .milliseconds(delay))
        }
        return true
        #else
        return false
        #endif
    }

    /// Runs `media.playPause`, `media.next` or `media.previous`; false without access.
    @MainActor
    @discardableResult
    public static func perform(_ command: String) -> Bool {
        #if os(iOS)
        guard isAuthorized else { return false }
        let player = MPMusicPlayerController.systemMusicPlayer
        switch command {
        case "media.playPause":
            if player.playbackState == .playing { player.pause() } else { player.play() }
        case "media.next": player.skipToNextItem()
        case "media.previous": player.skipToPreviousItem()
        default: return false
        }
        return true
        #else
        return false
        #endif
    }
}

extension HexColor {
    /// "#RRGGBB" of a color, through sRGB (a calendar's color, ADR-029).
    public static func hex(_ color: CGColor) -> String? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let rgb = color.converted(to: space, intent: .defaultIntent, options: nil),
              let parts = rgb.components, parts.count >= 3 else { return nil }
        func byte(_ value: CGFloat) -> Int { Int((min(max(value, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(parts[0]), byte(parts[1]), byte(parts[2]))
    }
}
