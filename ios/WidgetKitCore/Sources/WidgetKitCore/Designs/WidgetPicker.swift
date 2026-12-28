import Foundation

/// What "My widget" offers in Edit Widget (developer mode, ADR-014, M6): every saved design that
/// fits the widget (templates the user customized and AI-made designs alike, newest first), then
/// every template that fits, searchable in both languages. Nothing is ever chosen automatically:
/// a widget without a choice asks the user to pick one.
public enum WidgetPicker {
    public struct Item: Equatable, Sendable {
        /// "design:<id>" or "template:<id>", the entity identifier Edit Widget stores.
        public let id: String
        public let name: LocalizedText
        public let category: SpecCategory?
        public let family: SpecFamily
        public let isDesign: Bool
    }

    /// What a stored choice points to.
    public enum Selection: Equatable, Sendable {
        /// No choice yet: show "pick a design in Edit Widget", never a design picked for the user.
        case none
        case design(SavedDesign)
        case template(WidgetSpec)
        /// The saved design was deleted after it was picked.
        case missingDesign
        case invalidTemplate(String)
    }

    public static func items(size: SpecFamily, store: SharedStore = SharedStore(),
                             templates: [WidgetSpec]? = nil) -> [Item] {
        let designs = store.designs(fitting: size).map {
            Item(id: "design:\($0.id)", name: .plain($0.name), category: $0.spec.category, family: $0.spec.layout(for: size).family, isDesign: true)
        }
        // Pro collections are listed only for members; a widget that already shows one keeps drawing it (`resolve`).
        let isPro = MembershipSnapshot.read(store.location)?.allowsPro() == true
        // ADR-053: with the dashboard's templates, without what it hides or pauses.
        let controls = RemoteControls.current()
        let more = (TemplateCatalog.proTemplates + RemoteLibrary.templates(location: store.location))
            .filter { $0.fits(in: size) && (isPro || controls.access($0.id) == .free) }
        let specs = templates ?? (TemplateLibrary.fitting(size) + more).filter(controls.offers)
        let library = specs.map {
            Item(id: "template:\($0.id)", name: $0.name, category: $0.category, family: $0.layout(for: size).family, isDesign: false)
        }
        return designs + library
    }

    /// A Home Screen intent cannot know the eventual size during entity lookup.
    public static func choices(for size: SpecFamily, store: SharedStore = SharedStore()) -> [Item] {
        items(size: size.isLockScreen ? size : .xlarge, store: store)
    }

    public static func canonical(_ id: String, in items: [Item]) -> String? {
        if items.contains(where: { $0.id == id }) { return id }
        let key = id.hasPrefix("design:") ? String(id.dropFirst(7)) : id
        if let uuid = UUID(uuidString: key) {
            return items.first { $0.isDesign && UUID(uuidString: String($0.id.dropFirst(7))) == uuid }?.id
        }
        return items.first { $0.id == "design:" + id || $0.id == "template:" + id }?.id
    }

    public static func compatible(_ spec: WidgetSpec, with size: SpecFamily) -> Bool {
        size.isLockScreen || spec.family.isLockScreen ? spec.family == size : true
    }

    /// Items whose name (either language) or category contains `query`; all items for an empty query.
    public static func search(_ query: String, in items: [Item]) -> [Item] {
        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !needle.isEmpty else { return items }
        return items.filter { item in
            (item.name.allValues + (item.category?.title.allValues ?? [])).contains { $0.lowercased().contains(needle) }
        }
    }

    public static func resolve(itemID: String?, store: SharedStore = SharedStore()) -> Selection {
        guard let itemID else { return .none }
        if !itemID.hasPrefix("template:") {
            let key = itemID.hasPrefix("design:") ? String(itemID.dropFirst(7)) : itemID
            let uuid = UUID(uuidString: key)
            if let design = store.designs().first(where: { $0.id == key || (uuid != nil && UUID(uuidString: $0.id) == uuid) }) {
                return .design(design)
            }
            if itemID.hasPrefix("design:") || uuid != nil { return .missingDesign }
        }
        let templateID = itemID.hasPrefix("template:") ? String(itemID.dropFirst("template:".count)) : itemID
        switch TemplateLibrary.load(id: templateID) {
        case .success(let spec): return .template(spec)
        case .failure(let issues): return .invalidTemplate(issues.description)
        }
    }
}
