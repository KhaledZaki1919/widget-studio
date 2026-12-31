import Foundation

extension WidgetStates {
    public static func load(_ cache: DataCache = DataCache()) -> WidgetStates {
        cache.read(WidgetStates.self, cacheName) ?? WidgetStates()
    }
}

/// Uses a layout before anyone does (ADR-058, ADR-059): presses every `state.run` button with the real engine, from the
/// first state and from the states other taps, the next day and a finished timer lead to, and compares what every other layer
/// shows before and after. A button that never changes anything is a mistake, found here and not on the home screen.
enum StateCheck {
    static let maxVariables = WidgetStates.maxVariables
    static let maxStates = 400

    /// (layer index, message)
    static func deadButtons(in spec: WidgetSpec) -> [(index: Int, message: String)] {
        guard let walk = Walk(spec) else { return [] }
        walk.explore(passingTime: false)
        if !walk.waiting.isEmpty, walk.isComplete { walk.explore(passingTime: true) }
        return walk.waiting.sorted().map { index in
            if !walk.isComplete { return (index, "incomplete coverage: not reached in \(maxStates) states; simplify its \"when\" or the limits") }
            if !walk.seen.contains(index) { return (index, "this button never shows: its \"when\" is not true in any state the other buttons lead to") }
            return (index, "a tap changes nothing this layout shows; show the variable with {{state.<key>}} or change the command")
        }
    }

    /// The states a layout can reach, found by using it.
    private final class Walk {
        private struct Node {
            var states: WidgetStates
            /// Seconds after the first look.
            var time: Double
        }

        private static let scope = "check"
        private static let zone = TimeZone(identifier: "UTC") ?? .current
        /// A Wednesday morning in the middle of a month, so a day later is still the same week and month.
        private static let start = Date(timeIntervalSince1970: 1_781_082_000)

        private let spec: WidgetSpec
        private let variables: [StateVariable]
        private let buttons: [(index: Int, run: String)]
        private let keepsTime: Bool
        /// Buttons that haven't changed anything yet.
        private(set) var waiting: Set<Int>
        /// Buttons that were on screen at least once.
        private(set) var seen = Set<Int>()
        private(set) var isComplete = true

        init?(_ spec: WidgetSpec) {
            variables = spec.state ?? []
            buttons = spec.layers.enumerated().compactMap { index, layer in
                guard case .button(let button) = layer.content, button.action.rawValue == "state.run", let run = button.arg,
                      StateProgram(run) != nil else { return nil }
                return (index, run)
            }
            guard !buttons.isEmpty, variables.count <= maxVariables, StateMath.problems(variables).isEmpty else { return nil }
            self.spec = spec
            waiting = Set(buttons.map(\.index))
            keepsTime = variables.contains { $0.kind == .timer || $0.kind == .date }
        }

        func explore(passingTime: Bool) {
            var queue = [Node(states: WidgetStates(), time: 0)]
            var known: Set<String> = [name(queue[0])]
            var next = 0
            isComplete = true
            let waits = passingTime ? [86_400] + Set(variables.compactMap { $0.kind == .timer ? $0.goal : nil }).sorted() : []
            while next < queue.count, !waiting.isEmpty {
                let node = queue[next]
                next += 1
                let resolver = resolver(node)
                let before = looks(node)
                var followers = waits.map { Node(states: node.states, time: node.time + $0) }.filter { $0.time <= 7 * 86_400 }
                for button in buttons {
                    if let condition = spec.layers[button.index].when, !holds(condition, resolver) { continue }
                    seen.insert(button.index)
                    var after = node
                    after.states.run(StateTap(scope: Self.scope, variables: variables, run: button.run),
                                     at: Self.start.addingTimeInterval(node.time), zone: Self.zone)
                    guard after.states != node.states else { continue }
                    if waiting.contains(button.index), looks(after) != before { waiting.remove(button.index) }
                    followers.append(after)
                }
                for follower in followers where !known.contains(name(follower)) {
                    guard known.count < maxStates else {
                        isComplete = false
                        break
                    }
                    known.insert(name(follower))
                    queue.append(follower)
                }
            }
        }

        /// Two nodes with the same name behave the same.
        private func name(_ node: Node) -> String {
            let saved = node.states.scopes[Self.scope] ?? [:]
            let clock = StateClock(Self.start.addingTimeInterval(node.time), zone: Self.zone)
            let parts = variables.filter { $0.formula == nil }.map { variable -> String in
                let value = node.states.value(of: variable, scope: Self.scope, clock: clock)
                let days = node.time > 0 ? (saved[variable.key]?.history ?? [:]).sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ",") : ""
                return "\(value)|\(saved[variable.key]?.since != nil)|\(days)"
            }
            return parts.joined(separator: ";") + "#\(clock.today)#\(node.states.journal.isEmpty)"
        }

        private func resolver(_ node: Node, later: Double = 0) -> BindingResolver {
            var data = DataSnapshot()
            data.states = node.states
            var context = RenderContext(date: Self.start.addingTimeInterval(node.time + later), language: "en", timeZone: Self.zone, data: data)
            context.stateScope = Self.scope
            return BindingResolver(spec: spec, context: context)
        }

        /// What every layer but the buttons shows; with timers also a minute later, when a running one has moved on.
        private func looks(_ node: Node) -> [String] {
            (keepsTime ? [0, 61] : [0]).flatMap { later -> [String] in
                let resolver = resolver(node, later: later)
                return spec.layers.map { look($0, resolver) }
            }
        }

        private func look(_ layer: Layer, _ resolver: BindingResolver) -> String {
            if case .button = layer.content { return "" }
            if let condition = layer.when, !holds(condition, resolver) { return "hidden" }
            var own = layer
            own.when = nil
            let values = DataRequirements.bindingNames(in: own).filter { $0.trimmingCharacters(in: .whitespaces).hasPrefix("state.") }.map { name in
                switch resolver.value(of: name) {
                case .number(let value, _)?: String(value)
                case let value?: resolver.display(value)
                case nil: "--"
                }
            }
            guard case .stack(let stack) = layer.content else { return values.joined(separator: ",") }
            return values.joined(separator: ",") + "[" + stack.children.map { look($0, resolver) }.joined(separator: "|") + "]"
        }

        /// A condition on other data (the battery, the weather) can be true at some moment, so it hides nothing here.
        private func holds(_ condition: String, _ resolver: BindingResolver) -> Bool {
            let names = Bindings.names(in: condition).map { $0.trimmingCharacters(in: .whitespaces) }
            return names.isEmpty || names.contains { !$0.hasPrefix("state.") } || resolver.isSatisfied(condition)
        }
    }
}

/// Readings an AI wrote as plain text or a fixed level although the widget keeps count (ADR-059). One label that moves must never
/// hide another that stands still, so every text, ring, bar and check mark is judged on its own.
enum FrozenReadings {
    private static let number = "[0-9٠-٩]+"

    /// Why this text can't be right in a widget with these variables; nil when it can.
    static func problem(in text: String, variables: [StateVariable]) -> String? {
        guard !variables.isEmpty else { return nil }
        var bindings: [String] = []
        let shape = Bindings.tokenize(text).map { token -> String in
            switch token {
            case .literal(let text): return text
            case .binding(let name):
                bindings.append(name.trimmingCharacters(in: .whitespaces))
                return "\u{FFFC}"
            }
        }.joined()
        func finds(_ pattern: String) -> Bool { shape.range(of: pattern, options: .regularExpression) != nil }
        let separator = "[ ]*(/|من|of|out of)[ ]*"
        let hasGoal = variables.contains { $0.goal != nil }
        if finds(number + separator + "\u{FFFC}") || (hasGoal && finds(number + separator + number)) {
            return "frozen count and goal, bind both to state: \"{{state.<key>}} / {{state.<key>.goal}}\""
        }
        if finds("\u{FFFC}" + separator + number), bindings.contains(where: { name in
            variables.contains { $0.goal != nil && name == "state.\($0.key)" }
        }) { return "frozen goal, write {{state.<key>.goal}} so it follows an edited goal" }
        if hasGoal, finds(number + "[ ]*[%٪]") { return "frozen percentage, write {{state.<key>.progress}}%" }
        return nil
    }

    static func isFixedLevel(_ value: String, variables: [StateVariable]) -> Bool {
        variables.contains { $0.goal != nil } && Double(value.trimmingCharacters(in: .whitespaces)) != nil
    }

    static let levelMessage = "frozen progress, bind the tracker to state.<key>.progress"

    /// A bare number that no button carries, while the value the buttons change is nowhere to be read; and a check mark
    /// that stays although a tap turns it off. (layer index, message)
    static func layers(in spec: WidgetSpec) -> [(index: Int, message: String)] {
        let variables = spec.state ?? []
        let buttons = spec.layers.compactMap { layer -> (frame: Frame, program: StateProgram)? in
            guard case .button(let button) = layer.content, button.action.rawValue == "state.run",
                  let program = button.arg.flatMap(StateProgram.init) else { return nil }
            return (layer.frame, program)
        }
        guard !buttons.isEmpty else { return [] }
        let shown = Set(DataRequirements.bindingNames(in: spec).map { $0.trimmingCharacters(in: .whitespaces) })
        let unread = Set(buttons.flatMap(\.program.targets)).filter { key in
            variables.contains { $0.key == key && $0.kind == .number && $0.max != 1 } && !shown.contains("state.\(key)")
        }
        let flags = Set(variables.filter { $0.kind == .flag || ($0.low == 0 && $0.high == 1) }.map(\.key))
        var problems: [(Int, String)] = []
        for (index, layer) in spec.layers.enumerated() {
            let covering = buttons.filter { covers($0.frame, layer.frame) }
            if covering.isEmpty, !unread.isEmpty, layer.when == nil, texts(layer).contains(where: isNumber) {
                problems.append((index, "frozen number, bind it to {{state.\(unread.sorted()[0])}}"))
            }
            if layer.when == nil, covering.contains(where: { !$0.program.targets.isDisjoint(with: flags) }), hasFixedCheck(layer) {
                problems.append((index, "frozen check mark: show it with \"when\": \"{{state.<key>}}\" and an empty circle with \"!{{state.<key>}}\""))
            }
        }
        return problems
    }

    private static func isNumber(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespaces).range(of: "^" + number + "$", options: .regularExpression) != nil
    }

    private static func texts(_ layer: Layer) -> [String] {
        layer.flattened.flatMap { item -> [String] in
            guard case .text(let text) = item.content, item.when == nil else { return [] }
            return text.spans == nil ? text.value.allValues : []
        }
    }

    private static func hasFixedCheck(_ layer: Layer) -> Bool {
        layer.flattened.contains { item in
            guard case .icon(let icon) = item.content, item.when == nil else { return false }
            return icon.symbol.hasPrefix("checkmark")
        }
    }

    /// The middle of `inner` lies in `outer`.
    private static func covers(_ outer: Frame, _ inner: Frame) -> Bool {
        let x = inner.x + inner.w / 2, y = inner.y + inner.h / 2
        return x >= outer.x && x <= outer.x + outer.w && y >= outer.y && y <= outer.y + outer.h
    }
}
