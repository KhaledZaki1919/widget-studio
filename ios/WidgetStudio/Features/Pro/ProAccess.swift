import SwiftUI
import WidgetKitCore

/// Why the paywall opened, and what to go on with once Pro is verified. `resume` runs at most once.
struct UpgradeRequest: Identifiable {
    let id = UUID()
    let reason: UpgradeReason
    /// Offers "Manage designs" as another way out of a full list.
    var canManage = false
    var resume: (@MainActor () -> Void)?

    init(_ reason: UpgradeReason, resume: (@MainActor () -> Void)? = nil) {
        self.reason = reason
        self.resume = resume
    }

    /// The upgrade a refused change asks for; nil when the error is something else.
    init?(_ error: Error, resume: (@MainActor () -> Void)? = nil) {
        guard let denied = error as? AccessDenied else { return nil }
        switch denied.decision {
        case .upgrade(let reason), .preview(let reason): self.init(reason, resume: resume)
        default: return nil
        }
    }
}

extension UpgradeReason {
    var text: LocalizedStringKey { LocalizedStringKey(key: "pro.reason.\(rawValue)") }
}

extension View {
    /// Shows the paywall for `request` and, after a verified upgrade, goes on with what the user was doing.
    func paywall(_ request: Binding<UpgradeRequest?>) -> some View { modifier(PaywallPresenter(request: request)) }
}

private struct PaywallPresenter: ViewModifier {
    @Environment(ProStore.self) private var pro
    @Binding var request: UpgradeRequest?
    @State private var pending: (@MainActor () -> Void)?

    func body(content: Content) -> some View {
        content.sheet(item: $request, onDismiss: {
            let resume = pending
            pending = nil
            if pro.membership.isPro { resume?() }
        }, content: { request in
            FeatureGate(feature: .purchases) {
                PaywallView(reason: request.reason)
                    .onAppear { pending = request.resume }
            }
        })
    }
}

/// The small red PRO mark, the same everywhere.
struct ProBadge: View {
    var body: some View {
        Text(verbatim: "PRO")
            .font(.caption2.weight(.heavy))
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(ProTheme.red))
            .environment(\.layoutDirection, .leftToRight)
            .accessibilityLabel(Text("pro.badge.label"))
    }
}

enum ProTheme {
    static let red = Color(red: 0.86, green: 0.13, blue: 0.10)
    static let black = Color(red: 0.03, green: 0.03, blue: 0.035)
    static let card = Color(red: 0.11, green: 0.11, blue: 0.12)
    /// 7:1 on the card.
    static let secondary = Color(red: 0.70, green: 0.70, blue: 0.73)
}
