import Foundation

/// Reads the "version 1" widget format (theme, settings, state, computed, actions, layouts, refresh; `$` references, `op`
/// calculations, `List` and `when`) and writes the same widget as a native reply (ADR-060). A reply is that format when it has
/// `version` and `layouts` and no `specVersion`. The result then passes every check an AI reply passes. Data only: an
/// operation, node, command or property this converter doesn't know is refused with its path, never dropped.
/// Twin of `ReferenceFormat.kt`; both must produce `Fixtures/WidgetState/converted.json`.
enum ReferenceFormat {
    static func matches(_ root: [String: JSONValue]) -> Bool {
        root["version"] != nil && root["layouts"] != nil && root["specVersion"] == nil
    }

    static func convert(_ root: [String: JSONValue]) throws -> [String: JSONValue] {
        var reader = Reader(root)
        return try reader.convert()
    }

    static func refuse(_ path: String, _ message: String) -> AIValidationError { AIValidationError("\(path): \(message)") }

    /// `8`, `0.5`, `-2.25`: the same text on both platforms.
    static func plain(_ value: Double) -> String {
        let scaled = (abs(value) * 1_000_000).rounded()
        let whole = (scaled / 1_000_000).rounded(.down)
        var fraction = String(Int(scaled - whole * 1_000_000))
        fraction = String(repeating: "0", count: 6 - fraction.count) + fraction
        while fraction.hasSuffix("0") { fraction.removeLast() }
        return (value < 0 && scaled > 0 ? "-" : "") + String(Int(whole)) + (fraction.isEmpty ? "" : "." + fraction)
    }

    /// A number as JSON: whole numbers without a point, others with at most two decimals.
    static func json(_ value: Double) -> JSONValue {
        let cents = (value * 100).rounded()
        return cents.truncatingRemainder(dividingBy: 100) == 0 ? .int(Int(cents / 100)) : .number(cents / 100)
    }

    static func number(_ value: JSONValue?) -> Double? {
        switch value {
        case .int(let number)?: Double(number)
        case .number(let number)? where number.isFinite: number
        default: nil
        }
    }

    static func object(_ value: JSONValue?, _ path: String, allowed: Set<String>? = nil) throws -> [String: JSONValue] {
        guard case .object(let fields)? = value else { throw refuse(path, "must be an object") }
        if let allowed, let unknown = fields.keys.sorted().first(where: { !allowed.contains($0) }) { throw refuse(path + "." + unknown, "unknown property") }
        return fields
    }

    static func text(_ value: JSONValue?, _ path: String, limit: Int = 100) throws -> String {
        guard let text = value?.stringValue, !text.trimmingCharacters(in: .whitespaces).isEmpty, text.count <= limit, !text.contains("{{") else {
            throw refuse(path, "must be a plain text of at most \(limit) characters")
        }
        return text
    }

    /// A state key from any name.
    static func key(_ name: String) -> String {
        let safe = String(name.unicodeScalars.filter { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "_") })
        return Bindings.isValidKey(safe) && safe != "now" ? safe : "v" + safe
    }
}

extension ReferenceFormat {
    /// One row of a list setting. `key`: its yes/no variables start with it. `field`: the text field with its name.
    struct Item: Equatable {
        var list: String
        var key: String
        var field: String
    }

    struct Counter {
        var variable: StateVariable
        /// The number setting that is its goal.
        var goalSetting: String?
    }

    /// What an expression gives. Texts and colors may differ by condition: each choice holds when all its `when` parts do.
    enum Value {
        case number(StateMath.Node)
        case text([Choice])
    }

    struct Choice: Equatable {
        var when: [String]
        var text: String
    }

    struct Reader {
        let root: [String: JSONValue]
        var theme: [String: String] = [:]
        var settings: [String: [String: JSONValue]] = [:]
        var lists: [String: [Item]] = [:]
        var fields: [JSONValue] = []
        var counters: [String: Counter] = [:]
        var logs: [String] = []
        var states: [String: StateVariable] = [:]
        var order: [String] = []
        var computed: [String: JSONValue] = [:]
        var known: [String: Value] = [:]
        var active: Set<String> = []
        var actions: [String: [String: JSONValue]] = [:]
        var usedActions = Set<String>()
        var notes: [String] = []
        /// Formula text → the variable that calculates it.
        var formulas: [String: String] = [:]
        /// Day log and key → its yes/no variable.
        var flags: [String: String] = [:]

        init(_ root: [String: JSONValue]) { self.root = root }

        mutating func convert() throws -> [String: JSONValue] {
            _ = try object(.object(root), "$", allowed: ["version", "name", "theme", "settings", "state", "computed", "actions", "layouts", "refresh", "notDone"])
            guard number(root["version"]) == 1 else { throw refuse("$.version", "this app reads version 1; the file is from a newer format") }
            let name = try ReferenceFormat.text(root["name"], "$.name", limit: 60)
            let palette = try readTheme()
            try readRefresh()
            computed = try object(root["computed"] ?? [:], "$.computed")
            try readSettings()
            try readState()
            try readActions()
            for name in computed.keys.sorted() { _ = try reference("$computed.\(name)", nil, "$.computed.\(name)") }
            let layouts = try readLayouts(palette)
            if let unused = actions.keys.sorted().first(where: { !usedActions.contains($0) }) { throw refuse("$.actions.\(unused)", "no button uses this action") }
            guard states.count <= WidgetStates.maxVariables else { throw refuse("$.state", "needs \(states.count) variables; at most \(WidgetStates.maxVariables)") }
            let main = [SpecFamily.small, .medium, .large, .xlarge, .inline, .circular, .rectangular].first { layouts[$0] != nil } ?? .small
            var result: [String: JSONValue] = [
                "specVersion": 2, "name": ["en": .string(name), "ar": .string(name)], "family": .string(main.rawValue), "theme": "dark",
                "palette": .object(palette.colors.mapValues { .string($0) }), "background": ["type": "solid", "color": "@bg"],
                "fields": .array(fields), "state": .array(try order.compactMap { states[$0] }.map(Self.json)),
                "layers": .array(layouts[main] ?? []),
                "wiring": .array(notes.map { ["element": .string($0), "shows": .null, "tap": .null, "states": .null, "decorative": .string($0)] }),
            ]
            let others = layouts.filter { $0.key != main }
            result["sizes"] = .object(Dictionary(uniqueKeysWithValues: others.map { ($0.key.rawValue, ["layers": .array($0.value)]) }))
            return result
        }

        private static func json(_ variable: StateVariable) throws -> JSONValue {
            var result: [String: JSONValue] = ["key": .string(variable.key), "initial": ReferenceFormat.json(variable.initial), "reset": .string(variable.reset.rawValue)]
            if let min = variable.min { result["min"] = ReferenceFormat.json(min) }
            if let max = variable.max { result["max"] = ReferenceFormat.json(max) }
            if let goal = variable.goal { result["goal"] = ReferenceFormat.json(goal) }
            if let formula = variable.formula { result["formula"] = .string(formula) }
            if let type = variable.type { result["type"] = .string(type.rawValue) }
            return .object(result)
        }

        mutating func add(_ variable: StateVariable) {
            order.append(variable.key)
            states[variable.key] = variable
        }

        // MARK: Theme, refresh

        struct Palette {
            var colors: [String: String]
            /// Theme names that became `@bg`, `@fg`, `@accent`.
            var tokens: [String: String]
        }

        private mutating func readTheme() throws -> Palette {
            let names = try object(root["theme"], "$.theme")
            var differs = false
            for (name, value) in names.sorted(by: { $0.key < $1.key }) {
                let path = "$.theme.\(name)"
                let pair = try object(value, path, allowed: ["light", "dark"])
                for scheme in ["light", "dark"] {
                    guard let hex = pair[scheme]?.stringValue, hex.hasPrefix("#"), hex.count == 7, HexColor.parse(hex) != nil else {
                        throw refuse(path + "." + scheme, "must be a #RRGGBB color")
                    }
                }
                differs = differs || pair["light"] != pair["dark"]
                theme[name] = pair["dark"]?.stringValue?.uppercased()
            }
            func pick(_ wanted: [String], not taken: [String]) throws -> String {
                if let name = wanted.first(where: { theme[$0] != nil && !taken.contains($0) }) { return name }
                guard let name = theme.keys.sorted().first(where: { !taken.contains($0) }) else { throw refuse("$.theme", "needs at least a ground, an ink and an accent color") }
                return name
            }
            let ground = try pick(["ground", "background", "bg", "surface"], not: [])
            let ink = try pick(["ink", "text", "fg", "foreground"], not: [ground])
            let accent = try pick(["accent", "primary", "tint"], not: [ground, ink])
            if differs { notes.append("The file has light and dark colors; the widget uses the dark ones, and the editor changes them") }
            return Palette(colors: ["bg": theme[ground] ?? "", "fg": theme[ink] ?? "", "accent": theme[accent] ?? ""],
                           tokens: [ground: "@bg", ink: "@fg", accent: "@accent"])
        }

        private func readRefresh() throws {
            guard let value = root["refresh"] else { return }
            guard case .array(let items) = value else { throw refuse("$.refresh", "must be a list") }
            // Days start again by themselves here (a midnight entry is always scheduled).
            for (index, item) in items.enumerated() where item != "midnight" { throw refuse("$.refresh[\(index)]", "only \"midnight\" is known") }
        }

        // MARK: Settings, state, actions

        private mutating func readSettings() throws {
            for (name, value) in try object(root["settings"] ?? [:], "$.settings").sorted(by: { $0.key < $1.key }) {
                let path = "$.settings.\(name)"
                let setting = try object(value, path, allowed: ["title", "type", "default"])
                let title = try setting["title"].map { try ReferenceFormat.text($0, path + ".title", limit: 60) } ?? name
                settings[name] = setting
                switch setting["type"]?.stringValue {
                case "number":
                    guard let number = number(setting["default"]), abs(number) <= StateProgram.limit else { throw refuse(path + ".default", "must be a number") }
                case "text":
                    addField(key(name), title, try ReferenceFormat.text(setting["default"], path + ".default"))
                case "list":
                    guard case .array(let items)? = setting["default"], (1...12).contains(items.count) else { throw refuse(path + ".default", "must be a list of 1 to 12 names") }
                    lists[name] = try items.enumerated().map { index, item in
                        let text = try ReferenceFormat.text(item, path + ".default[\(index)]")
                        let row = Item(list: name, key: key(name) + "\(index + 1)", field: key(name) + "\(index + 1)Name")
                        addField(row.field, "\(title) \(index + 1)", text)
                        return row
                    }
                default: throw refuse(path + ".type", "use number, text or list")
                }
            }
        }

        private mutating func addField(_ key: String, _ title: String, _ value: String) {
            fields.append(["key": .string(key), "type": "text", "label": ["en": .string(title), "ar": .string(title)], "default": .string(value)])
        }

        private mutating func readState() throws {
            for (name, value) in try object(root["state"], "$.state").sorted(by: { $0.key < $1.key }) {
                let path = "$.state.\(name)"
                let item = try object(value, path, allowed: ["type", "default", "min", "max", "reset"])
                switch item["type"]?.stringValue {
                case "dayLog":
                    if let extra = item.keys.sorted().first(where: { $0 != "type" }) { throw refuse(path + "." + extra, "a dayLog has only a type") }
                    logs.append(name)
                case "counter":
                    for limit in ["default", "min", "max"] where item[limit] != nil && number(item[limit]) == nil { throw refuse(path + "." + limit, "must be a number") }
                    guard let reset = StateVariable.Reset(rawValue: item["reset"]?.stringValue ?? "never"), reset != .custom else {
                        throw refuse(path + ".reset", "use daily, weekly, monthly or never")
                    }
                    var counter = Counter(variable: StateVariable(key: key(name), initial: number(item["default"]) ?? 0, min: number(item["min"]),
                                                                  max: number(item["max"]), reset: reset))
                    if let setting = goalSetting(of: name), let goal = number(settings[setting]?["default"]) {
                        guard goal > max(0, counter.variable.min ?? 0), goal <= counter.variable.max ?? StateProgram.limit else {
                            throw refuse("$.settings.\(setting).default", "the goal of \"\(name)\" must be above zero and its min, and within its max")
                        }
                        counter.goalSetting = setting
                        counter.variable.goal = goal
                    }
                    counters[name] = counter
                    guard states[counter.variable.key] == nil else { throw refuse(path, "two names become the same key") }
                    add(counter.variable)
                default: throw refuse(path + ".type", "use counter or dayLog")
                }
            }
        }

        /// The one number setting this counter is measured against anywhere in the file (and no other counter is).
        private func goalSetting(of counter: String) -> String? {
            var pairs: [String: Set<String>] = [:]
            func scan(_ value: JSONValue) {
                switch value {
                case .array(let items): items.forEach(scan)
                case .object(let fields):
                    if case .array(let args)? = fields["args"], let name = fields["op"]?.stringValue, ["sub", "div", "gte", "gt", "lt", "eq"].contains(name) {
                        let texts = args.compactMap(\.stringValue)
                        if let state = texts.first(where: { $0.hasPrefix("$state.") }), let setting = texts.first(where: { $0.hasPrefix("$settings.") }) {
                            pairs[String(setting.dropFirst(10)), default: []].insert(String(state.dropFirst(7)))
                        }
                    }
                    fields.values.forEach(scan)
                default: break
                }
            }
            scan(.object(root))
            let mine = pairs.filter { $0.value == [counter] && settings[$0.key]?["type"] == "number" }.keys.sorted()
            return mine.count == 1 ? mine[0] : nil
        }

        private mutating func readActions() throws {
            for (name, value) in try object(root["actions"] ?? [:], "$.actions") {
                let path = "$.actions.\(name)"
                let action = try object(value, path, allowed: ["do", "target", "by"])
                guard let command = action["do"]?.stringValue, ["increment", "set", "reset", "toggleDay"].contains(command) else {
                    throw refuse(path + ".do", "use increment, set, reset or toggleDay")
                }
                let target = action["target"]?.stringValue ?? ""
                guard command == "toggleDay" ? logs.contains(target) : counters[target] != nil else {
                    throw refuse(path + ".target", "\"\(target)\" is not a \(command == "toggleDay" ? "dayLog" : "counter") in \"state\"")
                }
                if command != "increment", action["by"] != nil { throw refuse(path + ".by", "only increment has it") }
                actions[name] = action
            }
        }

        private func object(_ value: JSONValue?, _ path: String, allowed: Set<String>? = nil) throws -> [String: JSONValue] {
            try ReferenceFormat.object(value, path, allowed: allowed)
        }

        private func refuse(_ path: String, _ message: String) -> AIValidationError { ReferenceFormat.refuse(path, message) }
        private func number(_ value: JSONValue?) -> Double? { ReferenceFormat.number(value) }
        private func key(_ name: String) -> String { ReferenceFormat.key(name) }

        /// The yes/no variable of one key in a day log.
        mutating func flag(_ log: String, _ name: String) -> String {
            if let flag = flags[log + "." + name] { return flag }
            let flag = freeKey(logs.count > 1 ? key(log) + "_" + name : name)
            flags[log + "." + name] = flag
            add(StateVariable(key: flag, reset: .daily, type: .flag))
            return flag
        }
    }
}
