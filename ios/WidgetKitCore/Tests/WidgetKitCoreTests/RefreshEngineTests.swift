import Foundation
import Testing
@testable import WidgetKitCore

struct RefreshEngineTests {
    @Test func calendarAdvancesWithinTimeline() {
        let now = Date.now
        let later = now.addingTimeInterval(600)
        let end = later.addingTimeInterval(600)
        var inputs = LiveInputs()
        inputs.device.live = DeviceFormat.events([("Past", now.addingTimeInterval(-1), nil), ("First", now, nil), ("Second", later, "Hall")],
                                                now: now, calendar: .current)
        inputs.device.live.merge(DeviceFormat.eventExtras([
            .init(start: now, end: later, calendar: "A", color: "#000000"),
            .init(start: later, end: end, calendar: "B", color: "#FFFFFF")
        ],
                                                          now: now, calendar: .current)) { _, new in new }
        #expect(inputs.device.live["calendar.1.end"] == .date(later))
        #expect(inputs.device.live["calendar.2.calendar"] == .text("B"))
        let snapshot = LiveData.snapshot(inputs, now: now.addingTimeInterval(1))
        #expect(snapshot.live["calendar.next.title"] == .text("Second"))
        #expect(snapshot.live["calendar.next.location"] == .text("Hall"))
        #expect(snapshot.live["calendar.next.end"] == .date(end))
        #expect(LiveData.snapshot(inputs, now: end).live["calendar.next.time"] == nil)
    }

    @Test func levelAndRestingHeartRate() {
        #expect(DeviceFormat.batterySymbol(0) == "battery.0")
        #expect(DeviceFormat.batterySymbol(0.25) == "battery.25")
        #expect(DeviceFormat.batterySymbol(0.50) == "battery.50")
        #expect(DeviceFormat.batterySymbol(0.75) == "battery.75")
        #expect(DeviceFormat.batterySymbol(1) == "battery.100")
        var health = HealthExtras()
        health.heart = [[1, 68], [2, 82]]
        let values = health.values(now: .now, calendar: .current, sleepMinutes: nil)
        #expect(values["heart.resting"] == nil)
        #expect(values["heart.rate"] == .number(82, display: "82"))
    }

    @Test func concurrentActions() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<12 {
                group.addTask {
                    let cache = DataCache(directory: directory)
                    _ = try cache.modify(CounterState.cacheName, initial: CounterState()) { $0.increment() }
                }
            }
            try await group.waitForAll()
        }
        #expect(CounterState.load(DataCache(directory: directory)).value == 12)
    }

    /// `UIDevice` rounds to 5% (iOS 17+); a Shortcuts automation gives the exact level (ADR-042).
    @Test func exactBatteryRefinesOnlyWhileItAgrees() throws {
        let now = Date(timeIntervalSince1970: 10_000)
        let device = try #require(BatteryReading(level: 0.40, state: .unplugged, measured: now))
        let exact = try #require(BatteryReading.exact(shortcut: 42, state: .unplugged, measured: now.addingTimeInterval(-600)))
        #expect(device.refined(by: exact).level == 0.42 && device.refined(by: exact).exact == true)
        // The read orders the cache; the number keeps the precise sample's own time (ADR-047).
        #expect(device.refined(by: exact).measured == now && device.refined(by: exact).levelMeasured == exact.measured)
        #expect(device.refined(by: nil) == device)
        let far = try #require(BatteryReading.exact(shortcut: 47, state: .unplugged, measured: now))
        let old = try #require(BatteryReading.exact(shortcut: 42, state: .unplugged, measured: now.addingTimeInterval(-7300)))
        let charging = try #require(BatteryReading.exact(shortcut: 42, state: .charging, measured: now))
        for stale in [far, old, charging] { #expect(device.refined(by: stale) == device) }
        #expect(BatteryReading.exact(shortcut: 0.42, state: nil, measured: now)?.level == 0.42)
        #expect(BatteryReading.exact(shortcut: 1, state: nil, measured: now)?.level == 0.01)
        #expect(BatteryReading.exact(shortcut: 100, state: nil, measured: now)?.level == 1)
        #expect(BatteryReading.exact(shortcut: 101, state: nil, measured: now) == nil)
        // Readings cached by earlier versions have no `exact`.
        let legacy = try JSONDecoder().decode(BatteryReading.self, from: Data(#"{"level":0.4,"measured":0}"#.utf8))
        #expect(legacy.exact == nil && legacy.levelMeasured == legacy.measured)
    }

    /// The brief's battery case: exact 49% at 10:00, rounded 50% later (ADR-047).
    @Test func aRoundedReadingNeverRenewsAnExactOne() throws {
        let ten = Date(timeIntervalSince1970: 36_000)
        let exact = try #require(BatteryReading.exact(shortcut: 49, state: .unplugged, measured: ten))
        func device(_ level: Double, minutes: Double, charging: Bool = false) throws -> BatteryReading {
            try #require(BatteryReading(level: level, state: charging ? .charging : .unplugged, measured: ten.addingTimeInterval(minutes * 60)))
        }
        for minutes in [30.0, 45, 60, 119] {
            let shown = try device(0.5, minutes: minutes).refined(by: exact)
            #expect(shown.level == 0.49 && shown.levelMeasured == ten, "\(minutes)")
        }
        // Refining what was already refined can't extend it either.
        let twice = try device(0.5, minutes: 90).refined(by: try device(0.5, minutes: 30).refined(by: exact))
        #expect(twice.levelMeasured <= ten.addingTimeInterval(1800))
        // At two hours the precise level is over, and the device's own reading is used.
        #expect(try device(0.5, minutes: 120).refined(by: exact).level == 0.5)
        #expect(try device(0.5, minutes: 30, charging: true).refined(by: exact).level == 0.5)
        // A cached refined reading ends with its precise sample.
        let cached = try device(0.5, minutes: 118).refined(by: exact)
        #expect(cached.usable(at: ten.addingTimeInterval(119 * 60)) && !cached.usable(at: ten.addingTimeInterval(121 * 60)))
    }

    /// Text, progress, icon and charging agree on every level; an unknown level shows no number.
    @Test func batteryLevelsAgreeEverywhere() throws {
        let spec = try #require(TemplateLibrary.template(id: "mono.countdown.trip"))
        for (percent, icon) in [(0, "battery.0"), (1, "battery.0"), (20, "battery.25"), (49, "battery.50"), (50, "battery.50"),
                                (51, "battery.50"), (87, "battery.75"), (100, "battery.100")] {
            let reading = try #require(BatteryReading.exact(shortcut: Double(percent), state: .charging, measured: .now))
            var data = DataSnapshot()
            data.batteryLevel = reading.level
            data.live = ["battery.symbol": .text(DeviceFormat.batterySymbol(reading.level)), "battery.charging": .text("1")]
            let resolver = BindingResolver(spec: spec, context: RenderContext(date: .now, language: "en", data: data))
            #expect(resolver.render("{{battery.level}}%") == "\(percent)%")
            #expect(resolver.number("{{battery.level}}") == Double(percent) / 100)
            #expect(resolver.render("{{battery.symbol}}") == icon)
        }
        let unknown = BindingResolver(spec: spec, context: RenderContext(date: .now, language: "en", data: DataSnapshot()))
        #expect(unknown.render("{{battery.level}}%") == "--%" && unknown.number("{{battery.level}}") == nil)
        #expect(!unknown.isSatisfied("{{battery.level}} < 0.2") && !unknown.isSatisfied("{{battery.level}} == 50"))
    }

    @Test func measurementOrderingAndExpiry() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let a = DataCache(directory: directory)
        let b = DataCache(directory: directory)
        let now = Date(timeIntervalSince1970: 1000.75)
        #expect(BatteryReading(level: -1, state: nil, measured: now) == nil)
        #expect(BatteryReading(level: .nan, state: .unplugged, measured: now) == nil)
        let fresh = try #require(BatteryReading(level: 0.4, state: .charging, measured: now))
        let old = try #require(BatteryReading(level: 0.3, state: nil, measured: now.addingTimeInterval(-0.1)))
        #expect(a.publish(fresh, "battery", by: \.measured) == fresh)
        #expect(b.publish(old, "battery", by: \.measured) == fresh)
        #expect(a.read(BatteryReading.self, "battery") == fresh)
        #expect(!fresh.usable(at: now.addingTimeInterval(-1)))
        #expect(!fresh.usable(at: now.addingTimeInterval(900)))
        #expect(fresh.usable(at: now))
        let merged = a.merge(["a": fresh], "dictionary", by: \.measured)
        #expect(merged.count == 1)
        #expect(b.merge(["a": old, "b": old], "dictionary", by: \.measured) == ["a": fresh, "b": old])
    }

    /// ADR-049: iOS reloads late, so the entries must reach past the reload date.
    @Test func entriesOutliveALateReload() throws {
        let now = Date(timeIntervalSince1970: 1_793_005_215)
        func plan(_ id: String) throws -> (dates: [Date], reloadAfter: Date?) {
            SpecTimeline.plan(for: try TemplateLibrary.load(id: id).get(), from: now)
        }
        let clock = try plan("mono.clock.digital").dates
        #expect(clock.count == 120 && clock.first == now)
        // Every later entry is on a minute, with none missing.
        #expect(zip(clock.dropFirst(), clock.dropFirst(2)).allSatisfy { $1.timeIntervalSince($0) == 60 })
        #expect(clock.dropFirst().allSatisfy { Int($0.timeIntervalSince1970) % 60 == 0 })
        let weather = try plan("mono.weather.temp").dates
        #expect(weather.count >= 23 && weather.count <= 25)
        // A photo design keeps fewer entries and asks earlier.
        let player = try plan("mono.media.player")
        #expect(player.dates.count == 60)
        let reload = try #require(player.reloadAfter)
        let last = try #require(player.dates.last)
        #expect(reload < last)
        // A clock keeps time even when the design's own refresh says otherwise.
        var slow = try TemplateLibrary.load(id: "mono.clock.digital").get()
        slow.refresh = .hourly
        #expect(SpecTimeline.plan(for: slow, from: now).dates.count == 120)
        #expect(try plan("mono.battery.gauge").dates == [now])
    }

    @Test func weatherReloadsHourly() throws {
        let spec = try TemplateLibrary.load(id: "mono.weather.temp").get()
        let now = Date.now
        #expect(RefreshEngine.deadline(for: spec, now: now, planned: nil) == now.addingTimeInterval(3600))
    }

    @Test(arguments: ["mono.tasks.small", "mono.battery.gauge", "mono.media.player", "mono.data.fx"])
    func volatileSources(id: String) throws {
        let spec = try TemplateLibrary.load(id: id).get()
        let now = Date.now
        #expect(RefreshEngine.deadline(for: spec, now: now, planned: nil) == now.addingTimeInterval(900))
        let earlier = now.addingTimeInterval(12)
        #expect(RefreshEngine.deadline(for: spec, now: now, planned: earlier) == earlier)
    }
}
