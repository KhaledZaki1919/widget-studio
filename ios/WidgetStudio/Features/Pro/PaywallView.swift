import StoreKit
import SwiftUI
import WidgetKitCore

/// Widget Studio PRO (ADR-048): what it gives, the three plans at the App Store's own prices, and the way back to
/// Free always in view. It opens only when the user asks for something Pro or taps Upgrade.
struct PaywallView: View {
    @Environment(ProStore.self) private var pro
    @Environment(\.dismiss) private var dismiss
    @Environment(\.purchase) private var purchase
    @Environment(\.dynamicTypeSize) private var typeSize
    var reason: UpgradeReason = .general
    @State private var selected: ProPlan = .yearly
    @State private var choseByHand = false
    @State private var confirmingLifetime = false
    @State private var showsManage = false
    @State private var redeeming = false
    private let language = RenderContext.preferredLanguage

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 22) {
                    header
                    showcase
                    benefits
                    plans
                    if let notice = pro.notice { NoticeBanner(notice: notice) }
                    legal
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 24)
            }
            .background(ProTheme.black.ignoresSafeArea())
            .safeAreaInset(edge: .bottom, spacing: 0) { actions }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark").fontWeight(.semibold) }
                        .tint(.white)
                        .accessibilityLabel(Text("pro.close"))
                        .accessibilityIdentifier("ax.pro.close")
                }
            }
            .toolbarBackground(ProTheme.black, for: .navigationBar)
        }
        .environment(\.colorScheme, .dark)
        .preferredColorScheme(.dark)
        .task {
            pro.notice = nil
            await pro.refresh()
        }
        .onChange(of: Set(pro.products.keys), initial: true) { _, _ in chooseDefault() }
        .onChange(of: pro.notice) { _, notice in
            // Verified: show the result for a moment, then go on with what the user was doing.
            guard notice?.isSuccess == true, pro.membership.isPro else { return }
            Task {
                try? await Task.sleep(for: .seconds(1.6))
                dismiss()
            }
        }
        .manageSubscriptionsSheet(isPresented: $showsManage)
        .redeemGift(isPresented: $redeeming)
        .alert("pro.lifetime.warning.title", isPresented: $confirmingLifetime) {
            Button("pro.manage") { showsManage = true }
            Button("pro.lifetime.warning.continue") { buy(confirmed: true) }
            Button("common.cancel", role: .cancel) {}
        } message: {
            Text("pro.lifetime.warning.body")
        }
    }

    private func chooseDefault() {
        guard !choseByHand || pro.products[selected] == nil else { return }
        let order: [ProPlan] = [.yearly, .monthly, .lifetime]
        selected = order.first { pro.products[$0] != nil && !pro.isCurrent($0) } ?? order.first { pro.products[$0] != nil } ?? .yearly
    }

    private func buy(confirmed: Bool = false) {
        Task {
            if await pro.purchase(selected, confirmed: confirmed, using: { try await purchase($0) }) == .needsConfirmation { confirmingLifetime = true }
        }
    }

    // MARK: Top

    private var header: some View {
        VStack(spacing: 10) {
            LogoMark(onDark: true)
                .frame(width: 76, height: 76)
                .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(ProTheme.card))
                .accessibilityHidden(true)
            HStack(spacing: 8) {
                Text(verbatim: "Widget Studio").font(.title.weight(.bold)).foregroundStyle(.white)
                Text(verbatim: "PRO").font(.title.weight(.heavy)).foregroundStyle(ProTheme.red)
            }
            .environment(\.layoutDirection, .leftToRight)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Text("pro.tagline").font(.title3.weight(.medium)).foregroundStyle(.white)
            if reason != .general {
                Text(reason.text)
                    .font(.subheadline)
                    .foregroundStyle(ProTheme.secondary)
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("ax.pro.reason")
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 4)
    }

    /// Real designs of the Pro collections, drawn by the widget renderer with sample data.
    private var showcase: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(TemplateCatalog.proTemplates.filter { !$0.family.isLockScreen }, id: \.id) { spec in
                    let family: SpecFamily = spec.family == .medium ? .medium : .small
                    SpecPreview(spec: spec, language: language, family: family, sample: true)
                        .frame(width: family == .medium ? 257 : 120, height: 120)
                }
            }
            .padding(.vertical, 4)
        }
        .scrollClipDisabled()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("pro.showcase.label"))
    }

    private var benefits: some View {
        VStack(alignment: .leading, spacing: 12) {
            benefit("infinity", "pro.benefit.unlimited")
            benefit("square.stack.3d.up.fill", "pro.benefit.collections")
            benefit("paintpalette.fill", "pro.benefit.editor")
            benefit("textformat", "pro.benefit.typography")
            benefit("tray.and.arrow.down.fill", "pro.benefit.bulk")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(ProTheme.card))
    }

    private func benefit(_ symbol: String, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: symbol).foregroundStyle(ProTheme.red).frame(width: 24).accessibilityHidden(true)
            Text(text).font(.subheadline.weight(.medium)).foregroundStyle(.white)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Plans

    @ViewBuilder private var plans: some View {
        switch pro.catalog {
        case .loading:
            VStack(spacing: 10) {
                ProgressView().tint(.white)
                Text("pro.catalog.loading").font(.footnote).foregroundStyle(ProTheme.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 120)
            .accessibilityIdentifier("ax.pro.loading")
        case .offline, .unavailable:
            VStack(spacing: 12) {
                Text(pro.catalog == .offline ? "pro.catalog.offline" : "pro.catalog.unavailable")
                    .font(.subheadline)
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                Button("pro.catalog.retry") { Task { await pro.loadProducts() } }
                    .buttonStyle(.bordered)
                    .tint(.white)
                    .accessibilityIdentifier("ax.pro.retry")
            }
            .padding(16)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(ProTheme.card))
        case .ready:
            VStack(spacing: 10) {
                ForEach([ProPlan.monthly, .yearly, .lifetime]) { plan in
                    PlanCard(plan: plan, product: pro.products[plan], isSelected: selected == plan, isCurrent: pro.isCurrent(plan),
                             savings: plan == .yearly ? pro.yearlySavings : nil) {
                        selected = plan
                        choseByHand = true
                    }
                }
            }
            .disabled(pro.activity != nil)
        }
    }

    // MARK: Bottom

    private var canBuy: Bool { pro.products[selected] != nil && pro.activity == nil && !pro.isCurrent(selected) && pro.notice?.isSuccess != true }

    private var actions: some View {
        VStack(spacing: 8) {
            if let product = pro.products[selected] {
                Text(PlanCard.terms(selected, product: product))
                    .font(.caption)
                    .foregroundStyle(ProTheme.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("ax.pro.terms")
            }
            Button { buy() } label: {
                ZStack {
                    if case .buying = pro.activity { ProgressView().tint(.white) } else {
                        Text(pro.isCurrent(selected) && pro.membership.isPro ? LocalizedStringKey("pro.current") : "pro.upgrade")
                    }
                }
                .font(.headline)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(ProTheme.red.opacity(canBuy || pro.activity != nil ? 1 : 0.4)))
            }
            .buttonStyle(PressableStyle())
            .disabled(!canBuy)
            .accessibilityIdentifier("ax.pro.buy")
            Button { dismiss() } label: {
                Text(pro.membership.isPro ? LocalizedStringKey("common.done") : "pro.continueFree")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .accessibilityIdentifier("ax.pro.continueFree")
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .background(ProTheme.black.shadow(.drop(color: .black, radius: 12, y: -4)))
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }

    private var legal: some View {
        VStack(spacing: 6) {
            Button { Task { await pro.restore() } } label: {
                HStack(spacing: 8) {
                    if pro.activity == .restoring { ProgressView().tint(.white) }
                    Text("pro.restore")
                }
                .frame(maxWidth: .infinity, minHeight: 44)
            }
            .disabled(pro.activity != nil)
            .accessibilityIdentifier("ax.pro.restore")
            Button { redeeming = true } label: { Text("pro.redeem").frame(maxWidth: .infinity, minHeight: 44) }
                .disabled(pro.activity != nil)
                .accessibilityIdentifier("ax.pro.redeem")
            if pro.membership.subscription != nil {
                Button { showsManage = true } label: { Text("pro.manage").frame(maxWidth: .infinity, minHeight: 44) }
                    .accessibilityIdentifier("ax.pro.manage")
            }
            let links = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 20))
            links {
                Link("pro.terms", destination: AppInfo.termsURL).frame(minHeight: 44)
                Link("settings.privacy", destination: AppInfo.privacyURL).frame(minHeight: 44)
            }
            .font(.footnote)
            .foregroundStyle(ProTheme.secondary)
        }
        .font(.subheadline.weight(.medium))
        .foregroundStyle(.white)
    }
}

/// One plan: name, the full price as the App Store writes it, how it is billed.
private struct PlanCard: View {
    let plan: ProPlan
    let product: Product?
    let isSelected: Bool
    let isCurrent: Bool
    let savings: Int?
    let select: () -> Void

    var body: some View {
        Button(action: select) {
            HStack(alignment: .center, spacing: 14) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .foregroundStyle(isSelected ? ProTheme.red : ProTheme.secondary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) { title }
                        VStack(alignment: .leading, spacing: 3) { title }
                    }
                    Text(detail).font(.caption).foregroundStyle(ProTheme.secondary).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 4)
                if let product {
                    // Prices keep their own direction inside Arabic text.
                    Text(verbatim: "\u{2068}\(product.displayPrice)\u{2069}")
                        .font(.headline.monospacedDigit())
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.trailing)
                }
            }
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(ProTheme.card))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(isSelected ? ProTheme.red : .white.opacity(0.08), lineWidth: isSelected ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .disabled(product == nil)
        .opacity(product == nil ? 0.55 : 1)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("ax.pro.plan.\(plan.rawValue)")
    }

    @ViewBuilder private var title: some View {
        Text(plan.title).font(.headline).foregroundStyle(.white)
        if isCurrent {
            badge(Text("pro.current"), filled: false)
        } else if let savings {
            badge(Text("pro.bestValue"), filled: true)
            badge(Text("pro.save \(savings)"), filled: false)
        }
    }

    private func badge(_ text: Text, filled: Bool) -> some View {
        text.font(.caption2.weight(.bold))
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .foregroundStyle(.white)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Capsule().fill(filled ? ProTheme.red : .white.opacity(0.16)))
    }

    private var detail: LocalizedStringKey {
        guard let product else { return "pro.plan.unavailable" }
        switch plan {
        case .monthly: return "pro.plan.monthly.detail"
        case .yearly: return "pro.plan.yearly.detail \(ProRights.monthlyEquivalent(product))"
        case .lifetime: return "pro.plan.lifetime.detail"
        }
    }

    /// What Apple requires next to the button: price, period, renewal and how to cancel.
    static func terms(_ plan: ProPlan, product: Product) -> LocalizedStringKey {
        switch plan {
        case .monthly: "pro.terms.monthly \(product.displayPrice)"
        case .yearly: "pro.terms.yearly \(product.displayPrice)"
        case .lifetime: "pro.terms.lifetime \(product.displayPrice)"
        }
    }
}

extension ProPlan {
    var title: LocalizedStringKey { LocalizedStringKey(key: "pro.plan.\(rawValue)") }
}

/// The result of a purchase, a restore or a code, in plain words.
struct NoticeBanner: View {
    @Environment(ProStore.self) private var pro
    let notice: ProStore.Notice

    /// Until when, and what follows: only as the App Store verified it.
    @ViewBuilder private var period: some View {
        if notice.isSuccess, pro.membership.lifetime == nil, let right = pro.membership.subscription, let expires = right.expires {
            VStack(alignment: .leading, spacing: 2) {
                Text("pro.notice.until \(expires.formatted(.dateTime.day().month(.wide).year()))")
                if let renews = right.willRenew { Text(renews ? "pro.notice.renews" : "pro.notice.stops") }
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 4) {
                Text(text).font(.subheadline.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                period
            }
        } icon: {
            Image(systemName: notice.isSuccess ? "checkmark.seal.fill" : notice == .pending ? "hourglass" : "info.circle.fill")
                .foregroundStyle(notice.isSuccess ? Color.green : .orange)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.10)))
        .accessibilityIdentifier("ax.pro.notice")
        .onAppear { AccessibilityNotification.Announcement(String(localized: resource)).post() }
    }

    private var text: LocalizedStringKey { LocalizedStringKey(key) }
    private var resource: String.LocalizationValue { String.LocalizationValue(key) }

    private var key: String {
        switch notice {
        case .unlocked(.lifetime), .gift(.lifetime): "pro.notice.lifetime"
        case .unlocked: "pro.notice.unlocked"
        case .gift: "pro.notice.gift"
        case .pending: "pro.notice.pending"
        case .restored: "pro.notice.restored"
        case .nothingToRestore: "pro.notice.nothing"
        case .restoreFailed: "pro.notice.restoreFailed"
        case .purchaseFailed: "pro.notice.purchaseFailed"
        case .offline: "pro.notice.offline"
        case .notAllowed: "pro.notice.notAllowed"
        case .unverified: "pro.notice.unverified"
        case .redeemUnconfirmed: "pro.notice.redeemUnconfirmed"
        case .redeemFailed: "pro.notice.redeemFailed"
        }
    }
}

extension View {
    /// Apple's own redemption sheet. The app never sees or asks for the code.
    func redeemGift(isPresented: Binding<Bool>) -> some View { modifier(RedeemGift(isPresented: isPresented)) }
}

private struct RedeemGift: ViewModifier {
    @Environment(ProStore.self) private var pro
    @Binding var isPresented: Bool

    func body(content: Content) -> some View {
        content
            .onChange(of: isPresented) { _, shown in if shown { pro.beginRedeeming() } }
            .offerCodeRedemption(isPresented: $isPresented) { result in Task { await pro.finishRedeeming(result) } }
    }
}
