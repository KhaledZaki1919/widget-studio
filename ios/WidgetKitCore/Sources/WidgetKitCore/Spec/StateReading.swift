import Foundation

/// What can be read from a variable besides its value: `{{state.<key>.<reading>}}` (ADR-058, ADR-059).
/// The catalog (`capabilities.json`) lists the same names; `CapabilityDriftTests` compares them.
public enum StateReading {
    public enum Value: Equatable, Sendable {
        case number(Double)
        /// A share 0…1, shown as whole percent.
        case share(Double)
        case text(LocalizedText)
        case date(Date)
        case levels([Double])
    }

    static let kinds: [String: Bindings.Kind] = [
        "": .number, "progress": .number, "goal": .number, "remaining": .number,
        // Days (daily variables).
        "streak": .number, "best": .number, "day0": .number, "day1": .number, "day2": .number, "day3": .number, "day4": .number,
        "day5": .number, "day6": .number, "week": .number, "weekDays": .number, "month": .number, "monthDays": .number,
        "total": .number, "average": .number, "history": .levels, "weekHistory": .levels, "chart": .levels,
        // One of a list of names.
        "label": .text,
        // Timers.
        "running": .number, "clock": .date, "time": .text,
        // Dates.
        "days": .number, "hours": .number, "minutes": .number,
        // The moment of the last change.
        "last": .date,
    ]

    static let daily: Set<String> = [
        "streak", "best", "day0", "day1", "day2", "day3", "day4", "day5", "day6", "week", "weekDays", "month", "monthDays", "total", "average",
        "history", "weekHistory", "chart",
    ]

    static func kind(_ reading: String) -> Bindings.Kind? { kinds[reading] }

    /// The kind of `{{state.<key>.<reading>}}` for this variable (a date variable's own value is a moment).
    static func kind(_ reading: String, of variable: StateVariable) -> Bindings.Kind? {
        reading.isEmpty && variable.kind == .date ? .date : kinds[reading]
    }

    /// Why this variable has no such reading; nil when it does.
    static func problem(_ reading: String, of variable: StateVariable) -> String? {
        let name = "state.\(variable.key)" + (reading.isEmpty ? "" : ".\(reading)")
        if kinds[reading] == nil { return "\"\(name)\" is not a reading; use \(kinds.keys.filter { !$0.isEmpty }.sorted().joined(separator: ", "))" }
        if daily.contains(reading), variable.reset != .daily || variable.formula != nil {
            return "\"\(name)\" needs a variable with \"reset\": \"daily\" (its days are what is saved)"
        }
        switch reading {
        case "progress", "goal", "remaining":
            return variable.target == nil || variable.progress(0) == nil ? "\"\(name)\" needs a \"goal\" or a \"max\" on the variable" : nil
        case "label": return variable.kind == .choice ? nil : "\"\(name)\" needs \"type\": \"choice\" with \"options\""
        case "running", "clock", "time": return variable.kind == .timer ? nil : "\"\(name)\" needs \"type\": \"timer\""
        case "days", "hours", "minutes": return variable.kind == .date ? nil : "\"\(name)\" needs \"type\": \"date\""
        case "last": return variable.formula == nil ? nil : "\"\(name)\" is calculated, so it has no last change"
        default: return nil
        }
    }

    /// `12:05`, or `1:02:05` from an hour on.
    static func duration(_ seconds: Double) -> String {
        let whole = Int(max(seconds, 0).rounded(.down))
        func two(_ value: Int) -> String { value < 10 ? "0\(value)" : "\(value)" }
        let minutes = whole / 60 % 60
        return whole >= 3600 ? "\(whole / 3600):\(two(minutes)):\(two(whole % 60))" : "\(minutes):\(two(whole % 60))"
    }
}
