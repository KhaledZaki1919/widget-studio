import Foundation
import Testing
@testable import WidgetKitCore

/// Remote configuration (ADR-053): what may be applied, what it changes and what it can never touch.
struct RemoteConfigurationTests {
    private func location() -> StoreLocation {
        StoreLocation(directory: FileManager.default.temporaryDirectory.appendingPathComponent("Remote-\(UUID().uuidString)"), appGroupID: nil, source: nil)
    }

    private func store(_ location: StoreLocation, environment: RemoteConfiguration.Environment = .production) -> RemoteConfigStore {
        RemoteConfigStore(cache: DataCache(location: location), environment: environment, appVersion: "1.2.0")
    }

    private func document(revision: Int = 1, environment: String = "production", _ change: [String: Any] = [:]) throws -> Data {
        var object: [String: Any] = ["schemaVersion": 1, "environment": environment, "revision": revision]
        object.merge(change) { _, new in new }
        return try JSONSerialization.data(withJSONObject: object)
    }

    private func controls(version: String = "1.2.0", install: String = "a", _ change: (inout RemoteConfiguration) -> Void) -> RemoteControls {
        var configuration = RemoteConfiguration()
        change(&configuration)
        return RemoteControls(configuration: configuration, appVersion: version, installID: install)
    }

    // MARK: Reading

    /// The same file checks the dashboard's backend (admin/test/config.test.js).
    @Test func sharedRules() throws {
        let url = try #require(Bundle.module.url(forResource: "vectors", withExtension: "json", subdirectory: "Fixtures/RemoteConfig"))
        let file = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let base = try #require(file["base"] as? [String: Any])
        let cases = try #require(file["cases"] as? [[String: Any]])
        #expect(cases.count > 20)
        for item in cases {
            let name = item["name"] as? String ?? ""
            let merged = try #require(Self.merge(base, item["patch"] ?? [:]) as? [String: Any])
            let parsed = try? RemoteConfiguration.parse(document(merged), environment: .production)
            #expect((parsed != nil) == (item["ok"] as? Bool), "\(name)")
        }
    }

    private static func merge(_ target: Any?, _ patch: Any) -> Any {
        guard let patch = patch as? [String: Any] else { return patch }
        var result = target as? [String: Any] ?? [:]
        for (key, value) in patch { result[key] = value is NSNull ? nil : merge(result[key], value) }
        return result
    }

    @Test func embeddedDefaults() {
        let value = RemoteConfiguration()
        #expect(value.revision == 0 && value.ads == .init() && !value.ads.enabled && value.ads.rollout == 0 && !value.paywall.launchPrompt && value.update.mode == .off && !value.maintenance.active)
        let controls = controls { _ in }
        #expect(RemoteFeature.allCases.allSatisfy(controls.isOn))
        #expect(controls.terms == .standard && controls.terms.freeDesigns == 5 && controls.updateNotice == nil && controls.pausedGroups.isEmpty)
    }

    @Test func malformedDocuments() throws {
        func problem(_ data: Data) -> RemoteConfiguration.Problem? {
            do { _ = try RemoteConfiguration.parse(data, environment: .production) } catch { return error as? RemoteConfiguration.Problem }
            return nil
        }
        #expect(problem(Data()) == .unreadable)
        #expect(problem(Data("<html>".utf8)) == .unreadable)
        #expect(problem(Data("[]".utf8)) == .unreadable)
        #expect(problem(Data(count: RemoteConfiguration.maxBytes + 1)) == .tooLarge)
        #expect(try problem(document(["schemaVersion": 2])) == .newerSchema)
        #expect(try problem(document(environment: "testflight")) == .wrongEnvironment)
        #expect(try problem(document(revision: 0)) == .invalid("revision"))
        #expect(try problem(document(["library": ["revision": 1, "sha256": "x"]])) == .invalid("library"))
        #expect(try problem(document()) == nil)
        // A feature from a newer app is no reason to refuse the rest.
        #expect(try problem(document(["features": ["hologram": ["enabled": false, "rollout": 0]], "later": 1])) == nil)
    }

    // MARK: Last known good

    @Test func keepsTheLastGoodDocument() throws {
        let place = location()
        let store = store(place)
        #expect(store.configuration().revision == 0)
        #expect(try store.accept(document(revision: 3, ["limits": ["freeDesigns": 9]])) == .applied)
        #expect(try store.accept(document(revision: 3, ["limits": ["freeDesigns": 9]])) == .unchanged)
        #expect(try store.accept(document(revision: 2)) == .outdated)
        #expect(try store.accept(document(revision: 4, ["limits": ["freeDesigns": 0]])) == .refused(.invalid("limits.freeDesigns")))
        #expect(store.accept(Data("{".utf8)) == .refused(.unreadable))
        // Offline, after a relaunch and in the widget extension: read from the container.
        #expect(self.store(place).controls().terms.freeDesigns == 9)
        #expect(self.store(place, environment: .testflight).configuration().revision == 0)
        // A rollback is the old content under a higher revision.
        #expect(try store.accept(document(revision: 5)) == .applied)
        #expect(self.store(place).configuration().limits.freeDesigns == 5)
    }

    @Test func aDamagedFileFallsBackToTheDefaults() throws {
        let place = location()
        let store = store(place)
        try store.accept(document(revision: 3, ["limits": ["freeDesigns": 9]]))
        try DataCache(location: place).write("nonsense", RemoteConfigStore.fileName)
        #expect(self.store(place).configuration() == RemoteConfiguration())
    }

    // MARK: Switches

    @Test func killSwitchVersionsAndRollout() {
        let message = RemoteConfiguration.Text(en: "Soon", ar: "قريبًا")
        let off = controls { $0.features["music"] = .init(enabled: false, message: message) }
        #expect(off.status(.music) == .paused(message) && off.isOn(.weather) && off.pausedGroups == [.media])
        // Only the broken version loses it.
        for (version, isOn) in [("1.1.9", true), ("1.2.0", false), ("1.2.5", false), ("1.10", true)] {
            let some = controls(version: version) { $0.features["music"] = .init(enabled: false, minVersion: "1.2", maxVersion: "1.3") }
            #expect(some.isOn(.music) == isOn, "\(version)")
        }
        let installs = (0..<1000).map { "install-\($0)" }
        func count(_ rollout: Int) -> Set<String> {
            Set(installs.filter { id in controls(install: id) { $0.features["music"] = .init(rollout: rollout) }.isOn(.music) })
        }
        #expect(count(0).isEmpty && count(100).count == 1000)
        #expect((180...320).contains(count(25).count))
        #expect(count(25).isSubset(of: count(50)))
    }

    @Test func versions() throws {
        #expect(try #require(AppVersion("1.10")) > #require(AppVersion("1.9.9")))
        #expect(try #require(AppVersion("1.2")) == #require(AppVersion("1.2.0")))
        for bad in ["", "1.", "a", "1.2.3.4.5", "-1", "١.٢"] { #expect(AppVersion(bad) == nil, "\(bad)") }
    }

    @Test func updateNotices() {
        func notice(_ mode: RemoteConfiguration.Update.Mode, latest: String?, minimum: String? = nil) -> UpdateNotice? {
            controls {
                $0.update.mode = mode
                $0.update.latestVersion = latest
                $0.update.minimumVersion = minimum
            }.updateNotice
        }
        #expect(notice(.off, latest: "9") == nil && notice(.optional, latest: "1.2.0") == nil && notice(.critical, latest: "1.1") == nil)
        #expect(notice(.optional, latest: "1.3") == .optional(version: "1.3"))
        #expect(notice(.critical, latest: "1.3") == .critical(version: "1.3"))
        #expect(notice(.optional, latest: "1.4", minimum: "1.3") == .critical(version: "1.4"))
        #expect(notice(.optional, latest: "1.4", minimum: "1.2") == .optional(version: "1.4"))
    }

    // MARK: Free and Pro

    @Test func termsOpenToolsAndNeverTouchOwnership() {
        let open = controls {
            $0.access = ["bulkImport": .free, "premiumDesign": .free, "designLimit": .free, "general": .free]
            $0.limits.freeDesigns = 2
        }.terms
        #expect(open.open == [.bulkImport, .premiumDesign])
        let free = FeatureAccess(membership: .free, activeDesigns: 4, terms: open)
        // Over a lowered limit: nothing new, and nothing is taken away.
        #expect(free.remaining == 0 && free.newDesigns() == .upgrade(.designLimit) && free.newDesigns(premium: true) == .upgrade(.designLimit))
        #expect(free.importing(count: 9, isArchive: true) == .allow && free.sharing(count: 2) == .upgrade(.batchShare) && free.template(.pro) == .allow)
        #expect(!free.isPro)
        // Everything "pro", every feature off: an owner keeps everything.
        let closed = controls { value in
            value.limits.freeDesigns = 1
            for tool in UpgradeReason.allCases { value.access[tool.rawValue] = .pro }
            for feature in RemoteFeature.allCases { value.features[feature.rawValue] = .init(enabled: false) }
        }
        let owner = FeatureAccess(membership: .resolve([ProRight(plan: .lifetime, purchased: .now)], now: .now), activeDesigns: 300, terms: closed.terms)
        #expect(owner.isPro && owner.newDesigns(5, premium: true) == .allow && owner.importing(count: 9, isArchive: true) == .allow && owner.designLimit == nil)
        // Free tools stay free.
        let plain = FeatureAccess(membership: .free, activeDesigns: 0, terms: closed.terms)
        #expect(plain.importing(count: 1, isArchive: false) == .allow && plain.sharing(count: 1) == .allow && plain.template(.free) == .allow)
    }

    // MARK: Templates and widgets

    @Test func hiddenDisabledAndCategories() throws {
        let clock = try #require(TemplateLibrary.template(id: "mono.clock.digital"))
        let lock = try #require(TemplateLibrary.template(id: "mono.lock.clock"))
        let player = try #require(TemplateLibrary.template(id: "mono.media.player"))
        #expect(controls { _ in }.offers(clock) && controls { _ in }.offers(player))
        let hidden = controls { $0.templates.hidden = [clock.id] }
        #expect(!hidden.offers(clock) && !hidden.isDisabled(clock.id))
        let disabled = controls { $0.templates.disabled = [clock.id] }
        #expect(!disabled.offers(clock) && disabled.isDisabled(clock.id) && disabled.offers(lock))
        let home = controls { $0.features["homeTemplates"] = .init(enabled: false) }
        #expect(!home.offers(clock) && home.offers(lock))
        #expect(!controls { $0.features["lockTemplates"] = .init(enabled: false) }.offers(lock))
        #expect(!controls { $0.features["music"] = .init(enabled: false) }.offers(player))
    }

    @Test func widgetsReloadOnlyForWhatTheyShow() {
        let base = controls { _ in }
        #expect(!controls { $0.limits.freeDesigns = 9; $0.maintenance.active = true; $0.templates.hidden = ["a"] }.changesWidgets(from: base))
        #expect(controls { $0.features["weather"] = .init(enabled: false) }.changesWidgets(from: base))
        #expect(controls { $0.templates.disabled = ["a"] }.changesWidgets(from: base))
    }

    @Test func pausedDataSaysSo() throws {
        let weather = try #require(TemplateLibrary.all().first { DataRequirements.groups(for: $0).contains(.weather) })
        let clock = try #require(TemplateLibrary.template(id: "mono.clock.digital"))
        var inputs = LiveInputs(settings: AppSettings())
        inputs.paused = [.weather]
        #expect(LiveData.gap(for: weather, inputs) == .paused)
        #expect(LiveData.gap(for: clock, inputs) == nil)
    }
}
