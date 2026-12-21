import Foundation
import Testing
@testable import WidgetKitCore

struct RefreshEngineTests {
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
