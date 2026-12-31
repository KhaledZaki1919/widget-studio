import Foundation
import Testing
@testable import WidgetKitCore

/// Editing a tracker's variables and rows (ADR-062). `StateEditingTest.kt` runs the same `editing.json`.
struct StateEditingTests {
    private struct Case: Decodable {
        var name: String
        var design: String
        var remove: String?
        var add: String?
        var `as`: LocalizedText?
        var swap: [String]?
        var key: String?
        var full: [SpecFamily]?
        var state: [String]
        var formulas: [String: String]?
        var fields: [String]?
        var lists: [String: [String]]?
        var gone: [String]?
        var buttons: Int?
        var layers: Int?
        var shows: [String: String]
    }

    @Test func numbersAreReadAsPeopleTypeThem() throws {
        let file = try JSONDecoder().decode([[JSONValue]].self, from: Data(contentsOf: WidgetScenarioTests.folder.appendingPathComponent("typed-numbers.json")))
        #expect(file.count >= 20)
        for pair in file {
            let expected: Double? = switch pair[1] {
            case .int(let number): Double(number)
            case .number(let number): number
            default: nil
            }
            #expect(TypedNumber.read(pair[0].stringValue ?? "?") == expected, "\(pair)")
            #expect(TypedNumber.read(TypedNumber.text(expected)) == expected, "\(pair) again")
        }
    }

    @Test func everyEditLeavesAWidgetThatWorks() throws {
        let data = try Data(contentsOf: WidgetScenarioTests.folder.appendingPathComponent("editing.json"))
        for item in try JSONDecoder().decode([Case].self, from: data) {
            let widget = try WidgetScenarioTests.design(item.design)
            var spec = widget.spec
            if let key = item.remove { spec = StateEditing.removing(key, from: spec) }
            if let key = item.add, let name = item.as {
                let addition = try #require(StateEditing.adding(like: key, named: name, to: spec), "\(item.name)")
                #expect(addition.key == item.key && addition.full == item.full ?? [], "\(item.name): \(addition.key) \(addition.full)")
                spec = addition.spec
            }
            if let swap = item.swap { spec = StateEditing.swapping(swap[0], swap[1], in: spec) }

            #expect(spec.state?.map(\.key) == item.state, "\(item.name)")
            for (key, formula) in item.formulas ?? [:] { #expect(spec.state?.first { $0.key == key }?.formula == formula, "\(item.name)") }
            if let fields = item.fields { #expect(spec.fields.map(\.key) == fields, "\(item.name)") }
            for (family, keys) in item.lists ?? [:] {
                #expect(StateEditing.list(in: spec.layout(for: try #require(SpecFamily(rawValue: family)))) == keys, "\(item.name): \(family)")
            }
            // The widget's own name may still say the word.
            var unnamed = spec
            unnamed.name = .plain("")
            let text = String(decoding: try JSONEncoder().encode(unnamed), as: UTF8.self)
            for key in item.gone ?? [] {
                #expect(!text.contains("state.\(key)") && !text.contains("\"\(key)\"") && !text.contains(" \(key)"), "\(item.name): \(key) is still there")
                #expect(StateEditing.uses(of: key, in: spec).isEmpty)
            }
            if let buttons = item.buttons {
                #expect(spec.layers.filter { if case .button = $0.content { true } else { false } }.count == buttons, "\(item.name)")
            }
            if let layers = item.layers { #expect(spec.layers.count == layers, "\(item.name)") }
            // The result passes the same checks as any design, in every size, and still works.
            if case .failure(let failure) = SpecValidator().validate(spec) { Issue.record("\(item.name): \(failure.issues)") }
            let resolver = BindingResolver(spec: spec, context: WidgetScenarioTests.context(WidgetStates(), .now, "en", widget))
            for (template, expected) in item.shows { #expect(resolver.render(template) == expected, "\(item.name): \(template)") }
            for family in spec.layoutFamilies {
                let layout = spec.layout(for: family)
                #expect(SpecLayout.textOverlaps(in: layout.layers).isEmpty, "\(item.name): \(family)")
                for layer in layout.layers { #expect(layer.frame.y >= 0 && layer.frame.y + layer.frame.h <= layout.canvas.height, "\(item.name): \(family)") }
            }
        }
    }

    /// Taking a habit out and putting it back later: the same key, so the same days (H03).
    @Test func aHabitComesBackWithItsDays() throws {
        let widget = try WidgetScenarioTests.design("daily-habits")
        let design = widget.design(language: "ar")
        let start = try #require(ISO8601DateFormatter().date(from: "2026-10-21T09:00:00Z"))
        var states = WidgetStates()
        for day in 0..<3 { try WidgetScenarioTests.press("toggle walk", design.spec, WidgetScenarioTests.context(states, start.addingTimeInterval(Double(day) * 86_400), "en", widget), &states) }
        let without = StateEditing.shelving("walk", in: design)
        #expect(without.shelf?.map(\.variable.key) == ["walk"] && without.spec.state?.contains { $0.key == "walk" } == false)
        #expect(without.parked?.values.allSatisfy { StateEditing.uses(of: "walk", in: $0).isEmpty } == true)
        #expect(DesignEditing.validate(without).isEmpty)
        #expect(ShareSanitizer.sanitize(without, hasPhoto: false).design.shelf == nil)
        let stored = try JSONDecoder().decode(SavedDesign.self, from: JSONEncoder().encode(without))
        let back = try #require(StateEditing.restoring("walk", in: stored))
        #expect(back.shelf == nil && DesignEditing.validate(back).isEmpty)
        #expect(StateEditing.list(in: back.spec) == ["water", "read", "sleep", "walk"])
        let resolver = BindingResolver(spec: back.spec, context: WidgetScenarioTests.context(states, start.addingTimeInterval(2 * 86_400), "ar", widget))
        #expect(resolver.render("{{field.walkName}}: {{state.walk.streak}}, {{state.pending}}") == "المشي: 3, 3")
        #expect(StateEditing.restoring("walk", in: back) == nil)
    }

    @Test func variablesHaveTheNamesPeopleSee() throws {
        var design = try WidgetScenarioTests.design("daily-habits").design(language: "en")
        design.fieldValues["walkName"] = .plain("Evening walk")
        #expect(StateEditing.name(of: "walk", in: design, language: "en") == "Evening walk")
        #expect(StateEditing.name(of: "water", in: design, language: "ar") == "المياه")
        #expect(StateEditing.name(of: "pending", in: design, language: "en") == "pending")
        #expect(StateEditing.name(of: "coffee", in: try WidgetScenarioTests.design("water-coffee").design(language: "en"), language: "en") == "Less coffee")
        #expect(StateEditing.uses(of: "walk", in: design.spec).contains(.formula("pending")))
    }

    @Test func readingsFollowTheVariable() {
        let cups = StateVariable(key: "cups", min: 0, max: 20, reset: .daily, goal: 8)
        let all = StateEditing.readings(of: cups).map(\.binding)
        #expect(all.contains("state.cups") && all.contains("state.cups.remaining") && all.contains("state.cups.streak") && !all.contains("state.cups.label"))
        #expect(StateEditing.readings(of: cups, for: "dotGrid").map(\.binding).contains("state.cups.history"))
        #expect(!StateEditing.readings(of: StateVariable(key: "n"), for: "text").map(\.binding).contains("state.n.streak"))
    }

    @Test func tryItShowsOnlyTheButtonsDrawnNow() throws {
        let widget = try WidgetScenarioTests.design("six-habits")
        let english = StateEditing.tapAreas(in: widget.spec, context: WidgetScenarioTests.context(WidgetStates(), .now, "en", widget))
        #expect(english.map(\.run).sorted() == ["next page", "toggle walk", "toggle water"])
        let arabic = StateEditing.tapAreas(in: widget.spec, context: WidgetScenarioTests.context(WidgetStates(), .now, "ar", widget))
        let next = try #require(english.first { $0.run == "next page" }), mirrored = try #require(arabic.first { $0.run == "next page" })
        #expect(next.frame.x > 85 && mirrored.frame.x < 85 && mirrored.label == "الصفحة التالية")
    }

    @Test func everyOfferedVariableAndCommandIsAccepted() {
        let empty = WidgetSpec(id: "t", name: .plain("T"), family: .small, background: .solid("#000000"), layers: [])
        for kind in StateVariable.Kind.allCases {
            let variable = StateEditing.make(kind, in: empty)
            for command in StateEditing.commands(for: variable) {
                #expect(StateProgram(command)?.problems([variable]) == [], "\(command)")
            }
        }
        var spec = empty
        spec.state = [StateEditing.make(.flag, in: empty)]
        #expect(StateEditing.make(.flag, in: spec).key == "done2")
    }
}
