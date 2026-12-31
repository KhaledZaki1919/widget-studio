import Foundation

/// The report of Settings → Diagnostics → Widget performance (ADR-068). It carries names of actions, widget kinds and sources,
/// times and counts. It never carries a value a widget shows, a design's name or texts, a place, a health number, a link, a key
/// or a purchase: none of them is read here. Bounded by the logs it is made of (30 taps, 60 reloads).
public struct PerformanceReport: Sendable {
    public var taps: TapTrace
    public var reloads: [ReloadLog.Entry]
    public var index: [String: [WidgetIndex.Shown]]
    public var battery: BatteryReading?
    public var automation: AutomationReport?
    public var shared: Bool
    public var lowPower: Bool

    public init(cache: DataCache = DataCache(), shared: Bool, lowPower: Bool) {
        taps = TapTrace.load(cache)
        reloads = ReloadLog.load(cache: cache)
        index = WidgetIndex.load(cache)
        battery = BatteryReading.stored(cache)
        automation = AutomationReport.last(cache)
        self.shared = shared
        self.lowPower = lowPower
    }

    /// Timelines built for a widget, newest last.
    public var timelines: [ReloadLog.Entry] { reloads.filter { $0.entries != nil } }

    public func count(_ outcome: TapTrace.Outcome) -> Int { taps.taps.count { $0.outcome == outcome } }

    public static func milliseconds(_ value: Double?) -> String {
        value.map { $0 < 10 ? String(format: "%.1f ms", $0) : "\(Int($0.rounded())) ms" } ?? "—"
    }

    /// Plain English, for sharing with the developer.
    public func text(version: String, system: String, now: Date = .now) -> String {
        func time(_ date: Date) -> String { date.formatted(.iso8601) }
        var lines = ["Widget performance", "app \(version)", "system \(system)", "at \(time(now))",
                     "shared container: \(shared ? "yes" : "no")", "low power: \(lowPower ? "yes" : "no")"]
        lines += ["", "[Taps] last \(taps.taps.count): \(count(.changed)) changed, \(count(.unchanged)) unchanged, \(count(.refused)) refused, \(count(.failed)) failed"]
        for (name, part) in [("saved", \TapTrace.Tap.saved), ("returned", \.returned), ("timeline ready", \.answered)] {
            if let sum = taps.summary(part) {
                lines.append("\(name): median \(Self.milliseconds(sum.median)), slowest \(Self.milliseconds(sum.worst)), of \(sum.count)")
            }
        }
        lines += taps.taps.reversed().map { tap -> String in
            let times = [("saved", tap.saved), ("returned", tap.returned), ("ready", tap.answered)].map { "\($0) \(Self.milliseconds($1))" }
            return ([time(tap.at), tap.action, tap.kind ?? "-", tap.outcome.rawValue] + times + ["rev \(tap.revision ?? 0)"]).joined(separator: " ")
        }
        lines += ["", "[Widgets seen]"]
        for (kind, shown) in index.sorted(by: { $0.key < $1.key }) {
            lines.append("\(kind): \(shown.count) design(s), reads \(Set(shown.flatMap(\.sources)).sorted().joined(separator: ","))")
        }
        lines += ["", "[Reloads and timelines]"]
        for entry in reloads.suffix(30).reversed() {
            var line = "\(time(entry.date)) \(entry.kind) \(entry.reason)"
            if let count = entry.entries { line += " \(count) entries" }
            if let next = entry.next { line += " next \(time(next))" }
            lines.append(line)
        }
        // When and how the battery was read, not what it said.
        let reading = battery.map { "\(time($0.levelMeasured)) \($0.exact == true ? "exact" : "rounded by iOS")" }
        let runs = automation.map { "\($0.runs) run(s), last \(time($0.at)) \($0.result?.rawValue ?? "no level sent")" }
        lines += ["", "[Battery]", "last reading: \(reading ?? "none")", "automation: \(runs ?? "never ran")"]
        return lines.joined(separator: "\n")
    }
}
