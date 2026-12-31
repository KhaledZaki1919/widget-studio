import Foundation
import Testing
@testable import WidgetKitCore

/// Taps on the widgets' variables, as they are stored (ADR-068). These press the engine, not a finger on a Home Screen.
struct StateStoreTests {
    static let zone = TimeZone(identifier: "Africa/Cairo") ?? .gmt
    static let noon = Date(timeIntervalSince1970: 1_798_711_200)

    static func cache() -> DataCache { DataCache(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)) }

    static let cups = StateVariable(key: "cups", min: 0, max: 60, reset: .daily, goal: 8)
    static let read = StateVariable(key: "read", reset: .daily, type: .flag)
    static let focus = StateVariable(key: "focus", goal: 1500, type: .timer)

    static func tap(_ run: String, scope: String = "mine") -> StateTap { StateTap(scope: scope, variables: [cups, read, focus], run: run) }

    static func value(_ key: String, _ cache: DataCache, scope: String = "mine", at date: Date = noon) -> Double {
        let variable = [cups, read, focus].first { $0.key == key } ?? cups
        return StateStore(cache).load([scope]).value(of: variable, scope: scope, on: date, zone: zone)
    }

    /// TAP-01 … TAP-07: one tap, one change, on disk when the call returns.
    @Test func everyCommandCountsOnceAndIsSaved() throws {
        let cache = Self.cache(), store = StateStore(cache)
        func press(_ run: String) throws -> (revision: Int, changed: Bool) { try store.run(Self.tap(run), at: Self.noon, zone: Self.zone) }
        #expect(try press("cups += 1") == (1, true))
        #expect(Self.value("cups", cache) == 1)
        #expect(try press("cups -= 1") == (2, true))
        #expect(Self.value("cups", cache) == 0)
        // At its limit nothing changes, and nothing is written as if it had.
        #expect(try press("cups -= 1") == (2, false))
        #expect(try press("toggle read").changed && Self.value("read", cache) == 1)
        #expect(try press("toggle read").changed && Self.value("read", cache) == 0)
        for _ in 0..<3 { _ = try press("cups += 1") }
        #expect(try press("undo").changed && Self.value("cups", cache) == 2)
        #expect(try press("reset cups").changed && Self.value("cups", cache) == 0)
    }

    /// TAP-08 … TAP-10: a timer keeps what it counted through a pause.
    @Test func aTimerStartsPausesAndGoesOn() throws {
        let cache = Self.cache(), store = StateStore(cache)
        func press(_ run: String, after seconds: Double) throws { try store.run(Self.tap(run), at: Self.noon.addingTimeInterval(seconds), zone: Self.zone) }
        try press("start focus", after: 0)
        #expect(Self.value("focus", cache, at: Self.noon.addingTimeInterval(60)) == 60)
        try press("stop focus", after: 90)
        #expect(Self.value("focus", cache, at: Self.noon.addingTimeInterval(4000)) == 90)
        try press("toggle focus", after: 4000)
        #expect(Self.value("focus", cache, at: Self.noon.addingTimeInterval(4010)) == 100)
    }

    /// TAP-21 … TAP-24: fast presses, the limit, and plus and minus in turn.
    @Test(arguments: [5, 10, 50, 1000])
    func fastPressesAllCount(count: Int) throws {
        let cache = Self.cache(), store = StateStore(cache)
        for _ in 0..<count { try store.run(Self.tap("cups += 1"), at: Self.noon, zone: Self.zone) }
        #expect(Self.value("cups", cache) == Double(min(count, 60)))
        // Read back by another process: a new store on the same folder.
        #expect(StateStore(DataCache(directory: cache.directory)).load(["mine"]).revisions["mine"] == min(count, 60))
        for press in 0..<count { try store.run(Self.tap(press % 2 == 0 ? "cups -= 1" : "cups += 1"), at: Self.noon, zone: Self.zone) }
        #expect(Self.value("cups", cache) == Double(min(count, 60) - count % 2))
    }

    /// TAP-25 … TAP-28, TAP-38: two widgets, the app and the control press at the same time. Sharing a record they add up;
    /// with a record of their own they never touch each other.
    @Test func pressesFromEverywhereAddUp() async throws {
        let cache = Self.cache()
        try await withThrowingTaskGroup(of: Void.self) { group in
            for index in 0..<1000 {
                group.addTask {
                    let total = StateVariable(key: "total"), scope = index % 4 == 0 ? "own" : "shared"
                    try StateStore(DataCache(directory: cache.directory)).run(StateTap(scope: scope, variables: [total], run: "total += 1"), at: Self.noon, zone: Self.zone)
                }
            }
            try await group.waitForAll()
        }
        let states = StateStore(cache).load(["own", "shared"]), total = StateVariable(key: "total")
        #expect(states.value(of: total, scope: "own", on: Self.noon, zone: Self.zone) == 250)
        #expect(states.value(of: total, scope: "shared", on: Self.noon, zone: Self.zone) == 750)
        #expect(states.revisions == ["own": 250, "shared": 750])
    }

    /// TAP-39: the first tap after midnight starts the new day and keeps yesterday's.
    @Test func aTapAfterMidnightCountsForTheNewDay() throws {
        let cache = Self.cache(), store = StateStore(cache)
        for _ in 0..<8 { try store.run(Self.tap("cups += 1"), at: Self.noon, zone: Self.zone) }
        let morning = Self.noon.addingTimeInterval(13 * 3600)
        #expect(Self.value("cups", cache, at: morning) == 0, "the day changes without a tap")
        try store.run(Self.tap("cups += 1"), at: morning, zone: Self.zone)
        #expect(Self.value("cups", cache, at: morning) == 1)
        #expect(store.load(["mine"]).metric("streak", variable: Self.cups, scope: "mine", date: morning, zone: Self.zone) == 1)
    }

    /// Records from before ADR-068 go on counting; the old file is only read.
    @Test func olderRecordsGoOn() throws {
        let cache = Self.cache(), store = StateStore(cache)
        var old = WidgetStates()
        old.run(Self.tap("cups += 1"), at: Self.noon, zone: Self.zone)
        old.run(Self.tap("cups += 1", scope: "other"), at: Self.noon, zone: Self.zone)
        try cache.write(old, WidgetStates.cacheName)
        let before = try Data(contentsOf: cache.url(WidgetStates.cacheName))
        #expect(Self.value("cups", cache) == 1)
        try store.run(Self.tap("cups += 1"), at: Self.noon, zone: Self.zone)
        #expect(Self.value("cups", cache) == 2 && Self.value("cups", cache, scope: "other") == 1)
        #expect(try store.run(Self.tap("undo"), at: Self.noon, zone: Self.zone).changed && Self.value("cups", cache) == 1)
        #expect(try Data(contentsOf: cache.url(WidgetStates.cacheName)) == before)
        #expect(Set(store.load().scopes.keys) == ["mine", "other"])
    }

    /// A record cut short in the middle is set aside, not written over; the next tap still counts.
    @Test func anUnreadableRecordIsKept() throws {
        let cache = Self.cache(), store = StateStore(cache)
        try store.run(Self.tap("cups += 1"), at: Self.noon, zone: Self.zone)
        let file = cache.url(StateStore.name("mine"))
        try Data("{\"scope\":\"mine\",\"val".utf8).write(to: file)
        try store.run(Self.tap("cups += 1"), at: Self.noon, zone: Self.zone)
        #expect(Self.value("cups", cache) == 1)
        #expect(try String(contentsOf: cache.url(StateStore.name("mine") + ".unreadable"), encoding: .utf8).hasSuffix("val"))
        #expect(store.load().scopes.count == 1)
    }

    @Test func recordNamesAreFileNamesAndDontMix() {
        let names = ["mono.water", "MONO.water", "a/b", "a_b", "a_2f_b", "../x", "ماء", String(repeating: "x", count: 300), String(repeating: "x", count: 299) + "y"].map(StateStore.name)
        #expect(Set(names).count == names.count)
        for name in names { #expect(name.utf8.count < 200 && !name.contains("/") && name.hasPrefix("state-")) }
    }

    /// TAP-32, TAP-33: what was read before a tap never replaces what the tap wrote.
    @Test func anOldCopyNeverWins() throws {
        let cache = Self.cache(), store = StateStore(cache)
        try store.run(Self.tap("cups += 1"), at: Self.noon, zone: Self.zone)
        var inputs = LiveInputs()
        inputs.states = store.load(["mine"])
        let old = LiveData.snapshot(inputs, now: Self.noon)
        try store.run(Self.tap("cups += 1"), at: Self.noon, zone: Self.zone)
        #expect(old.states.value(of: Self.cups, scope: "mine", on: Self.noon, zone: Self.zone) == 1)
        #expect(old.states.revisions["mine"] ?? 0 < store.load(["mine"]).revisions["mine"] ?? 0)
        #expect(Self.value("cups", cache) == 2)
    }

    /// TAP-29: a slow writer of something else (prices, the reload log) doesn't hold up a tap.
    @Test func anotherFilesLockDoesntHoldUpATap() async throws {
        let cache = Self.cache()
        let slow = Task.detached { try cache.transaction("markets") { Thread.sleep(forTimeInterval: 1.5) } }
        try await Task.sleep(nanoseconds: 200_000_000)
        let start = Date.now
        try StateStore(cache).run(Self.tap("cups += 1"), at: Self.noon, zone: Self.zone)
        #expect(Date.now.timeIntervalSince(start) < 1)
        try await slow.value
    }
}

/// Which widgets a change reaches, and what is written down about taps.
struct WidgetIndexTests {
    @Test func onlyWidgetsThatReadTheChangeAreReloaded() {
        let cache = StateStoreTests.cache(), now = Date.now
        WidgetIndex.record(kind: "WidgetStudio.pick.small", item: "design:a", scope: "a", sources: [.app], cache: cache, now: now)
        WidgetIndex.record(kind: "WidgetStudio.pick.medium", item: "design:a", scope: "a", sources: [.app, .weather], cache: cache, now: now)
        WidgetIndex.record(kind: "WidgetStudio.pick.large", item: "design:b", scope: "b", sources: [.device], cache: cache, now: now)
        let index = WidgetIndex.load(cache)
        #expect(RefreshEngine.reads("WidgetStudio.pick.large", [.device], index: index))
        #expect(!RefreshEngine.reads("WidgetStudio.pick.small", [.device], index: index))
        #expect(RefreshEngine.reads("WidgetStudio.pick.xlarge", [.device], index: index), "nothing known: it can read anything")
        #expect(RefreshEngine.reads("WidgetStudio.mono.battery.gauge", [.device], index: index))
        #expect(!RefreshEngine.reads("WidgetStudio.mono.battery.gauge", [.app], index: index) && !RefreshEngine.reads("WidgetStudio.gone", [.app], index: index))
        // A tap in the small one reaches the other size of the same design, not another design.
        #expect(WidgetIndex.others(than: "WidgetStudio.pick.small", scope: "a", groups: [.app], cache: cache, now: now) == ["WidgetStudio.pick.medium"])
        #expect(WidgetIndex.others(than: "WidgetStudio.pick.large", scope: "b", groups: [.app], cache: cache, now: now).isEmpty)
        // The shared counter: everything that shows counters.
        #expect(WidgetIndex.others(than: nil, scope: nil, groups: [.app], cache: cache, now: now).count == 2)
        // A widget taken off the Home Screen is forgotten after two days.
        #expect(WidgetIndex.others(than: nil, scope: "a", groups: [.app], cache: cache, now: now.addingTimeInterval(3 * 86400)).isEmpty)
    }

    @Test func aTapIsAnsweredOnceAndWithoutWhatItChanged() throws {
        let cache = StateStoreTests.cache(), now = Date(timeIntervalSince1970: 1_798_700_400), kind = "WidgetStudio.pick.small"
        #expect(!TapTrace.isAnswering(kind, cache: cache, now: now))
        TapTrace.record(.init(action: "state.run", kind: kind, at: now, saved: 4, returned: 6, revision: 3, outcome: .changed), cache: cache)
        #expect(TapTrace.isAnswering(kind, cache: cache, now: now.addingTimeInterval(1)))
        #expect(!TapTrace.isAnswering("WidgetStudio.pick.large", cache: cache, now: now.addingTimeInterval(1)))
        #expect(!TapTrace.isAnswering(kind, cache: cache, now: now.addingTimeInterval(60)), "a reload much later is an ordinary one")
        TapTrace.answered(kind, cache: cache, now: now.addingTimeInterval(0.2))
        #expect(!TapTrace.isAnswering(kind, cache: cache, now: now.addingTimeInterval(1)))
        let trace = TapTrace.load(cache)
        #expect(abs((trace.taps[0].answered ?? 0) - 200) < 1 && trace.summary(\.saved)?.median == 4)
        for _ in 0..<50 { TapTrace.record(.init(action: "state.run", kind: kind, at: now, outcome: .changed), cache: cache) }
        #expect(TapTrace.load(cache).taps.count == TapTrace.limit)
        let text = try String(contentsOf: cache.url(TapTrace.cacheName), encoding: .utf8)
        #expect(!text.contains("cups"))
    }
}
