import Foundation

/// Every download of live data (ADR-068): two widgets asking for the same thing at once share one request, and an address
/// that doesn't answer is left alone for a while, longer each time, unless the user asks for it.
public actor Downloads {
    public static let shared = Downloads()

    private var running: [String: Task<(any Sendable)?, Never>] = [:]

    public init() {}

    public func once<Value: Sendable>(_ key: String, _ work: @escaping @Sendable () async -> Value?) async -> Value? {
        if let task = running[key] { return await task.value as? Value }
        let task = Task { () -> (any Sendable)? in await work() }
        running[key] = task
        let value = await task.value
        running[key] = nil
        return value as? Value
    }

    // MARK: After a failure

    struct Pause: Codable, Equatable {
        var failures: Int
        var until: Date
    }

    static let cacheName = "download-pauses"
    static let longest: TimeInterval = 1800

    /// Whether `key` failed so lately that asking again would only cost battery.
    public static func isPaused(_ key: String, cache: DataCache, now: Date) -> Bool {
        guard let pause = cache.read([String: Pause].self, cacheName)?[key] else { return false }
        // A clock set back must not pause for days.
        return now < pause.until && pause.until.timeIntervalSince(now) <= longest
    }

    public static func finished(_ key: String, ok: Bool, cache: DataCache, now: Date) {
        if ok, cache.read([String: Pause].self, cacheName)?[key] == nil { return }
        _ = try? cache.modify(cacheName, initial: [String: Pause]()) { pauses in
            pauses = pauses.filter { now.timeIntervalSince($0.value.until) < 86400 }
            guard !ok else {
                pauses[key] = nil
                return
            }
            let failures = min((pauses[key]?.failures ?? 0) + 1, 10)
            pauses[key] = Pause(failures: failures, until: now.addingTimeInterval(min(60 * pow(2, Double(failures - 1)), longest)))
        }
    }

    /// What is stored for `keys`, after downloading what is missing or older than `fresh`, all at the same time.
    /// `asked`: the user pressed refresh, so a value older than a minute is asked for again, also after a failure.
    static func refresh<Value: Codable & Sendable>(_ keys: [String], name: String, fresh: TimeInterval, keep: TimeInterval, by timestamp: KeyPath<Value, Date> & Sendable,
                                                   asked: Bool, cache: DataCache, now: Date, fetch: @escaping @Sendable (String) async -> Value?) async -> [String: Value] {
        let stored = cache.read([String: Value].self, name) ?? [:]
        let limit = asked ? min(fresh, 60) : fresh
        let old = Set(keys).filter { key in
            let isFresh = stored[key].map { (0..<limit).contains(now.timeIntervalSince($0[keyPath: timestamp])) } ?? false
            return !isFresh && (asked || !isPaused(name + "|" + key, cache: cache, now: now))
        }
        var found: [String: Value] = [:]
        await withTaskGroup(of: (String, Value?).self) { group in
            for key in old {
                group.addTask { (key, await Downloads.shared.once(name + "|" + key) { await fetch(key) }) }
            }
            for await (key, value) in group {
                finished(name + "|" + key, ok: value != nil, cache: cache, now: now)
                // Written as it comes: a slow one, or the end of this process, doesn't cost the others.
                if let value { found = cache.merge([key: value], name, by: timestamp).filter { keys.contains($0.key) } }
            }
        }
        return stored.merging(found) { _, new in new }.filter { keys.contains($0.key) && (0..<keep).contains(now.timeIntervalSince($0.value[keyPath: timestamp])) }
    }
}
