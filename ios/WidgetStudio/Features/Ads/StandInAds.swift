#if DEBUG
import SwiftUI
import UIKit

/// Ads for UI tests (`-uiTestingAds`): no SDK and no network. `-uiTestingNoFill` answers like a blocker or an empty network,
/// `-uiTestingSkipReward` closes the rewarded ad early.
struct StandInAds: AdsSource {
    private func has(_ argument: String) -> Bool { ProcessInfo.processInfo.arguments.contains(argument) }

    func prepare() async -> Bool { true }

    func native(_ unit: String) async -> GalleryAdItem? {
        guard !has("-uiTestingNoFill") else { return nil }
        return GalleryAdItem { label in
            AnyView(VStack(alignment: .leading) {
                Text(verbatim: label).font(.caption.weight(.semibold))
                Text(verbatim: "Test advertiser")
            }
            .frame(maxWidth: .infinity, minHeight: 120, alignment: .leading)
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color(uiColor: .secondarySystemGroupedBackground))))
        }
    }

    func rewarded(_ unit: String, claim: String) async -> CoveringAd? { has("-uiTestingNoFill") ? nil : StandInCover(earns: !has("-uiTestingSkipReward")) }
    func interstitial(_ unit: String) async -> CoveringAd? { StandInCover(earns: false, title: "Test interstitial") }
    func showPrivacyOptions() async -> Bool { false }
    var isScreenClear: Bool { true }
}

private final class StandInCover: CoveringAd {
    let loaded = Date()
    private let earns: Bool
    private let title: String?

    init(earns: Bool, title: String? = nil) {
        self.earns = earns
        self.title = title
    }

    func show(onReward: @escaping @MainActor () -> Void) async -> Bool {
        if let title { return await cover(title) }
        try? await Task.sleep(for: .milliseconds(300))
        // Twice, as a careless network might: it must count once.
        if earns { onReward(); onReward() }
        return true
    }

    /// Something that really covers the screen and has to be closed.
    private func cover(_ title: String) async -> Bool {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        guard let root = scene?.keyWindow?.rootViewController else { return false }
        return await withCheckedContinuation { continuation in
            let alert = UIAlertController(title: title, message: nil, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "Close", style: .cancel) { _ in continuation.resume(returning: true) })
            root.present(alert, animated: true)
        }
    }
}
#endif
