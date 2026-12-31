import Foundation

/// Every widget reload and its reason (ADR-030): the app's reload requests (a design saved, the app
/// going to the background, a tap's action) and every timeline the extension builds (entries, next
/// reload). Diagnostics shows the last one per widget. Without an App Group the app and the extension
/// keep separate logs; each side shows its own.
public struct ReloadLog: Codable, Sendable, Equatable {
    public struct Entry: Codable, Sendable, Equatable, Identifiable {
        public var kind: String
        public var reason: String
        public var date: Date
        /// Timeline builds: how many entries, and when WidgetKit may ask again.
        public var entries: Int?
        public var next: Date?

        public var id: String { "\(kind)|\(date.timeIntervalSince1970)" }
    }

    public var entries: [Entry] = []

    public static let cacheName = "reloads"
    public static let limit = 60

    public static func record(kind: String, reason: String, entries count: Int? = nil, next: Date? = nil,
                              cache: DataCache = DataCache(), now: Date = .now) {
        try? cache.transaction(cacheName) {
            var log = cache.read(ReloadLog.self, cacheName) ?? ReloadLog()
            var detail = reason
            if count != nil, reason == "timeline" {
                let elapsed = Date.now.timeIntervalSince(now)
                if (0..<300).contains(elapsed) {
                    detail += " · build \(Int(elapsed * 1000)) ms"
                    // Correlation only. WidgetKit may independently request a timeline.
                    if let prior = log.entries.last(where: { $0.kind == kind && $0.date <= now }),
                       prior.entries == nil, now.timeIntervalSince(prior.date) < 3600 {
                        detail += " · since request \(Int(now.timeIntervalSince(prior.date) * 1000)) ms"
                    }
                }
            }
            log.entries.append(Entry(kind: kind, reason: detail, date: now, entries: count, next: next))
            if log.entries.count > limit { log.entries.removeFirst(log.entries.count - limit) }
            try cache.write(log, cacheName)
        }
    }

    /// One request for several kinds, written once.
    public static func record(kinds: [String], reason: String, cache: DataCache = DataCache(), now: Date = .now) {
        guard !kinds.isEmpty else { return }
        _ = try? cache.modify(cacheName, initial: ReloadLog()) { log in
            log.entries += kinds.map { Entry(kind: $0, reason: reason, date: now) }
            if log.entries.count > limit { log.entries.removeFirst(log.entries.count - limit) }
        }
    }

    public static func load(cache: DataCache = DataCache()) -> [Entry] {
        cache.read(ReloadLog.self, cacheName)?.entries ?? []
    }

    /// The newest entry per kind, newest first.
    public static func latest(cache: DataCache = DataCache()) -> [Entry] {
        var seen: [String: Entry] = [:]
        for entry in load(cache: cache) { seen[entry.kind] = entry }
        return seen.values.sorted { $0.date > $1.date }
    }
}

/// Moments a timeline should have an entry at, beyond its refresh cadence (ADR-030): midnight (dates and
/// day shares), the day's prayer times, upcoming calendar starts and ends, the timer's end. Predictable
/// changes then appear on time without spending a reload.
public enum TimelineBoundaries {
    public static func dates(for spec: WidgetSpec, data: DataSnapshot, now: Date, until end: Date, calendar: Calendar = .current) -> [Date] {
        let groups = DataRequirements.groups(for: spec)
        var dates: [Date] = []
        if let midnight = calendar.nextDate(after: now, matching: DateComponents(hour: 0, minute: 0), matchingPolicy: .nextTime) {
            dates.append(midnight)
        }
        dates += stateDates(for: spec, data: data, now: now, calendar: calendar)
        if groups.contains(.prayer), let times = data.prayer?.times.values { dates += times }
        if groups.contains(.calendar) {
            for (key, value) in data.live where key.hasPrefix("calendar.") && (key.hasSuffix(".time") || key.hasSuffix(".end")) {
                if case .date(let date) = value { dates.append(date) }
            }
        }
        if groups.contains(.app), let end = data.timer?.end { dates.append(end) }
        return Array(Set(dates.filter { $0 > now && $0 < end })).sorted()
    }

    /// ADR-059: a widget's own timer redraws its ring on the way and at its end (its digits run on their own).
    /// The day's own values start again with the midnight entry above.
    static func stateDates(for spec: WidgetSpec, data: DataSnapshot, now: Date, calendar: Calendar) -> [Date] {
        let variables = spec.state ?? []
        guard variables.contains(where: { $0.kind == .timer }) else { return [] }
        return variables.filter { $0.kind == .timer }.flatMap { variable -> [Date] in
            let scopes = data.states.scopes.filter { $0.value[variable.key]?.since != nil }.keys
            return scopes.flatMap { scope -> [Date] in
                guard let goal = variable.goal, case .date(let end)? = data.states.reading("clock", of: variable, scope: scope, date: now,
                                                                                         zone: calendar.timeZone, variables: variables) else { return [] }
                let step = max(goal / 20, 60)
                return stride(from: end.timeIntervalSince(now), to: 0, by: -step).map { now.addingTimeInterval($0) }
            }
        }
    }
}
