import Foundation
import Testing
@testable import WidgetKitCore

/// Whole trackers, pressed the way a person presses them (ADR-059). `WidgetScenarioTest.kt` walks the same `scenarios.json`.
struct WidgetScenarioTests {
    struct Scenario: Decodable {
        struct Step: Decodable {
            var after: Double?
            var tap: String?
            var times: Int?
            var size: SpecFamily?
            var language: String?
            var shows: [String: String]?
            var numbers: [String: Double]?
            var levels: [String: [Double]]?
            var texts: [String]?
            var hidden: [String]?
            var lockScreen: String?
        }

        var id: String
        var design: String
        var start: String
        var steps: [Step]
    }

    static let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/WidgetState")
    static let zone = TimeZone(identifier: "Africa/Cairo") ?? .current

    static func scenarios() throws -> [Scenario] {
        try JSONDecoder().decode([Scenario].self, from: Data(contentsOf: folder.appendingPathComponent("scenarios.json")))
    }

    static func design(_ name: String) throws -> GeneratedWidget {
        try ExternalAI.importWidget(String(contentsOf: folder.appendingPathComponent("designs/\(name).json"), encoding: .utf8))
    }

    static func context(_ states: WidgetStates, _ date: Date, _ language: String, _ widget: GeneratedWidget) -> RenderContext {
        var data = DataSnapshot()
        data.states = states
        var context = RenderContext(date: date, language: language, timeZone: zone, data: data)
        context.stateScope = "mine"
        context.tokenOverrides = widget.colors
        return context
    }

    /// What each layer shows right now; nil while its `when` hides it.
    static func shown(_ spec: WidgetSpec, _ context: RenderContext) -> [[String]?] {
        let resolver = BindingResolver(spec: spec, context: context)
        func visit(_ layer: Layer) -> [String]? {
            if let when = layer.when, !resolver.isSatisfied(when) { return nil }
            switch layer.content {
            case .text(let text): return [resolver.render(text.value.resolved(language: context.language))]
            case .icon(let icon): return [resolver.render(icon.symbol)]
            case .ring(let ring): return ["\(resolver.number(ring.progress) ?? -1)"]
            case .progressBar(let bar): return ["\(resolver.number(bar.progress) ?? -1)"]
            case .dotGrid(let grid): return ["\(resolver.levels(grid.values))"]
            case .stack(let stack): return stack.children.flatMap { visit($0) ?? [] }
            default: return []
            }
        }
        return spec.layers.map(visit)
    }

    /// The drawn button with this command, pressed through the payload a real tap carries.
    static func press(_ run: String, _ spec: WidgetSpec, _ context: RenderContext, _ states: inout WidgetStates) throws {
        let resolver = BindingResolver(spec: spec, context: context)
        let buttons = spec.layers.compactMap { layer -> (Layer, ButtonLayer)? in
            guard case .button(let button) = layer.content, button.arg == run, layer.when.map(resolver.isSatisfied) ?? true else { return nil }
            return (layer, button)
        }
        try #require(buttons.count == 1, "\(run) has \(buttons.count) buttons")
        let (layer, button) = buttons[0]
        #expect(min(layer.frame.w, layer.frame.h) >= 44)
        #expect(button.label != nil)
        let payload = try #require(resolver.argument(of: button))
        states.run(try #require(StateTap(payload: payload)), at: context.date, zone: zone)
        states = try JSONDecoder().decode(WidgetStates.self, from: JSONEncoder().encode(states))
    }

    @Test func everyScenarioShowsWhatItShould() throws {
        for scenario in try Self.scenarios() {
            let widget = try Self.design(scenario.design)
            var date = try #require(ISO8601DateFormatter().date(from: scenario.start))
            var states = WidgetStates()
            for (index, step) in scenario.steps.enumerated() {
                let at = "\(scenario.id), step \(index + 1)"
                date.addTimeInterval(step.after ?? 0)
                let spec = step.size.map { widget.spec.layout(for: $0) } ?? widget.spec
                func context() -> RenderContext { Self.context(states, date, step.language ?? "en", widget) }
                if let tap = step.tap {
                    for _ in 0..<(step.times ?? 1) { try Self.press(tap, spec, context(), &states) }
                }
                let resolver = BindingResolver(spec: spec, context: context())
                for (text, expected) in step.shows ?? [:] { #expect(resolver.render(text) == expected, "\(at): \(text)") }
                for (text, expected) in step.numbers ?? [:] { #expect(abs((resolver.number(text) ?? -9) - expected) < 1e-9, "\(at): \(text)") }
                for (text, expected) in step.levels ?? [:] { #expect(resolver.levels(text) == expected, "\(at): \(text)") }
                let visible = Self.shown(spec, context()).compactMap { $0 }.flatMap { $0 }
                for text in step.texts ?? [] { #expect(visible.contains(text), "\(at): \(text) is missing from \(visible)") }
                for text in step.hidden ?? [] { #expect(!visible.contains(text), "\(at): \(text) still shows") }
                if let text = step.lockScreen {
                    let inline = try #require(widget.parked["inline"])
                    #expect(Self.shown(inline, context()).contains([text]), "\(at): Lock Screen")
                }
            }
        }
    }

    @Test func designsImportAndSaveInEverySize() throws {
        let files = try FileManager.default.contentsOfDirectory(at: Self.folder.appendingPathComponent("designs"), includingPropertiesForKeys: nil)
        #expect(files.count >= 9)
        for file in files {
            let widget = try ExternalAI.importWidget(String(contentsOf: file, encoding: .utf8))
            let read = try JSONDecoder().decode(WidgetSpec.self, from: JSONEncoder().encode(widget.spec))
            #expect(read == widget.spec, "\(file.lastPathComponent)")
            // The import adds no tap area of its own: a hidden one would do something nobody asked for (ADR-062).
            let written = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: file))
            guard case .array(let layers)? = written["layers"] else { throw AIValidationError("no layers") }
            let actions = layers.filter { $0["type"] == "button" }.compactMap { $0["action"]?.stringValue }
            #expect(widget.spec.layers.compactMap { layer -> String? in if case .button(let button) = layer.content { button.action.rawValue } else { nil } } == actions,
                    "\(file.lastPathComponent)")
            for spec in [widget.spec] + widget.parked.values {
                if case .failure(let error) = SpecValidator().validate(spec) { Issue.record("\(file.lastPathComponent): \(error.issues)") }
            }
        }
    }

    private struct Fix: Decodable {
        var name: String
        var palette: JSONValue
        var layers: JSONValue
        var mirror: [Bool]?
        var symbols: [String]?
        var inks: [String]?
        var muted: String?
        var exact: String?
    }

    /// Small mistakes in a reply are put right, not shown.
    @Test func repliesArePutRight() throws {
        let data = try Data(contentsOf: Self.folder.appendingPathComponent("reply-fixes.json"))
        for fix in try JSONDecoder().decode([Fix].self, from: data) {
            let reply: JSONValue = ["specVersion": 2, "inventory": [], "wiring": [], "name": ["en": "T", "ar": "ت"], "family": "small", "theme": "dark",
                                    "palette": fix.palette, "background": ["type": "solid", "color": "@bg"], "fields": [], "layers": fix.layers]
            let text = try #require(String(data: JSONEncoder().encode(reply), encoding: .utf8))
            let widget = try ExternalAI.importWidget(text)
            if let mirror = fix.mirror { #expect(widget.spec.layers.map { $0.mirror == true } == mirror, "\(fix.name)") }
            if let symbols = fix.symbols {
                #expect(widget.spec.layers.compactMap { layer -> String? in if case .icon(let icon) = layer.content { icon.symbol } else { nil } } == symbols, "\(fix.name)")
            }
            if let inks = fix.inks {
                #expect(widget.spec.layers.compactMap { layer -> String? in if case .icon(let icon) = layer.content { icon.color } else { nil } } == inks, "\(fix.name)")
            }
            guard fix.mirror == nil, fix.symbols == nil, fix.inks == nil else { continue }
            #expect(widget.colors["muted"] == (fix.exact ?? fix.muted), "\(fix.name)")
            if fix.exact != nil, let muted = widget.colors["muted"].flatMap(HexColor.parse), let card = widget.colors["bg"].flatMap(HexColor.parse) {
                #expect(AIWidgetParser.contrast(muted, card) >= AIWidgetParser.minimumContrast)
            }
        }
    }

    /// Slips a real model made (ADR-065): each has one meaning, so the reply isn't sent back for it.
    @Test func slipsInStacksArePutRight() throws {
        let file = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: Self.folder.appendingPathComponent("stack-repair.json")))
        guard case .array(let cases)? = file["layers"], case .array(let formulas)? = file["formulas"] else { throw AIValidationError("no cases") }
        #expect(cases.count >= 11 && formulas.count >= 4)
        for item in cases {
            let layers = try #require(item["layers"]), becomes = try #require(item["becomes"])
            #expect(AIStackRepair.layers(layers) == becomes, "\(item["name"]?.stringValue ?? "")")
            #expect(AIStackRepair.layers(becomes) == becomes, "\(item["name"]?.stringValue ?? "") again")
        }
        for pair in formulas {
            guard case .array(let texts) = pair, texts.count == 2, let written = texts[0].stringValue else { continue }
            #expect(AIStackRepair.variables([["key": "a", "formula": .string(written)]]) == [["key": "a", "formula": texts[1]]])
        }
    }

    /// Two habits with one name stay two habits, whatever they are called and wherever they stand (H03).
    @Test func renamingAndReorderingKeepEachHabitsDays() throws {
        let widget = try Self.design("daily-habits")
        let start = try #require(ISO8601DateFormatter().date(from: "2026-10-21T09:00:00Z"))
        var renamed = widget.spec
        renamed.fields = renamed.fields.map { field in
            var field = field
            if ["walkName", "waterName"].contains(field.key) { field.default = .plain("Water") }
            return field
        }
        var states = WidgetStates()
        try Self.press("toggle walk", renamed, Self.context(states, start, "en", widget), &states)
        let tomorrow = start.addingTimeInterval(86_400)
        try Self.press("toggle walk", renamed, Self.context(states, tomorrow, "en", widget), &states)
        var reordered = renamed
        reordered.state?.reverse()
        reordered.layers.reverse()
        let resolver = BindingResolver(spec: reordered, context: Self.context(states, tomorrow, "en", widget))
        #expect(resolver.render("{{field.walkName}}: {{state.walk.streak}}, {{field.waterName}}: {{state.water.streak}}") == "Water: 2, Water: 0")
        #expect(resolver.render("{{state.pending}}") == "3")
    }
}
