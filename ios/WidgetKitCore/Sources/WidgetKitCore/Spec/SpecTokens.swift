import Foundation

/// Theme color tokens (TEMPLATES.md "Style tokens", ADR-011). A spec color may be `#RRGGBB(AA)`
/// or one of these tokens; tokens resolve per theme, so one template renders light and dark,
/// and the editor can change `accent` later.
public enum SpecTokens {
    public static let names = ["bg", "fg", "muted", "accent", "outer", "line", "dim", "onAccent"]

    public static func isToken(_ value: String) -> Bool {
        value.hasPrefix("@") && names.contains(String(value.dropFirst()))
    }

    /// The hex value of a token for a theme.
    public static func hex(_ name: String, theme: SpecTheme) -> String? {
        let light = theme == .light
        switch name {
        case "bg": return light ? "#FFFFFF" : "#0E0E0E"
        case "fg": return light ? "#0E0E0E" : "#FFFFFF"
        case "muted": return light ? "#8A8A8A" : "#7A7A7A"
        case "accent": return "#E2231A"
        case "outer": return light ? "#E6E9EC" : "#000000"
        // Dividers and tracks.
        case "line": return light ? "#0E0E0E1F" : "#FFFFFF26"
        // Unlit dots.
        case "dim": return light ? "#0E0E0E1A" : "#FFFFFF26"
        case "onAccent": return "#FFFFFF"
        default: return nil
        }
    }
}

extension WidgetSpec {
    /// The same spec with every color token replaced by its hex value for `theme` (and `theme`
    /// set). Tokens appear only as whole JSON string values, so a JSON round trip is exact.
    /// `overrides` (token name → hex, e.g. a design's accent) win over the theme's values.
    public func resolvingTokens(theme: SpecTheme? = nil, overrides: [String: String] = [:]) -> WidgetSpec {
        // The Lock Screen tints by brightness (ADR-031), so dark text all but disappears there: always the dark theme,
        // which draws in white, whatever Light or a palette says (ADR-051).
        let theme = family.isLockScreen ? .dark : theme ?? self.theme
        let overrides = family.isLockScreen ? [:] : overrides
        if let known = Self.resolved.value(of: self, theme: theme, overrides: overrides) { return known }
        guard var json = (try? JSONEncoder().encode(self)).flatMap({ String(data: $0, encoding: .utf8) }) else { return self }
        for name in SpecTokens.names {
            let override = overrides[name].flatMap { HexColor.parse($0) == nil ? nil : $0 }
            if let hex = override ?? SpecTokens.hex(name, theme: theme) {
                json = json.replacingOccurrences(of: "\"@\(name)\"", with: "\"\(hex)\"")
            }
        }
        guard var resolved = try? JSONDecoder().decode(WidgetSpec.self, from: Data(json.utf8)) else { return self }
        resolved.theme = theme
        Self.resolved.store(resolved, of: self, theme: theme, overrides: overrides)
        return resolved
    }

    /// A timeline draws one spec up to 120 times, twice per entry; encoding it each time was most of the wait (ADR-051).
    private static let resolved = ResolvedSpecs()
}

/// A parsed layer `when` condition (ADR-011).
public struct SpecCondition: Sendable, Equatable {
    public enum Test: Sendable, Equatable {
        case truthy
        case falsy
        case equals(String)
        case notEquals(String)
        /// `>=`, `<=`, `>` or `<` on the binding's number.
        case compare(String, Double)
        /// `in 0.5..0.89`: a number from low to high, both included.
        case range(Double, Double)
        /// `in rain,storm`: one of these texts.
        case anyOf([String])
    }

    public let binding: String
    public let test: Test

    /// `"{{b}}"`, `"!{{b}}"`, `"{{b}} == value"`, `"{{b}} != value"`, `"{{b}} >= 0.9"` (also `<=`, `>`, `<`),
    /// `"{{b}} in 0.5..0.89"` or `"{{b}} in rain,storm"`; nil for anything else.
    public init?(_ text: String) {
        var rest = text.trimmingCharacters(in: .whitespaces)
        var negated = false
        if rest.hasPrefix("!") {
            negated = true
            rest = String(rest.dropFirst()).trimmingCharacters(in: .whitespaces)
        }
        guard rest.hasPrefix("{{"), let close = rest.range(of: "}}") else { return nil }
        binding = String(rest[rest.index(rest.startIndex, offsetBy: 2)..<close.lowerBound]).trimmingCharacters(in: .whitespaces)
        let tail = rest[close.upperBound...].trimmingCharacters(in: .whitespaces)
        if tail.isEmpty {
            test = negated ? .falsy : .truthy
        } else if negated {
            return nil
        } else if tail.hasPrefix("==") || tail.hasPrefix("!=") {
            let value = tail.dropFirst(2).trimmingCharacters(in: .whitespaces)
            guard !value.isEmpty else { return nil }
            test = tail.hasPrefix("==") ? .equals(value) : .notEquals(value)
        } else if let symbol = [">=", "<=", ">", "<"].first(where: { tail.hasPrefix($0) }) {
            guard let number = Double(tail.dropFirst(symbol.count).trimmingCharacters(in: .whitespaces)) else { return nil }
            test = .compare(symbol, number)
        } else if tail.hasPrefix("in ") {
            let list = tail.dropFirst(3).trimmingCharacters(in: .whitespaces)
            let bounds = list.components(separatedBy: "..").map { Double($0.trimmingCharacters(in: .whitespaces)) }
            if bounds.count == 2, let low = bounds[0], let high = bounds[1] {
                test = .range(low, high)
            } else {
                let items = list.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                guard !items.isEmpty else { return nil }
                test = .anyOf(items)
            }
        } else {
            return nil
        }
        guard !binding.isEmpty else { return nil }
    }
}

/// A whole `when`: conditions joined by `&&` and `||` (`&&` binds tighter, no parentheses, ADR-028).
public struct SpecExpression: Sendable, Equatable {
    /// Any of these groups holds when all its conditions hold.
    public let groups: [[SpecCondition]]

    public init?(_ text: String) {
        var groups: [[SpecCondition]] = []
        for group in text.components(separatedBy: "||") {
            let conditions = group.components(separatedBy: "&&").map { SpecCondition($0) }
            guard !conditions.isEmpty, conditions.allSatisfy({ $0 != nil }) else { return nil }
            groups.append(conditions.compactMap { $0 })
        }
        guard !groups.isEmpty else { return nil }
        self.groups = groups
    }

    public var bindings: [String] { groups.flatMap { $0.map(\.binding) } }
}

/// The last few specs with their tokens resolved.
private final class ResolvedSpecs: @unchecked Sendable {
    private struct Entry {
        let spec: WidgetSpec
        let theme: SpecTheme
        let overrides: [String: String]
        let result: WidgetSpec
    }

    private let lock = NSLock()
    private var entries: [Entry] = []

    func value(of spec: WidgetSpec, theme: SpecTheme, overrides: [String: String]) -> WidgetSpec? {
        lock.lock()
        let known = entries
        lock.unlock()
        return known.first { $0.theme == theme && $0.overrides == overrides && $0.spec == spec }?.result
    }

    func store(_ result: WidgetSpec, of spec: WidgetSpec, theme: SpecTheme, overrides: [String: String]) {
        lock.lock()
        defer { lock.unlock() }
        entries.insert(Entry(spec: spec, theme: theme, overrides: overrides, result: result), at: 0)
        if entries.count > 6 { entries.removeLast() }
    }
}
