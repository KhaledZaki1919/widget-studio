import Foundation

public enum TemplateAccess: String, Codable, Sendable { case free, pro }

/// The gallery's subjects, in display order. A template may be in several.
public enum GalleryTopic: String, Codable, Sendable, CaseIterable, Identifiable {
    case clock, calendar, weather, battery, music, health, productivity, photos, interactive, prayer, more

    public var id: String { rawValue }

    public var title: LocalizedText {
        switch self {
        case .clock: .localized(en: "Clock", ar: "الساعة")
        case .calendar: .localized(en: "Calendar", ar: "التقويم")
        case .weather: .localized(en: "Weather", ar: "الطقس")
        case .battery: .localized(en: "Battery", ar: "البطارية")
        case .music: .localized(en: "Music", ar: "الموسيقى")
        case .health: .localized(en: "Health", ar: "الصحة")
        case .productivity: .localized(en: "Productivity", ar: "الإنتاجية")
        case .photos: .localized(en: "Photos", ar: "الصور")
        case .interactive: .localized(en: "Interactive", ar: "تفاعلي")
        case .prayer: .localized(en: "Prayer", ar: "الصلاة")
        case .more: .localized(en: "More", ar: "المزيد")
        }
    }
}

/// Which template belongs to which collection and who may save it (ADR-048): bundled, typed and versioned
/// (`Resources/Collections/catalog.json`). It is the only source of access. A badge, id or plan inside a
/// received design is never read. Templates not listed in a Pro collection are Free, so everything that shipped
/// before stays Free.
public struct TemplateCollection: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let name: LocalizedText
    public let tagline: LocalizedText
    public let access: TemplateAccess
    public let templates: [String]
}

public struct TemplateCatalog: Codable, Sendable, Equatable {
    public let version: Int
    public let collections: [TemplateCollection]
    public let topics: [String: [GalleryTopic]]

    public static let current: TemplateCatalog = {
        guard let url = Bundle.module.url(forResource: "catalog", withExtension: "json", subdirectory: "Collections"),
              let data = try? Data(contentsOf: url), let catalog = try? JSONDecoder().decode(TemplateCatalog.self, from: data) else {
            return TemplateCatalog(version: 0, collections: [], topics: [:])
        }
        return catalog
    }()

    public func access(_ templateID: String) -> TemplateAccess {
        collections.contains { $0.access == .pro && $0.templates.contains(templateID) } ? .pro : .free
    }

    public func topics(_ templateID: String) -> [GalleryTopic] { topics[templateID] ?? [.more] }

    /// The templates of the Pro collections, in order.
    public static let proTemplates: [WidgetSpec] = current.collections.filter { $0.access == .pro }.flatMap(\.templates)
        .compactMap { TemplateLibrary.template(id: $0) }

    private static let protectedLayouts: Set<String> = Set(proTemplates.flatMap(\.allLayouts).map(fingerprint))

    private static func fingerprint(_ layout: WidgetSpec) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(layout.layers)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    /// Whether a design still is a Pro collection's drawing, by comparing it with the bundled originals (not by what
    /// the design claims about itself). Colors and texts of fields don't matter; a design whose layers were
    /// edited is the user's own work.
    public static func isProtected(_ design: SavedDesign) -> Bool {
        ([design.spec] + (design.parked ?? [:]).values).flatMap(\.allLayouts).contains { protectedLayouts.contains(fingerprint($0)) }
    }
}
