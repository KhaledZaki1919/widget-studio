import SwiftUI
import WidgetKitCore

/// The gallery (2026-12 redesign, native iOS): search, a create banner, category chips, and per
/// category a row of live previews that scrolls sideways (App Store style). A chip or a search shows
/// a grid instead. Each card says which sizes the template comes in (ADR-037). Tap → `TemplateDetailView`.
struct LibraryView: View {
    /// Long-pressing the version opens Diagnostics (brief §7.7).
    var onLongPressVersion: () -> Void = {}
    @Environment(AppState.self) private var appState
    /// "See all" of a category row, or a subject chip.
    @State private var category: SpecCategory?
    @State private var topic: GalleryTopic?
    @State private var plan: PlanFilter = .all
    @State private var upgrade: UpgradeRequest?
    @Environment(ProStore.self) private var pro
    enum PlanFilter: String, CaseIterable, Identifiable {
        case all, free, pro
        var id: String { rawValue }
        var title: LocalizedStringKey { self == .all ? "library.all" : LocalizedStringKey(key: "library.plan.\(rawValue)") }
    }
    @State private var query = ""
    private let catalog = TemplateLibrary.all() + TemplateCatalog.proTemplates
    private var controls: RemoteControls { RemoteModel.shared.controls }
    private var templates: [WidgetSpec] {
        (catalog + RemoteModel.shared.templates).filter { spec in
            guard controls.offers(spec) else { return false }
            if let family = appState.creationFamily, !spec.fits(in: family) { return false }
            return plan == .all || isPro(spec) == (plan == .pro)
        }
    }
    private func isPro(_ spec: WidgetSpec) -> Bool { controls.access(spec.id) == .pro }
    /// In a Pro collection's row, whether or not it is open to everyone now.
    private func isCollected(_ spec: WidgetSpec) -> Bool { TemplateCatalog.current.access(spec.id) == .pro }
    private let language = RenderContext.preferredLanguage

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                RemoteNotices()
                if query.isEmpty { createCard }
                DestinationPicker(family: Binding(get: { appState.creationFamily }, set: { appState.creationFamily = $0 }))
                    .padding(.horizontal, 16)
                    .onChange(of: appState.creationFamily) { _, _ in (category, topic) = (nil, nil) }
                Picker("library.plan", selection: $plan) {
                    ForEach(PlanFilter.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .accessibilityIdentifier("ax.library.plan")
                chips
                if !query.isEmpty {
                    grid(searchResults)
                    if searchResults.isEmpty {
                        ContentUnavailableView.search(text: query)
                    }
                } else if category != nil || topic != nil {
                    grid(filtered)
                    if filtered.isEmpty { ContentUnavailableView("library.none", systemImage: "square.grid.2x2") }
                } else {
                    picks("control.featured", controls.configuration.templates.featured, id: "featured")
                    picks("control.recommended", controls.configuration.templates.recommended, id: "recommended")
                    let rows = visibleCategories
                    let slots = homeSlots(rows)
                    if let first = rows.first { row(first).modifier(GalleryAdSlot(slot: slots[0])) }
                    if plan != .free { proSection.modifier(GalleryAdSlot(slot: slots[1])) }
                    ForEach(Array(rows.dropFirst().enumerated()), id: \.element) { index, item in
                        row(item).modifier(GalleryAdSlot(slot: slots[index + 2]))
                    }
                }
                Text(verbatim: "Widget Studio \(AppInfo.versionText)")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 8)
                    .contentShape(Rectangle())
                    .onLongPressGesture(perform: onLongPressVersion)
                    .accessibilityIdentifier("ax.home.version")
            }
            .padding(.vertical, 12)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .automatic), prompt: Text("library.search"))
        .accessibilityIdentifier("ax.library.list")
        .paywall($upgrade)
        // Also when a template is closed: a natural pause (ADR-054).
        .onAppear { AdsModel.shared.returnedToGallery() }
    }

    // MARK: Ads (ADR-054)

    /// Which ad, if any, comes after each group of templates. Always empty for Pro and while ads are off.
    private func slots(_ groups: [Int]) -> [Int: Int] {
        guard let ads = AdsModel.shared.settings, ads.native else { return [:] }
        let breaks = AdPlacement.breaks(groups: groups, interval: ads.nativeInterval, limit: ads.nativeMaxPerSession)
        return Dictionary(uniqueKeysWithValues: breaks.enumerated().map { ($0.element, $0.offset) })
    }

    /// The home rows as groups: the first category, the Pro collections, the other categories.
    private func homeSlots(_ rows: [SpecCategory]) -> [Int: Int] {
        func count(_ category: SpecCategory) -> Int { templates.filter { $0.category == category && !isCollected($0) }.count }
        let pro = plan == .free ? 0 : templates.filter(isCollected).count
        return slots([rows.first.map(count) ?? 0, pro] + rows.dropFirst().map(count))
    }

    private var filtered: [WidgetSpec] {
        templates.filter { spec in
            if let topic { return controls.topics(spec.id).contains(topic) }
            return spec.category == category
        }
    }

    /// The owner's picks, in their order (ADR-053).
    @ViewBuilder private func picks(_ title: LocalizedStringKey, _ ids: [String], id: String) -> some View {
        let items = ids.compactMap { id in templates.first { $0.id == id } }
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text(title).font(.title3.weight(.bold)).padding(.horizontal, 16)
                cards(items)
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("ax.library.\(id)")
        }
    }

    // MARK: Pro collections (ADR-048)

    private var proSection: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 8) {
                Text("library.pro.title").font(.title3.weight(.bold))
                ProBadge()
                Spacer()
                if pro.membership.isKnown, !pro.membership.isPro {
                    Button("pro.upgrade") { upgrade = UpgradeRequest(.general) }
                        .font(.subheadline.weight(.medium))
                        .accessibilityIdentifier("ax.library.upgrade")
                }
            }
            .padding(.horizontal, 16)
            ForEach(TemplateCatalog.current.collections) { collection in
                let items = templates.filter { collection.templates.contains($0.id) }
                if !items.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: collection.name.resolved(language: language)).font(.headline)
                            Text(verbatim: collection.tagline.resolved(language: language)).font(.subheadline).foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 16)
                        cards(items)
                    }
                }
            }
        }
        .accessibilityIdentifier("ax.library.pro")
    }

    private var searchResults: [WidgetSpec] {
        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
        return templates.filter { spec in
            (spec.name.allValues + (spec.category?.title.allValues ?? [])).contains { $0.lowercased().contains(needle) }
        }
    }

    // MARK: Create banner

    /// Create from image (M5): an image becomes a widget with the user's own AI key.
    private var createCard: some View {
        Button {
            appState.isCreatingFromImage = true
        } label: {
            HStack(spacing: 16) {
                Image(systemName: "wand.and.stars")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 52, height: 52)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.white.opacity(0.18)))
                VStack(alignment: .leading, spacing: 4) {
                    Text("create.button").font(.headline).foregroundStyle(.white)
                    Text("create.button.subtitle").font(.subheadline).foregroundStyle(.white.opacity(0.85))
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.forward")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(.white.opacity(0.8))
            }
            .padding(18)
            .background(
                LinearGradient(colors: [Color(red: 0.89, green: 0.14, blue: 0.10), Color(red: 0.55, green: 0.10, blue: 0.35)],
                               startPoint: .topLeading, endPoint: .bottomTrailing),
                in: RoundedRectangle(cornerRadius: 22, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .padding(.horizontal, 16)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("ax.library.create")
    }

    // MARK: Categories

    private var visibleCategories: [SpecCategory] {
        SpecCategory.allCases.filter { item in templates.contains { $0.category == item && !isCollected($0) } }
    }

    private var visibleTopics: [GalleryTopic] {
        let used = Set(templates.flatMap { controls.topics($0.id) })
        return GalleryTopic.allCases.filter { used.contains($0) || topic == $0 }
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(title: Text("library.all"), symbol: "square.grid.2x2", selected: category == nil && topic == nil, id: "all") { (category, topic) = (nil, nil) }
                ForEach(visibleTopics) { item in
                    chip(title: Text(verbatim: item.title.resolved(language: language)), symbol: Self.symbol(item),
                         selected: topic == item, id: item.rawValue) { (category, topic) = (nil, item) }
                }
            }
            .padding(.horizontal, 16)
        }
        .accessibilityIdentifier("ax.library.chips")
    }

    private func chip(title: Text, symbol: String, selected: Bool, id: String, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(.snappy) { action() }
        } label: {
            Label { title } icon: { Image(systemName: symbol) }
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .foregroundStyle(selected ? Color.white : .primary)
                .background(Capsule().fill(selected ? Color.accentColor : Color(uiColor: .secondarySystemGroupedBackground)))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("ax.library.chip.\(id)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// A category as a titled row of cards that scrolls sideways, with "See all".
    private func row(_ category: SpecCategory) -> some View {
        let items = templates.filter { $0.category == category && !isCollected($0) }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Label {
                    Text(verbatim: category.title.resolved(language: language))
                } icon: {
                    Image(systemName: Self.symbol(category)).foregroundStyle(Color.accentColor)
                }
                .font(.title3.weight(.bold))
                Spacer()
                Button("library.seeAll") { withAnimation(.snappy) { self.category = category } }
                    .font(.subheadline.weight(.medium))
                    .accessibilityIdentifier("ax.library.seeAll.\(category.rawValue)")
            }
            .padding(.horizontal, 16)
            cards(items)
        }
    }

    private func cards(_ items: [WidgetSpec]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 14) {
                ForEach(items, id: \.id) { card($0, width: $0.family == .small || $0.family.isLockScreen ? 150 : 300) }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 6)
        }
    }

    /// Small templates that follow each other without an ad between them.
    private struct GridPart: Identifiable {
        let id: Int
        let items: [WidgetSpec]
        let slot: Int?
    }

    /// Small templates two per row, wider ones across. An ad, when there is one, takes a whole row.
    private func grid(_ items: [WidgetSpec]) -> some View {
        let small = items.filter { $0.family == .small || $0.family.isLockScreen }
        let wide = items.filter { !($0.family == .small || $0.family.isLockScreen) }
        let pairs = (small.count + 1) / 2
        // No ads among search results: they change with every letter.
        let places = query.isEmpty ? slots((0..<pairs).map { min(2, small.count - $0 * 2) } + wide.map { _ in 1 }) : [:]
        var parts: [GridPart] = []
        var start = 0
        for pair in 0..<pairs where places[pair] != nil || pair == pairs - 1 {
            let end = min(small.count, (pair + 1) * 2)
            parts.append(GridPart(id: start, items: Array(small[start..<end]), slot: places[pair]))
            start = end
        }
        return VStack(alignment: .leading, spacing: 16) {
            ForEach(parts) { part in
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 18) {
                    ForEach(part.items, id: \.id) { card($0, width: nil) }
                }
                .modifier(GalleryAdSlot(slot: part.slot, spacing: 16, inset: 0))
            }
            ForEach(Array(wide.enumerated()), id: \.element.id) { index, spec in
                card(spec, width: nil).modifier(GalleryAdSlot(slot: places[pairs + index], spacing: 16, inset: 0))
            }
        }
        .padding(.horizontal, 16)
    }

    private func card(_ spec: WidgetSpec, width: CGFloat?) -> some View {
        NavigationLink {
            TemplateDetailView(spec: spec)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                SpecPreview(spec: spec, language: language)
                HStack(spacing: 6) {
                    Text(verbatim: spec.name.resolved(language: language))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if isPro(spec) { ProBadge() }
                    SizeBadges(families: spec.family.isLockScreen ? [spec.family] : spec.layoutFamilies)
                }
            }
            .frame(width: width)
            // The preview ignores touches (its buttons must not fire here), so the card needs its own hit area.
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        // One VoiceOver element per template: its name once, its sizes, and what a tap does.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: spec.name.resolved(language: language)))
        .accessibilityValue(isPro(spec) ? Text(TemplateDetailView.sizeName(spec.family)) + Text(verbatim: ", PRO") : Text(TemplateDetailView.sizeName(spec.family)))
        .accessibilityHint(Text("library.template.hint"))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("ax.library.template.\(spec.id)")
    }

    static func symbol(_ topic: GalleryTopic) -> String {
        switch topic {
        case .clock: "clock"
        case .calendar: "calendar"
        case .weather: "cloud.sun"
        case .battery: "battery.75percent"
        case .music: "music.note"
        case .health: "heart"
        case .productivity: "checklist"
        case .photos: "photo"
        case .interactive: "hand.tap"
        case .prayer: "moon.stars"
        case .more: "ellipsis"
        }
    }

    static func symbol(_ category: SpecCategory) -> String {
        switch category {
        case .time: "clock"
        case .weather: "cloud.sun"
        case .health: "heart"
        case .prayer: "moon.stars"
        case .countdown: "hourglass"
        case .photo: "photo"
        case .tiles: "square.grid.2x2"
        case .counters: "plus.forwardslash.minus"
        case .tasks: "checklist"
        case .data: "link"
        case .lock: "lock"
        }
    }
}

/// "S M L": the sizes a template has its own layout for (ADR-037).
struct SizeBadges: View {
    let families: [SpecFamily]

    var body: some View {
        HStack(spacing: 3) {
            ForEach(families, id: \.self) { family in
                Text(verbatim: Self.letter(family))
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 16, minHeight: 16)
                    .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color(uiColor: .tertiarySystemFill)))
            }
        }
        .accessibilityHidden(true)
    }

    static func letter(_ family: SpecFamily) -> String {
        switch family {
        case .small: "S"
        case .medium: "M"
        case .large: "L"
        case .xlarge: "XL"
        case .circular, .rectangular, .inline: "🔒"
        }
    }
}

/// Cards shrink a little while pressed, like the App Store.
struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.snappy(duration: 0.18), value: configuration.isPressed)
    }
}
