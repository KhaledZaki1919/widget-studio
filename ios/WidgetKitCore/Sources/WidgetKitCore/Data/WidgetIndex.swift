import Foundation

/// What each placed widget kind shows (ADR-068): data source → design → widget kind. The extension writes it with every
/// timeline, so a change reloads the widgets that read it without asking iOS for the list of widgets or reading any design.
public enum WidgetIndex {
    public struct Shown: Codable, Sendable, Equatable {
        /// `design:<id>` or `template:<id>`.
        public var item: String
        /// Whose variables it shows.
        public var scope: String
        /// `Bindings.Group` names.
        public var sources: [String]
        public var seen: Date
    }

    public static let cacheName = "widget-index"
    /// A widget that is still there builds a timeline far more often than this.
    static let lifetime: TimeInterval = 2 * 86400
    /// Written again after this long, or when something changed.
    static let renewal: TimeInterval = 3600

    public static func load(_ cache: DataCache = DataCache()) -> [String: [Shown]] { cache.read([String: [Shown]].self, cacheName) ?? [:] }

    public static func record(kind: String, item: String, scope: String, sources: Set<Bindings.Group>, cache: DataCache = DataCache(), now: Date = .now) {
        let names = sources.map(\.rawValue).sorted()
        func isCurrent(_ shown: Shown) -> Bool {
            shown.item == item && shown.scope == scope && shown.sources == names && (0..<renewal).contains(now.timeIntervalSince(shown.seen))
        }
        if load(cache)[kind]?.contains(where: isCurrent) == true { return }
        _ = try? cache.modify(cacheName, initial: [String: [Shown]]()) { index in
            var items = (index[kind] ?? []).filter { $0.item != item && (0..<lifetime).contains(now.timeIntervalSince($0.seen)) }
            items.append(Shown(item: item, scope: scope, sources: names, seen: now))
            index[kind] = items
        }
    }

    /// Whether a widget of `kind` reads one of `groups`; nil when nothing is known about the kind.
    public static func reads(_ kind: String, _ groups: Set<Bindings.Group>, in index: [String: [Shown]], now: Date = .now) -> Bool? {
        let items = (index[kind] ?? []).filter { (0..<lifetime).contains(now.timeIntervalSince($0.seen)) }
        return items.isEmpty ? nil : items.contains { !Set($0.sources).isDisjoint(with: groups.map(\.rawValue)) }
    }

    /// The other kinds a tap changes: the ones showing the same record, or any counter, stopwatch or timer when `scope` is nil.
    public static func others(than kind: String?, scope: String?, groups: Set<Bindings.Group>, cache: DataCache = DataCache(), now: Date = .now) -> [String] {
        let index = load(cache)
        return index.keys.filter { other in
            guard other != kind, let items = index[other] else { return false }
            return items.contains { shown in
                guard (0..<lifetime).contains(now.timeIntervalSince(shown.seen)) else { return false }
                return scope.map { $0 == shown.scope } ?? !Set(shown.sources).isDisjoint(with: groups.map(\.rawValue))
            }
        }.sorted()
    }
}
