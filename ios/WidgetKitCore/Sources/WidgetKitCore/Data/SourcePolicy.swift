import Foundation

/// How a data source stays current (ADR-068): read from the catalog (`groups[].refresh` in `capabilities.json`), one table
/// for both platforms. The refresh engine, the cache ages, the editor's explanation and the inventory in `docs/interactive`
/// all use it; `SourcePolicyTests` fails when a source has none.
public struct SourcePolicy: Decodable, Sendable, Equatable {
    public enum Strategy: String, Decodable, Sendable, CaseIterable {
        /// The system draws it: clocks, countdowns, stopwatches.
        case system
        /// Worked out on the phone from other sources; future moments are known.
        case calculated
        /// The phone says when it changes, while the app or a widget can hear it.
        case event
        /// Read when asked; nothing tells about a change.
        case poll
        /// Downloaded.
        case network
        /// Only the user changes it, with a tap.
        case user
        /// The design's own text.
        case `static`
    }

    /// What can bring a new value.
    public enum Trigger: String, Decodable, Sendable, CaseIterable {
        /// Drawn by the system without us.
        case render
        /// Timeline entries prepared for moments known in advance.
        case dated
        case tap
        /// A system notification while the app is open.
        case app
        /// The app is opened, or goes to the background.
        case open, close
        /// The reload a widget asks for (iOS decides when), or Android's periodic job.
        case schedule
        /// Android's system broadcasts, while something of the app runs.
        case broadcast
        /// Android's tick each minute.
        case minute
        /// The user's Shortcuts automation.
        case shortcut
        /// The action `widget.refresh`.
        case refresh
        /// The design is edited.
        case edit
    }

    public let strategy: Strategy
    /// Seconds a stored value is used without asking again.
    public let fresh: Double
    /// Seconds after which a value is shown as old; nil = it doesn't age.
    public let stale: Double?
    /// Seconds a stored value may stand in when a new one can't be had; nil = never.
    public let keep: Double?
    public let network: Bool
    /// Other sources it is worked out from.
    public let needs: [String]
    public let ios: [Trigger]
    public let android: [Trigger]

    enum CodingKeys: String, CodingKey { case strategy, fresh, stale, keep, network, needs, ios, android }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        strategy = try values.decode(Strategy.self, forKey: .strategy)
        fresh = try values.decode(Double.self, forKey: .fresh)
        stale = try values.decodeIfPresent(Double.self, forKey: .stale)
        keep = try values.decodeIfPresent(Double.self, forKey: .keep)
        network = try values.decodeIfPresent(Bool.self, forKey: .network) ?? false
        needs = try values.decodeIfPresent([String].self, forKey: .needs) ?? []
        ios = try values.decode([Trigger].self, forKey: .ios)
        android = try values.decode([Trigger].self, forKey: .android)
    }

    /// The policy of a catalog group; every group has one.
    public static func of(_ group: String) -> SourcePolicy? { Capabilities.policies[group] }
    public static func of(_ group: Bindings.Group) -> SourcePolicy? { of(group.rawValue) }

    static func fresh(_ group: String, else fallback: Double) -> Double { of(group)?.fresh ?? fallback }
    static func keep(_ group: String, else fallback: Double) -> Double { of(group)?.keep ?? fallback }
}

/// How often a design asks for new data (ADR-068). The user's choice in the editor; designs without one are smart.
/// There is no "every two seconds": iOS decides when a widget is drawn again.
public enum RefreshMode: String, Codable, Sendable, CaseIterable, Identifiable {
    case smart, saver, manual

    public var id: String { rawValue }

    /// How much later than usual the next reload is asked for; nil: never, only a tap or the app brings new data.
    var delay: Double? {
        switch self {
        case .smart: 1
        case .saver: 4
        case .manual: nil
        }
    }
}

/// When a widget's values were measured, by source.
public struct Measurements: Sendable, Equatable {
    public var dates: [String: Date] = [:]
    /// What became of the last reading: nil when nothing went wrong.
    public var problem: RefreshOutcome?

    public init() {}

    /// The oldest value on the widget; nil when it shows nothing that is measured.
    public var oldest: Date? { dates.values.min() }

    public func isStale(at now: Date) -> Bool {
        dates.contains { source, measured in
            guard let stale = SourcePolicy.of(source)?.stale else { return false }
            return !(0..<stale).contains(now.timeIntervalSince(measured)) && measured <= now
        }
    }
}

/// What a refresh brought, said only when it is known.
public enum RefreshOutcome: String, Codable, Sendable, CaseIterable {
    case updated, offline, permission, unavailable

    public func text(_ language: String) -> String {
        let isArabic = language.hasPrefix("ar")
        switch self {
        case .updated: return isArabic ? "اتحدّث" : "Updated"
        case .offline: return isArabic ? "مفيش إنترنت" : "Offline"
        case .permission: return isArabic ? "محتاج إذن" : "Permission needed"
        case .unavailable: return isArabic ? "البيانات مش متاحة" : "Not available"
        }
    }
}
