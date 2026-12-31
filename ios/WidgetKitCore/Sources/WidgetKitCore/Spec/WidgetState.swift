import Foundation

/// ADR-058, ADR-059: a widget's own memory. A spec declares variables (`state`), shows them with
/// `{{state.<key>}}` and changes them with the action `state.run`, whose `arg` holds commands such as
/// `water += 1` or `done = !done; total += 1`. Data only: no code runs, every value stays in its limits.
/// Twin of `WidgetState.kt`; both run `Fixtures/WidgetState/vectors.json`.
public struct StateVariable: Codable, Sendable, Equatable {
    /// `custom`: every `every` days. `daily` also keeps each day's value.
    public enum Reset: String, Codable, Sendable, CaseIterable { case never, daily, weekly, monthly, custom }

    public enum Kind: String, Codable, Sendable, CaseIterable {
        case number
        /// 0 or 1.
        case flag
        /// One of `options`, saved as its position from 0.
        case choice
        /// Seconds; runs between `start` and `stop`. With a `goal` it counts down.
        case timer
        /// A moment, set with `= now`.
        case date
    }

    public enum WeekStart: String, Codable, Sendable, CaseIterable { case monday, saturday, sunday }

    public var key: String
    public var initial: Double
    public var min: Double?
    public var max: Double?
    public var goal: Double?
    public var formula: String?
    /// `daily`: back to `initial` when the day changes.
    public var reset: Reset
    /// nil = `number`.
    public var type: Kind?
    /// A `choice`'s names, 2 to 12.
    public var options: [LocalizedText]?
    /// Days in a `custom` period.
    public var every: Int?
    /// For `weekly` resets and week readings; nil = Monday.
    public var weekStart: WeekStart?

    public init(key: String, initial: Double = 0, min: Double? = nil, max: Double? = nil, reset: Reset = .never, goal: Double? = nil,
                formula: String? = nil, type: Kind? = nil, options: [LocalizedText]? = nil) {
        self.key = key
        self.initial = initial
        self.min = min
        self.max = max
        self.goal = goal
        self.formula = formula
        self.reset = reset
        self.type = type
        self.options = options
    }

    enum CodingKeys: String, CodingKey { case key, initial, min, max, reset, goal, formula, type, options, every, weekStart }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        key = try values.decode(String.self, forKey: .key)
        initial = try values.decodeIfPresent(Double.self, forKey: .initial) ?? 0
        min = try values.decodeIfPresent(Double.self, forKey: .min)
        max = try values.decodeIfPresent(Double.self, forKey: .max)
        formula = try values.decodeIfPresent(String.self, forKey: .formula)
        goal = try values.decodeIfPresent(Double.self, forKey: .goal)
        reset = try values.decodeIfPresent(Reset.self, forKey: .reset) ?? .never
        type = try values.decodeIfPresent(Kind.self, forKey: .type)
        options = try values.decodeIfPresent([LocalizedText].self, forKey: .options)
        every = try values.decodeIfPresent(Int.self, forKey: .every)
        weekStart = try values.decodeIfPresent(WeekStart.self, forKey: .weekStart)
    }

    public var kind: Kind { type ?? .number }

    /// Moments are larger than any other value (seconds since 1970).
    static let dateLimit = 100_000_000_000.0

    /// The limits that apply: the variable's own, inside those of its type.
    var low: Double {
        switch kind {
        case .number: min ?? -StateProgram.limit
        case .flag, .choice, .timer, .date: Swift.max(min ?? 0, 0)
        }
    }

    var high: Double {
        switch kind {
        case .number: max ?? StateProgram.limit
        case .flag: 1
        case .choice: Double(Swift.max((options?.count ?? 1) - 1, 0))
        case .timer: Swift.min(max ?? StateProgram.limit, StateProgram.limit)
        case .date: Self.dateLimit
        }
    }

    /// What "done" is measured against.
    public var target: Double? { goal ?? (kind == .flag ? 1 : max) }

    var firstWeekday: Int {
        switch weekStart ?? .monday {
        case .sunday: 0
        case .monday: 1
        case .saturday: 6
        }
    }

    func clamped(_ value: Double) -> Double {
        let bounded = Swift.min(Swift.max(value, low), high)
        return kind == .flag || kind == .choice ? bounded.rounded() : bounded
    }

    /// The share of the way from `min` (0) to the goal (or `max`); nil without one.
    func progress(_ value: Double) -> Double? {
        let start = kind == .number ? min ?? 0 : low
        guard let target, target > start else { return nil }
        return Swift.min(Swift.max((value - start) / (target - start), 0), 1)
    }
}

/// The commands of one tap, joined by `;` (at most 8). Each may end in `if <value> <comparison> <value>`.
public struct StateProgram: Sendable, Equatable {
    enum Operand: Sendable, Equatable {
        case number(Double)
        /// A variable, or one reading of it (`water.goal`).
        case variable(String, String)
        /// `!key`: 1 when the variable is 0, else 0.
        case not(String)
        /// The moment of the tap.
        case now
    }

    enum Verb: String, Sendable, CaseIterable {
        /// Back to the first value.
        case reset
        /// The next or previous option of a choice, around the end.
        case next, previous
        /// A timer.
        case start, stop
        /// A timer or a yes/no value.
        case toggle
        /// Takes back the last tap of today.
        case undo
    }

    enum Effect: Sendable, Equatable {
        /// `symbol`: `=`, `+=` or `-=`.
        case assign(symbol: String, Operand)
        case verb(Verb)
    }

    struct Guard: Sendable, Equatable {
        var left: Operand
        var symbol: String
        var right: Operand
    }

    struct Command: Sendable, Equatable {
        /// Empty for `undo` and for a `reset` of everything.
        var key: String
        var effect: Effect
        var condition: Guard?
    }

    public static func isValidKey(_ key: String) -> Bool {
        guard let first = key.unicodeScalars.first, first.isASCII, CharacterSet.letters.contains(first) else { return false }
        return key.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "_") }
    }

    static let maxCommands = 8
    static let limit = 1_000_000_000.0

    var commands: [Command]

    /// The variables the commands change (a `reset` of everything names none).
    var targets: Set<String> { Set(commands.map(\.key)).subtracting([""]) }

    /// Every (variable, reading) the commands read.
    var reads: [(key: String, reading: String)] {
        commands.flatMap { command -> [(key: String, reading: String)] in
            var operands: [Operand] = []
            if case .assign(_, let operand) = command.effect { operands.append(operand) }
            if let condition = command.condition { operands += [condition.left, condition.right] }
            return operands.compactMap { operand in
                switch operand {
                case .number, .now: nil
                case .variable(let key, let reading): (key, reading)
                case .not(let key): (key, "")
                }
            }
        }
    }

    /// Every variable the commands name.
    var keys: Set<String> { targets.union(reads.map(\.key)) }

    var isUndo: Bool { commands.contains { $0.effect == .verb(.undo) } }

    public init?(_ text: String) {
        let parts = text.split(separator: ";", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        guard !parts.isEmpty, parts.count <= Self.maxCommands else { return nil }
        var commands: [Command] = []
        for part in parts {
            guard let command = Self.command(part) else { return nil }
            commands.append(command)
        }
        // Taking back a tap is a tap of its own.
        if commands.count > 1, commands.contains(where: { $0.effect == .verb(.undo) }) { return nil }
        self.commands = commands
    }

    private static func command(_ text: String) -> Command? {
        var body = text
        var condition: Guard?
        if let split = text.range(of: " if ") {
            guard let parsed = comparison(String(text[split.upperBound...])) else { return nil }
            condition = parsed
            body = String(text[..<split.lowerBound]).trimmingCharacters(in: .whitespaces)
        }
        guard let equals = body.firstIndex(of: "=") else { return verb(body, condition) }
        var left = String(body[..<equals])
        var symbol = "="
        if let last = left.last, last == "+" || last == "-" {
            symbol = "\(last)="
            left.removeLast()
        }
        let key = left.trimmingCharacters(in: .whitespaces)
        guard isValidKey(key), let operand = operand(body[body.index(after: equals)...].trimmingCharacters(in: .whitespaces)) else { return nil }
        return Command(key: key, effect: .assign(symbol: symbol, operand), condition: condition)
    }

    private static func verb(_ text: String, _ condition: Guard?) -> Command? {
        let words = text.split(separator: " ").map(String.init)
        guard (1...2).contains(words.count), let verb = Verb(rawValue: words[0]) else { return nil }
        if words.count == 1 {
            guard verb == .undo || verb == .reset else { return nil }
            return Command(key: "", effect: .verb(verb), condition: condition)
        }
        guard verb != .undo, isValidKey(words[1]) else { return nil }
        return Command(key: words[1], effect: .verb(verb), condition: condition)
    }

    static let comparisons = [">=", "<=", "!=", "==", ">", "<"]

    private static func comparison(_ text: String) -> Guard? {
        guard let symbol = comparisons.first(where: { text.contains($0) }), let range = text.range(of: symbol),
              let left = operand(String(text[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)),
              let right = operand(String(text[range.upperBound...]).trimmingCharacters(in: .whitespaces)) else { return nil }
        return Guard(left: left, symbol: symbol, right: right)
    }

    private static func operand(_ text: String) -> Operand? {
        if let number = StateMath.number(text) { return .number(number) }
        if text == "now" { return .now }
        if text.hasPrefix("!") {
            let other = text.dropFirst().trimmingCharacters(in: .whitespaces)
            return isValidKey(other) && other != "now" ? .not(other) : nil
        }
        let parts = text.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard (1...2).contains(parts.count), isValidKey(parts[0]), parts[0] != "now" else { return nil }
        if parts.count == 2, parts[1].isEmpty || StateReading.kind(parts[1]) != .number { return nil }
        return .variable(parts[0], parts.count == 2 ? parts[1] : "")
    }

    /// What is wrong with these commands for these variables.
    public func problems(_ variables: [StateVariable]) -> [String] {
        var problems: [String] = []
        let known = Dictionary(variables.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        for key in keys.subtracting(known.keys).sorted() { problems.append("variable \"\(key)\" is missing from \"state\"") }
        for command in commands {
            guard let variable = known[command.key] else { continue }
            if variable.formula != nil { problems.append("\"\(command.key)\" is calculated, so a tap can't change it") }
            if let problem = Self.problem(command, variable) { problems.append(problem) }
        }
        for read in reads {
            if let variable = known[read.key], let problem = StateReading.problem(read.reading, of: variable) { problems.append(problem) }
        }
        return problems
    }

    private static func problem(_ command: Command, _ variable: StateVariable) -> String? {
        switch command.effect {
        case .assign(_, .now):
            return variable.kind == .date ? nil : "\"\(command.key) = now\" needs \"type\": \"date\""
        case .assign:
            return variable.kind == .timer ? "\"\(command.key)\" is a timer: use start, stop, toggle or reset" : nil
        case .verb(.next), .verb(.previous):
            return variable.kind == .choice ? nil : "next and previous need \"type\": \"choice\""
        case .verb(.start), .verb(.stop):
            return variable.kind == .timer ? nil : "start and stop need \"type\": \"timer\""
        case .verb(.toggle):
            return variable.kind == .timer || variable.kind == .flag || variable.high == 1 ? nil : "toggle needs a timer or a 0/1 value"
        case .verb(.reset), .verb(.undo):
            return nil
        }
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
