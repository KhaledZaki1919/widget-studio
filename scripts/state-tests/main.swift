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

struct TrackerFixture: Decodable {
    struct Layer: Decodable { let action, arg: String? }
    let state: [StateVariable]
    let layers: [Layer]
}
let directory = URL(fileURLWithPath: CommandLine.arguments[1]).deletingLastPathComponent()
for file in ["water", "daily-habits", "converted"] {
    let fixture = try decoder.decode(TrackerFixture.self, from: Data(contentsOf: directory.appendingPathComponent(file + ".json")))
    let vars = fixture.state
    let actions = fixture.layers.filter { $0.action == "state.run" }.compactMap(\.arg)
    let now = iso.date(from: "2027-01-01T22:30:00Z")!
    let west = TimeZone(identifier: "America/New_York")!
    var store = WidgetStates()
    func read(_ k: String, _ part: String = "", _ tz: TimeZone = zone, _ scope: String = "shared") -> Double {
        store.metric(part, variable: vars.first { $0.key == k }!, scope: scope, date: now, zone: tz, variables: vars)!
    }
    func execute(_ command: String) throws {
        precondition(actions.contains(command))
        let tap = StateTap(scope: "shared", variables: vars, run: command)
        store.run(StateTap(payload: tap.payload!)!, at: now, zone: zone)
        store = try decoder.decode(WidgetStates.self, from: JSONEncoder().encode(store))
    }
    if file == "daily-habits" {
        precondition(actions.count == 4 && read("pending") == 4)
        for action in actions {
            let key = String(action.prefix { $0 != " " })
            try execute(action)
            precondition(read("pending") == 3 && read(key, "day0") == 1 && read(key, "streak") == 1)
            precondition(read(key, "", west) == 0 && read(key, "", zone, "other") == 0)
            try execute(action)
            precondition(read("pending") == 4 && read(key, "day0") == 0 && read(key, "streak") == 0)
        }
    } else {
        try execute("cups += 1")
        precondition(read("cups") == 1 && read("cups", "remaining") == 7 && read("cups", "progress") == 0.125)
        precondition(read("cups", "", west) == 0 && read("cups") == 1)
        try execute("cups -= 1")
        precondition(read("cups") == 0 && read("cups", "remaining") == 8 && read("cups", "progress") == 0)
        for _ in 1...25 { try execute("cups += 1") }
        precondition(read("cups") == 20 && read("cups", "progress") == 1 && read("cups", "remaining") == 0)
    }
    print("Swift: fixture actions passed for " + file)
}
