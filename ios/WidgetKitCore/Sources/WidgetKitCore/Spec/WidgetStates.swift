import Foundation

/// The saved values of every widget: `scope` is the saved design's id, or the template's. Two widgets
/// that show the same design share its values; a duplicate has its own.
public struct WidgetStates: Codable, Sendable, Equatable {
    public struct Stored: Codable, Sendable, Equatable {
        public var value: Double
        /// `yyyy-MM-dd` of the tap that wrote it.
        public var day: String
        /// A daily variable's days.
        public var history: [String: Double]?
        /// When a running timer started, in seconds since 1970; `value` is what it had counted before.
        public var since: Double?
        /// The moment of the last change.
        public var at: Double?
        /// What days older than `history` keeps added up to.
        public var olderTotal: Double?
        public var olderBest: Double?

        public init(value: Double, day: String, history: [String: Double]? = nil, since: Double? = nil, at: Double? = nil) {
            self.value = value
            self.day = day
            self.history = history
            self.since = since
            self.at = at
        }
    }

    /// One tap, kept so `undo` can take it back.
    public struct Entry: Codable, Sendable, Equatable {
        /// A variable before the tap; no `value`: it had never been saved.
        public struct Change: Codable, Sendable, Equatable {
            public var key: String
            public var value: Double?
            public var day: String?
            public var since: Double?
            public var at: Double?
            /// The value the tap's own day had in `history`.
            public var dayValue: Double?
        }

        public var run: String
        public var at: Double
        public var day: String
        public var before: [Change]
    }

    public var scopes: [String: [String: Stored]] = [:]
    /// The last taps of each scope, oldest first.
    public var journal: [String: [Entry]] = [:]
    /// How often each record was changed, from its own file (`StateStore`); never saved here.
    public var revisions: [String: Int] = [:]

    public static let cacheName = "widget-state"
    /// Ten years of days per variable; older ones are folded into the total and the longest streak.
    static let maxDays = 3660
    static let maxEntries = 10
    static let maxVariables = 24

    public init() {}

    enum CodingKeys: String, CodingKey { case scopes, journal }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        scopes = try values.decode([String: [String: Stored]].self, forKey: .scopes)
        // A journal this version can't read costs an undo, never the values.
        journal = (try? values.decodeIfPresent([String: [Entry]].self, forKey: .journal)) ?? [:]
    }

    // MARK: Reading

    public func value(of variable: StateVariable, scope: String, on date: Date, zone: TimeZone) -> Double {
        value(of: variable, scope: scope, clock: StateClock(date, zone: zone))
    }

    /// The saved value if it still counts today, plus what a running timer has added.
    func value(of variable: StateVariable, scope: String, clock: StateClock) -> Double {
        guard let stored = scopes[scope]?[variable.key] else { return variable.clamped(variable.initial) }
        let start = StateClock.periodStart(clock.today, of: variable)
        let day = StateClock.number(stored.day) ?? clock.today
        var value = variable.initial
        if start == nil || StateClock.periodStart(day, of: variable) == start {
            value = stored.value
        } else if variable.reset == .daily, let today = stored.history?[StateClock.text(clock.today)] {
            value = today
        }
        if variable.kind == .timer, let since = stored.since {
            value += max(0, clock.now - max(since, start.map(clock.start(of:)) ?? since))
            if let goal = variable.goal { value = min(value, goal) }
        }
        return variable.clamped(value)
    }

    func isRunning(_ variable: StateVariable, scope: String, clock: StateClock) -> Bool {
        guard variable.kind == .timer, scopes[scope]?[variable.key]?.since != nil else { return false }
        return variable.goal.map { value(of: variable, scope: scope, clock: clock) < $0 } ?? true
    }

    public func reading(_ name: String, of variable: StateVariable, scope: String, date: Date, zone: TimeZone,
                        variables: [StateVariable]) -> StateReading.Value? {
        StateEvaluation(states: self, scope: scope, clock: StateClock(date, zone: zone), variables: variables).reading(name, of: variable)
    }

    /// A numeric reading.
    public func metric(_ part: String, variable: StateVariable, scope: String, date: Date, zone: TimeZone, variables: [StateVariable] = []) -> Double? {
        switch reading(part, of: variable, scope: scope, date: date, zone: zone, variables: variables.isEmpty ? [variable] : variables) {
        case .number(let value)?, .share(let value)?: value
        default: nil
        }
    }

    /// Every numeric reading by binding name, for tests and summaries.
    public func preview(_ variables: [StateVariable], scope: String, date: Date = .now, zone: TimeZone = .current) -> [String: String] {
        let evaluation = StateEvaluation(states: self, scope: scope, clock: StateClock(date, zone: zone), variables: variables)
        var result: [String: String] = [:]
        for variable in variables {
            for (name, kind) in StateReading.kinds where kind == .number {
                if let value = evaluation.number(variable.key, name) { result["state." + variable.key + (name.isEmpty ? "" : "." + name)] = String(value) }
            }
        }
        return result
    }

    // MARK: Changing

    /// One tap as one step: every command counts, or none does.
    public mutating func run(_ tap: StateTap, at date: Date = .now, zone: TimeZone = .current) {
        guard let program = StateProgram(tap.run), tap.variables.count <= Self.maxVariables,
              Set(tap.variables.map(\.key)).count == tap.variables.count, program.problems(tap.variables).isEmpty else { return }
        let clock = StateClock(date, zone: zone)
        if program.isUndo {
            undo(tap.scope, clock)
            return
        }
        var next = self
        for command in program.commands {
            guard next.apply(command, tap, clock) else { return }
        }
        let evaluation = StateEvaluation(states: next, scope: tap.scope, clock: clock, variables: tap.variables)
        guard tap.variables.allSatisfy({ $0.formula == nil || evaluation.number($0.key, "") != nil }) else { return }
        let before = scopes[tap.scope] ?? [:]
        let changed = (next.scopes[tap.scope] ?? [:]).filter { before[$0.key] != $0.value }.keys.sorted()
        guard !changed.isEmpty else { return }
        let today = StateClock.text(clock.today)
        let entry = Entry(run: tap.run, at: clock.now, day: today, before: changed.map { key in
            let old = before[key]
            return Entry.Change(key: key, value: old?.value, day: old?.day, since: old?.since, at: old?.at, dayValue: old?.history?[today])
        })
        next.journal[tap.scope] = Array(((journal[tap.scope] ?? []) + [entry]).suffix(Self.maxEntries))
        self = next
    }

    /// Only today's taps: yesterday's numbers are history.
    private mutating func undo(_ scope: String, _ clock: StateClock) {
        let today = StateClock.text(clock.today)
        guard var entries = journal[scope], let last = entries.popLast(), last.day == today else { return }
        for change in last.before {
            guard let value = change.value, var stored = scopes[scope]?[change.key] else {
                scopes[scope]?[change.key] = nil
                continue
            }
            stored.value = value
            stored.day = change.day ?? stored.day
            stored.since = change.since
            stored.at = change.at
            stored.history?[today] = change.dayValue
            scopes[scope]?[change.key] = stored
        }
        journal[scope] = entries
    }

    /// false = the whole tap is refused.
    private mutating func apply(_ command: StateProgram.Command, _ tap: StateTap, _ clock: StateClock) -> Bool {
        let evaluation = StateEvaluation(states: self, scope: tap.scope, clock: clock, variables: tap.variables)
        if let condition = command.condition, !evaluation.holds(condition) { return true }
        if command.key.isEmpty {
            for variable in tap.variables where variable.formula == nil { write(variable, variable.initial, since: nil, tap.scope, clock) }
            return true
        }
        guard let variable = tap.variables.first(where: { $0.key == command.key }), variable.formula == nil else { return false }
        let current = value(of: variable, scope: tap.scope, clock: clock)
        switch command.effect {
        case .assign(let symbol, let operand):
            guard let amount = evaluation.value(operand) else { return false }
            write(variable, symbol == "+=" ? current + amount : symbol == "-=" ? current - amount : amount, since: nil, tap.scope, clock)
        case .verb(let verb):
            run(verb, variable, current, tap.scope, clock)
        }
        return true
    }

    private mutating func run(_ verb: StateProgram.Verb, _ variable: StateVariable, _ current: Double, _ scope: String, _ clock: StateClock) {
        let running = isRunning(variable, scope: scope, clock: clock)
        switch verb {
        case .reset: write(variable, variable.initial, since: nil, scope, clock)
        case .next, .previous:
            let count = variable.high + 1
            let moved = current + (verb == .next ? 1 : -1)
            write(variable, moved >= count ? 0 : moved < 0 ? count - 1 : moved, since: nil, scope, clock)
        case .toggle where variable.kind != .timer: write(variable, current == 0 ? 1 : 0, since: nil, scope, clock)
        case .stop where running, .toggle where running: write(variable, current, since: nil, scope, clock)
        case .start where running, .stop, .undo: break
        case .start, .toggle:
            // A finished countdown starts over.
            let isDone = variable.goal.map { current >= $0 } ?? false
            write(variable, isDone ? variable.initial : current, since: clock.now, scope, clock)
        }
    }

    private mutating func write(_ variable: StateVariable, _ value: Double, since: Double?, _ scope: String, _ clock: StateClock) {
        let next = variable.clamped(value)
        let old = scopes[scope]?[variable.key]
        guard next != self.value(of: variable, scope: scope, clock: clock) || since != old?.since else { return }
        let today = StateClock.text(clock.today)
        var stored = Stored(value: next, day: today, history: old?.history, since: since, at: clock.now)
        stored.olderTotal = old?.olderTotal
        stored.olderBest = old?.olderBest
        if variable.reset == .daily {
            var days = old?.history ?? [:]
            if let old { days[old.day] = old.day == today ? next : settled(variable, old, clock) }
            days[today] = next
            stored.history = days
            stored.fold(variable, keeping: Self.maxDays)
        }
        scopes[scope, default: [:]][variable.key] = stored
    }

    /// What a day ended with: a timer still running counts up to midnight.
    private func settled(_ variable: StateVariable, _ stored: Stored, _ clock: StateClock) -> Double {
        guard let since = stored.since, let day = StateClock.number(stored.day) else { return stored.value }
        let total = stored.value + max(0, min(clock.start(of: day + 1), clock.now) - since)
        return variable.clamped(variable.goal.map { min(total, $0) } ?? total)
    }
}

extension WidgetStates.Stored {
    /// Days that reached the goal (or 1), as day numbers in order.
    func doneDays(_ variable: StateVariable) -> [Int] {
        (history ?? [:]).filter { $0.value >= variable.goal ?? 1 }.keys.compactMap(StateClock.number).sorted()
    }

    static func longestRun(_ days: [Int]) -> Int {
        var best = 0
        var run = 0
        var last: Int?
        for day in days {
            run = last == day - 1 ? run + 1 : 1
            best = max(best, run)
            last = day
        }
        return best
    }

    mutating func fold(_ variable: StateVariable, keeping limit: Int) {
        guard let days = history, days.count > limit else { return }
        olderBest = max(olderBest ?? 0, Double(Self.longestRun(doneDays(variable))))
        for expired in days.keys.sorted().dropLast(limit) {
            olderTotal = (olderTotal ?? 0) + (days[expired] ?? 0)
            history?[expired] = nil
        }
    }
}

/// Reads one scope at one instant, calculating each formula once.
final class StateEvaluation {
    private let states: WidgetStates
    private let scope: String
    private let clock: StateClock
    private let variables: [String: StateVariable]
    private var results: [String: Double?] = [:]
    private var active = Set<String>()

    init(states: WidgetStates, scope: String, clock: StateClock, variables: [StateVariable]) {
        self.states = states
        self.scope = scope
        self.clock = clock
        self.variables = Dictionary(variables.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
    }

    func number(_ key: String, _ name: String) -> Double? {
        guard let variable = variables[key] else { return nil }
        switch reading(name, of: variable) {
        case .number(let value)?, .share(let value)?: return value
        case .date(let date)? where name.isEmpty: return date.timeIntervalSince1970
        default: return nil
        }
    }

    func value(_ operand: StateProgram.Operand) -> Double? {
        switch operand {
        case .number(let number): number
        case .now: clock.now
        case .variable(let key, let name): number(key, name)
        case .not(let key): number(key, "").map { $0 == 0 ? 1 : 0 }
        }
    }

    func holds(_ condition: StateProgram.Guard) -> Bool {
        guard let left = value(condition.left), let right = value(condition.right) else { return false }
        switch condition.symbol {
        case ">=": return left >= right
        case "<=": return left <= right
        case "!=": return left != right
        case "==": return left == right
        case ">": return left > right
        default: return left < right
        }
    }

    private func current(_ variable: StateVariable) -> Double? {
        guard let formula = variable.formula else { return states.value(of: variable, scope: scope, clock: clock) }
        if let known = results[variable.key] { return known }
        guard active.insert(variable.key).inserted else { return nil }
        defer { active.remove(variable.key) }
        let result = StateMath.parse(formula).flatMap { StateMath.value($0, number) }
        results[variable.key] = .some(result)
        return result
    }

    func reading(_ name: String, of variable: StateVariable) -> StateReading.Value? {
        guard StateReading.problem(name, of: variable) == nil, let current = current(variable) else { return nil }
        let isRunning = states.isRunning(variable, scope: scope, clock: clock)
        switch name {
        case "":
            if variable.kind == .date { return current > 0 ? .date(Date(timeIntervalSince1970: current)) : nil }
            return .number(variable.kind == .timer ? current.rounded(.down) : current)
        case "goal": return variable.target.map { .number($0) }
        case "remaining":
            // A timer's seconds are whole.
            return variable.target.map { .number(variable.kind == .timer ? max(0, $0 - current).rounded(.up) : max(0, $0 - current)) }
        case "progress": return variable.progress(current).map { .share($0) }
        case "label": return variable.options.flatMap { $0.indices.contains(Int(current)) ? .text($0[Int(current)]) : nil }
        case "running": return .number(isRunning ? 1 : 0)
        case "clock":
            guard isRunning else { return nil }
            return .date(Date(timeIntervalSince1970: variable.goal.map { clock.now + $0 - current } ?? clock.now - current))
        case "time": return .text(.plain(StateReading.duration(variable.goal.map { ($0 - current).rounded(.up) } ?? current)))
        case "last": return stored(variable)?.at.map { .date(Date(timeIntervalSince1970: $0)) }
        case "days": return current > 0 ? .number(Double(max(clock.today - StateClock(Date(timeIntervalSince1970: current), zone: clock.zone).today, 0))) : nil
        case "hours": return current > 0 ? .number((max(clock.now - current, 0) / 3600).rounded(.down)) : nil
        case "minutes": return current > 0 ? .number((max(clock.now - current, 0) / 60).rounded(.down)) : nil
        default: return days(name, variable, current)
        }
    }

    private func stored(_ variable: StateVariable) -> WidgetStates.Stored? { states.scopes[scope]?[variable.key] }

    // MARK: Days

    private func amount(_ day: Int, _ variable: StateVariable, _ current: Double) -> Double {
        if day == clock.today { return current }
        guard let stored = stored(variable) else { return 0 }
        let text = StateClock.text(day)
        return stored.day == text ? stored.value : stored.history?[text] ?? 0
    }

    /// Today counts with its value now; the others as they ended.
    private func days(_ name: String, _ variable: StateVariable, _ current: Double) -> StateReading.Value? {
        let today = clock.today
        let goal = variable.goal ?? 1
        func amounts(_ range: ClosedRange<Int>) -> [Double] { range.map { amount($0, variable, current) } }
        func isDone(_ day: Int) -> Bool { amount(day, variable, current) >= goal }
        let week = StateClock.weekStart(today, variable.firstWeekday)
        let month = today - StateClock.civil(today).day + 1
        switch name {
        case "streak":
            // Not done yet today? Count from yesterday, so the streak survives the morning.
            let first = isDone(today) ? today : today - 1
            var day = first
            while first - day <= WidgetStates.maxDays, isDone(day) { day -= 1 }
            return .number(Double(first - day))
        case "best":
            var record = stored(variable) ?? WidgetStates.Stored(value: 0, day: StateClock.text(today))
            record.history = (record.history ?? [:]).merging([record.day: record.value]) { $1 }
            record.history?[StateClock.text(today)] = current
            return .number(max(record.olderBest ?? 0, Double(WidgetStates.Stored.longestRun(record.doneDays(variable)))))
        case "week": return .number(amounts(week...today).reduce(0, +))
        case "month": return .number(amounts(month...today).reduce(0, +))
        case "weekDays": return .number(Double((week...today).filter(isDone).count))
        case "monthDays": return .number(Double((month...today).filter(isDone).count))
        case "total", "average":
            guard let record = stored(variable) else { return .number(current) }
            var saved = record.history ?? [:]
            saved[record.day] = record.value
            saved[StateClock.text(today)] = current
            if name == "total" { return .number(saved.values.reduce(record.olderTotal ?? 0, +)) }
            // The last seven days, fewer in the first week.
            let first = saved.keys.compactMap(StateClock.number).min() ?? today
            let start = max(today - 6, min(first, today))
            return .number(amounts(start...today).reduce(0, +) / Double(today - start + 1))
        case "history": return .levels((today - 5...today).map { isDone($0) ? 1 : 0 })
        case "weekHistory": return .levels((week...week + 6).map { $0 <= today && isDone($0) ? 1 : 0 })
        case "chart":
            let values = amounts(today - 6...today)
            let top = variable.target ?? max(values.max() ?? 0, 1)
            return .levels(values.map { top > 0 ? min(max($0 / top, 0), 1) : 0 })
        default:
            guard name.hasPrefix("day"), let offset = Int(name.dropFirst(3)), (0...6).contains(offset) else { return nil }
            return .number(isDone(today - offset) ? 1 : 0)
        }
    }
}
