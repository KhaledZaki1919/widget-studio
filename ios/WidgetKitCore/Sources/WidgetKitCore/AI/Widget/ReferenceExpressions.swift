import Foundation

/// The `$` references and `{op, args}` calculations of the version 1 format (`ReferenceFormat`), as native formulas,
/// bindings and conditions.
extension ReferenceFormat.Reader {
    typealias Item = ReferenceFormat.Item
    typealias Value = ReferenceFormat.Value
    typealias Choice = ReferenceFormat.Choice

    static let maxDepth = 12
    static let maxChoices = 8

    mutating func evaluate(_ value: JSONValue, _ item: Item?, _ path: String, depth: Int = 0) throws -> Value {
        guard depth <= Self.maxDepth else { throw ReferenceFormat.refuse(path, "nested too deeply") }
        if let number = ReferenceFormat.number(value) {
            guard abs(number) <= StateProgram.limit else { throw ReferenceFormat.refuse(path, "out of range") }
            return .number(.number(number))
        }
        if case .bool(let flag) = value { return .number(.number(flag ? 1 : 0)) }
        if let text = value.stringValue {
            if text.hasPrefix("$$") { return .text([Choice(when: [], text: try literal(String(text.dropFirst()), path))]) }
            if text.hasPrefix("$") { return try reference(text, item, path, depth: depth) }
            return .text([Choice(when: [], text: try literal(text, path))])
        }
        let call = try ReferenceFormat.object(value, path, allowed: ["op", "args"])
        guard let name = call["op"]?.stringValue, case .array(let args)? = call["args"] else { throw ReferenceFormat.refuse(path, "needs \"op\" and \"args\"") }
        return try operation(name, args, item, path, depth)
    }

    private func literal(_ text: String, _ path: String) throws -> String {
        guard !text.contains("{{"), text.count <= 200 else { throw ReferenceFormat.refuse(path, "plain text only, at most 200 characters") }
        return text
    }

    mutating func reference(_ text: String, _ item: Item?, _ path: String, depth: Int = 0) throws -> Value {
        let parts = text.dropFirst().split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2 else { throw ReferenceFormat.refuse(path, "unknown reference \(text)") }
        let name = parts[1]
        switch parts[0] {
        case "state":
            if let counter = counters[name] { return .number(.reference(counter.variable.key, "")) }
            if logs.contains(name) { throw ReferenceFormat.refuse(path, "\(text) is a day log: read it with doneToday, streak or leftToday") }
        case "settings":
            if let value = setting(name) { return value }
            if lists[name] != nil { throw ReferenceFormat.refuse(path, "\(text) is a list: show it with a List or count it with leftToday") }
        case "theme":
            if let color = theme[name] { return .text([Choice(when: [], text: color)]) }
        case "item":
            if let item, name == "name" { return .text([Choice(when: [], text: "{{field.\(item.field)}}")]) }
            if item == nil { throw ReferenceFormat.refuse(path, "\(text) only works inside a List") }
        case "computed":
            if let value = known[name] { return value }
            if let expression = computed[name] {
                guard active.insert(name).inserted else { throw ReferenceFormat.refuse("$.computed.\(name)", "depends on itself") }
                let value = try evaluate(expression, nil, "$.computed.\(name)", depth: depth + 1)
                active.remove(name)
                known[name] = named(value, name)
                return known[name] ?? value
            }
        default: break
        }
        throw ReferenceFormat.refuse(path, "unknown reference \(text)")
    }

    private mutating func setting(_ name: String) -> Value? {
        if let value = known["settings." + name] { return value }
        guard let setting = settings[name] else { return nil }
        if setting["type"] == "text" { return .text([Choice(when: [], text: "{{field.\(ReferenceFormat.key(name))}}")]) }
        guard setting["type"] == "number", let number = ReferenceFormat.number(setting["default"]) else { return nil }
        if let counter = counters.values.first(where: { $0.goalSetting == name }) { return .number(.reference(counter.variable.key, "goal")) }
        // A number no counter is measured against: a value of its own, which the editor changes.
        let key = freeKey(ReferenceFormat.key(name))
        add(StateVariable(key: key, initial: number))
        let value = Value.number(.reference(key, ""))
        known["settings." + name] = value
        return value
    }

    /// A calculation with a name of its own keeps it in the editor's list.
    private mutating func named(_ value: Value, _ name: String) -> Value {
        guard case .number(let node) = value, case .call = node else { return value }
        return .number(.reference(variable(for: node, name: name), ""))
    }

    /// The calculated variable for a node.
    mutating func variable(for node: StateMath.Node, name: String? = nil) -> String {
        let formula = Self.formula(node, isRoot: true)
        if let known = formulas[formula] { return known }
        let key = freeKey(ReferenceFormat.key(name ?? "calc\(formulas.count + 1)"))
        formulas[formula] = key
        add(StateVariable(key: key, formula: formula))
        return key
    }

    func freeKey(_ wanted: String) -> String {
        var key = wanted
        var count = 2
        while states[key] != nil {
            key = wanted + "\(count)"
            count += 1
        }
        return key
    }

    static func formula(_ node: StateMath.Node, isRoot: Bool = false) -> String {
        switch node {
        case .number(let number): return ReferenceFormat.plain(number)
        case .reference(let key, let reading): return reading.isEmpty ? key : key + "." + reading
        case .call(let name, let arguments):
            let text = ([name] + arguments.map { formula($0) }).joined(separator: " ")
            return isRoot ? text : "(" + text + ")"
        }
    }

    // MARK: Operations

    private static let arithmetic: Set<String> = ["add", "sub", "mul", "div", "min", "max", "round", "eq", "gt", "gte", "lt", "and", "or", "not"]

    private mutating func operation(_ name: String, _ args: [JSONValue], _ item: Item?, _ path: String, _ depth: Int) throws -> Value {
        func argument(_ index: Int) -> String { path + ".args[\(index)]" }
        switch name {
        case "doneToday", "streak":
            guard args.count == 2, let log = args[0].stringValue, log.hasPrefix("$state."), logs.contains(String(log.dropFirst(7))) else {
                throw ReferenceFormat.refuse(path, "\(name) needs a day log and a key")
            }
            let flag = flag(String(log.dropFirst(7)), try logKey(args[1], item, argument(1)))
            return .number(.reference(flag, name == "streak" ? "streak" : ""))
        case "leftToday":
            guard args.count == 2, let log = args[0].stringValue, log.hasPrefix("$state."), logs.contains(String(log.dropFirst(7))),
                  let list = args[1].stringValue, list.hasPrefix("$settings."), let items = lists[String(list.dropFirst(10))] else {
                throw ReferenceFormat.refuse(path, "leftToday needs a day log and a list setting")
            }
            return .number(.call("left", items.map { .reference(flag(String(log.dropFirst(7)), $0.key), "") }))
        case "concat":
            var choices = [Choice(when: [], text: "")]
            for (index, arg) in args.enumerated() {
                choices = try joined(choices, try self.choices(arg, item, argument(index), depth: depth + 1), argument(index)) { $0 + $1 }
            }
            return .text(choices)
        case "if":
            guard args.count == 3 else { throw ReferenceFormat.refuse(path, "if needs a condition and two values") }
            let test = try numeric(args[0], item, argument(0), depth: depth + 1)
            let yes = try evaluate(args[1], item, argument(1), depth: depth + 1), no = try evaluate(args[2], item, argument(2), depth: depth + 1)
            if case .number(let yes) = yes, case .number(let no) = no { return .number(.call("if", [test, yes, no])) }
            let condition = condition(test)
            let choices = asChoices(yes).map { Choice(when: [condition] + $0.when, text: $0.text) }
                + asChoices(no).map { Choice(when: [Self.opposite(condition)] + $0.when, text: $0.text) }
            guard choices.count <= Self.maxChoices else { throw ReferenceFormat.refuse(path, "too many cases") }
            return .text(choices)
        case _ where Self.arithmetic.contains(name):
            let values = try args.enumerated().map { try numeric($0.element, item, argument($0.offset), depth: depth + 1) }
            guard let allowed = StateMath.operations[name], allowed.contains(values.count) else { throw ReferenceFormat.refuse(path + ".args", "\(name) can't take \(values.count) values") }
            return .number(simplified(name, values))
        default: throw ReferenceFormat.refuse(path + ".op", "unknown operation \"\(name)\"")
        }
    }

    /// `$item.key`, or a plain key of its own.
    mutating func logKey(_ value: JSONValue, _ item: Item?, _ path: String) throws -> String {
        guard let text = value.stringValue else { throw ReferenceFormat.refuse(path, "needs a key") }
        if text == "$item.key", let item { return item.key }
        guard !text.hasPrefix("$"), !text.isEmpty else { throw ReferenceFormat.refuse(path, "use \"$item.key\" inside a List, or a plain key") }
        return ReferenceFormat.key(text)
    }

    /// The two calculations every tracker has, as the readings the editor and the ring know.
    private func simplified(_ name: String, _ values: [StateMath.Node]) -> StateMath.Node {
        if values.count == 2, case .number(let limit) = values[0], case .call(let inner, let parts) = values[1], parts.count == 2 {
            if name == "max", limit == 0, inner == "sub", case .reference(let key, "goal") = parts[0], parts[1] == .reference(key, "") { return .reference(key, "remaining") }
            if name == "min", limit == 1, inner == "div", case .reference(let key, "") = parts[0], parts[1] == .reference(key, "goal"),
               counters.values.contains(where: { $0.variable.key == key && ($0.variable.min ?? 0) == 0 }) { return .reference(key, "progress") }
        }
        return .call(name, values)
    }

    mutating func numeric(_ value: JSONValue, _ item: Item?, _ path: String, depth: Int = 0) throws -> StateMath.Node {
        guard case .number(let node) = try evaluate(value, item, path, depth: depth) else { throw ReferenceFormat.refuse(path, "needs a number, not a text") }
        return node
    }

    /// A value as text, by condition.
    mutating func choices(_ value: JSONValue, _ item: Item?, _ path: String, depth: Int = 0) throws -> [Choice] {
        asChoices(try evaluate(value, item, path, depth: depth))
    }

    private mutating func asChoices(_ value: Value) -> [Choice] {
        switch value {
        case .text(let choices): choices
        case .number(.number(let number)): [Choice(when: [], text: ReferenceFormat.plain(number))]
        case .number(let node): [Choice(when: [], text: binding(node))]
        }
    }

    mutating func binding(_ node: StateMath.Node) -> String {
        if case .reference(let key, let reading) = node { return "{{state." + key + (reading.isEmpty ? "" : "." + reading) + "}}" }
        return "{{state." + variable(for: node) + "}}"
    }

    /// A `when` that holds while the node isn't zero.
    mutating func condition(_ node: StateMath.Node) -> String {
        if case .call("not", let inner) = node { return Self.opposite(condition(inner[0])) }
        return binding(node)
    }

    static func opposite(_ condition: String) -> String { condition.hasPrefix("!") ? String(condition.dropFirst()) : "!" + condition }

    /// Every pair of cases that can hold together.
    func joined(_ first: [Choice], _ second: [Choice], _ path: String, _ join: (String, String) -> String) throws -> [Choice] {
        var result: [Choice] = []
        for left in first {
            for right in second where !left.when.contains(where: { right.when.contains(Self.opposite($0)) }) {
                result.append(Choice(when: left.when + right.when.filter { !left.when.contains($0) }, text: join(left.text, right.text)))
            }
        }
        guard result.count <= Self.maxChoices else { throw ReferenceFormat.refuse(path, "too many cases") }
        return result
    }
}
