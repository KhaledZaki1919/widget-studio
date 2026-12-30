import Foundation

/// ADR-058: a widget's own memory. A spec declares variables (`state`), shows them with
/// `{{state.<key>}}` and changes them with the action `state.run`, whose `arg` holds commands such as
/// `water += 1` or `done = !done; total += 1`. Data only: no code runs, every value stays in its limits.
/// Twin of `WidgetState.kt`; both run `Fixtures/WidgetState/vectors.json`.
public struct StateVariable: Codable, Sendable, Equatable {
    public enum Reset: String, Codable, Sendable, CaseIterable { case never, daily, weekly, monthly }

    public var key: String
    public var initial: Double
    public var min: Double?
    public var max: Double?
    public var goal: Double?
    public var formula: String?
    /// `daily`: back to `initial` when the day changes.
    public var reset: Reset

    public init(key: String, initial: Double = 0, min: Double? = nil, max: Double? = nil, reset: Reset = .never, goal: Double? = nil) {
        self.key = key
        self.initial = initial
        self.min = min
        self.max = max
        self.goal = goal
        self.reset = reset
    }

    enum CodingKeys: String, CodingKey { case key, initial, min, max, reset, goal, formula }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        key = try values.decode(String.self, forKey: .key)
        initial = try values.decodeIfPresent(Double.self, forKey: .initial) ?? 0
        min = try values.decodeIfPresent(Double.self, forKey: .min)
        max = try values.decodeIfPresent(Double.self, forKey: .max)
        formula = try values.decodeIfPresent(String.self, forKey: .formula)
        goal = try values.decodeIfPresent(Double.self, forKey: .goal)
        reset = try values.decodeIfPresent(Reset.self, forKey: .reset) ?? .never
    }

    func clamped(_ value: Double) -> Double {
        let low = Swift.max(value, min ?? -StateProgram.limit)
        return Swift.min(low, max ?? StateProgram.limit)
    }

    /// The share of the way from `min` (0) to `max`; nil without a `max`.
    func progress(_ value: Double) -> Double? {
        let low = min ?? 0
        guard let max = goal ?? max, max > low else { return nil }
        return Swift.min(Swift.max((value - low) / (max - low), 0), 1)
    }
}

/// The commands of one tap.
public struct StateProgram: Sendable, Equatable {
    enum Operand: Sendable, Equatable {
        case number(Double)
        case variable(String)
        /// `!key`: 1 when the variable is 0, else 0.
        case not(String)
    }

    struct Command: Sendable, Equatable {
        var key: String
        /// `=`, `+=` or `-=`.
        var symbol: String
        var operand: Operand
    }

    public static func isValidKey(_ key: String) -> Bool {
        guard let first = key.unicodeScalars.first, CharacterSet.letters.contains(first) else { return false }
        return key.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "_") }
    }

    static let maxCommands = 8
    static let limit = 1_000_000_000.0

    var commands: [Command]

    var targets: Set<String> { Set(commands.map(\.key)) }

    /// Every variable the commands name.
    var keys: Set<String> {
        Set(commands.flatMap { command -> [String] in
            switch command.operand {
            case .number: [command.key]
            case .variable(let other), .not(let other): [command.key, other]
            }
        })
    }

    public init?(_ text: String) {
        let parts = text.split(separator: ";", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        guard !parts.isEmpty, parts.count <= Self.maxCommands else { return nil }
        var commands: [Command] = []
        for part in parts {
            guard let command = Self.command(part) else { return nil }
            commands.append(command)
        }
        self.commands = commands
    }

    private static func command(_ text: String) -> Command? {
        guard let equals = text.firstIndex(of: "=") else { return nil }
        var left = String(text[..<equals])
        var symbol = "="
        if let last = left.last, last == "+" || last == "-" {
            symbol = "\(last)="
            left.removeLast()
        }
        let key = left.trimmingCharacters(in: .whitespaces)
        let right = text[text.index(after: equals)...].trimmingCharacters(in: .whitespaces)
        guard isValidKey(key) else { return nil }
        if isNumber(right), let number = Double(right), number.isFinite, abs(number) <= limit { return Command(key: key, symbol: symbol, operand: .number(number)) }
        if right.hasPrefix("!") {
            let other = right.dropFirst().trimmingCharacters(in: .whitespaces)
            return isValidKey(other) ? Command(key: key, symbol: symbol, operand: .not(other)) : nil
        }
        return isValidKey(right) ? Command(key: key, symbol: symbol, operand: .variable(right)) : nil
    }

    /// Plain decimals only, so both platforms read the same numbers.
    private static func isNumber(_ text: String) -> Bool {
        let digits = text.hasPrefix("-") ? text.dropFirst() : Substring(text)
        let parts = digits.split(separator: ".", omittingEmptySubsequences: false)
        return (1...2).contains(parts.count) && parts.allSatisfy { !$0.isEmpty && $0.allSatisfy { ("0"..."9").contains($0) } }
    }

    /// The values after the commands, in order. A missing operand invalidates the transaction.
    func run(on start: [String: Double], variables: [StateVariable]) -> [String: Double] {
        guard keys.isSubset(of: Set(start.keys)), keys.isSubset(of: Set(variables.map(\.key))) else { return start }
        let derived = Set(variables.filter { $0.formula != nil }.map(\.key))
        guard targets.isDisjoint(with: derived) else { return start }
        var values = start
        for command in commands {
            guard let variable = variables.first(where: { $0.key == command.key }), let current = values[command.key] else { continue }
            let operand: Double
            switch command.operand {
            case .number(let number): operand = number
            case .variable(let other):
                guard let value = values[other] else { continue }
                operand = value
            case .not(let other):
                guard let value = values[other] else { continue }
                operand = value == 0 ? 1 : 0
            }
            switch command.symbol {
            case "+=": values[command.key] = variable.clamped(current + operand)
            case "-=": values[command.key] = variable.clamped(current - operand)
            default: values[command.key] = variable.clamped(operand)
            }
            if !derived.isEmpty {
                guard let next = StateMath.resolve(variables, values) else { return start }
                values = next
            }
        }
        return values
    }
}

/// The saved values of every widget: `scope` is the saved design's id, or the template's. Two widgets
/// that show the same design share its values; a duplicate has its own.
public struct WidgetStates: Codable, Sendable, Equatable {
    public struct Stored: Codable, Sendable, Equatable {
        public var value: Double
        /// `yyyy-MM-dd` of the tap that wrote it.
        public var day: String
        public var history: [String: Double]?
    }

    public var scopes: [String: [String: Stored]] = [:]

    public static let cacheName = "widget-state"

    public init() {}

    static func day(_ date: Date, zone: TimeZone) -> String {
        let parts = calendar(zone).dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    static func calendar(_ zone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = zone
        return calendar
    }

    public func value(of variable: StateVariable, scope: String, on date: Date, zone: TimeZone) -> Double {
        let initial = variable.clamped(variable.initial)
        guard let stored = scopes[scope]?[variable.key] else { return initial }
        let today = Self.day(date, zone: zone)
        if variable.reset == .never || stored.day == today { return variable.clamped(stored.value) }
        switch variable.reset {
        case .daily: return variable.clamped(stored.history?[today] ?? initial)
        case .monthly: return stored.day.prefix(7) == today.prefix(7) ? variable.clamped(stored.value) : initial
        case .weekly:
            guard let start = Self.calendar(zone).dateInterval(of: .weekOfYear, for: date),
                  stored.day >= Self.day(start.start, zone: zone), stored.day < Self.day(start.end, zone: zone) else { return initial }
            return variable.clamped(stored.value)
        case .never: return variable.clamped(stored.value)
        }
    }

    public func metric(_ part: String, variable: StateVariable, scope: String, date: Date, zone: TimeZone, variables: [StateVariable] = []) -> Double? {
        var current = value(of: variable, scope: scope, on: date, zone: zone)
        if variable.formula != nil {
            let raw = Dictionary(variables.map { ($0.key, value(of: $0, scope: scope, on: date, zone: zone)) }, uniquingKeysWith: { first, _ in first })
            guard let result = StateMath.resolve(variables, raw)?[variable.key] else { return nil }
            current = result
        }
        let target = variable.goal ?? variable.max
        switch part {
        case "": return current
        case "goal": return target
        case "remaining": return target.map { max(0, $0 - current) }
        case "progress": return variable.progress(current)
        default: break
        }
        guard variable.reset == .daily else { return nil }
        let calendar = Self.calendar(zone)
        let stored = scopes[scope]?[variable.key]
        func completed(_ offset: Int) -> Bool {
            guard let stored, let dayDate = calendar.date(byAdding: .day, value: -offset, to: date) else { return false }
            let day = Self.day(dayDate, zone: zone)
            let amount = stored.day == day ? stored.value : stored.history?[day] ?? 0
            return amount >= (variable.goal ?? 1)
        }
        if part == "streak" {
            var offset = completed(0) ? 0 : 1
            let first = offset
            while offset <= 3660 && completed(offset) { offset += 1 }
            return Double(offset - first)
        }
        if part.hasPrefix("day"), let offset = Int(part.dropFirst(3)), (0...5).contains(offset) {
            return completed(offset) ? 1 : 0
        }
        return nil
    }

    public func preview(_ variables: [StateVariable], scope: String, date: Date = .now, zone: TimeZone = .current) -> [String: String] {
        var result: [String: String] = [:]
        for variable in variables {
            for part in ["", "progress", "remaining", "goal", "streak", "day0", "day1", "day2", "day3", "day4", "day5"] {
                if let n = metric(part, variable: variable, scope: scope, date: date, zone: zone, variables: variables) {
                    result["state." + variable.key + (part.isEmpty ? "" : "." + part)] = String(n)
                }
            }
        }
        return result
    }

    public mutating func run(_ tap: StateTap, at date: Date = .now, zone: TimeZone = .current) {
        guard let program = StateProgram(tap.run), tap.variables.count <= 24,
              Set(tap.variables.map(\.key)).count == tap.variables.count,
              program.keys.isSubset(of: Set(tap.variables.map(\.key))) else { return }
        let raw = Dictionary(tap.variables.map { ($0.key, value(of: $0, scope: tap.scope, on: date, zone: zone)) }, uniquingKeysWith: { first, _ in first })
        guard let before = StateMath.resolve(tap.variables, raw) else { return }
        let day = Self.day(date, zone: zone)
        let after = program.run(on: before, variables: tap.variables)
        var records = scopes[tap.scope] ?? [:]
        for variable in tap.variables where variable.formula == nil {
            let key = variable.key
            guard let value = after[key], value != before[key] else { continue }
            var history = records[key]?.history
            if variable.reset == .daily {
                var days = history ?? [:]
                if let old = records[key] { days[old.day] = old.value }
                days[day] = value
                if days.count > 3660 {
                    for expired in days.keys.sorted().dropLast(3660) { days.removeValue(forKey: expired) }
                }
                history = days
            }
            records[key] = Stored(value: value, day: day, history: history)
        }
        scopes[tap.scope] = records
    }
}

/// What a `state.run` button hands to the widget's intent: everything the tap needs, so the intent
/// never has to find the design again.
public struct StateTap: Codable, Sendable, Equatable {
    public var scope: String
    public var variables: [StateVariable]
    public var run: String

    public init(scope: String, variables: [StateVariable], run: String) {
        self.scope = scope
        self.variables = variables
        self.run = run
    }

    public init?(payload: String) {
        guard let tap = try? JSONDecoder().decode(StateTap.self, from: Data(payload.utf8)) else { return nil }
        self = tap
    }

    /// Sorted keys: the same button always gives the same text.
    public var payload: String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(self)).flatMap { String(data: $0, encoding: .utf8) }
    }
}

/// Prefix operations over a bounded graph. Every edge is checked, even for an unselected branch.
public enum StateMath {
    public static func resolve(_ variables: [StateVariable], _ raw: [String: Double]) -> [String: Double]? {
        guard variables.count <= 24 else { return nil }
        var nodes: [String: [String]] = [:]
        var result = raw
        for v in variables {
            guard let formula = v.formula else { continue }
            guard formula.utf8.count <= 256 else { return nil }
            let parts = formula.split(separator: " ").map(String.init)
            guard let op = parts.first, parts.count >= 2, parts.count <= 25 else { return nil }
            switch op {
            case "sum", "avg", "min", "max", "left": break
            case "round", "not": guard parts.count == 2 else { return nil }
            case "if": guard parts.count == 4 else { return nil }
            case "add", "sub", "mul", "div", "gt", "gte", "lt", "eq", "and", "or": guard parts.count == 3 else { return nil }
            default: return nil
            }
            nodes[v.key] = parts
            result[v.key] = nil
        }
        var active = Set<String>()
        func read(_ key: String) -> Double? {
            if let n = result[key] { return n.isFinite ? n : nil }
            if let n = Double(key), n.isFinite, abs(n) <= StateProgram.limit { return n }
            guard let parts = nodes[key], active.insert(key).inserted else { return nil }
            defer { active.remove(key) }
            var args: [Double] = []
            for token in parts.dropFirst() {
                guard let value = read(token) else { return nil }
                args.append(value)
            }
            guard let value = calculate(parts[0], args), value.isFinite, abs(value) <= StateProgram.limit else { return nil }
            result[key] = value
            return value
        }
        for key in nodes.keys where read(key) == nil { return nil }
        return result
    }

    private static func calculate(_ op: String, _ args: [Double]) -> Double? {
        let a = args[0]
        switch op {
        case "add", "sum": return args.reduce(0, +)
        case "avg": return args.reduce(0, +) / Double(args.count)
        case "min": return args.min()
        case "max": return args.max()
        case "left": return Double(args.filter { $0 == 0 }.count)
        case "round": return floor(a + 0.5)
        case "not": return a == 0 ? 1 : 0
        case "if": return a != 0 ? args[1] : args[2]
        default: return binary(op, a, args[1])
        }
    }

    private static func binary(_ op: String, _ a: Double, _ b: Double) -> Double? {
        switch op {
        case "sub": return a - b
        case "mul": return a * b
        case "div": return b == 0 ? 0 : a / b
        case "gt": return a > b ? 1 : 0
        case "gte": return a >= b ? 1 : 0
        case "lt": return a < b ? 1 : 0
        case "eq": return a == b ? 1 : 0
        case "and": return a != 0 && b != 0 ? 1 : 0
        case "or": return a != 0 || b != 0 ? 1 : 0
        default: return nil
        }
    }
}
