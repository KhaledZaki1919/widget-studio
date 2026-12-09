import Foundation
#if canImport(ActivityKit) && os(iOS)
import ActivityKit
#endif

/// ADR-031: what a Live Activity shows (Lock Screen and Dynamic Island). Started from the app
/// (Settings → Live Activity); the widget extension only draws it. It needs no App Group, no
/// entitlement and no push: every value is fixed at start, and the system counts the time.
public enum StudioActivityKind: String, Codable, Sendable, CaseIterable, Hashable {
    /// Counts down `minutes` from now.
    case timer
    /// Counts down to a chosen date.
    case countdown
    /// Counts up from the start.
    case stopwatch
    /// Counts down to the next prayer.
    case prayer

    /// SF Symbol shown in the compact island and on the Lock Screen.
    public var symbol: String {
        switch self {
        case .timer: "timer"
        case .countdown: "calendar.badge.clock"
        case .stopwatch: "stopwatch"
        case .prayer: "moon.stars"
        }
    }

    /// Whether it counts down to an end.
    public var countsDown: Bool { self != .stopwatch }
}

/// The values one activity shows; pure, so the package tests check them.
public struct StudioActivityState: Codable, Hashable, Sendable {
    public var kind: StudioActivityKind
    public var title: String
    public var start: Date
    /// The end for the kinds that count down.
    public var end: Date?
    /// Accent color as hex (the design's accent).
    public var accent: String

    public init(kind: StudioActivityKind, title: String, start: Date, end: Date?, accent: String = "#E2231A") {
        self.kind = kind
        self.title = title
        self.start = start
        self.end = end
        self.accent = accent
    }

    /// The interval `Text(timerInterval:)` counts through: start…end, or start…(start + 24 h) counting up.
    public var interval: ClosedRange<Date> {
        let end = self.end ?? start.addingTimeInterval(24 * 3600)
        return start...max(end, start)
    }

    /// The share that has passed at `date`, 0…1 (0 for the stopwatch).
    public func progress(at date: Date) -> Double {
        guard kind.countsDown, let end, end > start else { return 0 }
        return min(max(date.timeIntervalSince(start) / end.timeIntervalSince(start), 0), 1)
    }

    /// When the system may mark the activity stale: a minute after its end.
    public var staleDate: Date? { end.map { $0.addingTimeInterval(60) } }

    /// A timer of `minutes` from `now`.
    public static func timer(minutes: Int, title: String, now: Date = .now) -> StudioActivityState {
        StudioActivityState(kind: .timer, title: title, start: now, end: now.addingTimeInterval(TimeInterval(max(minutes, 1) * 60)))
    }
}

#if canImport(ActivityKit) && os(iOS)
public struct StudioActivityAttributes: ActivityAttributes {
    public typealias ContentState = StudioActivityState

    /// The language the activity was started in ("ar"/"en").
    public var language: String

    public init(language: String) {
        self.language = language
    }
}
#endif
