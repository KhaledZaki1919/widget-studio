import Foundation

/// ADR-058: a widget's own memory. A spec declares variables (`state`), shows them with
/// `{{state.<key>}}` and changes them with the action `state.run`, whose `arg` holds commands such as
/// `water += 1` or `done = !done; total += 1`. Data only: no code runs, every value stays in its limits.
/// Twin of `WidgetState.kt`; both run `Fixtures/WidgetState/vectors.json`.
public struct StateVariable: Codable, Sendable, Equatable {
    public enum Reset: String, Codable, Sendable, CaseIterable { case never, daily }

    public var key: String
    public var initial: Double
    public var min: Double?
    public var max: Double?
    /// `daily`: back to `initial` when the day changes.
    public var reset: Reset

    public init(key: String, initial: Double = 0, min: Double? = nil, max: Double? = nil, reset: Reset = .never) {
        self.key = key
        self.initial = initial
        self.min = min
        self.max = max
        self.reset = reset
    }

    enum CodingKeys: String, CodingKey { case key, initial, min, max, reset }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        key = try values.decode(String.self, forKey: .key)
        initial = try values.decodeIfPresent(Double.self, forKey: .initial) ?? 0
        min = try values.decodeIfPresent(Double.self, forKey: .min)
        max = try values.decodeIfPresent(Double.self, forKey: .max)
        reset = try values.decodeIfPresent(Reset.self, forKey: .reset) ?? .never
    }

    func clamped(_ value: Double) -> Double {
        let low = Swift.max(value, min ?? -StateProgram.limit)
        return Swift.min(low, max ?? StateProgram.limit)
    }

    /// The share of the way from `min` (0) to `max`; nil without a `max`.
    func progress(_ value: Double) -> Double? {
        let low = min ?? 0
        guard let max, max > low else { return nil }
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

    static let maxCommands = 8
    static let limit = 1_000_000_000.0

    var commands: [Command]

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
        guard Bindings.isValidKey(key) else { return nil }
        if isNumber(right), let number = Double(right) { return Command(key: key, symbol: symbol, operand: .number(number)) }
        if right.hasPrefix("!") {
            let other = right.dropFirst().trimmingCharacters(in: .whitespaces)
            return Bindings.isValidKey(other) ? Command(key: key, symbol: symbol, operand: .not(other)) : nil
        }
        return Bindings.isValidKey(right) ? Command(key: key, symbol: symbol, operand: .variable(right)) : nil
    }

    /// Plain decimals only, so both platforms read the same numbers.
    private static func isNumber(_ text: String) -> Bool {
        let digits = text.hasPrefix("-") ? text.dropFirst() : Substring(text)
        let parts = digits.split(separator: ".", omittingEmptySubsequences: false)
        return (1...2).contains(parts.count) && parts.allSatisfy { !$0.isEmpty && $0.allSatisfy { ("0"..."9").contains($0) } }
    }

    /// The values after the commands, in order. A command on an unknown variable does nothing.
    func run(on start: [String: Double], variables: [StateVariable]) -> [String: Double] {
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
    }

    public var scopes: [String: [String: Stored]] = [:]

    public static let cacheName = "widget-state"

    public init() {}

    public static func load(_ cache: DataCache = DataCache()) -> WidgetStates {
        cache.read(WidgetStates.self, cacheName) ?? WidgetStates()
    }

    static func day(_ date: Date, zone: TimeZone) -> String {
        FormatterCache.date("yyyy-MM-dd", locale: "en_US_POSIX", zone: zone).string(from: date)
    }

    public func value(of variable: StateVariable, scope: String, on date: Date, zone: TimeZone) -> Double {
        guard let stored = scopes[scope]?[variable.key],
              variable.reset == .never || stored.day == Self.day(date, zone: zone) else { return variable.clamped(variable.initial) }
        return variable.clamped(stored.value)
    }

    public mutating func run(_ tap: StateTap, at date: Date = .now, zone: TimeZone = .current) {
        guard let program = StateProgram(tap.run) else { return }
        let before = Dictionary(tap.variables.map { ($0.key, value(of: $0, scope: tap.scope, on: date, zone: zone)) }, uniquingKeysWith: { first, _ in first })
        let day = Self.day(date, zone: zone)
        let after = program.run(on: before, variables: tap.variables)
        scopes[tap.scope] = after.mapValues { Stored(value: $0, day: day) }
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

/// Presses every `state.run` button of one layout before anyone does (ADR-058): a button that can never
/// change something the layout shows is a mistake, found here and not on the home screen.
enum StateCheck {
    static let maxVariables = 24
    static let maxStates = 400

    /// (layer index, message)
    static func deadButtons(in spec: WidgetSpec) -> [(index: Int, message: String)] {
        let variables = spec.state ?? []
        let buttons = spec.layers.enumerated().compactMap { index, layer -> (index: Int, program: StateProgram)? in
            guard case .button(let button) = layer.content, button.action.rawValue == "state.run",
                  let program = button.arg.flatMap(StateProgram.init) else { return nil }
            return (index, program)
        }
        guard !buttons.isEmpty else { return [] }
        let shown = shownKeys(in: spec)
        let start = Dictionary(variables.map { ($0.key, $0.clamped($0.initial)) }, uniquingKeysWith: { first, _ in first })
        var alive = Set<Int>()
        var seen: Set<[String: Double]> = [start]
        var queue = [start]
        var next = 0
        while next < queue.count, alive.count < buttons.count {
            let values = queue[next]
            next += 1
            for button in buttons {
                let after = button.program.run(on: values, variables: variables)
                if shown.contains(where: { after[$0] != values[$0] }) { alive.insert(button.index) }
                if seen.count < maxStates, seen.insert(after).inserted { queue.append(after) }
            }
        }
        return buttons.filter { !alive.contains($0.index) }
            .map { ($0.index, "a tap changes nothing this layout shows; show the variable with {{state.<key>}} or change the command") }
    }

    /// Variables a layer other than a button reads.
    static func shownKeys(in spec: WidgetSpec) -> Set<String> {
        let names = spec.allLayers.flatMap { layer -> [String] in
            if case .button = layer.content { return [] }
            return DataRequirements.bindingNames(in: layer)
        }
        return Set(names.compactMap { raw in
            if case .state(let key, _)? = Bindings.Name(raw) { return key }
            return nil
        })
    }
}
