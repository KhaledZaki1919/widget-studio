#if WS_DEVELOPER
import AppIntents
import SwiftUI
import WidgetKit
import WidgetKitCore

struct CircularPickWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "WidgetStudio.my.circular", intent: CircularPickIntent.self,
                               provider: PickProvider<CircularPickIntent>()) { PickWidgetView(entry: $0) }
            .configurationDisplayName("widget.lock.circular")
            .description("widget.lock.choose")
            .supportedFamilies([.accessoryCircular])
            .contentMarginsDisabled()
    }
}

struct CircularPickIntent: PickConfiguration {
    static var title: LocalizedStringResource = "widget.lock.circular"
    static let size = SpecFamily.circular
    @Parameter(title: "widget.pick.param") var item: CircularItemEntity?
    var itemID: String? { item?.id }
    var appearanceChoice: PickAppearance { .template }
}

struct CircularItemEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "widget.pick.entity"
    static var defaultQuery = CircularItemQuery()
    let id: String
    let name: String
    let detail: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)", subtitle: "\(detail)") }
}

struct CircularItemQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [CircularItemEntity] {
        PickCatalog.entities(for: identifiers, size: .circular, make: CircularItemEntity.init)
    }

    func suggestedEntities() async throws -> IntentItemCollection<CircularItemEntity> {
        PickCatalog.sections(size: .circular, make: CircularItemEntity.init)
    }

    func entities(matching string: String) async throws -> IntentItemCollection<CircularItemEntity> {
        PickCatalog.search(string, size: .circular, make: CircularItemEntity.init)
    }
}

struct RectangularPickWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "WidgetStudio.my.rectangular", intent: RectangularPickIntent.self,
                               provider: PickProvider<RectangularPickIntent>()) { PickWidgetView(entry: $0) }
            .configurationDisplayName("widget.lock.rectangular")
            .description("widget.lock.choose")
            .supportedFamilies([.accessoryRectangular])
            .contentMarginsDisabled()
    }
}

struct RectangularPickIntent: PickConfiguration {
    static var title: LocalizedStringResource = "widget.lock.rectangular"
    static let size = SpecFamily.rectangular
    @Parameter(title: "widget.pick.param") var item: RectangularItemEntity?
    var itemID: String? { item?.id }
    var appearanceChoice: PickAppearance { .template }
}

struct RectangularItemEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "widget.pick.entity"
    static var defaultQuery = RectangularItemQuery()
    let id: String
    let name: String
    let detail: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)", subtitle: "\(detail)") }
}

struct RectangularItemQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [RectangularItemEntity] {
        PickCatalog.entities(for: identifiers, size: .rectangular, make: RectangularItemEntity.init)
    }

    func suggestedEntities() async throws -> IntentItemCollection<RectangularItemEntity> {
        PickCatalog.sections(size: .rectangular, make: RectangularItemEntity.init)
    }

    func entities(matching string: String) async throws -> IntentItemCollection<RectangularItemEntity> {
        PickCatalog.search(string, size: .rectangular, make: RectangularItemEntity.init)
    }
}

struct InlinePickWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "WidgetStudio.my.inline", intent: InlinePickIntent.self,
                               provider: PickProvider<InlinePickIntent>()) { PickWidgetView(entry: $0) }
            .configurationDisplayName("widget.lock.inline")
            .description("widget.lock.choose")
            .supportedFamilies([.accessoryInline])
            .contentMarginsDisabled()
    }
}

struct InlinePickIntent: PickConfiguration {
    static var title: LocalizedStringResource = "widget.lock.inline"
    static let size = SpecFamily.inline
    @Parameter(title: "widget.pick.param") var item: InlineItemEntity?
    var itemID: String? { item?.id }
    var appearanceChoice: PickAppearance { .template }
}

struct InlineItemEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "widget.pick.entity"
    static var defaultQuery = InlineItemQuery()
    let id: String
    let name: String
    let detail: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)", subtitle: "\(detail)") }
}

struct InlineItemQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [InlineItemEntity] {
        PickCatalog.entities(for: identifiers, size: .inline, make: InlineItemEntity.init)
    }

    func suggestedEntities() async throws -> IntentItemCollection<InlineItemEntity> {
        PickCatalog.sections(size: .inline, make: InlineItemEntity.init)
    }

    func entities(matching string: String) async throws -> IntentItemCollection<InlineItemEntity> {
        PickCatalog.search(string, size: .inline, make: InlineItemEntity.init)
    }
}

#endif
