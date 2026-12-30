import Foundation

struct Vectors: Decodable {
    struct Run: Decodable {
        struct Tap: Decodable { let at, run: String }
        let name, at: String
        let state: [StateVariable]
        let taps: [Tap]
        let shows: [String: String]
    }
    let runs: [Run]
    let invalidCommands: [String]
}
let decoder = JSONDecoder()
let vectors = try decoder.decode(Vectors.self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
let zone = TimeZone(identifier: "Africa/Cairo")!
let iso = ISO8601DateFormatter()
for test in vectors.runs {
    var states = WidgetStates()
    for event in test.taps {
        let tap = StateTap(scope: "A", variables: test.state, run: event.run)
        states.run(StateTap(payload: tap.payload!)!, at: iso.date(from: event.at)!, zone: zone)
        states = try decoder.decode(WidgetStates.self, from: JSONEncoder().encode(states))
    }
    for (binding, expected) in test.shows {
        let parts = binding.dropFirst(2).dropLast(2).components(separatedBy: ".")
        let variable = test.state.first { $0.key == parts[1] }!
        let metric = parts.count == 2 ? "" : parts[2]
        let now = iso.date(from: test.at)!
        precondition(states.value(of: variable, scope: "B", on: now, zone: zone) == variable.initial)
        let v = states.metric(metric, variable: variable, scope: "A", date: now, zone: zone, variables: test.state)!
        precondition((metric == "progress" ? (v * 100).rounded() : v) == Double(expected), "\(test.name) \(binding) \(v)")
    }
}
for text in vectors.invalidCommands { precondition(StateProgram(text) == nil) }
print("Swift: \(vectors.runs.count) scenarios, \(vectors.invalidCommands.count) invalid commands")
var first = StateVariable(key: "a")
first.formula = "add b 1"
var second = StateVariable(key: "b")
second.formula = "sub a 1"
precondition(StateMath.resolve([first, second], ["a": 0, "b": 0]) == nil)
precondition(StateMath.resolve([first], ["a": 0]) == nil)
