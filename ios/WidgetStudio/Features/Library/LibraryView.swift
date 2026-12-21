import SwiftUI
import WidgetKitCore

/// The gallery (2026-12 redesign, native iOS): search, a create banner, category chips, and per
/// category a row of live previews that scrolls sideways (App Store style). A chip or a search shows
/// a grid instead. Each card says which sizes the template comes in (ADR-037). Tap → `TemplateDetailView`.
struct LibraryView: View {
    /// Long-pressing the version opens Diagnostics (brief §7.7).
    var onLongPressVersion: () -> Void = {}
    @Environment(AppState.self) private var appState
    @State private var category: SpecCategory?
    @State private var query = ""
    private let catalog = TemplateLibrary.all()
    private var templates: [WidgetSpec] {
        guard let family = appState.creationFamily else { return catalog }
        return catalog.filter { $0.fits(in: family) }
    }
    private let language = RenderContext.preferredLanguage

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if query.isEmpty { createCard }
                DestinationPicker(family: Binding(get: { appState.creationFamily }, set: { appState.creationFamily = $0 }))
                    .padding(.horizontal, 16)
                    .onChange(of: appState.creationFamily) { _, _ in category = nil }
                chips
                if !query.isEmpty {
                    grid(searchResults)
                    if searchResults.isEmpty {
                        ContentUnavailableView.search(text: query)
                    }
                } else if let category {
                    grid(templates.filter { $0.category == category })
                } else {
                    ForEach(visibleCategories, id: \.self) { category in
                        row(category)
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
        SpecCategory.allCases.filter { item in templates.contains { $0.category == item } }
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(title: Text("library.all"), symbol: "square.grid.2x2", selected: category == nil, id: "all") { category = nil }
                ForEach(visibleCategories, id: \.self) { item in
                    chip(title: Text(verbatim: item.title.resolved(language: language)), symbol: Self.symbol(item),
                         selected: category == item, id: item.rawValue) { category = item }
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
        let items = templates.filter { $0.category == category }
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
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(items, id: \.id) { card($0, width: $0.family == .small || $0.family.isLockScreen ? 150 : 300) }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 6)
            }
        }
    }

    /// Small templates two per row, wider ones across.
    private func grid(_ items: [WidgetSpec]) -> some View {
        let small = items.filter { $0.family == .small || $0.family.isLockScreen }
        let wide = items.filter { !($0.family == .small || $0.family.isLockScreen) }
        return VStack(alignment: .leading, spacing: 16) {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 18) {
                ForEach(small, id: \.id) { card($0, width: nil) }
            }
            ForEach(wide, id: \.id) { card($0, width: nil) }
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
        .accessibilityValue(Text(TemplateDetailView.sizeName(spec.family)))
        .accessibilityHint(Text("library.template.hint"))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("ax.library.template.\(spec.id)")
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
