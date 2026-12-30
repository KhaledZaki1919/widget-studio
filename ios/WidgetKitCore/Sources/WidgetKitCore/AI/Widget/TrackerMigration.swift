import Foundation

/// Only bundled rules may define slots. User data can fill scalar values, never instructions.
enum TrackerMigration {
    struct Problem: Error { let path: String }

    static func convert(_ input: [String: JSONValue], rules: Data) throws -> [String: JSONValue] {
        let table = try JSONDecoder().decode([[String: JSONValue]].self, from: rules)
        guard case .array(let habits)? = input["settings"]?["habits"]?["default"],
              (1...table.count).contains(habits.count) else { throw Problem(path: "$.settings.habits.default") }
        let rule = table[habits.count - 1]
        guard let pattern = rule["input"], let output = rule["output"] else { throw Problem(path: "migration") }
        var slots: [String: JSONValue] = [:]
        try match(pattern, .object(input), "$", &slots)
        guard case .object(let result) = try fill(output, slots) else { throw Problem(path: "migration") }
        return result
    }

    private static func match(_ pattern: JSONValue, _ value: JSONValue, _ path: String, _ slots: inout [String: JSONValue]) throws {
        if let key = pattern["slot"]?.stringValue {
            guard accepts(value, kind: pattern["kind"]?.stringValue) else { throw Problem(path: path) }
            slots[key] = value
            return
        }
        switch (pattern, value) {
        case (.object(let a), .object(let b)):
            if let key = Set(a.keys).symmetricDifference(b.keys).sorted().first { throw Problem(path: path + "." + key) }
            for key in a.keys.sorted() {
                try match(a[key] ?? .null, b[key] ?? .null, path + "." + key, &slots)
            }
        case (.array(let a), .array(let b)):
            guard a.count == b.count else { throw Problem(path: path) }
            for i in a.indices { try match(a[i], b[i], path + "[\(i)]", &slots) }
        default:
            guard pattern == value else { throw Problem(path: path) }
        }
    }

    private static func accepts(_ value: JSONValue, kind: String?) -> Bool {
        if kind == "number" {
            switch value {
            case .int(let n): return (0...1_000_000_000).contains(n)
            case .number(let n): return (0...1_000_000_000).contains(n)
            default: return false
            }
        }
        guard let s = value.stringValue else { return false }
        return !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && s.utf8.count <= (kind == "title" ? 60 : 100) && !s.contains("{{")
    }

    private static func fill(_ value: JSONValue, _ slots: [String: JSONValue]) throws -> JSONValue {
        if let key = value["slot"]?.stringValue {
            guard let replacement = slots[key] else { throw Problem(path: key) }
            return replacement
        }
        switch value {
        case .object(let values): return .object(try values.mapValues { try fill($0, slots) })
        case .array(let values): return .array(try values.map { try fill($0, slots) })
        default: return value
        }
    }
}
