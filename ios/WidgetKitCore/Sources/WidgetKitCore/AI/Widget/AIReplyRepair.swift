import Foundation

/// Bigger slips with one meaning (ADR-066, eval 2026-12-31): a calculation written where its result belongs, and a text that was left in
/// English. Twin of `AIReplyRepair.kt`; both run `stack-repair.json`.
enum AIReplyRepair {
    /// One closing bracket too many, in the middle or after the end (ADR-068): the reply has one reading, and asking again gave the
    /// same slip. What is missing is never added, because a reply that was cut off is not the widget that was asked for; and two
    /// objects in a row stay two.
    static func withoutStrayBrackets(_ text: String) -> String? {
        guard let start = text.firstIndex(of: "{") else { return nil }
        var open: [Character] = [], result = "", dropped = 0, inString = false, escaped = false
        var index = start
        while index < text.endIndex {
            let character = text[index]
            index = text.index(after: index)
            if inString {
                if escaped { escaped = false } else if character == "\\" { escaped = true } else if character == "\"" { inString = false }
            } else if character == "\"" {
                inString = true
            } else if character == "{" || character == "[" {
                open.append(character == "{" ? "}" : "]")
            } else if character == "}" || character == "]" {
                guard open.last == character else {
                    dropped += 1
                    if dropped > 2 { return nil }
                    continue
                }
                open.removeLast()
                if open.isEmpty {
                    let rest = text[index...]
                    return rest.contains("{") ? nil : result + String(character)
                }
            }
            result.append(character)
        }
        return nil
    }

    /// The inventory only describes the image, and it is where small models break the JSON: `["Ring", \"المياه\" card, …]`, twice in
    /// three first answers. An answer that can't be read is read again without it.
    static func withoutInventory(_ text: String) -> String {
        text.replacingOccurrences(of: #""inventory"\s*:\s*\[[\s\S]*?\]\s*,\s*(?="[A-Za-z]+"\s*:)"#, with: "\"inventory\": [], ", options: .regularExpression)
    }

    // MARK: Calculations

    /// `"progress": "div (sub 4 pending) 4"` or `{{gte cups 8}}` → a variable of its own and `{{state.calc1}}`. The whole reply at once, so
    /// every size reads the same variables.
    static func calculations(_ root: [String: JSONValue]) -> [String: JSONValue] {
        guard case .array(let entries)? = root["state"], !entries.isEmpty else { return root }
        var made = Calculations(entries, background: root["palette"]?["bg"]?.stringValue.flatMap(HexColor.parse))
        var result = root
        result["layers"] = root["layers"].map { made.read($0) }
        if case .object(let sizes)? = root["sizes"] {
            var changed = sizes
            for key in sizes.keys.sorted() {
                guard case .object(var layout)? = sizes[key] else { continue }
                layout["layers"] = layout["layers"].map { made.read($0) }
                changed[key] = .object(layout)
            }
            result["sizes"] = .object(changed)
        }
        if !made.added.isEmpty { result["state"] = .array(entries + made.added) }
        return result
    }

    private struct Calculations {
        private let keys: Set<String>
        private var known: [String: String] = [:]
        private(set) var added: [JSONValue] = []
        private let background: HexColor?

        private var formulas: [String: String] = [:]
        private var goals: Set<String> = []
        private var flags: Set<String> = []
        private var daily: Set<String> = []
        /// What a day can finish, in the widget's order.
        private let things: [String]

        init(_ entries: [JSONValue], background: HexColor?) {
            self.background = background
            things = AIStackRepair.daily(entries)
            keys = Set(entries.compactMap { $0["key"]?.stringValue })
            for entry in entries {
                guard let key = entry["key"]?.stringValue else { continue }
                if entry["reset"] == "daily" { daily.insert(key) }
                if let formula = entry["formula"]?.stringValue {
                    formulas[key] = AIStackRepair.names(formula)
                    known[AIStackRepair.names(formula)] = key
                } else if entry["type"] == "flag" {
                    flags.insert(key)
                } else if let goal = entry["goal"], goal != .null {
                    goals.insert(key)
                }
            }
        }

        mutating func read(_ value: JSONValue) -> JSONValue {
            switch value {
            case .array(let items):
                var changed: [JSONValue] = []
                for item in items where !isBareFlag(item) { changed.append(read(item)) }
                return .array(changed.isEmpty ? items : changed)
            case .object(var fields):
                if let children = fields["children"] { fields["children"] = withHistory(children) }
                for key in fields.keys.sorted() where key != "arg" {
                    guard let old = fields[key] else { continue }
                    if let text = old.stringValue {
                        // These two hold one value, with or without the braces.
                        if key == "progress" || key == "values", let variable = variable(for: text) {
                            fields[key] = .string("{{state.\(variable)}}")
                        } else if key == "progress", let share = share(of: text) {
                            fields[key] = .string(share)
                        } else if text.contains("{{") {
                            fields[key] = .string(inline(text))
                        }
                    } else {
                        fields[key] = read(old)
                    }
                }
                if fields["type"] == "dotGrid", let off = fields["offColor"]?.stringValue, isLost(off), fields["values"]?.stringValue?.contains("{{state.") == true {
                    fields["offColor"] = "@dim"
                }
                return .object(fields)
            default:
                return value
            }
        }

        /// A row of 5 to 7 dots without values, beside what one daily variable shows, is that variable's days (twice in the live runs).
        private func withHistory(_ children: JSONValue) -> JSONValue {
            guard case .array(let items) = children, let written = String(data: (try? JSONEncoder().encode(children)) ?? Data(), encoding: .utf8) else { return children }
            let named = daily.filter { key in written.contains("{{state.\(key)}}") || written.contains("{{state.\(key).") || written.contains("{{field.\(key)Name}}") }
            guard named.count == 1, let key = named.first else { return children }
            return .array(items.map { item in
                guard case .object(var fields) = item, fields["type"] == "dotGrid", (fields["values"] ?? .null) == .null, (fields["mask"] ?? .null) == .null,
                      fields["rows"] == .int(1) else { return item }
                guard case .int(let columns)? = fields["cols"], (5...7).contains(columns) else { return item }
                fields["values"] = .string(columns == 7 ? "{{state.\(key).weekHistory}}" : "{{state.\(key).history}}")
                return .object(fields)
            })
        }

        /// The days that weren't done, almost in the color of the widget: a row of days nobody can count (twice in the live runs).
        private func isLost(_ color: String) -> Bool {
            guard let background, let color = HexColor.parse(color), color.alpha == 1 else { return false }
            return AIWidgetParser.contrast(background, color) < 1.35
        }

        /// The 0 or 1 of a habit written beside its own check mark says nothing.
        private func isBareFlag(_ layer: JSONValue) -> Bool {
            guard layer["type"] == "text", let text = layer["value"]?.stringValue ?? layer["value"]?["en"]?.stringValue else { return false }
            return flags.contains { text.trimmingCharacters(in: .whitespaces) == "{{state.\($0)}}" }
        }

        /// `"{{state.done}} / 4"`: the count and what it is out of, written as people read it.
        private mutating func ratio(_ text: String) -> String? {
            let sides = text.components(separatedBy: "/").map { $0.trimmingCharacters(in: .whitespaces) }
            guard sides.count == 2, let left = Bindings.soleBinding(sides[0]), left.hasPrefix("state."), !left.dropFirst(6).contains(".") else { return nil }
            let key = String(left.dropFirst(6))
            if goals.contains(key), Bindings.soleBinding(sides[1]) == "state.\(key).goal" { return "{{state.\(key).progress}}" }
            guard let whole = StateMath.number(sides[1]), whole > 0 else { return nil }
            return variable(for: "div \(formulas[key].map { "(\($0))" } ?? key) \(sides[1])").map { "{{state.\($0)}}" }
        }

        /// A ring takes a share, so a count bound to it is full from the first one: 3 cups of 8 are `cups.progress`, and "2 of 4 left" is
        /// two of four done.
        private mutating func share(of text: String) -> String? {
            if let ratio = ratio(text) { return ratio }
            guard let raw = Bindings.soleBinding(text), raw.hasPrefix("state.") else { return nil }
            let key = String(raw.dropFirst(6))
            if goals.contains(key) { return "{{state.\(key).progress}}" }
            // "4 less the ones done" of four things: the ones done, out of four.
            if let formula = formulas[key], things.count > 1, formula.hasPrefix("sub \(things.count) ("), formula.hasSuffix(")") {
                let done = String(formula.dropFirst("sub \(things.count) ".count))
                if StateMath.parse("not \(done)") != nil { return variable(for: "div \(done) \(things.count)").map { "{{state.\($0)}}" } }
            }
            guard let words = formulas[key]?.split(separator: " ").map(String.init), words.count > 2, ["left", "count"].contains(words[0]),
                  words.dropFirst().allSatisfy({ !$0.contains("(") }) else { return nil }
            return variable(for: "div (count \(words.dropFirst().joined(separator: " "))) \(words.count - 1)").map { "{{state.\($0)}}" }
        }

        /// Each `{{…}}` of a text, counting the braces inside it.
        private mutating func inline(_ text: String) -> String {
            var result = "", rest = Substring(text)
            while let start = rest.range(of: "{{") {
                result += rest[..<start.lowerBound]
                var depth = 1, index = start.upperBound
                while index < rest.endIndex, depth > 0 {
                    if rest[index...].hasPrefix("{{") { depth += 1; index = rest.index(index, offsetBy: 2) }
                    else if rest[index...].hasPrefix("}}") { depth -= 1; index = rest.index(index, offsetBy: 2) }
                    else { index = rest.index(after: index) }
                }
                let whole = String(rest[start.lowerBound..<index])
                result += variable(for: whole).map { "{{state.\($0)}}" } ?? whole
                rest = rest[index...]
            }
            return result + rest
        }

        /// The key of the calculation in `text`, made when it is new; nil when it isn't one or names something the widget doesn't have.
        private mutating func variable(for text: String) -> String? {
            let formula = AIStackRepair.names(text).trimmingCharacters(in: .whitespaces)
            guard formula.contains(" "), StateMath.parse(formula) != nil else { return nil }
            let words = formula.split { " ()".contains($0) }.map(String.init)
            guard words.allSatisfy({ StateMath.operations[$0] != nil || StateMath.number($0) != nil || keys.contains(String($0.prefix { $0 != "." })) }) else { return nil }
            if let key = known[formula] { return key }
            let key = (1...99).lazy.map { "calc\($0)" }.first { name in !keys.contains(name) && !known.values.contains(name) } ?? "calc"
            known[formula] = key
            added.append(["key": .string(key), "formula": .string(formula)])
            return key
        }
    }

    // MARK: Words

    /// Words a tracker uses beside a number. A text of only these, written once for both languages, gets its Arabic here; a name or any
    /// other word stays as written.
    private static let arabic = [
        "cup": "كوب", "cups": "كوب", "glass": "كوب", "glasses": "كوب", "day": "يوم", "days": "يوم", "today": "اليوم", "week": "الأسبوع", "month": "الشهر",
        "done": "تم", "completed": "تم", "of": "من", "goal": "الهدف", "total": "المجموع", "best": "الأفضل", "streak": "على التوالي", "minute": "دقيقة",
        "minutes": "دقيقة", "min": "دقيقة", "hour": "ساعة", "hours": "ساعة", "step": "خطوة", "steps": "خطوة", "page": "صفحة", "pages": "صفحة",
        "habit": "عادة", "habits": "عادة", "time": "مرة", "times": "مرة", "left": "", "remaining": "",
    ]

    /// "{{state.cups.remaining}} cups left" → "باقي {{state.cups.remaining}} كوب"; nil when a word isn't known or there is none.
    static func arabic(_ text: String) -> String? {
        var result = "", word = "", words = 0, isLeft = false, depth = 0
        func flush() -> Bool {
            guard !word.isEmpty else { return true }
            guard let known = arabic[word.lowercased()] else { return false }
            if known.isEmpty { isLeft = true }
            result += known
            words += 1
            word = ""
            return true
        }
        for character in text {
            if depth == 0, character.isASCII, character.isLetter {
                word.append(character)
                continue
            }
            guard flush() else { return nil }
            if character == "{" { depth += 1 } else if character == "}" { depth = max(depth - 1, 0) }
            if depth == 0, character.isLetter { return nil }
            result.append(character)
        }
        guard flush() else { return nil }
        if words == 0 { return fraction(text) }
        let line = result.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
        return isLeft ? ("باقي " + line).trimmingCharacters(in: .whitespaces) : line
    }

    /// Half of "3 / 8" in a text of its own: beside its number on the other side, the stroke has to change ends. Digits alone are drawn
    /// from the left in both languages (ADR-010).
    private static func fraction(_ text: String) -> String? {
        let line = text.trimmingCharacters(in: .whitespaces)
        guard line.count > 1, line.filter({ $0 == "/" }).count == 1 else { return nil }
        if line.hasPrefix("/") { return line.dropFirst().trimmingCharacters(in: .whitespaces) + " /" }
        return line.hasSuffix("/") ? "/ " + line.dropLast().trimmingCharacters(in: .whitespaces) : nil
    }

    /// The texts of a layer and its children, in both languages.
    static func words(_ layers: JSONValue) -> JSONValue {
        switch layers {
        case .array(let items): return .array(items.map(words))
        case .object(var fields):
            for key in ["value", "text"] {
                guard let value = fields[key], let english = value.stringValue ?? value["en"]?.stringValue else { continue }
                if let written = value["ar"]?.stringValue, written != english { continue }
                if let translated = arabic(english) { fields[key] = ["en": .string(english), "ar": .string(translated)] }
            }
            for key in ["children", "spans"] { fields[key] = fields[key].map(words) }
            return .object(fields)
        default: return layers
        }
    }
}
