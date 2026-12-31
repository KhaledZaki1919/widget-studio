import Foundation
import Testing
@testable import WidgetKitCore

/// Pressing a tracker nobody wrote by hand (the live AI eval), and the check of that check.
enum TrackerPress {
    /// Presses each button once on a fresh record: the widget must look different, and what a day counts must start again the next day.
    static func pressed(_ spec: WidgetSpec, language: String, taps: Int, history: Bool) -> (buttons: Int, problems: [String]) {
        var problems: [String] = []
        let variables = spec.state ?? []
        let zone = WidgetScenarioTests.zone
        let date = Date(timeIntervalSince1970: 1_792_580_700)
        func context(_ states: WidgetStates, _ date: Date) -> RenderContext {
            var data = DataSnapshot()
            data.states = states
            var context = RenderContext(date: date, language: language, timeZone: zone, data: data)
            context.stateScope = "eval"
            return context
        }
        let fresh = context(WidgetStates(), date)
        let resolver = BindingResolver(spec: spec, context: fresh)
        let buttons = spec.layers.compactMap { layer -> ButtonLayer? in
            guard case .button(let button) = layer.content, button.action.rawValue == "state.run", layer.when.map(resolver.isSatisfied) ?? true else { return nil }
            return button
        }
        if Set(buttons.map(\.arg)).count < taps { problems.append("\(buttons.count) buttons, \(taps) asked for") }
        for button in buttons {
            guard let run = button.arg, let program = StateProgram(run), let tap = resolver.argument(of: button).flatMap(StateTap.init(payload:)) else {
                problems.append("\(button.arg ?? "a button") can't be read")
                continue
            }
            var states = WidgetStates()
            states.run(tap, at: date, zone: zone)
            // Taking one back from zero has nothing to change; it is pressed after everything else has been.
            if states == WidgetStates() || WidgetScenarioTests.shown(spec, context(states, date)) == WidgetScenarioTests.shown(spec, fresh) {
                states = WidgetStates()
                for other in buttons where other.arg != run {
                    if let first = resolver.argument(of: other).flatMap(StateTap.init(payload:)) { states.run(first, at: date, zone: zone) }
                }
                let before = WidgetScenarioTests.shown(spec, context(states, date))
                states.run(tap, at: date, zone: zone)
                if WidgetScenarioTests.shown(spec, context(states, date)) == before { problems.append("\(run) changes nothing") }
            }
            for key in program.targets {
                guard let variable = variables.first(where: { $0.key == key }), variable.reset == .daily else { continue }
                let morning = states.preview(variables, scope: "eval", date: date.addingTimeInterval(86_400), zone: zone)
                if morning["state.\(key)"].flatMap(Double.init) != variable.initial { problems.append("\(key) doesn't start again the next day") }
            }
        }
        // Pressing worked in a live answer whose layers all stood on each other in the corner.
        for layout in spec.allLayouts {
            let corners = Dictionary(grouping: layout.layers.filter { $0.content.typeName != "button" }) { "\($0.frame.x),\($0.frame.y)" }
            if let pile = corners.values.map(\.count).max(), pile > 3 { problems.append("\(pile) layers begin at the same point") }
        }
        // And a tap on the plus took one away in another: the button stood beside what was drawn.
        for layout in spec.allLayouts { problems += AISignFix.misplaced(layout).map { "layers[\($0.index)] isn't over its \($0.kind)" } }
        if history {
            let names = Set(spec.allLayouts.flatMap { DataRequirements.bindingNames(in: $0) })
            if !names.contains(where: { $0.hasPrefix("state.") && ($0.contains(".history") || $0.contains(".day") || $0.contains(".week")) }) {
                problems.append("no past days")
            }
        }
        return (buttons.count, problems)
    }
}

struct TrackerPressTests {
    @Test func everySharedDesignPasses() throws {
        for (name, taps, history) in [("daily-habits", 4, true), ("water", 2, false), ("six-habits", 3, false), ("water-coffee", 4, false)] {
            let widget = try WidgetScenarioTests.design(name)
            for language in ["ar", "en"] {
                let result = TrackerPress.pressed(widget.spec, language: language, taps: taps, history: history)
                #expect(result.problems.isEmpty, "\(name): \(result.problems)")
            }
        }
    }

    @Test func aTrackerThatOnlyLooksAliveIsCaught() throws {
        var widget = try WidgetScenarioTests.design("water").spec
        widget.state = widget.state?.map { var variable = $0; if variable.reset == .daily { variable.reset = .never }; return variable }
        #expect(TrackerPress.pressed(widget, language: "en", taps: 2, history: false).problems.isEmpty, "a total that never resets is allowed")
        var frozen = try WidgetScenarioTests.design("water").spec
        frozen.layers.removeAll { layer in if case .button = layer.content { false } else { true } }
        #expect(!TrackerPress.pressed(frozen, language: "en", taps: 2, history: false).problems.isEmpty)
        #expect(!TrackerPress.pressed(try WidgetScenarioTests.design("water").spec, language: "en", taps: 5, history: false).problems.isEmpty)
    }
}
