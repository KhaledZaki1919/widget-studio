import AppTrackingTransparency
import GoogleMobileAds
import UIKit
import UserMessagingPlatform

/// Google's ads behind a small door (ADR-054). Nothing here runs until the app asks, and the app asks only for a user
/// who may see ads. Requests carry no keyword, address or other hint about the user, their widgets or their health data.
@MainActor
public final class GoogleAds {
    private var knowsConsent = false
    private var isStarted = false
    private var requests: Set<NativeRequest> = []

    public init() {}

    // MARK: Consent

    /// Consent first, then Apple's tracking question, then the SDK. False: no ad may be requested.
    public func prepare() async -> Bool {
        await updateConsent()
        // Shows Google's form only where the law asks for one and no choice was made yet.
        if knowsConsent { try? await ConsentForm.loadAndPresentIfRequired(from: Self.top) }
        // True without a connection too, when an earlier choice is stored.
        guard ConsentInformation.shared.canRequestAds else { return false }
        await askForTracking()
        start()
        return true
    }

    private func updateConsent() async {
        guard !knowsConsent else { return }
        do {
            try await ConsentInformation.shared.requestConsentInfoUpdate(with: RequestParameters())
            knowsConsent = true
        } catch {
            // Offline or blocked: what is stored decides.
        }
    }

    /// Opens Google's privacy choices again; false when this region has none.
    public func showPrivacyOptions() async -> Bool {
        await updateConsent()
        guard ConsentInformation.shared.privacyOptionsRequirementStatus == .required else { return false }
        do { try await ConsentForm.presentPrivacyOptionsForm(from: Self.top) } catch { return false }
        return true
    }

    /// Apple's question, once, and only when the consent form didn't already bring a "no". Either answer gets the same app.
    private func askForTracking() async {
        guard ATTrackingManager.trackingAuthorizationStatus == .notDetermined, consentAllowsStorage,
              UIApplication.shared.applicationState == .active else { return }
        _ = await ATTrackingManager.requestTrackingAuthorization()
    }

    /// Purpose 1 of the IAB framework ("store and/or access information on a device"), which Google's form saves here.
    private var consentAllowsStorage: Bool {
        guard UserDefaults.standard.integer(forKey: "IABTCF_gdprApplies") == 1 else { return true }
        return UserDefaults.standard.string(forKey: "IABTCF_PurposeConsents")?.first == "1"
    }

    private func start() {
        let configuration = MobileAds.shared.requestConfiguration
        // The app has the location permission for the weather; ads must not use it.
        configuration.coarseLocationCollectionEnabled = false
        configuration.setPublisherFirstPartyIDEnabled(false)
        configuration.maxAdContentRating = .general
        configuration.publisherPrivacyPersonalizationState = ATTrackingManager.trackingAuthorizationStatus == .authorized ? .default : .disabled
        guard !isStarted else { return }
        isStarted = true
        // Requests wait for this by themselves, so nothing here has to.
        Task { _ = await MobileAds.shared.start() }
    }

    // MARK: Loading. Nil: no fill, no connection, a blocked address or too slow.

    public func native(unit: String, isRightToLeft: Bool) async -> NativeAdItem? {
        let request = NativeRequest()
        requests.insert(request)
        defer { requests.remove(request) }
        return await Self.within(20) { await request.load(unit: unit, isRightToLeft: isRightToLeft) }.map(NativeAdItem.init)
    }

    /// `claim` comes back in Google's signed callback; it is a random name and says nothing about the user.
    public func rewarded(unit: String, claim: String) async -> FullScreenAd? {
        await Self.within(30) {
            guard let ad = try? await RewardedAd.load(with: unit, request: Request()) else { return nil }
            let options = ServerSideVerificationOptions()
            options.customRewardText = claim
            ad.serverSideVerificationOptions = options
            return FullScreenAd(.rewarded(ad))
        }
    }

    public func interstitial(unit: String) async -> FullScreenAd? {
        await Self.within(30) {
            guard let ad = try? await InterstitialAd.load(with: unit, request: Request()) else { return nil }
            return FullScreenAd(.interstitial(ad))
        }
    }

    /// The work's value, or nil when it takes longer; a late one is dropped.
    private static func within<Value>(_ seconds: Double, _ work: @escaping @MainActor () async -> Value?) async -> Value? {
        let race = Race<Value>()
        return await withCheckedContinuation { continuation in
            race.continuation = continuation
            Task { @MainActor in race.finish(await work()) }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                race.finish(nil)
            }
        }
    }

    // MARK: Screen

    /// Nothing is presented over the app's tabs: no editor, import, share sheet or alert.
    public static var isScreenClear: Bool { root != nil && root?.presentedViewController == nil }

    private static var root: UIViewController? {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }?.keyWindow?.rootViewController
    }

    static var top: UIViewController? {
        var controller = root
        while let next = controller?.presentedViewController, !next.isBeingDismissed { controller = next }
        return controller
    }
}

@MainActor
private final class Race<Value> {
    var continuation: CheckedContinuation<Value?, Never>?

    func finish(_ value: Value?) {
        continuation?.resume(returning: value)
        continuation = nil
    }
}

@MainActor
private final class NativeRequest: NSObject, NativeAdLoaderDelegate {
    private var loader: AdLoader?
    private var continuation: CheckedContinuation<NativeAd?, Never>?

    func load(unit: String, isRightToLeft: Bool) async -> NativeAd? {
        // The "Ad" label leads and AdChoices trails.
        let options = NativeAdViewAdOptions()
        options.preferredAdChoicesPosition = isRightToLeft ? .topLeftCorner : .topRightCorner
        let loader = AdLoader(adUnitID: unit, rootViewController: nil, adTypes: [.native], options: [options])
        loader.delegate = self
        self.loader = loader
        return await withCheckedContinuation { continuation in
            self.continuation = continuation
            loader.load(Request())
        }
    }

    private func finish(_ ad: NativeAd?) {
        continuation?.resume(returning: ad)
        continuation = nil
    }

    func adLoader(_ adLoader: AdLoader, didReceive nativeAd: NativeAd) { finish(nativeAd) }

    func adLoader(_ adLoader: AdLoader, didFailToReceiveAdWithError error: any Error) { finish(nil) }
}

/// A loaded ad that covers the screen; it is shown once.
@MainActor
public final class FullScreenAd: NSObject, FullScreenContentDelegate {
    enum Kind {
        case rewarded(RewardedAd)
        case interstitial(InterstitialAd)
    }

    public let loaded = Date()
    private let kind: Kind
    private var continuation: CheckedContinuation<Bool, Never>?

    init(_ kind: Kind) {
        self.kind = kind
        super.init()
        switch kind {
        case .rewarded(let ad): ad.fullScreenContentDelegate = self
        case .interstitial(let ad): ad.fullScreenContentDelegate = self
        }
    }

    /// Shows the ad and returns after it is closed; false when it couldn't be shown. `onReward` runs only on the SDK's own
    /// "user earned the reward" callback.
    public func show(onReward: @escaping @MainActor () -> Void) async -> Bool {
        guard continuation == nil, let top = GoogleAds.top else { return false }
        return await withCheckedContinuation { continuation in
            self.continuation = continuation
            switch kind {
            case .rewarded(let ad): ad.present(from: top) { onReward() }
            case .interstitial(let ad): ad.present(from: top)
            }
        }
    }

    private func finish(_ shown: Bool) {
        continuation?.resume(returning: shown)
        continuation = nil
    }

    public func adDidDismissFullScreenContent(_ ad: any FullScreenPresentingAd) { finish(true) }

    public func ad(_ ad: any FullScreenPresentingAd, didFailToPresentFullScreenContentWithError error: any Error) { finish(false) }
}
