import Foundation

/// What became of the last taps on the widgets (ADR-068): the action's name, never what it changes or shows, and how long
/// each part took. The provider reads it to answer a tap from what is stored instead of waiting for a download, and
/// Diagnostics shows it. On this phone only.
public struct TapTrace: Codable, Sendable, Equatable {
    public enum Outcome: String, Codable, Sendable {
        /// The value is on disk.
        case changed
        /// The tap ran and had nothing to change: a counter at its limit, a hidden button's condition.
        case unchanged
        /// The button's own data couldn't be read.
        case refused
        /// Saving or the system's answer failed.
        case failed
    }

    public struct Tap: Codable, Sendable, Equatable {
        public var action: String
        /// The widget kind that was tapped.
        public var kind: String?
        public var at: Date
        /// Milliseconds from the start of the action until its result was on disk.
        public var saved: Double?
        /// … until the action handed back to iOS.
        public var returned: Double?
        /// … until the widget's next timeline was handed to iOS. When iOS shows it is not known here.
        public var answered: Double?
        /// The record's revision after the tap.
        public var revision: Int?
        public var outcome: Outcome

        public init(action: String, kind: String?, at: Date, saved: Double? = nil, returned: Double? = nil, revision: Int? = nil, outcome: Outcome) {
            self.action = action
            self.kind = kind
            self.at = at
            self.saved = saved
            self.returned = returned
            self.revision = revision
            self.outcome = outcome
        }
    }

    /// Oldest first.
    public var taps: [Tap] = []

    public init() {}

    public static let cacheName = "taps"
    static let limit = 30
    /// A timeline this soon after a tap is its answer.
    public static let answerTime: TimeInterval = 10

    public static func load(_ cache: DataCache = DataCache()) -> TapTrace { cache.read(TapTrace.self, cacheName) ?? TapTrace() }

    public static func record(_ tap: Tap, cache: DataCache = DataCache()) {
        _ = try? cache.modify(cacheName, initial: TapTrace()) { trace in
            trace.taps.append(tap)
            if trace.taps.count > limit { trace.taps.removeFirst(trace.taps.count - limit) }
        }
    }

    /// Whether `kind` was tapped a moment ago: its timeline must not wait for anything.
    public static func isAnswering(_ kind: String, cache: DataCache = DataCache(), now: Date = .now) -> Bool {
        load(cache).taps.contains { $0.kind == kind && $0.answered == nil && (0..<answerTime).contains(now.timeIntervalSince($0.at)) }
    }

    /// The timeline is ready: closes the taps it answers.
    public static func answered(_ kind: String, cache: DataCache = DataCache(), now: Date = .now) {
        _ = try? cache.modify(cacheName, initial: TapTrace()) { trace in
            for index in trace.taps.indices where trace.taps[index].kind == kind && trace.taps[index].answered == nil {
                let passed = now.timeIntervalSince(trace.taps[index].at)
                if (0..<answerTime).contains(passed) { trace.taps[index].answered = passed * 1000 }
            }
        }
    }

    /// The median and the slowest of a part, for Diagnostics.
    public func summary(_ part: KeyPath<Tap, Double?>) -> (median: Double, worst: Double, count: Int)? {
        let values = taps.compactMap { $0[keyPath: part] }.sorted()
        guard let worst = values.last else { return nil }
        return (values[values.count / 2], worst, values.count)
    }
}
