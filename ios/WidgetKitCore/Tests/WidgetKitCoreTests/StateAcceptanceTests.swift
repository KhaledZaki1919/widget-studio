import Foundation
import Testing
@testable import WidgetKitCore

/// The clock (S02) and what an import must refuse (I03). `StateAcceptanceTest.kt` runs the same `clock.json` and `refused.json`.
struct StateAcceptanceTests {
    struct Walk: Decodable {
        struct Step: Decodable {
            var at: String
            var zone: String
            var tap: String?
            var expect: [String: Double]
        }

        var name: String
        var steps: [Step]
    }

    struct Refused: Decodable {
        var name: String
        var from: String?
        var to: String?
        var add: [JSONValue]?
        /// Where the message must point; nil when the file can't even be read as a design.
        var path: String?
    }

    static let folder = WidgetScenarioTests.folder
    static let variables = [
        StateVariable(key: "walk", reset: .daily, type: .flag), StateVariable(key: "cups", min: 0, max: 20, reset: .daily, goal: 8),
        StateVariable(key: "week", reset: .weekly), StateVariable(key: "month", reset: .monthly),
    ]

    /// Every reading is taken from a store written to disk and read back, as a widget does after the app was closed.
    @Test func theCalendarDecidesWhenADayStarts() throws {
        let walks = try JSONDecoder().decode([Walk].self, from: Data(contentsOf: Self.folder.appendingPathComponent("clock.json")))
        #expect(walks.count == 6)
        for walk in walks {
            var states = WidgetStates()
            for (index, step) in walk.steps.enumerated() {
                let date = try #require(ISO8601DateFormatter().date(from: step.at)), zone = try #require(TimeZone(identifier: step.zone))
                if let run = step.tap { states.run(StateTap(scope: "a", variables: Self.variables, run: run), at: date, zone: zone) }
                states = try JSONDecoder().decode(WidgetStates.self, from: JSONEncoder().encode(states))
                let shown = states.preview(Self.variables, scope: "a", date: date, zone: zone)
                for (reading, value) in step.expect {
                    #expect(shown["state." + reading].flatMap(Double.init) == value, "\(walk.name), step \(index + 1): \(reading) is \(shown["state." + reading] ?? "missing")")
                }
            }
        }
    }

    @Test func refusedWithItsPlace() throws {
        let water = try String(contentsOf: Self.folder.appendingPathComponent("designs/water.json"), encoding: .utf8)
        #expect(throws: Never.self) { try ExternalAI.importWidget(water) }
        let cases = try JSONDecoder().decode([Refused].self, from: Data(contentsOf: Self.folder.appendingPathComponent("refused.json")))
        #expect(cases.count >= 12)
        for item in cases {
            var text = water
            if let from = item.from, let to = item.to { text = text.replacingOccurrences(of: from, with: to) }
            if let add = item.add { text = text.replacingOccurrences(of: "\"state\": [", with: "\"state\": [" + add.map { $0.jsonString() + "," }.joined()) }
            #expect(text != water, "\(item.name): nothing was changed")
            do {
                _ = try ExternalAI.importWidget(text)
                Issue.record("\(item.name): was accepted")
            } catch let error as ExternalAI.ImportError {
                if let path = item.path { #expect("\(error)".contains(path), "\(item.name): \(error)") }
            }
        }
    }

    /// Far too much of something: refused at once, without a crash.
    @Test func oversizedInputIsRefusedQuickly() throws {
        let water = try String(contentsOf: Self.folder.appendingPathComponent("designs/water.json"), encoding: .utf8)
        func state(_ json: String) -> String { water.replacingOccurrences(of: "\"state\": [", with: "\"state\": [" + json + ",") }
        let nested = String(repeating: "abs (", count: 5_000) + "cups" + String(repeating: ")", count: 5_000)
        let chain = (0..<1_000).map { "{\"key\":\"v\($0)\",\"formula\":\"+ v\($0 + 1) 1\"}" }.joined(separator: ",")
        let stack = String(repeating: "{\"type\":\"stack\",\"axis\":\"vertical\",\"children\":[", count: 3_000)
        let stackEnd = String(repeating: "]}", count: 3_000)
        let bad = [
            "a formula 5,000 deep": state("{\"key\":\"deep\",\"formula\":\"\(nested)\"}"),
            "a thousand variables": state(chain),
            "a thousand commands": water.replacingOccurrences(of: "cups += 1", with: Array(repeating: "cups += 1", count: 1_000).joined(separator: ";")),
            "stacks 3,000 deep": water.replacingOccurrences(of: "\"layers\": [", with: "\"layers\": [" + stack + stackEnd + ","),
            "a file of three megabytes": water + String(repeating: " ", count: 10) + "{\"x\":\"" + String(repeating: "y", count: 3_000_000) + "\"}",
        ]
        for (name, text) in bad {
            let started = Date()
            #expect(throws: ExternalAI.ImportError.self, "\(name)") { try ExternalAI.importWidget(text) }
            #expect(Date().timeIntervalSince(started) < 20, "\(name) took too long")
        }
    }

    /// S03: the second of two commands can't run, so the first isn't kept either, and nothing is written.
    @Test func aTapHappensWholeOrNotAtAll() {
        let tap = StateTap(scope: "a", variables: Self.variables, run: "cups += 1; missing += 1")
        var states = WidgetStates()
        states.run(StateTap(scope: "a", variables: Self.variables, run: "cups += 3"), at: .now, zone: .current)
        let before = states
        states.run(tap, at: .now, zone: .current)
        #expect(states == before)
    }
}
