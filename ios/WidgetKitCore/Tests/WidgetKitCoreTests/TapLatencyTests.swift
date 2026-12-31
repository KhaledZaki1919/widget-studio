import Foundation
import Testing
@testable import WidgetKitCore

/// How long the parts of a tap take that are ours (ADR-068): reading the button, changing the value, writing it down, the
/// bookkeeping before the intent returns, and what the timeline that follows works out. The numbers go to the log of every
/// run ("LATENCY …"); what iOS adds around them (starting the extension, drawing, showing) is not in here.
@Suite(.serialized)
struct TapLatencyTests {
    static let zone = TimeZone(identifier: "Africa/Cairo") ?? .gmt

    struct Sample {
        var name: String
        var milliseconds: [Double] = []

        func percentile(_ share: Double) -> Double {
            let sorted = milliseconds.sorted()
            return sorted.isEmpty ? 0 : sorted[min(Int((Double(sorted.count) * share).rounded(.up)) - 1, sorted.count - 1).clamped(to: 0...sorted.count - 1)]
        }

        func report() {
            func text(_ value: Double) -> String { String(format: "%.2f", value) }
            print("LATENCY \(name): P50 \(text(percentile(0.5))) P95 \(text(percentile(0.95))) P99 \(text(percentile(0.99))) worst \(text(milliseconds.max() ?? 0)) ms, \(milliseconds.count) runs")
        }
    }

    static func measure(_ name: String, runs: Int = 200, _ body: (Int) throws -> Void) rethrows -> Sample {
        var sample = Sample(name: name)
        for run in 0..<runs {
            let start = ContinuousClock.now
            try body(run)
            let passed = ContinuousClock.now - start
            sample.milliseconds.append(Double(passed.components.seconds) * 1000 + Double(passed.components.attoseconds) / 1e15)
        }
        sample.report()
        return sample
    }

    static func folder() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString) }

    /// A saved tracker: a daily count, a habit, an undoable total and a calculated value.
    static let variables = [
        StateVariable(key: "cups", reset: .daily, goal: 8), StateVariable(key: "read", reset: .daily, goal: 1),
        StateVariable(key: "total"), StateVariable(key: "left", formula: "sub 8 cups"),
    ]
    static let tap = StateTap(scope: "mine", variables: variables, run: "cups += 1; total += 1")

    /// `designs` other widgets, each with six daily values and `days` days behind them.
    static func states(designs: Int, days: Int, today: Date) -> WidgetStates {
        var states = WidgetStates()
        let last = StateClock(today, zone: zone).today
        for design in 0..<designs {
            for key in 0..<6 {
                var stored = WidgetStates.Stored(value: 3, day: StateClock.text(last), at: today.timeIntervalSince1970)
                stored.history = Dictionary(uniqueKeysWithValues: (0..<days).map { (StateClock.text(last - $0), Double($0 % 8)) })
                states.scopes["design-\(design)", default: [:]]["habit\(key)"] = stored
            }
        }
        return states
    }

    @Test(arguments: [(designs: 1, days: 30), (designs: 12, days: 365)])
    func changingAValue(store: (designs: Int, days: Int)) throws {
        let directory = Self.folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = DataCache(directory: directory)
        let start = Date(timeIntervalSince1970: 1_798_700_000)
        try cache.write(Self.states(designs: store.designs, days: store.days, today: start), WidgetStates.cacheName)
        let payload = try #require(Self.tap.payload)
        #expect(StateProgram(Self.tap.run)?.problems(Self.variables) == [])
        let label = "\(store.designs) widgets, \(store.days) days"
        _ = try Self.measure("read the button") { _ in _ = try #require(StateTap(payload: payload)) }
        _ = try Self.measure("change and save (\(label))") { _ in
            try cache.modify(WidgetStates.cacheName, initial: WidgetStates()) { $0.run(Self.tap, at: start, zone: Self.zone) }
        }
        #expect(WidgetStates.load(cache).value(of: Self.variables[2], scope: "mine", on: start, zone: Self.zone) == 200)
    }

    /// What `RefreshEngine.changed` does for eight placed widgets before the intent returns, without asking WidgetKit.
    @Test func bookkeepingBeforeTheIntentReturns() throws {
        let directory = Self.folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = DataCache(directory: directory)
        for index in 0..<ReloadLog.limit { ReloadLog.record(kind: "WidgetStudio.my.small", reason: "timeline", entries: 1, cache: cache, now: Date(timeIntervalSince1970: Double(index))) }
        let ids = ["mono.weather.temp", "mono.battery.gauge", "mono.clock.digital", "mono.prayer.next", "mono.counter.tasbeeh"]
        _ = Self.measure("reload bookkeeping (8 placed widgets)", runs: 60) { _ in
            for id in ids {
                guard let spec = TemplateLibrary.template(id: id) else { continue }
                _ = spec.layoutFamilies.contains { !DataRequirements.groups(for: spec.layout(for: $0)).isDisjoint(with: [.app]) }
            }
            for kind in ["my.small", "my.medium", "pick.small"] { ReloadLog.record(kind: "WidgetStudio." + kind, reason: "tap", cache: cache) }
        }
    }

    /// What every dated entry works out before it can be drawn.
    @Test func timelineAfterATap() throws {
        let now = Date(timeIntervalSince1970: 1_798_700_000)
        var inputs = LiveInputs(location: StoredLocation(latitude: 30.03, longitude: 31.47, altitude: 40, updated: now))
        let day = StateClock(now, zone: Self.zone).today
        let health = HealthSummary(steps: Dictionary(uniqueKeysWithValues: (0..<400).map { (StateClock.text(day - $0), 9000) }), sleep: [:], fetched: now)
        inputs.health = .success(health)
        inputs.states = Self.states(designs: 1, days: 365, today: now)
        for minutes in [1, 120] {
            _ = Self.measure("values of \(minutes) entries, everything known", runs: 5) { _ in
                for minute in 0..<minutes { _ = LiveData.snapshot(inputs, now: now.addingTimeInterval(Double(minute) * 60)) }
            }
        }
    }

    #if canImport(SwiftUI)
    /// Drawing one dated entry. WidgetKit draws every entry of a timeline before the first one shows.
    @MainActor @Test func drawing() throws {
        let clock = try TemplateLibrary.load(id: "mono.clock.digital").get()
        let weather = try TemplateLibrary.load(id: "mono.weather.forecast").get()
        for (name, spec) in [("a clock", clock), ("a weather widget", weather)] {
            let sample = Self.measure("draw one entry of \(name)", runs: 30) { _ in
                #expect(SpecSnapshot.render(spec, date: Date(timeIntervalSince1970: 1_798_700_000), scale: 3) != nil)
            }
            #expect(sample.milliseconds.count == 30)
        }
    }
    #endif
}

private extension Int {
    func clamped(to range: ClosedRange<Int>) -> Int { Swift.min(Swift.max(self, range.lowerBound), range.upperBound) }
}
