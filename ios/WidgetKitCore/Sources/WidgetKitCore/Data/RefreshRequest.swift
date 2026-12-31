import Foundation

/// What the action `widget.refresh` reads again (ADR-068): the sources of the widget it is on, nothing else.
public struct RefreshRequest: Codable, Sendable, Equatable {
    /// `Bindings.Group` names.
    public var sources: [String]
    public var tickers: [String]
    public var feeds: [String]

    public init(spec: WidgetSpec, fieldValues: [String: LocalizedText] = [:]) {
        sources = DataRequirements.groups(for: spec).map(\.rawValue).sorted()
        tickers = MarketData.tickers(in: spec, fieldValues: fieldValues)
        feeds = FeedData.urls(in: spec, fieldValues: fieldValues)
    }

    public init?(payload: String) {
        guard let request = try? JSONDecoder().decode(RefreshRequest.self, from: Data(payload.utf8)) else { return nil }
        self = request
    }

    /// Sorted keys: the same button always gives the same text.
    public var payload: String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(self)).flatMap { String(data: $0, encoding: .utf8) }
    }

    public var groups: Set<Bindings.Group> { Set(sources.compactMap(Bindings.Group.init(rawValue:))) }
}

/// The last refresh of a widget kind and what it brought, for `data.status`: kept for a minute, then the widget says nothing
/// about it any more.
public struct RefreshReport: Codable, Sendable, Equatable {
    public var at: Date
    public var outcome: RefreshOutcome

    static let cacheName = "refresh-reports"
    static let lifetime: TimeInterval = 60

    public static func record(_ outcome: RefreshOutcome, kind: String, cache: DataCache = DataCache(), now: Date = .now) {
        _ = try? cache.modify(cacheName, initial: [String: RefreshReport]()) { reports in
            reports = reports.filter { (0..<86400).contains(now.timeIntervalSince($0.value.at)) }
            reports[kind] = RefreshReport(at: now, outcome: outcome)
        }
    }

    public static func latest(_ kind: String, cache: DataCache = DataCache(), now: Date = .now) -> RefreshReport? {
        cache.read([String: RefreshReport].self, cacheName)?[kind].flatMap { (0..<lifetime).contains(now.timeIntervalSince($0.at)) ? $0 : nil }
    }
}
