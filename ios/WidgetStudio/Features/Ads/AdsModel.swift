import AdsKit
import Foundation
import Observation
import StoreKit
import SwiftUI
import WidgetKitCore

/// A loaded native ad and how to draw it.
struct GalleryAdItem {
    let loaded = Date()
    let card: @MainActor (_ label: String) -> AnyView
}

@MainActor
protocol CoveringAd: AnyObject {
    var loaded: Date { get }
    /// Returns after it is closed; false when it couldn't be shown.
    func show(onReward: @escaping @MainActor () -> Void) async -> Bool
}

/// Where ads come from: Google's SDK, or stand-ins in UI tests.
@MainActor
protocol AdsSource {
    func prepare() async -> Bool
    func native(_ unit: String) async -> GalleryAdItem?
    func rewarded(_ unit: String, claim: String) async -> CoveringAd?
    func interstitial(_ unit: String) async -> CoveringAd?
    func showPrivacyOptions() async -> Bool
    var isScreenClear: Bool { get }
}

extension FullScreenAd: CoveringAd {}

@MainActor
private struct GoogleSource: AdsSource {
    private let ads = GoogleAds()

    func prepare() async -> Bool { await ads.prepare() }
    func native(_ unit: String) async -> GalleryAdItem? {
        await ads.native(unit: unit, isRightToLeft: RenderContext.preferredLanguage.hasPrefix("ar"))
            .map { item in GalleryAdItem { AnyView(item.card(label: $0)) } }
    }
    func rewarded(_ unit: String, claim: String) async -> CoveringAd? { await ads.rewarded(unit: unit, claim: claim) }
    func interstitial(_ unit: String) async -> CoveringAd? { await ads.interstitial(unit: unit) }
    func showPrivacyOptions() async -> Bool { await ads.showPrivacyOptions() }
    var isScreenClear: Bool { GoogleAds.isScreenClear }
}

/// Every ad in the app (ADR-054). `settings` is the only gate: nil for Pro, for a membership that isn't confirmed, and
/// while the dashboard keeps ads off. With nil, the SDK isn't started and no request of any kind is made.
@MainActor
@Observable
final class AdsModel {
    static let shared = AdsModel()

    /// StoreKit's verified membership.
    private(set) var membership: Membership = .unknown
    private(set) var isWatching = false
    private(set) var ledger = RewardLedger.read()
    private var natives: [Int: GalleryAdItem] = [:]

    @ObservationIgnored private var session = AdSession()
    @ObservationIgnored private var waiting: [Int] = []
    @ObservationIgnored private var isLoadingNative = false
    @ObservationIgnored private var isLoadingInterstitial = false
    @ObservationIgnored private var interstitial: CoveringAd?
    @ObservationIgnored private var sawTemplate = false
    @ObservationIgnored private var preparing: Task<AdInventory, Never>?
    // Made only when an ad is really wanted.
    @ObservationIgnored private lazy var source: AdsSource = Self.makeSource()

    /// Google withdraws a loaded ad after an hour.
    private static let freshness: TimeInterval = 55 * 60

    private init() {
        ledger.clean()
        #if DEBUG
        // Past the quiet first minute.
        if Self.arguments.contains("-uiTestingInterstitial") { session = AdSession(started: .now.addingTimeInterval(-120)) }
        #endif
    }

    /// The settings that apply to this user now; nil means no ads.
    var settings: RemoteConfiguration.Ads? {
        #if DEBUG
        if Self.isTesting { return Self.testControls?.ads(for: membership) }
        #endif
        return RemoteModel.shared.controls.ads(for: membership)
    }

    /// Called by the app whenever the membership changes. Buying or restoring Pro takes every ad away at once.
    func update(_ membership: Membership) {
        self.membership = membership
        if settings == nil { drop() }
    }

    // MARK: Preparing

    /// Consent and the SDK, once per launch. `.off` when no ad may be requested.
    private func prepared() async -> AdInventory {
        if let preparing { return await preparing.value }
        let work = Task { () -> AdInventory in
            let inventory = await Self.resolveInventory()
            guard inventory != .off, settings != nil else { return .off }
            UserDefaults.standard.set(true, forKey: Self.askedKey)
            return await source.prepare() ? inventory : .off
        }
        preparing = work
        let result = await work.value
        state = result.rawValue
        // Not now, but maybe later in the session: `AdSession` spaces the attempts.
        if result == .off { preparing = nil }
        return result
    }

    private static func resolveInventory() async -> AdInventory {
        #if WS_APPSTORE && !DEBUG
        guard Bundle.main.bundleIdentifier == "com.khaled.widgetstudio" else { return .test }
        // Signed by Apple, so TestFlight and App Review can't be taken for the App Store.
        if case .verified(let app)? = try? await AppTransaction.shared {
            return .resolve(isStoreBuild: true, isFromAppStore: app.environment == .production)
        }
        return .resolve(isStoreBuild: true, isFromAppStore: nil)
        #else
        return .resolve(isStoreBuild: false, isFromAppStore: nil)
        #endif
    }

    private func drop() {
        natives = [:]
        waiting = []
        interstitial = nil
        sawTemplate = false
    }

    func scenePhaseChanged(_ phase: ScenePhase) {
        switch phase {
        case .background: session.leave()
        case .active:
            if session.come() { natives = [:] }
            if !ledger.pending.isEmpty { Task { await confirmPending(attempts: 1) } }
        default: break
        }
    }

    /// For Diagnostics.
    private(set) var state = "off"

    // MARK: Native

    func native(_ slot: Int) -> GalleryAdItem? {
        guard settings?.native == true, let item = natives[slot], abs(item.loaded.timeIntervalSinceNow) < Self.freshness else { return nil }
        return item
    }

    /// The gallery came near an ad's place. One request at a time; a failure leaves the gallery as it is.
    func need(_ slot: Int) {
        guard native(slot) == nil, !waiting.contains(slot) else { return }
        waiting.append(slot)
        loadNext()
    }

    private func loadNext() {
        guard !isLoadingNative, let slot = waiting.first else { return }
        guard let settings, session.mayLoadNative(settings) else {
            waiting = []
            return
        }
        isLoadingNative = true
        Task {
            var item: GalleryAdItem?
            if let unit = await prepared().unit(.native) { item = await source.native(unit) }
            isLoadingNative = false
            waiting.removeAll { $0 == slot }
            // Pro may have been bought meanwhile.
            guard self.settings != nil else { return drop() }
            if let item {
                session.loadedNative()
                natives[slot] = item
            } else {
                session.failed(.native)
            }
            loadNext()
        }
    }

    // MARK: Rewarded

    enum RewardResult: Equatable {
        case opened(until: Date)
        /// Earned; the server hasn't confirmed it yet.
        case checking
        case unfinished
        case unavailable
    }

    /// Whether a rewarded ad may be offered for a Pro template.
    var offersReward: Bool { settings?.rewarded == true }
    var rewardHours: Int { settings?.rewardedHours ?? 24 }

    /// The end of the time a rewarded ad opened this template for.
    func openUntil(_ templateID: String) -> Date? { ledger.openUntil(templateID) }
    func isChecking(_ templateID: String) -> Bool { ledger.pending.contains { $0.templateID == templateID } }

    /// Only from the user's own tap, after the reward was described.
    func watch(for templateID: String) async -> RewardResult {
        guard !isWatching, let settings, settings.rewarded else { return .unavailable }
        isWatching = true
        defer { isWatching = false }
        var claim = RewardLedger.Claim(templateID: templateID, hours: settings.rewardedHours)
        let inventory = await prepared()
        guard let unit = inventory.unit(.rewarded), let ad = await source.rewarded(unit, claim: claim.id),
              !Task.isCancelled, self.settings != nil else { return .unavailable }
        // Google's test units make no callback to the server.
        let needsServer = settings.rewardedServerCheck && inventory == .production
        let shown = await ad.show { [self] in
            guard claim.earned == nil else { return }
            claim.earned = .now
            if needsServer { ledger.wait(for: claim) } else { ledger.grant(claim) }
            try? ledger.write()
        }
        guard shown else { return .unavailable }
        Self.lastFullScreen = .now
        guard claim.earned != nil else { return .unfinished }
        if needsServer { await confirmPending(attempts: 6) }
        return openUntil(templateID).map { .opened(until: $0) } ?? .checking
    }

    /// Asks the owner's server whether Google confirmed the ads; a claim is a random name, so nothing about the user is sent.
    private func confirmPending(attempts: Int) async {
        guard let documents = RemoteModel.shared.documents else { return }
        for attempt in 0..<attempts {
            for claim in ledger.pending {
                guard let answer = try? await documents.data("rewardClaims/" + claim.id), RewardLedger.confirms(answer, claim) else { continue }
                ledger.grant(claim)
            }
            ledger.clean()
            try? ledger.write()
            guard !ledger.pending.isEmpty, attempt + 1 < attempts else { return }
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
        }
    }

    // MARK: Interstitial

    private static let coverKey = "adsLastFullScreen"
    private static var lastFullScreen: Date? {
        get { UserDefaults.standard.object(forKey: coverKey) as? Date }
        set { UserDefaults.standard.set(newValue, forKey: coverKey) }
    }

    /// The user looks at a template: when they go back to the gallery, one thing ended and the next hasn't begun.
    func openedTemplate() {
        guard let settings, session.mayShowInterstitial(settings, lastFullScreen: Self.lastFullScreen) else { return }
        sawTemplate = true
        guard interstitial == nil, !isLoadingInterstitial, session.mayRequest(.interstitial) else { return }
        isLoadingInterstitial = true
        Task {
            var ad: CoveringAd?
            if let unit = await prepared().unit(.interstitial) { ad = await source.interstitial(unit) }
            isLoadingInterstitial = false
            guard self.settings != nil else { return }
            if let ad { interstitial = ad } else { session.failed(.interstitial) }
        }
    }

    /// The user started a design: this visit's way back gets no ad.
    func startedDesign() { sawTemplate = false }

    /// Back in the gallery. Shows an ad only when it is ready now; nobody waits for one.
    func returnedToGallery() {
        guard sawTemplate else { return }
        sawTemplate = false
        guard let settings, let ad = interstitial, session.mayShowInterstitial(settings, lastFullScreen: Self.lastFullScreen) else { return }
        guard abs(ad.loaded.timeIntervalSinceNow) < Self.freshness else {
            interstitial = nil
            return
        }
        Task {
            // Let the way back finish, and make sure nothing opened and nobody bought Pro meanwhile.
            try? await Task.sleep(for: .milliseconds(600))
            guard self.settings?.interstitial == true, source.isScreenClear, interstitial === ad else { return }
            interstitial = nil
            session.showedInterstitial()
            if await ad.show(onReward: {}) { Self.lastFullScreen = .now }
        }
    }

    // MARK: Privacy choices

    private static let askedKey = "adsConsentAsked"
    /// For everyone who sees ads or once did, so a choice can always be changed, also as a Pro member.
    var showsPrivacyChoices: Bool { settings != nil || UserDefaults.standard.bool(forKey: Self.askedKey) }
    /// False when Google has no choices for this region.
    func showPrivacyChoices() async -> Bool { await source.showPrivacyOptions() }

    // MARK: Tests

    private static func makeSource() -> AdsSource {
        #if DEBUG
        if arguments.contains("-uiTestingAds") { return StandInAds() }
        #endif
        return GoogleSource()
    }

    #if DEBUG
    private static var arguments: [String] { ProcessInfo.processInfo.arguments }
    static var isTesting: Bool { arguments.contains("-uiTesting") || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil }
    /// `-uiTestingAds`: stand-ins without a network. `-uiTestingLiveAds`: Google's SDK with its test units.
    private static var testControls: RemoteControls? {
        guard arguments.contains("-uiTestingAds") || arguments.contains("-uiTestingLiveAds") else { return nil }
        var configuration = RemoteConfiguration(environment: .development)
        (configuration.ads.enabled, configuration.ads.native, configuration.ads.rewarded, configuration.ads.rollout) = (true, true, true, 100)
        configuration.ads.nativeInterval = 5
        configuration.ads.interstitial = arguments.contains("-uiTestingInterstitial")
        return RemoteControls(configuration: configuration, appVersion: "1.0.0", installID: "test")
    }
    /// Each test starts without unlocks, or with its own.
    func resetForTesting(_ ledger: RewardLedger = RewardLedger()) {
        self.ledger = ledger
        try? ledger.write()
        UserDefaults.standard.removeObject(forKey: Self.askedKey)
        UserDefaults.standard.removeObject(forKey: Self.coverKey)
    }
    #endif
}
