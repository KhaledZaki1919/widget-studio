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

    @Test func measurementOrderingAndExpiry() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let a = DataCache(directory: directory)
        let b = DataCache(directory: directory)
        let now = Date(timeIntervalSince1970: 1000.75)
        #expect(BatteryReading(level: -1, charging: nil, measured: now) == nil)
        #expect(BatteryReading(level: .nan, charging: false, measured: now) == nil)
        let fresh = try #require(BatteryReading(level: 0.4, charging: true, measured: now))
        let old = try #require(BatteryReading(level: 0.3, charging: nil, measured: now.addingTimeInterval(-0.1)))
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

    @Test(arguments: ["mono.tasks.small", "mono.battery.gauge", "mono.media.player", "mono.data.fx"])
    func volatileSources(id: String) throws {
        let spec = try TemplateLibrary.load(id: id).get()
        let now = Date.now
        #expect(RefreshEngine.deadline(for: spec, now: now, planned: nil) == now.addingTimeInterval(900))
        let earlier = now.addingTimeInterval(12)
        #expect(RefreshEngine.deadline(for: spec, now: now, planned: earlier) == earlier)
    }
}
