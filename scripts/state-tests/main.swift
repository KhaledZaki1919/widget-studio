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

let paged = try decoder.decode(TrackerFixture.self, from: Data(contentsOf: directory.appendingPathComponent("paged-habits.json")))
let pager = paged.layers.compactMap(\.arg)
precondition(pager.count == 7)
let instant = iso.date(from: "2027-01-01T10:00:00Z")!
var saved = WidgetStates()
for index in [1, 2, 0, 3, 4, 0, 5, 6, 0] {
    saved.run(StateTap(scope: "six", variables: paged.state, run: pager[index]), at: instant, zone: zone)
    saved = try decoder.decode(WidgetStates.self, from: JSONEncoder().encode(saved))
    let preview = saved.preview(paged.state, scope: "six", date: instant, zone: zone)
    if index != 0 {
        precondition(Double(preview["state.page"]!) == Double((index + 1) / 2))
        precondition(Double(preview["state.pending"]!) == Double(6 - index))
    }
}
let wrapped = saved.preview(paged.state, scope: "six", date: instant, zone: zone)
precondition(Double(wrapped["state.page"]!) == 1 && Double(wrapped["state.pending"]!) == 0)
print("Swift: six habits, three pages and wraparound passed")

let rules = try Data(contentsOf: URL(fileURLWithPath: "ios/WidgetKitCore/Sources/WidgetKitCore/Resources/Spec/tracker-migration.json"))
let input = try String(contentsOf: directory.appendingPathComponent("reference.json"), encoding: .utf8)
func migrate(_ text: String) throws -> JSONValue {
    let root = try decoder.decode([String: JSONValue].self, from: Data(text.utf8))
    return .object(try TrackerMigration.convert(root, rules: rules))
}
let expectedConversion = try decoder.decode(JSONValue.self, from: Data(contentsOf: directory.appendingPathComponent("converted.json")))
let converted = try migrate(input)
precondition(converted == expectedConversion)
for (from, to) in [("increment", "execute"), ("gte", "unknown"), ("مشي", "{{state.bad}}")] {
    let broken = input.replacingOccurrences(of: from, with: to)
    precondition((try? migrate(broken)) == nil)
}
for list in ["[\"مشي\"]", "[\"مشي\", \"مشي\"]", "[\"مشي\", \"مشي\", \"مشي\"]"] {
    let edited = input.replacingOccurrences(of: "[\"مشي\", \"قراية\", \"نوم بدري\"]", with: list)
        .replacingOccurrences(of: "\"default\": 8", with: "\"default\": 10")
    let result = try migrate(edited)
    guard case .array(let fields)? = result["fields"], case .array(let state)? = result["state"] else { fatalError("migration lost state") }
    precondition(fields.count == list.components(separatedBy: ",").count && state.first?["goal"] == .int(10))
}
print("Swift: native migration and three invalid inputs passed")
