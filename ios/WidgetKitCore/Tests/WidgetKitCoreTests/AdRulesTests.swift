import Foundation
import Testing
@testable import WidgetKitCore

/// Ads (ADR-054): who can ever see one, how often, and what a reward gives.
struct AdRulesTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func controls(install: String = "a", _ change: (inout RemoteConfiguration.Ads) -> Void) -> RemoteControls {
        var configuration = RemoteConfiguration()
        change(&configuration.ads)
        return RemoteControls(configuration: configuration, appVersion: "1.0.0", installID: install)
    }

    private func allOn(_ ads: inout RemoteConfiguration.Ads) {
        (ads.enabled, ads.native, ads.rewarded, ads.interstitial, ads.rollout) = (true, true, true, true, 100)
    }

    private var ads: RemoteConfiguration.Ads {
        var ads = RemoteConfiguration.Ads()
        allOn(&ads)
        return ads
    }

    // MARK: Who

    @Test func launchValues() {
        let ads = RemoteConfiguration().ads
        #expect(!ads.enabled && !ads.native && !ads.rewarded && !ads.interstitial && !ads.rewardedServerCheck)
        #expect(ads.nativeInterval == 15 && ads.nativeMaxPerSession == 2 && ads.interstitialMaxPerSession == 1)
        #expect(ads.interstitialCooldownSeconds == 900 && ads.rewardedHours == 24 && ads.rollout == 0)
        #expect(controls { _ in }.ads(for: .free) == nil)
    }

    @Test func membersNeverSeeAds() {
        let controls = controls(allOn)
        #expect(controls.ads(for: .free) != nil)
        #expect(controls.ads(for: .unknown) == nil)
        for plan in ProPlan.allCases {
            let right = ProRight(plan: plan, purchased: now.addingTimeInterval(-60), expires: plan.isRecurring ? now.addingTimeInterval(3600) : nil)
            #expect(controls.ads(for: .resolve([right], now: now)) == nil)
        }
    }

    @Test func switchesAndRollout() {
        #expect(controls { allOn(&$0); $0.enabled = false }.ads(for: .free) == nil)
        #expect(controls { allOn(&$0); $0.rollout = 0 }.ads(for: .free) == nil)
        #expect(controls { $0.enabled = true; $0.rollout = 100 }.ads(for: .free) == nil)
        let some = (0..<400).filter { index in controls(install: "install-\(index)") { allOn(&$0); $0.rollout = 25 }.ads(for: .free) != nil }.count
        #expect((60...140).contains(some))
    }

    // MARK: Which

    @Test func onlyTheAppStoreCopyGetsRealAds() {
        #expect(AdInventory.resolve(isStoreBuild: true, isFromAppStore: true) == .production)
        #expect(AdInventory.resolve(isStoreBuild: true, isFromAppStore: false) == .test)
        #expect(AdInventory.resolve(isStoreBuild: true, isFromAppStore: nil) == .off)
        #expect(AdInventory.resolve(isStoreBuild: false, isFromAppStore: true) == .test)
        for format in AdFormat.allCases {
            #expect(AdInventory.off.unit(format) == nil)
            #expect(AdInventory.test.unit(format)?.hasPrefix("ca-app-pub-3940256099942544/") == true)
            #expect(AdInventory.production.unit(format)?.hasPrefix("ca-app-pub-4121949232531243/") == true)
        }
        #expect(AdInventory.production.unit(.native) == "ca-app-pub-4121949232531243/6240314448")
        #expect(AdInventory.production.unit(.rewarded) == "ca-app-pub-4121949232531243/9963937036")
        #expect(AdInventory.production.unit(.interstitial) == "ca-app-pub-4121949232531243/2085447011")
    }

    // MARK: Where and how often

    @Test func placement() {
        #expect(AdPlacement.breaks(groups: Array(repeating: 2, count: 30), interval: 15, limit: 2) == [7, 15])
        #expect(AdPlacement.breaks(groups: [10, 10, 10, 10, 10], interval: 15, limit: 5) == [1, 3])
        // Not after the last group, and nothing to show between nothing.
        #expect(AdPlacement.breaks(groups: [15], interval: 15, limit: 2).isEmpty)
        #expect(AdPlacement.breaks(groups: [], interval: 15, limit: 2).isEmpty)
        #expect(AdPlacement.breaks(groups: [40, 40, 40], interval: 15, limit: 0).isEmpty)
        #expect(AdPlacement.breaks(groups: [40, 40, 40], interval: 0, limit: 2).isEmpty)
    }

    @Test func nativeLimit() {
        var session = AdSession(started: now)
        #expect(session.mayLoadNative(ads, at: now))
        session.loadedNative()
        session.loadedNative()
        #expect(!session.mayLoadNative(ads, at: now))
        // Ten minutes away is the same session, half an hour is a new one.
        session.leave(at: now)
        let afterTenMinutes = session.come(at: now.addingTimeInterval(600))
        #expect(!afterTenMinutes)
        #expect(!session.mayLoadNative(ads, at: now))
        session.leave(at: now)
        let afterHalfAnHour = session.come(at: now.addingTimeInterval(AdSession.restart))
        #expect(afterHalfAnHour)
        #expect(session.mayLoadNative(ads, at: now))
    }

    @Test func failuresDontLoop() {
        var session = AdSession(started: now)
        session.failed(.native, at: now)
        #expect(!session.mayRequest(.native, at: now.addingTimeInterval(10)))
        #expect(session.mayRequest(.interstitial, at: now))
        #expect(session.mayRequest(.native, at: now.addingTimeInterval(61)))
        session.failed(.native, at: now.addingTimeInterval(61))
        #expect(!session.mayRequest(.native, at: now.addingTimeInterval(9_999)))
    }

    @Test func interstitialGates() {
        var session = AdSession(started: now)
        let later = now.addingTimeInterval(120)
        #expect(!session.mayShowInterstitial(ads, lastFullScreen: nil, at: now.addingTimeInterval(5)))
        #expect(session.mayShowInterstitial(ads, lastFullScreen: nil, at: later))
        #expect(!session.mayShowInterstitial(ads, lastFullScreen: later.addingTimeInterval(-899), at: later))
        #expect(session.mayShowInterstitial(ads, lastFullScreen: later.addingTimeInterval(-901), at: later))
        // The clock was set back.
        #expect(!session.mayShowInterstitial(ads, lastFullScreen: later.addingTimeInterval(60), at: later))
        var off = ads
        off.interstitial = false
        #expect(!session.mayShowInterstitial(off, lastFullScreen: nil, at: later))
        session.showedInterstitial()
        #expect(!session.mayShowInterstitial(ads, lastFullScreen: nil, at: later))
    }

    // MARK: Rewards

    private func earned(_ template: String = "pro.signal.clock", hours: Int = 24, id: String = UUID().uuidString) -> RewardLedger.Claim {
        var claim = RewardLedger.Claim(id: id, templateID: template, hours: hours)
        claim.earned = now
        return claim
    }

    @Test func rewardOpensOneTemplateForAWhile() {
        var ledger = RewardLedger()
        #expect(ledger.openUntil("pro.signal.clock", at: now) == nil)
        let opened = ledger.grant(earned(), at: now)
        #expect(opened)
        #expect(ledger.openUntil("pro.signal.clock", at: now) == now.addingTimeInterval(86_400))
        #expect(ledger.openUntil("pro.signal.music", at: now) == nil)
        #expect(ledger.openUntil("pro.signal.clock", at: now.addingTimeInterval(86_400)) == nil)
        // A clock set back doesn't stretch it.
        #expect(ledger.openUntil("pro.signal.clock", at: now.addingTimeInterval(-3600)) == nil)
    }

    @Test func noRewardWithoutTheCallbackAndNoneTwice() {
        var ledger = RewardLedger()
        let withoutCallback = ledger.grant(RewardLedger.Claim(templateID: "pro.signal.clock", hours: 24), at: now)
        #expect(!withoutCallback)
        #expect(ledger.openUntil("pro.signal.clock", at: now) == nil)
        let claim = earned(id: "one")
        let first = ledger.grant(claim, at: now)
        #expect(first)
        let again = ledger.grant(claim, at: now.addingTimeInterval(3600))
        #expect(!again)
        #expect(ledger.openUntil("pro.signal.clock", at: now) == now.addingTimeInterval(86_400))
        ledger.wait(for: claim)
        #expect(ledger.pending.isEmpty)
        // Shorter by now: what is open stays open.
        let shorter = ledger.grant(earned(hours: 1), at: now.addingTimeInterval(60))
        #expect(shorter)
        #expect(ledger.openUntil("pro.signal.clock", at: now.addingTimeInterval(60)) == now.addingTimeInterval(86_400))
    }

    @Test func serverConfirmation() throws {
        var ledger = RewardLedger()
        let claim = earned(id: "0F8FAD5B-D9CB-469F-A165-70867728950E")
        ledger.wait(for: claim)
        ledger.wait(for: claim)
        #expect(ledger.pending == [claim] && ledger.openUntil(claim.templateID, at: now) == nil)
        #expect(RewardLedger.confirms(Data(#"{"claim":"0F8FAD5B-D9CB-469F-A165-70867728950E","at":1}"#.utf8), claim))
        #expect(!RewardLedger.confirms(Data(#"{"claim":"other"}"#.utf8), claim))
        #expect(!RewardLedger.confirms(Data(), claim))
        let confirmed = ledger.grant(claim, at: now)
        #expect(confirmed && ledger.pending.isEmpty)
        ledger.wait(for: earned())
        ledger.clean(at: now.addingTimeInterval(90_000))
        #expect(ledger.pending.isEmpty && ledger.unlocks.isEmpty)
    }

    @Test func storage() throws {
        let cache = DataCache(directory: FileManager.default.temporaryDirectory.appendingPathComponent("Ads-\(UUID().uuidString)"))
        #expect(RewardLedger.read(cache) == RewardLedger())
        var ledger = RewardLedger()
        ledger.grant(earned(), at: now)
        try ledger.write(cache)
        #expect(RewardLedger.read(cache).openUntil("pro.signal.clock", at: now) != nil)
    }

    /// A reward opens a template; it isn't Pro.
    @Test func rewardIsNotMembership() {
        let access = FeatureAccess(membership: .free, activeDesigns: 5)
        #expect(access.newDesigns(premium: false) == .upgrade(.designLimit))
        #expect(!access.isPro && access.style([.depth]) == .upgrade(.advancedStyle) && access.template(.pro) == .preview(.premiumDesign))
    }
}
