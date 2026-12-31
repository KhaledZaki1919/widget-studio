import Foundation

/// Calculated variables (ADR-059): prefix operations over other variables, their readings and plain numbers, such as
/// `max 0 (sub cups.goal cups)` or `left water walk read`. Data only; every edge is checked before anything runs, and
/// an `if` then calculates only the branch it takes. Twin of `StateMath` in Kotlin.
public enum StateMath {
    indirect enum Node: Equatable, Sendable {
        case number(Double)
        /// A variable, or one reading of it (`cups.goal`).
        case reference(String, String)
        case call(String, [Node])
    }

    static let maxBytes = 256
    static let maxNodes = 48
    static let maxDepth = 8

    /// How many operands each operation takes.
    static let operations: [String: ClosedRange<Int>] = [
        "add": 2...2, "sub": 2...2, "mul": 2...2, "div": 2...2, "mod": 2...2,
        "gt": 2...2, "gte": 2...2, "lt": 2...2, "lte": 2...2, "eq": 2...2, "neq": 2...2,
        "and": 2...24, "or": 2...24, "not": 1...1,
        "round": 1...1, "floor": 1...1, "ceil": 1...1, "abs": 1...1,
        "sum": 1...24, "avg": 1...24, "min": 1...24, "max": 1...24, "left": 1...24, "count": 1...24,
        "if": 3...3,
    ]

    /// Plain decimals only, so both platforms read the same numbers.
    static func number(_ text: String) -> Double? {
        let digits = text.hasPrefix("-") ? text.dropFirst() : Substring(text)
        let parts = digits.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count), parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy { ("0"..."9").contains($0) } }),
              let value = Double(text), abs(value) <= StateProgram.limit else { return nil }
        return value
    }

    static func parse(_ formula: String) -> Node? {
        guard formula.utf8.count <= maxBytes else { return nil }
        var tokens: [String] = []
        for word in formula.split(separator: " ") {
            var rest = word
            while rest.hasPrefix("(") { tokens.append("("); rest = rest.dropFirst() }
            var closing = 0
            while rest.hasSuffix(")") { closing += 1; rest = rest.dropLast() }
            if !rest.isEmpty { tokens.append(String(rest)) }
            tokens += Array(repeating: ")", count: closing)
        }
        guard tokens.count <= maxNodes * 2 else { return nil }
        var position = 0
        var nodes = 0
        /// The operands up to the end of this operation.
        func call(depth: Int) -> Node? {
            guard depth <= maxDepth, position < tokens.count, let allowed = operations[tokens[position]] else { return nil }
            let name = tokens[position]
            position += 1
            var arguments: [Node] = []
            while position < tokens.count, tokens[position] != ")" {
                nodes += 1
                guard nodes <= maxNodes else { return nil }
                if tokens[position] == "(" {
                    position += 1
                    guard let inner = call(depth: depth + 1), position < tokens.count, tokens[position] == ")" else { return nil }
                    arguments.append(inner)
                } else if let value = number(tokens[position]) {
                    arguments.append(.number(value))
                } else {
                    guard let reference = reference(tokens[position]) else { return nil }
                    arguments.append(reference)
                }
                position += 1
            }
            return allowed.contains(arguments.count) ? .call(name, arguments) : nil
        }
        guard let root = call(depth: 1), position == tokens.count else { return nil }
        return root
    }

    private static func reference(_ text: String) -> Node? {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard (1...2).contains(parts.count), StateProgram.isValidKey(parts[0]) else { return nil }
        if parts.count == 2, StateReading.kind(parts[1]) != .number { return nil }
        return .reference(parts[0], parts.count == 2 ? parts[1] : "")
    }

    /// Every (variable, reading) a formula names, in every branch.
    static func references(_ node: Node) -> [(key: String, reading: String)] {
        switch node {
        case .number: []
        case .reference(let key, let reading): [(key, reading)]
        case .call(_, let arguments): arguments.flatMap(references)
        }
    }

    /// What is wrong with a widget's formulas before anything runs: (variable index, message).
    public static func problems(_ variables: [StateVariable]) -> [(index: Int, message: String)] {
        var problems: [(Int, String)] = []
        var edges: [String: [String]] = [:]
        for (index, variable) in variables.enumerated() {
            guard let formula = variable.formula else { continue }
            guard let node = parse(formula) else {
                problems.append((index, "write one operation and its values, like \"sub cups.goal cups\" or \"max 0 (sub 8 cups)\"; operations: "
                    + operations.keys.sorted().joined(separator: " ")))
                continue
            }
            let references = references(node)
            for reference in references {
                guard let target = variables.first(where: { $0.key == reference.key }) else {
                    problems.append((index, "\"\(reference.key)\" is missing from \"state\""))
                    continue
                }
                if let problem = StateReading.problem(reference.reading, of: target) { problems.append((index, problem)) }
            }
            edges[variable.key] = references.map(\.key)
        }
        var done = Set<String>()
        func cycles(_ key: String, _ path: Set<String>) -> Bool {
            if path.contains(key) { return true }
            guard !done.contains(key), let next = edges[key] else { return false }
            if next.contains(where: { cycles($0, path.union([key])) }) { return true }
            done.insert(key)
            return false
        }
        for (index, variable) in variables.enumerated() where edges[variable.key] != nil {
            if cycles(variable.key, []) { problems.append((index, "\"\(variable.key)\" depends on itself")) }
        }
        return problems
    }

    /// The value of `node`; `read` answers a reference. nil when an operand is missing or a result is out of range.
    static func value(_ node: Node, _ read: (String, String) -> Double?) -> Double? {
        switch node {
        case .number(let number): return number
        case .reference(let key, let reading): return read(key, reading).flatMap(bounded)
        case .call("if", let arguments):
            guard let test = value(arguments[0], read) else { return nil }
            return value(arguments[test != 0 ? 1 : 2], read)
        case .call(let name, let arguments):
            var values: [Double] = []
            for argument in arguments {
                guard let value = value(argument, read) else { return nil }
                // Something with a goal is done at its goal: 2 cups of 8 are still left.
                if ["left", "count"].contains(name), case .reference(let key, "") = argument, let goal = read(key, "goal"), goal > 0 {
                    values.append(value >= goal ? 1 : 0)
                } else {
                    values.append(value)
                }
            }
            return calculate(name, values).flatMap(bounded)
        }
    }

    private static func bounded(_ value: Double) -> Double? {
        value.isFinite && abs(value) <= StateVariable.dateLimit ? value : nil
    }

    private static func calculate(_ name: String, _ values: [Double]) -> Double? {
        let first = values[0]
        switch name {
        case "add", "sum": return values.reduce(0, +)
        case "avg": return values.reduce(0, +) / Double(values.count)
        case "min": return values.min()
        case "max": return values.max()
        case "left": return Double(values.filter { $0 == 0 }.count)
        case "count": return Double(values.filter { $0 != 0 }.count)
        case "round": return (first + 0.5).rounded(.down)
        case "floor": return first.rounded(.down)
        case "ceil": return first.rounded(.up)
        case "abs": return abs(first)
        case "not": return first == 0 ? 1 : 0
        case "and": return values.allSatisfy { $0 != 0 } ? 1 : 0
        case "or": return values.contains { $0 != 0 } ? 1 : 0
        default: return binary(name, first, values[1])
        }
    }

    /// Dividing by zero gives zero: a widget shows "0", never a broken value.
    private static func binary(_ name: String, _ left: Double, _ right: Double) -> Double? {
        switch name {
        case "sub": return left - right
        case "mul": return left * right
        case "div": return right == 0 ? 0 : left / right
        case "mod": return right == 0 ? 0 : left - right * (left / right).rounded(.down)
        case "gt": return left > right ? 1 : 0
        case "gte": return left >= right ? 1 : 0
        case "lt": return left < right ? 1 : 0
        case "lte": return left <= right ? 1 : 0
        case "eq": return left == right ? 1 : 0
        case "neq": return left != right ? 1 : 0
        default: return nil
        }
    }
}
