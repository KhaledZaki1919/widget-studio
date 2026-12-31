import Foundation

/// When a widget showing a spec needs new entries (brief §4.3 `refresh`).
public enum SpecTimeline {
    /// Minutes of clock entries kept ready (ADR-049). WidgetKit treats a reload date as a wish and can be late by hours;
    /// the clock runs on these entries until it comes. A photo is drawn into every entry, so photo designs keep fewer.
    /// Every entry is drawn before the widget shows anything, and again for each size and icon style, so there are
    /// two hours and not four, with an earlier reload (ADR-051).
    static let clockMinutes = 120
    static let photoClockMinutes = 60
    /// Hours of weather and day/night entries kept ready.
    static let hoursAhead = 12

    /// Whether the spec shows the time of day, whatever its `refresh` says.
    public static func showsClock(_ spec: WidgetSpec) -> Bool {
        let clocks: Set<String> = ["time.h", "time.hh", "time.mm", "time.ss", "time.words", "time.ampm"]
        return spec.allLayers.contains { layer in
            switch layer.content {
            case .analogClock: true
            case .text(let text): text.live?.kind == .time
            default: false
            }
        } || DataRequirements.bindingNames(in: spec).contains { raw in
            let name = raw.trimmingCharacters(in: .whitespaces)
            if clocks.contains(name) { return true }
            if case .timezoneTime? = Bindings.Name(name) { return true }
            return false
        }
    }

    /// The entries for a spec from `now`, reaching past the next reload, and when to ask for it. `answering` (ADR-068): the
    /// widget was just tapped and all entries are drawn before the answer shows, so a clock keeps one hour instead of two.
    public static func plan(for spec: WidgetSpec, from now: Date, answering: Bool = false, calendar: Calendar = .current) -> (dates: [Date], reloadAfter: Date?) {
        let everyMinute = spec.refresh == .minute || showsClock(spec)
        let planned = schedule(for: everyMinute ? .minute : spec.refresh, from: now, calendar: calendar).reloadAfter
        var dates: Set<Date> = [now]
        var reload = planned
        if everyMinute {
            let hasPhoto = spec.allLayers.contains { if case .image = $0.content { true } else { false } }
            let start = calendar.dateInterval(of: .minute, for: now)?.start ?? now
            for minute in 1..<(hasPhoto || answering ? photoClockMinutes : clockMinutes) { dates.insert(start.addingTimeInterval(Double(minute) * 60)) }
            // The reload comes well before the last entry, so a late one still finds the clock running.
            reload = start.addingTimeInterval(45 * 60)
        }
        let names = DataRequirements.bindingNames(in: spec).map { $0.trimmingCharacters(in: .whitespaces) }
        if DataRequirements.groups(for: spec).contains(.weather) || names.contains("time.isDay") || names.contains("day.progress") {
            let start = calendar.dateInterval(of: .hour, for: now)?.start ?? now
            // Twice an hour: the condition changes halfway between two forecast hours.
            for half in 1...(hoursAhead * 2) {
                let date = start.addingTimeInterval(Double(half) * 1800)
                if date > now { dates.insert(date) }
            }
        }
        return (dates.sorted(), reload)
    }
    /// Entry dates starting at `now`, and when to ask for the next timeline.
    public static func schedule(for refresh: RefreshPolicy, from now: Date,
                                calendar: Calendar = .current) -> (dates: [Date], reloadAfter: Date?) {
        switch refresh {
        case .none:
            return ([now], nil)
        case .minute:
            // 60 entries, one per minute boundary, then reload (brief §4.3).
            let start = calendar.dateInterval(of: .minute, for: now)?.start ?? now
            let dates = [now] + (1..<60).compactMap { calendar.date(byAdding: .minute, value: $0, to: start) }
            return (dates, calendar.date(byAdding: .minute, value: 60, to: start))
        case .hourly:
            let start = calendar.dateInterval(of: .hour, for: now)?.start ?? now
            return ([now], calendar.date(byAdding: .hour, value: 1, to: start))
        case .daily:
            let start = calendar.startOfDay(for: now)
            return ([now], calendar.date(byAdding: .day, value: 1, to: start))
        }
    }
}
