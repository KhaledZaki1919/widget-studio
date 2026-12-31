import Foundation

/// The last time the user's Shortcuts automation ran (ADR-068): the only proof there is that one was set up. iOS tells no app
/// which automations exist.
public struct AutomationReport: Codable, Sendable, Equatable {
    public var at: Date
    /// The level it sent; nil when it ran without one.
    public var level: Double?
    public var result: BatteryReading.Received?
    /// What the phone itself said at that moment.
    public var native: BatteryReading?
    public var runs: Int

    public init(at: Date, level: Double?, result: BatteryReading.Received?, native: BatteryReading?) {
        self.at = at
        self.level = level
        self.result = result
        self.native = native
        runs = 1
    }

    static let cacheName = "battery-automation"

    public func save(_ cache: DataCache = DataCache()) {
        _ = try? cache.modify(Self.cacheName, initial: self) { stored in
            let runs = stored == self ? 1 : stored.runs + 1
            stored = self
            stored.runs = runs
        }
    }

    public static func last(_ cache: DataCache = DataCache()) -> AutomationReport? { cache.read(AutomationReport.self, cacheName) }
}
