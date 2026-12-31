import Foundation

/// Small slips that real models make in trackers and that have only one meaning (ADR-065, eval 2026-12-31): a size written as text,
/// a ring or a row of dots in a stack without the size it needs there, and `state.` before a name in a formula or a command.
/// Twin of `AIStackRepair.kt`; both run `reply-fixes.json`.
enum AIStackRepair {
    private static let numbers = [
        "width", "height", "size", "spacing", "padding", "cornerRadius", "lineWidth", "dotSize", "gap", "rows", "cols", "columns", "maxLines",
        "minScale", "tracking", "opacity", "radius", "startAngle", "sweep", "minLength",
    ]

    /// Other names of `start`, `center` and `end`.
    private static let sides = [
        "leading": "start", "left": "start", "top": "start", "flex-start": "start", "trailing": "end", "right": "end", "bottom": "end", "flex-end": "end",
        "middle": "center", "baseline": "center", "firstTextBaseline": "center", "stretch": "center",
    ]

    static func layers(_ layers: JSONValue) -> JSONValue { repaired(layers, parent: nil) }

    /// `sub 4 state.water`, `{{state.water}} += 1` → the names alone.
    static func names(_ text: String) -> String {
        text.replacingOccurrences(of: "{", with: "").replacingOccurrences(of: "}", with: "")
            .replacingOccurrences(of: #"(?<![A-Za-z0-9._-])state\."#, with: "", options: .regularExpression)
    }

    /// `add a b c` is a sum. And "4 less the ones done" that names three of the widget's four daily things means all four: with one left
    /// out, something is always left (eval 2026-12-31, three answers in a row).
    /// A goal typed as a number (`sub 8 cups`) is the goal itself, or the widget would go on counting to 8 after the user made it 10.
    static func formula(_ text: String, daily: [String], goals: [String: Double] = [:]) -> String {
        var formula = names(text).trimmingCharacters(in: .whitespaces)
        if StateMath.parse(formula) == nil {
            let summed = formula.replacingOccurrences(of: #"(?<![A-Za-z0-9._-])add(?= )"#, with: "sum", options: .regularExpression)
            if StateMath.parse(summed) != nil { formula = summed }
        }
        for pattern in [#"^sub (\d+) \(count ([^()]+)\)$"#, #"^div \(count ([^()]+)\) (\d+)$"#] {
            guard let match = formula.range(of: pattern, options: .regularExpression), match == formula.startIndex..<formula.endIndex else { continue }
            let words = formula.split { " ()".contains($0) }.map(String.init)
            let isLeft = words[0] == "sub", whole = Int(isLeft ? words[1] : words[words.count - 1])
            let named = isLeft ? Array(words.dropFirst(3)) : Array(words.dropFirst(2).dropLast())
            guard whole == daily.count, named.count == daily.count - 1, Set(named).count == named.count, named.allSatisfy(daily.contains) else { continue }
            let all = "(count \(daily.joined(separator: " ")))"
            formula = isLeft ? "sub \(daily.count) \(all)" : "div \(all) \(daily.count)"
        }
        for (key, goal) in goals {
            let typed = Int(exactly: goal).map(String.init) ?? String(goal)
            for (from, to) in [("sub \(typed) \(key)", "sub \(key).goal \(key)"), ("div \(key) \(typed)", "div \(key) \(key).goal"), ("gte \(key) \(typed)", "gte \(key) \(key).goal")] {
                let pattern = "(?<![A-Za-z0-9._-])" + NSRegularExpression.escapedPattern(for: from) + "(?![A-Za-z0-9._-])"
                formula = formula.replacingOccurrences(of: pattern, with: to, options: .regularExpression)
            }
        }
        return formula
    }

    /// What a day can finish: the check marks, and the counts with a goal.
    static func daily(_ entries: [JSONValue]) -> [String] {
        entries.compactMap { entry in
            guard (entry["formula"] ?? .null) == .null, entry["reset"] == "daily", entry["type"] == "flag" || (number(entry["goal"]) ?? 0) > 0 else { return nil }
            return entry["key"]?.stringValue
        }
    }

    static func variables(_ state: JSONValue) -> JSONValue {
        guard case .array(let entries) = state else { return state }
        let daily = daily(entries)
        let goals = entries.reduce(into: [String: Double]()) { goals, entry in
            if (entry["formula"] ?? .null) == .null, entry["type"] != "flag", let key = entry["key"]?.stringValue, let goal = number(entry["goal"]), goal > 0 { goals[key] = goal }
        }
        return .array(entries.map { entry in
            guard case .object(var fields) = entry else { return entry }
            if let formula = fields["formula"]?.stringValue { fields["formula"] = .string(Self.formula(formula, daily: daily, goals: goals)) }
            // Names belong to a choice; an empty list on anything else says that there are none.
            if fields["options"] == .array([]), fields["type"] != "choice" { fields["options"] = nil }
            return .object(fields)
        })
    }

    private static func number(_ value: JSONValue?) -> Double? {
        switch value {
        case .int(let number)?: Double(number)
        case .number(let number)?: number
        default: nil
        }
    }

    /// The same color, or two that differ by less than 1.8 : 1.
    private static func isOneColor(_ first: String, _ second: String) -> Bool {
        if first.lowercased() == second.lowercased() { return true }
        guard first.count == 7, second.count == 7, let a = HexColor.parse(first), let b = HexColor.parse(second) else { return false }
        return AIWidgetParser.contrast(a, b) < 1.8
    }

    private static func written(_ value: Double) -> JSONValue { Int(exactly: value).map { .int($0) } ?? .number(value) }

    private struct Parent {
        let axis: String
        /// Across the stack's axis, when the reply gives it.
        let across: Double?
    }

    private static func repaired(_ layers: JSONValue, parent: Parent?) -> JSONValue {
        guard case .array(let entries) = layers else { return layers }
        return .array(entries.map { entry in
            guard case .object(var fields) = entry else { return entry }
            for key in numbers {
                guard let text = fields[key]?.stringValue else { continue }
                if let value = Double(text.trimmingCharacters(in: .whitespaces)), value.isFinite {
                    fields[key] = written(value)
                } else if key == "width" || key == "height" {
                    fields[key] = nil   // "auto", "fill", "100%": the natural size
                }
            }
            if fields["type"] == "stack" {
                for key in ["alignItems", "justify"] { fields[key] = fields[key]?.stringValue.map { .string(sides[$0] ?? $0) } }
            }
            // An empty optional list means that there is none (eval 2026-12-31: four answers in a row kept `"spans": []`).
            for key in ["spans", "levelColors", "colors", "points"] where fields[key] == .array([]) { fields[key] = nil }
            // What is on and what is off in (almost) one color shows nothing.
            for (on, off) in [("color", "trackColor"), ("onColor", "offColor")] {
                if let first = fields[on]?.stringValue, let second = fields[off]?.stringValue, first != "@accent", isOneColor(first, second) { fields[on] = "@accent" }
            }
            // A text on an arc stands alone; inside a stack an arc without a size bends plain words (eval 2026-12-31).
            if parent != nil, fields["type"] == "text", (number(fields["path"]?["arc"]) ?? 0) == 0 { fields["path"] = nil }
            if let parent, parent.axis == "horizontal" || parent.axis == "vertical" || parent.axis == "grid" { size(&fields, in: parent) }
            if fields["type"] == "button", fields["action"] == "state.run", let run = fields["arg"]?.stringValue { fields["arg"] = .string(names(run)) }
            if let children = fields["children"] {
                let axis = fields["axis"]?.stringValue ?? "vertical"
                let side = axis == "horizontal" ? ("height", "h") : ("width", "w")
                let across = (number(fields[side.0]) ?? number(fields["frame"]?[side.1])).map { $0 - 2 * (number(fields["padding"]) ?? 0) }
                fields["children"] = repaired(children, parent: Parent(axis: axis, across: across))
            }
            return .object(fields)
        })
    }

    /// What fills the space it is given needs a size along the stack.
    private static func size(_ fields: inout [String: JSONValue], in parent: Parent) {
        let along = parent.axis == "horizontal" ? "width" : "height", other = parent.axis == "horizontal" ? "height" : "width"
        guard (number(fields[along]) ?? 0) <= 0 else { return }
        switch fields["type"]?.stringValue {
        case "dotGrid":
            guard let dot = number(fields["dotSize"]), let count = number(fields[along == "width" ? "cols" : "rows"]), dot > 0, (1...60).contains(count) else { return }
            fields[along] = written(count * dot + (count - 1) * (number(fields["gap"]) ?? 0))
        case "ring", "analogClock":
            fields[along] = written(max(number(fields[other]) ?? min(parent.across ?? 32, 64), 8))
        case "progressBar":
            fields[along] = .int(along == "width" ? 60 : 6)
        case "shape":
            let isRound = fields["kind"] == "circle" || fields["kind"] == "capsule"
            fields[along] = isRound ? written(max(number(fields[other]) ?? min(parent.across ?? 12, 12), 1)) : .int(1)
        default:
            break
        }
    }
}
