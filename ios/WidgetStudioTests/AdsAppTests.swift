import Foundation
import Testing
import WidgetKitCore
@testable import WidgetStudio

/// Ads (ADR-054) in the built app: its settings, and that a reward opens a template and nothing else.
@MainActor
@Suite(.serialized)
struct AdsAppTests {
    @Test func infoPlist() throws {
        #expect(Bundle.main.object(forInfoDictionaryKey: "GADApplicationIdentifier") as? String == "ca-app-pub-4121949232531243~5885091223")
        #expect((Bundle.main.object(forInfoDictionaryKey: "NSUserTrackingUsageDescription") as? String)?.isEmpty == false)
        let networks = try #require(Bundle.main.object(forInfoDictionaryKey: "SKAdNetworkItems") as? [[String: String]])
        let ids = Set(networks.compactMap { $0["SKAdNetworkIdentifier"] })
        #expect(ids.count == 50 && ids.contains("cstr6suwn9.skadnetwork"))
    }

    /// The widget extension has nothing to do with ads.
    @Test func extensionHasNoAds() throws {
        let plugins = try #require(Bundle.main.builtInPlugInsURL)
        let extensions = try FileManager.default.contentsOfDirectory(at: plugins, includingPropertiesForKeys: nil).filter { $0.pathExtension == "appex" }
        #expect(!extensions.isEmpty)
        for url in extensions {
            let bundle = try #require(Bundle(url: url))
            #expect(bundle.object(forInfoDictionaryKey: "GADApplicationIdentifier") == nil)
            #expect(bundle.object(forInfoDictionaryKey: "SKAdNetworkItems") == nil)
        }
    }

    @Test func nothingIsAskedForByDefault() async {
        let ads = AdsModel.shared
        for membership in [Membership.unknown, .free, ShareAndRestoreTests.pro] {
            ads.update(membership)
            #expect(ads.settings == nil && !ads.offersReward)
            #expect(await ads.watch(for: "pro.atmosphere.weather") == .unavailable)
        }
        #expect(ads.state == "off")
    }

    @Test func rewardLetsOneTemplateBeSaved() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let model = DesignsModel(store: SharedStore(location: StoreLocation(directory: folder, appGroupID: "group.test", source: .compiled)))
        model.membership = { .free }
        defer { AdsModel.shared.resetForTesting() }
        AdsModel.shared.resetForTesting()
        let opened = SavedDesign(name: "a", template: try #require(TemplateLibrary.template(id: "pro.atmosphere.weather")))
        let other = SavedDesign(name: "b", template: try #require(TemplateLibrary.template(id: "pro.atmosphere.agenda")))
        #expect(model.saveDecision(opened) == .upgrade(.premiumDesign))

        var ledger = RewardLedger()
        var claim = RewardLedger.Claim(templateID: "pro.atmosphere.weather", hours: 24)
        claim.earned = .now
        ledger.grant(claim)
        AdsModel.shared.resetForTesting(ledger)
        #expect(model.saveDecision(opened) == .allow)
        #expect(model.saveDecision(other) == .upgrade(.premiumDesign))
        #expect(!model.access.isPro)
        try model.save(opened, newPhoto: nil)

        // The time ends: what was saved stays and can still be edited; nothing new.
        AdsModel.shared.resetForTesting()
        #expect(model.designs.count == 1 && model.saveDecision(opened) == .allow)
        #expect(model.saveDecision(SavedDesign(name: "c", template: opened.spec)) == .upgrade(.premiumDesign))
    }
}
