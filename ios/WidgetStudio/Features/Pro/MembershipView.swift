import SwiftUI
import WidgetKitCore

/// Settings → Membership (ADR-048): what the user has, verified by the App Store, and everything they can do about it.
struct MembershipView: View {
    @Environment(ProStore.self) private var pro
    @Environment(DesignsModel.self) private var designs
    @State private var upgrade: UpgradeRequest?
    @State private var showsManage = false
    @State private var redeeming = false
    private var membership: Membership { pro.membership }

    var body: some View {
        List {
            Section { status.listRowBackground(ProTheme.card) }
            if let notice = pro.notice { Section { NoticeBanner(notice: notice).listRowInsets(EdgeInsets()).listRowBackground(Color.clear) } }
            if let subscription = membership.subscription { subscriptionSection(subscription) }
            if let lapsed = membership.lapsed, membership.subscription == nil {
                Section {
                    if let expires = lapsed.expires { LabeledContent("pro.member.ended") { date(expires) } }
                    if lapsed.isInBillingRetry { Text("pro.member.retry").font(.footnote).foregroundStyle(.orange) }
                    manage
                } header: { Text("pro.member.last") }
            }
            Section {
                if membership.isKnown, membership.lifetime == nil {
                    Button { upgrade = UpgradeRequest(.general) } label: {
                        Label(membership.isPro ? LocalizedStringKey("pro.member.change") : "pro.upgrade", systemImage: "sparkles")
                    }
                    .accessibilityIdentifier("ax.membership.upgrade")
                }
                Button { redeeming = true } label: { Label("pro.redeem", systemImage: "gift") }
                    .accessibilityIdentifier("ax.membership.redeem")
                Button { Task { await pro.restore() } } label: {
                    HStack {
                        Label("pro.restore", systemImage: "arrow.clockwise")
                        if pro.activity == .restoring { Spacer(); ProgressView() }
                    }
                }
                .accessibilityIdentifier("ax.membership.restore")
            } footer: {
                Text("pro.member.footer")
            }
            .disabled(pro.activity != nil)
            Section {
                Link("pro.terms", destination: AppInfo.termsURL)
                Link("settings.privacy", destination: AppInfo.privacyURL)
            }
        }
        .navigationTitle("pro.member.title")
        .paywall($upgrade)
        .manageSubscriptionsSheet(isPresented: $showsManage)
        .redeemGift(isPresented: $redeeming)
        .onAppear { pro.notice = nil }
        .task { await pro.refresh() }
        .refreshable { await pro.refresh() }
    }

    private var status: some View {
        HStack(spacing: 16) {
            LogoMark(onDark: true).frame(width: 56, height: 56).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Group {
                    if !membership.isKnown { Text("pro.member.checking") } else if let plan = membership.plan { Text(plan.title) } else { Text("pro.member.free") }
                }
                .font(.title2.weight(.bold))
                .foregroundStyle(.white)
                Group {
                    if membership.lifetime != nil {
                        Text("pro.member.lifetime.detail")
                    } else if membership.isPro {
                        Text("pro.member.pro.detail")
                    } else if membership.isKnown {
                        let access = pro.access(activeDesigns: designs.designs.count)
                        Text("pro.member.count \(designs.designs.count) \(FeatureAccess.freeDesigns)")
                        Text("pro.member.remaining \(access.remaining)")
                    }
                }
                .font(.subheadline)
                .foregroundStyle(ProTheme.secondary)
            }
            Spacer(minLength: 0)
            if membership.isPro { ProBadge() }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("ax.membership.status")
    }

    @ViewBuilder private func subscriptionSection(_ right: ProRight) -> some View {
        Section {
            LabeledContent("pro.member.plan") { Text(right.plan.title) }
            if let expires = right.expires {
                if right.isInGrace(.now), let until = right.graceUntil {
                    LabeledContent("pro.member.grace") { date(until) }
                } else {
                    LabeledContent(right.willRenew == true ? "pro.member.renews" : right.willRenew == false ? "pro.member.ends" : "pro.member.until") { date(expires) }
                }
            }
            if let next = right.renewsTo, right.willRenew == true, next != right.plan {
                LabeledContent("pro.member.next") { Text(next.title) }
            }
            manage
        } header: {
            Text(membership.lifetime == nil ? "pro.member.subscription" : "pro.member.also")
        } footer: {
            if membership.lifetime != nil { Text("pro.member.also.footer") } else if right.isInGrace(.now) { Text("pro.member.retry") }
        }
    }

    private var manage: some View {
        Button { showsManage = true } label: { Label("pro.manage", systemImage: "creditcard") }
            .accessibilityIdentifier("ax.membership.manage")
    }

    private func date(_ date: Date) -> some View { Text(date, format: .dateTime.day().month(.wide).year()) }
}
