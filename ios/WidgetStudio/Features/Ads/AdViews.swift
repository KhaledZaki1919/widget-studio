import SwiftUI
import UIKit
import WidgetKitCore

/// A row of the gallery that may have an ad under it (ADR-054). Without an ad nothing changes: no gap, no placeholder.
struct GalleryAdSlot: ViewModifier {
    let slot: Int?
    var spacing: CGFloat = 24
    var inset: CGFloat = 16
    @Environment(AppState.self) private var appState
    private var ads: AdsModel { .shared }

    func body(content: Content) -> some View {
        VStack(alignment: .leading, spacing: spacing) {
            content
            if let slot, let item = ads.native(slot) {
                item.card(String(localized: "advert.label"))
                    .padding(.horizontal, inset)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("ax.ads.native")
            }
        }
        .background {
            // Asked for only when the place is about a screen away, and never behind the introduction with its questions.
            if let slot, ads.settings?.native == true, !appState.isShowingOnboarding {
                GeometryReader { proxy in
                    Color.clear.onChange(of: proxy.frame(in: .global).maxY < 1_500, initial: true) { _, isNear in
                        if isNear { ads.need(slot) }
                    }
                }
                .accessibilityHidden(true)
            }
        }
    }
}

/// "Watch an ad" under a locked Pro template: what it gives is said before anything is shown, and it is never needed.
struct RewardOffer: View {
    let spec: WidgetSpec
    @State private var asks = false
    @State private var result: Outcome?
    @State private var work: Task<Void, Never>?
    private var ads: AdsModel { .shared }
    private var name: String { spec.name.resolved(language: RenderContext.preferredLanguage) }

    private enum Outcome: String, Identifiable {
        case checking, unfinished, unavailable
        var id: String { rawValue }
    }

    var body: some View {
        Group {
            if ads.isChecking(spec.id) {
                Text("advert.reward.checking.title").font(.footnote).foregroundStyle(.secondary).frame(minHeight: 44)
            } else {
                Button { asks = true } label: {
                    HStack(spacing: 8) {
                        if ads.isWatching { ProgressView() } else { Image(systemName: "play.rectangle") }
                        Text(ads.isWatching ? LocalizedStringKey("advert.reward.loading") : "advert.reward.button")
                    }
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.accentColor)
                .disabled(ads.isWatching)
                .accessibilityIdentifier("ax.ads.reward")
            }
        }
        .alert("advert.reward.title", isPresented: $asks) {
            Button("advert.reward.watch") { watch() }
            Button("common.cancel", role: .cancel) {}
        } message: {
            Text("advert.reward.body \(name) \(ads.rewardHours)")
        }
        .alert(item: $result) { result in
            Alert(title: Text(LocalizedStringKey(key: "advert.reward.\(result.rawValue).title")),
                  message: Text(LocalizedStringKey(key: "advert.reward.\(result.rawValue).body")), dismissButton: .default(Text("common.done")))
        }
        // Leaving before the ad is ready means it isn't wanted any more.
        .onDisappear { work?.cancel() }
    }

    private func watch() {
        work = Task {
            let answer = await ads.watch(for: spec.id)
            guard !Task.isCancelled else { return }
            switch answer {
            case .opened: break
            case .checking: result = .checking
            case .unfinished: result = .unfinished
            case .unavailable: result = .unavailable
            }
        }
    }
}

/// Settings → Ad privacy: Google's form where the law gives choices, otherwise the way to iOS's own tracking switch.
struct AdPrivacyRow: View {
    @Environment(\.openURL) private var openURL
    @State private var hasNoForm = false
    @State private var isOpening = false

    var body: some View {
        Button {
            isOpening = true
            Task {
                hasNoForm = !(await AdsModel.shared.showPrivacyChoices())
                isOpening = false
            }
        } label: {
            SettingsIcon(symbol: "megaphone.fill", color: .orange) {
                HStack {
                    Text("advert.privacy.title").foregroundStyle(.primary)
                    Spacer()
                    if isOpening { ProgressView() }
                }
            }
        }
        .disabled(isOpening)
        .accessibilityIdentifier("ax.settings.adPrivacy")
        .alert("advert.privacy.title", isPresented: $hasNoForm) {
            Button("advert.privacy.open") { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } }
            Button("common.done", role: .cancel) {}
        } message: {
            Text("advert.privacy.none")
        }
    }
}
