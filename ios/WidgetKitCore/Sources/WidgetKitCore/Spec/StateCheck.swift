import Foundation

extension WidgetStates {
    public static func load(_ cache: DataCache = DataCache()) -> WidgetStates {
        cache.read(WidgetStates.self, cacheName) ?? WidgetStates()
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
        let raw = Dictionary(variables.map { ($0.key, $0.clamped($0.initial)) }, uniquingKeysWith: { first, _ in first })
        guard let start = StateMath.resolve(variables, raw) else { return [] }
        var alive = Set<Int>()
        var seen: Set<[String: Double]> = [start]
        var queue = [start]
        var next = 0
        while next < queue.count, alive.count < buttons.count {
            let values = queue[next]
            next += 1
            var context = RenderContext(language: "en")
            for variable in variables {
                guard let value = values[variable.key] else { continue }
                let key = "state." + variable.key
                context.overrides[key] = String(value)
                if let goal = variable.goal ?? variable.max {
                    context.overrides[key + ".goal"] = String(goal)
                    context.overrides[key + ".remaining"] = String(max(0, goal - value))
                    if let ratio = variable.progress(value) { context.overrides[key + ".progress"] = String(ratio) }
                }
                if variable.reset == .daily {
                    let done = value >= (variable.goal ?? 1) ? "1" : "0"
                    context.overrides[key + ".day0"] = done
                    context.overrides[key + ".streak"] = done
                }
            }
            let resolver = BindingResolver(spec: spec, context: context)
            for button in buttons {
                if let condition = spec.layers[button.index].when, condition.contains("state."), !resolver.isSatisfied(condition) { continue }
                let after = button.program.run(on: values, variables: variables)
                if shown.contains(where: { after[$0] != values[$0] }) { alive.insert(button.index) }
                if seen.count < maxStates, seen.insert(after).inserted { queue.append(after) }
            }
        }
        let message = seen.count >= maxStates
            ? "incomplete coverage after 400 states"
            : "a tap changes nothing this layout shows; show the variable with {{state.<key>}} or change the command"
        return buttons.filter { !alive.contains($0.index) }.map { ($0.index, message) }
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
