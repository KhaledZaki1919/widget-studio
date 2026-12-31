import Foundation
import Testing
@testable import WidgetKitCore

/// The battery (ADR-068), on made-up readings; `Fixtures/Refresh/battery.json` is shared with Android's `BatteryTest`.
struct BatteryTests {
    struct Vectors: Decodable {
        struct Shown: Decodable {
            var id: String
            var percent: Double
            var state: BatteryReading.State?
            var ageMinutes: Double
            var expected: [String: String]
        }
        struct Refine: Decodable {
            var id: String
            var device: Double
            var deviceState: BatteryReading.State?
            var sent: Double
            var sentState: BatteryReading.State?
            var ageMinutes: Double
            var level: Double
            var exact: Bool
        }
        struct Sent: Decodable {
            var id: String
            var value: Double
            var device: Double
            var result: BatteryReading.Received
            var level: Double?
        }
        var shown: [Shown]
        var refine: [Refine]
        var sent: [Sent]
    }

    static let now = Date(timeIntervalSince1970: 1_798_711_200)

    static func vectors() throws -> Vectors {
        let url = try #require(Bundle.module.url(forResource: "battery", withExtension: "json", subdirectory: "Fixtures/Refresh"))
        return try JSONDecoder().decode(Vectors.self, from: Data(contentsOf: url))
    }

    static func resolver(_ reading: BatteryReading?, at date: Date = now) throws -> BindingResolver {
        var inputs = LiveInputs()
        inputs.device.battery = reading
        inputs.measured.dates["device"] = reading?.levelMeasured
        return BindingResolver(spec: try TemplateLibrary.load(id: "mono.battery.gauge").get(),
                               context: RenderContext(date: date, language: "en", data: LiveData.snapshot(inputs, now: date, language: "en")))
    }

    /// Text, ring, icon, charger and age come from one reading and agree.
    @Test func everyValueAgrees() throws {
        for vector in try Self.vectors().shown {
            let reading = try #require(BatteryReading(level: vector.percent / 100, state: vector.state, measured: Self.now.addingTimeInterval(-vector.ageMinutes * 60)))
            let resolver = try Self.resolver(reading)
            let expected = vector.expected
            #expect(resolver.render("{{battery.level}}") == expected["text"], "\(vector.id)")
            #expect(resolver.number("{{battery.level}}") == vector.percent / 100, "\(vector.id)")
            #expect(resolver.render("{{battery.symbol}}") == expected["symbol"], "\(vector.id)")
            #expect(resolver.soleValue("{{battery.state}}")?.display == expected["state"], "\(vector.id)")
            #expect(resolver.isSatisfied("{{battery.state}} == \(expected["state"] ?? "")"), "\(vector.id)")
            #expect(resolver.render("{{battery.state}}") == (BatteryReading.words(expected["state"] ?? "", language: "en") ?? "--"), "\(vector.id): a person reads words")
            #expect(resolver.isSatisfied("{{battery.charging}}") == (expected["charging"] == "1"), "\(vector.id)")
            #expect(resolver.isSatisfied("{{battery.plugged}}") == (expected["plugged"] == "1"), "\(vector.id)")
            #expect(resolver.render("{{battery.isStale}}") == expected["isStale"], "\(vector.id)")
            #expect(resolver.render("{{data.isStale}}") == expected["isStale"], "\(vector.id)")
        }
    }

    /// BAT-11: without a reading there is no number, no icon of a level and no bolt; never a sample.
    @Test func anUnknownBatteryShowsNothingMadeUp() throws {
        let resolver = try Self.resolver(nil)
        #expect(resolver.render("{{battery.level}}%") == "--%" && resolver.number("{{battery.level}}") == nil)
        for name in ["battery.charging", "battery.plugged", "battery.isExact"] { #expect(!resolver.isSatisfied("{{\(name)}}"), "\(name)") }
        #expect(LiveData.gap(for: try TemplateLibrary.load(id: "mono.battery.gauge").get(), LiveInputs()) == .noBattery)
        for level in [-1, 1.2, .nan, .infinity] { #expect(BatteryReading(level: level, state: .charging, measured: Self.now) == nil) }
    }

    @Test func aSentLevelRefinesOnlyWhileItIsTheBetterOne() throws {
        for vector in try Self.vectors().refine {
            let device = try #require(BatteryReading(level: vector.device, state: vector.deviceState, measured: Self.now))
            let sent = try #require(BatteryReading.exact(shortcut: vector.sent, state: vector.sentState, measured: Self.now.addingTimeInterval(-vector.ageMinutes * 60)))
            let shown = device.refined(by: sent)
            #expect(shown.level == vector.level && (shown.exact == true) == vector.exact, "\(vector.id): \(shown.level)")
            #expect(shown.state == vector.deviceState, "\(vector.id): the charger is always the device's own")
            #expect(shown.levelMeasured == (vector.exact ? sent.measured : Self.now), "\(vector.id): the number keeps its own time")
        }
    }

    @Test func aSentLevelIsCheckedBeforeItIsKept() throws {
        for vector in try Self.vectors().sent {
            let cache = StateStoreTests.cache()
            let result = BatteryReading.receive(shortcut: vector.value, charging: nil, device: (vector.device, .unplugged), now: Self.now, cache: cache)
            #expect(result == vector.result, "\(vector.id)")
            #expect(cache.read(BatteryReading.self, BatteryReading.exactCacheName)?.level == vector.level, "\(vector.id)")
        }
    }

    /// BAT-09, BAT-12, BAT-16: a stored reading is a level with its own time; it never says the charger is still connected.
    @Test func theCacheNeverKeepsTheBolt() throws {
        let cache = StateStoreTests.cache()
        let (first, isCached) = BatteryReading.latest(level: 0.5, state: .charging, now: Self.now, cache: cache)
        #expect(first?.isCharging == true && !isCached)
        // iOS gives nothing (a restart, a suspended process): the level stays for a quarter of an hour, the charger is unknown.
        let (later, laterCached) = BatteryReading.latest(level: -1, state: nil, now: Self.now.addingTimeInterval(600), cache: DataCache(directory: cache.directory))
        #expect(later?.level == 0.5 && later?.state == nil && later?.measured == Self.now && laterCached)
        #expect(BatteryReading.latest(level: -1, state: nil, now: Self.now.addingTimeInterval(900), cache: cache).0 == nil)
        // The charger alone is known: it is used.
        #expect(BatteryReading.latest(level: -1, state: .unplugged, now: Self.now.addingTimeInterval(600), cache: cache).0?.isPlugged == false)
        // BAT-16, BAT-17: another process with a newer reading wins, whichever writes last.
        let newer = try #require(BatteryReading(level: 0.45, state: .unplugged, measured: Self.now.addingTimeInterval(60)))
        _ = cache.publish(newer, BatteryReading.cacheName, by: \.measured)
        _ = cache.publish(try #require(BatteryReading(level: 0.5, state: .charging, measured: Self.now)), BatteryReading.cacheName, by: \.measured)
        #expect(cache.read(BatteryReading.self, BatteryReading.cacheName) == newer)
    }

    /// Readings stored by earlier versions knew only "charging".
    @Test func olderReadingsStillOpen() throws {
        let old = try JSONDecoder().decode(BatteryReading.self, from: Data(#"{"level":0.4,"charging":true,"measured":0}"#.utf8))
        #expect(old.state == .charging && old.exact == nil && old.levelMeasured == old.measured)
        #expect(try JSONDecoder().decode(BatteryReading.self, from: JSONEncoder().encode(old)) == old)
    }

    /// BAT-20: every battery template, in each of its sizes, shows the same reading.
    @Test func everySizeShowsTheSameReading() throws {
        let reading = try #require(BatteryReading(level: 0.45, state: .unplugged, measured: Self.now))
        for spec in TemplateLibrary.all() where DataRequirements.names(in: spec).contains("battery.level") {
            for family in spec.layoutFamilies {
                let names = DataRequirements.names(in: spec.layout(for: family))
                guard names.contains("battery.level") else { continue }
                #expect(try Self.resolver(reading).render("{{battery.level}}") == "45", "\(spec.id) \(family)")
                #expect(DataRequirements.groups(for: spec.layout(for: family)).contains(.device))
            }
        }
    }
}

/// How sources stay current (ADR-068).
struct SourcePolicyTests {
    /// Every value and every action says how it stays current: nothing is left to chance when one is added.
    @Test func everySourceHasAPolicy() throws {
        for capability in Capabilities.bindings + Capabilities.actions {
            let policy = try #require(SourcePolicy.of(capability.group), "\(capability.id): no refresh in group \(capability.group)")
            #expect(policy.strategy == .static || !policy.ios.isEmpty || capability.support(on: .ios) == .unsupported || capability.group == "usage", "\(capability.id)")
            #expect(!policy.android.isEmpty || capability.support(on: .android) == .unsupported, "\(capability.id)")
            for need in policy.needs { #expect(SourcePolicy.of(need) != nil) }
        }
        for group in Bindings.Group.allCases { #expect(SourcePolicy.of(group) != nil, "\(group)") }
        for group in Capabilities.groups {
            let policy = try #require(SourcePolicy.of(group.id))
            #expect(policy.network == (policy.strategy == .network))
            if let keep = policy.keep { #expect(keep >= policy.fresh) }
            if policy.network { #expect(policy.fresh >= 600 && policy.keep != nil, "\(group.id): downloads need a rest and a stand-in") }
        }
        #expect(WeatherReport.maxAge == 3300 && WeatherReport.usableAge == 21600 && MarketData.maxAge == 900 && FeedData.usableAge == 86400)
    }

    @Test func theModeOnlyMovesTheNextReload() throws {
        let battery = try TemplateLibrary.load(id: "mono.battery.gauge").get(), now = Date(timeIntervalSince1970: 1_798_711_200)
        #expect(RefreshEngine.deadline(for: battery, now: now, planned: nil) == now.addingTimeInterval(900))
        #expect(RefreshEngine.deadline(for: battery, now: now, planned: nil, mode: .saver) == now.addingTimeInterval(3600))
        #expect(RefreshEngine.deadline(for: battery, now: now, planned: nil, mode: .manual) == now.addingTimeInterval(6 * 3600))
        // A clock's own entries come first in every mode.
        for mode in RefreshMode.allCases { #expect(RefreshEngine.deadline(for: battery, now: now, planned: now.addingTimeInterval(60), mode: mode) == now.addingTimeInterval(60)) }
    }

    @Test func aRefreshAsksOnlyForTheWidgetsOwnSources() throws {
        let weather = try TemplateLibrary.load(id: "mono.weather.temp").get()
        let request = RefreshRequest(spec: weather)
        #expect(request.sources.contains("weather") && !request.sources.contains("device") && request.tickers.isEmpty)
        #expect(RefreshRequest(payload: try #require(request.payload)) == request && RefreshRequest(payload: "{") == nil)
        let button = ButtonLayer(action: try #require(ButtonLayer.Action(rawValue: "widget.refresh")))
        let resolver = BindingResolver(spec: weather, context: RenderContext(date: .now, language: "en", data: DataSnapshot()))
        #expect(resolver.argument(of: button) == request.payload)
    }

    /// REF-06, REF-07: the oldest value decides, and each source ages at its own pace.
    @Test func ageComesFromTheMeasurement() {
        let now = Date(timeIntervalSince1970: 1_798_711_200)
        var inputs = LiveInputs()
        inputs.measured.dates = ["weather": now.addingTimeInterval(-7200), "device": now]
        var data = LiveData.snapshot(inputs, now: now, language: "en")
        #expect(data.live["data.lastUpdated"] == .date(now.addingTimeInterval(-7200)) && data.live["data.isStale"] == .text("0"))
        // The same entry drawn half an hour later: the battery is old by then, though nothing was read again.
        data = LiveData.snapshot(inputs, now: now.addingTimeInterval(1800), language: "en")
        #expect(data.live["data.isStale"] == .text("1"))
        inputs.measured.problem = .offline
        #expect(LiveData.snapshot(inputs, now: now, language: "ar").live["data.status"] == .text("مفيش إنترنت"))
        #expect(LiveData.snapshot(LiveInputs(), now: now, language: "en").live["data.isStale"] == .text("0"))
    }

    /// REF-20: a widget with nothing real shows no sample.
    @Test func realDataNeverHasSampleValues() {
        let data = LiveData.snapshot(LiveInputs(), now: .now, language: "en")
        #expect(data.batteryLevel == nil && data.weather == nil && data.stepsToday == nil && data.prayer == nil && data.media == nil)
        #expect(Set(data.live.keys) == ["data.lastUpdated", "data.isStale", "data.status"])
    }
}

/// Downloads (ADR-068), without a network.
struct DownloadsTests {
    private struct Item: Codable, Sendable, Equatable {
        var text: String
        var fetched: Date
    }

    private actor Counter {
        var calls = 0
        func add() { calls += 1 }
    }

    /// REF-04, REF-05: ten widgets asking at once are one download.
    @Test func askingTogetherIsOneDownload() async {
        let desk = Downloads(), counter = Counter()
        await withTaskGroup(of: String?.self) { group in
            for _ in 0..<10 {
                group.addTask {
                    await desk.once("a") { () -> String? in
                        await counter.add()
                        try? await Task.sleep(nanoseconds: 200_000_000)
                        return "answer"
                    }
                }
            }
            for await answer in group { #expect(answer == "answer") }
        }
        #expect(await counter.calls == 1)
    }

    /// REF-07, REF-15: offline the last answer stays with its own time; after a failure the address is left alone for a while,
    /// unless the user asks; and an answer older than a day is over.
    @Test func theLastAnswerStaysWhileOffline() async throws {
        let cache = StateStoreTests.cache(), start = Date(timeIntervalSince1970: 1_798_711_200), counter = Counter()
        func ask(_ minutes: Double, asked: Bool = false, answers: Bool) async -> [String: Item] {
            let now = start.addingTimeInterval(minutes * 60)
            return await Downloads.refresh(["a"], name: "items", fresh: 900, keep: 86400, by: \.fetched, asked: asked, cache: cache, now: now) { _ in
                await counter.add()
                return answers ? Item(text: "at \(Int(minutes))", fetched: now) : nil
            }
        }
        #expect(await ask(0, answers: true)["a"]?.text == "at 0")
        #expect(await ask(10, answers: true)["a"]?.text == "at 0")
        #expect(await counter.calls == 1, "still fresh")
        #expect(await ask(20, answers: false)["a"] == Item(text: "at 0", fetched: start))
        #expect(await ask(20.5, answers: false)["a"]?.text == "at 0")
        #expect(await counter.calls == 2, "failed a moment ago: not asked again")
        #expect(await ask(20.6, asked: true, answers: true)["a"]?.text == "at 20")
        #expect(await ask(20.9, asked: true, answers: true)["a"]?.text == "at 20", "asked twice within a minute")
        #expect(await counter.calls == 3)
        #expect(await ask(60 * 30, answers: false).isEmpty, "more than a day old")
    }

    @Test func thePauseGrowsAndEnds() {
        let cache = StateStoreTests.cache(), now = Date(timeIntervalSince1970: 1_798_711_200)
        for expected in [60.0, 120, 240, 480, 960, 1800, 1800] {
            Downloads.finished("a", ok: false, cache: cache, now: now)
            #expect(Downloads.isPaused("a", cache: cache, now: now.addingTimeInterval(expected - 1)))
            #expect(!Downloads.isPaused("a", cache: cache, now: now.addingTimeInterval(expected)))
        }
        #expect(!Downloads.isPaused("a", cache: cache, now: now.addingTimeInterval(-86400)), "the clock was set back")
        Downloads.finished("a", ok: true, cache: cache, now: now)
        #expect(!Downloads.isPaused("a", cache: cache, now: now) && !Downloads.isPaused("b", cache: cache, now: now))
    }
}
