import SwiftUI
import WidgetKitCore

/// One template (brief §7.3): a live preview in every size it supports, light or dark, the
/// fields the editor will offer (M3), and how to add it to the home screen.
struct TemplateDetailView: View {
    let spec: WidgetSpec
    @State private var theme: SpecTheme
    /// A new design opened in the editor ("Customize", M3).
    @Environment(AppState.self) private var appState
    @State private var customizing: SavedDesign?
    @Environment(ProStore.self) private var pro
    @State private var upgrade: UpgradeRequest?
    @Environment(DesignsModel.self) private var designs
    private var isLocked: Bool { RemoteModel.shared.controls.access(spec.id) == .pro && !pro.membership.isPro && openUntil == nil }
    /// Opened for a while by a rewarded ad (ADR-054).
    private var openUntil: Date? { pro.membership.isPro ? nil : AdsModel.shared.openUntil(spec.id) }
    /// Offered only when the design could also be saved.
    private var offersReward: Bool { isLocked && AdsModel.shared.offersReward && designs.access.remaining > 0 }
    private let language = RenderContext.preferredLanguage

    init(spec: WidgetSpec) {
        self.spec = spec
        _theme = State(initialValue: spec.theme)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                PermissionNotices(spec: spec)
                // The Lock Screen has one look: iOS tints white content to suit the wallpaper (ADR-051).
                if !spec.family.isLockScreen {
                    Picker("detail.appearance", selection: $theme) {
                        Text("detail.light").tag(SpecTheme.light)
                        Text("detail.dark").tag(SpecTheme.dark)
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("ax.detail.theme")
                }

                // ADR-037: every size, each with its own layout.
                ForEach(sizes, id: \.self) { family in
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text(Self.sizeName(family))
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            if spec.hasLayout(for: family) || family.isLockScreen {
                                Text("detail.ownLayout")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        SpecPreview(spec: spec, language: language, family: family, theme: theme)
                            .frame(maxWidth: family.isLockScreen ? family.canvas.width : family == .small ? 170 : .infinity)
                            .frame(maxWidth: .infinity)
                            .id("\(family.rawValue).\(theme.rawValue)")
                            .accessibilityLabel(Text("detail.preview.label \(spec.name.resolved(language: language))"))
                            .accessibilityValue(Text(Self.sizeName(family)))
                            .accessibilityIdentifier("ax.detail.preview.\(family.rawValue)")
                    }
                    .padding(16)
                    .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color(uiColor: .secondarySystemGroupedBackground)))
                }

                if !spec.fields.isEmpty {
                    infoCard(title: "detail.fields", symbol: "slider.horizontal.3") {
                        Text(verbatim: spec.fields.map { $0.label.resolved(language: language) }.joined(separator: " · "))
                        Text("detail.fields.footer")
                    }
                }
                infoCard(title: "detail.howTo.title", symbol: "plus.square.on.square") {
                    Text("detail.howTo.body")
                }
                Text("detail.sampleData")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                if DataRequirements.groups(for: spec).contains(.weather) { WeatherCredit() }
            }
            .padding(16)
            .padding(.bottom, 70)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 4) {
                Button {
                    Task {
                        await pro.ready()
                        if isLocked { upgrade = UpgradeRequest(.premiumDesign, resume: customize) } else { customize() }
                    }
                } label: {
                    Label(isLocked ? "pro.unlock" : "detail.customize", systemImage: isLocked ? "lock.open" : "slider.horizontal.3")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .accessibilityIdentifier("ax.detail.customize")
                if offersReward {
                    RewardOffer(spec: spec)
                } else if let openUntil {
                    Text("advert.reward.open \(openUntil.formatted(date: .abbreviated, time: .shortened))")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("ax.ads.open")
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.bar)
        }
        .onAppear { AdsModel.shared.openedTemplate() }
        .navigationTitle(Text(verbatim: spec.name.resolved(language: language)))
        .navigationBarTitleDisplayMode(.inline)
        .paywall($upgrade)
        .sheet(item: $customizing) { design in
            EditorView(design: design, isNew: true)
        }
    }

    private func customize() {
        AdsModel.shared.startedDesign()
        let selected = appState.creationFamily ?? spec.family
        customizing = SavedDesign.new(from: spec.promoting(selected), language: language)
    }

    /// Lock Screen templates have one size; home templates every size they fill.
    private var sizes: [SpecFamily] {
        spec.family.isLockScreen ? [spec.family] : spec.layoutFamilies
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: spec.category.map(LibraryView.symbol) ?? "square.grid.2x2")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.accentColor))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: spec.name.resolved(language: language))
                    .font(.title2.weight(.bold))
                if let category = spec.category {
                    Text(verbatim: category.title.resolved(language: language))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            if RemoteModel.shared.controls.access(spec.id) == .pro { ProBadge() }
            SizeBadges(families: sizes)
        }
    }

    private func infoCard<Content: View>(title: LocalizedStringKey, symbol: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: symbol)
                .font(.subheadline.weight(.semibold))
            VStack(alignment: .leading, spacing: 6) { content() }
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color(uiColor: .secondarySystemGroupedBackground)))
    }

    static func sizeName(_ family: SpecFamily) -> LocalizedStringKey {
        switch family {
        case .small: "detail.size.small"
        case .medium: "detail.size.medium"
        case .large: "detail.size.large"
        case .xlarge: "detail.size.xlarge"
        case .circular: "detail.size.circular"
        case .rectangular: "detail.size.rectangular"
        case .inline: "detail.size.inline"
        }
    }
}
