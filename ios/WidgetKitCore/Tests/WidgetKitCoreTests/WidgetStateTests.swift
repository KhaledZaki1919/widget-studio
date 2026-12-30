import Foundation
import Testing
@testable import WidgetKitCore

/// ADR-058. The vectors also run on Android (`WidgetStateTest.kt`).
struct WidgetStateTests {
    private struct Vectors: Decodable {
        struct Tap: Decodable {
            var run: String
            var at: String
        }

        struct Run: Decodable {
            var name: String
            var state: [StateVariable]
            var taps: [Tap]
            var at: String
            var shows: [String: String]
        }

        struct Layout: Decodable {
            var name: String
            var state: [StateVariable]
            var text: String
            var buttons: [String]
            var problems: [String]
        }

        var runs: [Run]
        var invalidCommands: [String]
        var layouts: [Layout]
    }

    private let zone = TimeZone(identifier: "Africa/Cairo") ?? .current

    private func vectors() throws -> Vectors {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/WidgetState/vectors.json")
        return try JSONDecoder().decode(Vectors.self, from: Data(contentsOf: url))
    }

    private func date(_ text: String) throws -> Date { try #require(ISO8601DateFormatter().date(from: text)) }

    private func spec(_ state: [StateVariable], text: String = "Hi", buttons: [String] = []) -> WidgetSpec {
        let font = FontSpec(family: "system", size: 20)
        var layers = [Layer(frame: Frame(x: 10, y: 10, w: 150, h: 40), content: .text(TextLayer(value: .plain(text), font: font, color: "#FFFFFF")))]
        for (index, run) in buttons.enumerated() {
            layers.append(Layer(frame: Frame(x: 10 + Double(index) * 50, y: 110, w: 44, h: 44),
                                content: .button(ButtonLayer(action: ButtonLayer.Action(rawValue: "state.run"), arg: run))))
        }
        var spec = WidgetSpec(id: "t", name: .localized(en: "T", ar: "ت"), family: .small, background: .solid("#000000"), layers: layers)
        spec.state = state
        return spec
    }

    @Test func tapsChangeTheValues() throws {
        for run in try vectors().runs {
            let spec = spec(run.state)
            var states = WidgetStates()
            for tap in run.taps {
                // The way a real tap travels: through the button's payload.
                let payload = try #require(StateTap(scope: "mine", variables: run.state, run: tap.run).payload)
                states.run(try #require(StateTap(payload: payload)), at: try date(tap.at), zone: zone)
            }
            var data = DataSnapshot()
            data.states = states
            var context = RenderContext(date: try date(run.at), language: "en", timeZone: zone, data: data)
            context.stateScope = "mine"
            let resolver = BindingResolver(spec: spec, context: context)
            for (text, expected) in run.shows { #expect(resolver.render(text) == expected, "\(run.name): \(text)") }
        }
    }

    @Test func brokenCommandsAreRefused() throws {
        for text in try vectors().invalidCommands { #expect(StateProgram(text) == nil, "\(text)") }
    }

    @Test func theValidatorPressesEveryButton() throws {
        for layout in try vectors().layouts {
            let result = SpecValidator().validate(spec(layout.state, text: layout.text, buttons: layout.buttons))
            var paths: [String] = []
            if case .failure(let failure) = result { paths = failure.issues.map(\.path) }
            for path in layout.problems { #expect(paths.contains(path), "\(layout.name): no problem at \(path), got \(paths)") }
            if layout.problems.isEmpty { #expect(paths.isEmpty, "\(layout.name): \(paths)") }
        }
    }

    @Test func eachDesignHasItsOwnValues() throws {
        let variables = [StateVariable(key: "water")]
        var states = WidgetStates()
        states.run(StateTap(scope: "a", variables: variables, run: "water += 3"), at: .now, zone: zone)
        #expect(states.value(of: variables[0], scope: "a", on: .now, zone: zone) == 3)
        #expect(states.value(of: variables[0], scope: "b", on: .now, zone: zone) == 0)
        let design = SavedDesign(name: "D", template: spec(variables))
        #expect(design.renderContext(language: "en", data: DataSnapshot()).stateScope == design.id)
    }

    @Test func savedSpecsKeepTheirVariables() throws {
        let original = spec([StateVariable(key: "water", initial: 1, min: 0, max: 8, reset: .daily)])
        #expect(try JSONDecoder().decode(WidgetSpec.self, from: JSONEncoder().encode(original)) == original)
    }
}

extension WidgetStateTests {
    @Test func importTrackersAndRejectFrozenOutputs() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/WidgetState")
        let water = try String(contentsOf: folder.appendingPathComponent("water.json"), encoding: .utf8)
        let habits = try String(contentsOf: folder.appendingPathComponent("daily-habits.json"), encoding: .utf8)
        #expect(try ExternalAI.importWidget(water).spec.state?.first?.goal == 8)
        #expect(try ExternalAI.importWidget(habits).spec.state?.count == 5)
        for (source, replacement) in [("{{state.cups}} / {{state.cups.goal}}", "0 / 8"), ("{{state.cups.progress}}", "0.5"),
                                      ("cups += 1", "missing += 1"), ("cups += 1", "alert(1)"), ("\"goal\": 8", "\"goal\": 0")] {
            let broken = water.replacingOccurrences(of: source, with: replacement)
            #expect(broken != water)
            #expect(throws: Error.self) { try ExternalAI.importWidget(broken) }
        }
    }
}
