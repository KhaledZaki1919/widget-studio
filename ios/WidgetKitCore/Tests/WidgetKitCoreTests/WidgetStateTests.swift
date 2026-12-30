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
        for file in ["reference.json", "converted.json", "paged-habits.json"] {
            let text = try String(contentsOf: folder.appendingPathComponent(file), encoding: .utf8)
            let imported = try ExternalAI.importWidget(text)
            #expect(imported.spec.state?.isEmpty == false)
            #expect(try JSONDecoder().decode(WidgetSpec.self, from: JSONEncoder().encode(imported.spec)) == imported.spec)
        }
        #expect(try ExternalAI.importWidget(water).spec.state?.first?.goal == 8)
        #expect(try ExternalAI.importWidget(habits).spec.state?.count == 5)
        let importedHabits = try ExternalAI.importWidget(habits).spec
        for key in ["waterName", "walkName", "readName", "sleepName"] {
            #expect(importedHabits.field(key)?.type == .text)
            #expect(importedHabits.allLayers.contains { DataRequirements.bindingNames(in: $0).contains("field." + key) })
        }
        for (source, replacement) in [("{{state.cups}} / {{state.cups.goal}}", "0 / 8"), ("{{state.cups.progress}}", "0.5"),
                                      ("cups += 1", "missing += 1"), ("cups += 1", "alert(1)"), ("\"goal\": 8", "\"goal\": 0")] {
            let broken = water.replacingOccurrences(of: source, with: replacement)
            #expect(broken != water)
            #expect(throws: Error.self) { try ExternalAI.importWidget(broken) }
        }
    }
}

extension WidgetStateTests {
    @Test func conditionalTapNeedsTwoSteps() {
        func example(_ command: String, _ threshold: String) -> WidgetSpec {
            let cups = StateVariable(key: "cups", min: 0, max: 8, goal: 8)
            var value = spec([cups], text: "{{state.cups}}", buttons: ["cups += 1", command])
            value.layers[2].when = "{{state.cups.progress}} >= " + threshold
            return value
        }
        let invalid = example("missing = 1", "0.25")
        if case .failure(let failure) = SpecValidator().validate(invalid) {
            #expect(failure.issues.contains { $0.path == "layers[2].arg" })
        } else { Issue.record("accepted missing target") }
        #expect(StateCheck.deadButtons(in: example("cups = 0", "1.1")).map(\.index) == [2])
        #expect(StateCheck.deadButtons(in: example("cups = 0", "0.25")).isEmpty)
    }

    @Test func simultaneousWritersUseTheSameCache() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let variable = StateVariable(key: "cups", min: 0, max: 100)
        let tap = StateTap(scope: "shared", variables: [variable], run: "cups += 1")
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<2 {
                group.addTask {
                    let cache = DataCache(directory: root)
                    for _ in 0..<25 {
                        try cache.modify(WidgetStates.cacheName, initial: WidgetStates()) { $0.run(tap) }
                    }
                }
            }
            try await group.waitForAll()
        }
        let latest = WidgetStates.load(DataCache(directory: root))
        #expect(latest.value(of: variable, scope: "shared", on: .now, zone: zone) == 50)
    }
}

extension WidgetStateTests {
    @Test func movingBetweenHomeAndLockKeepsEditedGoal() throws {
        let source = spec([StateVariable(key: "cups", min: 0, max: 20, reset: .daily, goal: 8)],
                          text: "{{state.cups}} / {{state.cups.goal}}", buttons: ["cups += 1"])
        let original = SavedDesign(name: "Water", template: source)
        var lock = original.moved(to: .inline)
        #expect(lock.spec.state?.first?.goal == 8)
        lock.spec.state?[0].goal = 12
        let home = lock.moved(to: nil)
        #expect(home.spec.state?.first?.goal == 12)
        #expect(home.stateScope == original.stateScope)
        #expect(home.spec.layers == original.spec.layers)
    }
}
