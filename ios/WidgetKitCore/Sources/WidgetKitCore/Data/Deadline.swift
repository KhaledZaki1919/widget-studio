import Foundation

/// A limit on waiting, not on the work (ADR-051): a timeline is answered on time with what is stored, while a slow
/// location fix or download goes on and leaves its result in the cache for the next reload.
public enum Deadline {
    /// `work`'s value, or nil when it isn't there after `seconds`.
    public static func value<Value>(within seconds: Double, _ work: @escaping @Sendable () async -> Value) async -> Value? {
        await withCheckedContinuation { (continuation: CheckedContinuation<Value?, Never>) in
            let once = Once()
            Task.detached {
                let value = await work()
                if once.claim() { continuation.resume(returning: value) }
            }
            Task.detached {
                try? await Task.sleep(nanoseconds: UInt64(max(seconds, 0) * 1_000_000_000))
                if once.claim() { continuation.resume(returning: nil) }
            }
        }
    }

    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var done = false

        func claim() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if done { return false }
            done = true
            return true
        }
    }
}

/// The items a configurable widget kind drew lately (ADR-051). WidgetKit asks for a placeholder without saying which
/// design was chosen, so after a resize or a new icon style the wrong design stood there until the timeline came.
public enum LastShown {
    static let cacheName = "last-shown"
    /// Longer than any planned reload, so every placed widget is counted.
    static let lifetime: TimeInterval = 8 * 3600

    public static func record(_ item: String, kind: String, cache: DataCache = DataCache(), now: Date = .now) {
        _ = try? cache.modify(cacheName, initial: [String: [String: Date]]()) { shown in
            var items = (shown[kind] ?? [:]).filter { (0..<lifetime).contains(now.timeIntervalSince($0.value)) }
            items[item] = now
            shown[kind] = items
        }
    }

    /// The kind's item when there is only one; with several, nothing says which widget is asking.
    public static func only(kind: String, cache: DataCache = DataCache(), now: Date = .now) -> String? {
        let items = (cache.read([String: [String: Date]].self, cacheName)?[kind] ?? [:])
            .filter { (0..<lifetime).contains(now.timeIntervalSince($0.value)) }
        return items.count == 1 ? items.keys.first : nil
    }
}
