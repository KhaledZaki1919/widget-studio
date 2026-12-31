import Foundation

/// Normalize lossless spellings only (frames, empty objects). Never invent a position, action or binding.
/// `cleanedLayers` in Generation.kt is its Android twin for the ADR-042 cases.
enum AIFrameRepair {
    static func family(_ raw: String) -> SpecFamily? {
        let aliases: [String: SpecFamily] = [
            "systemSmall": .small, "systemMedium": .medium, "systemLarge": .large,
            "systemExtraLargePortrait": .xlarge, "accessoryInline": .inline,
            "accessoryCircular": .circular, "accessoryRectangular": .rectangular
        ]
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return aliases[key] ?? SpecFamily(rawValue: key)
    }

    static func symbol(_ raw: String) -> String {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !Icons.isAllowed(name), Bindings.soleBinding(name) == nil else { return name }
        return Icons.closest(name) ?? name
    }

    private static func normalizeFrame(_ frame: inout [String: JSONValue]) throws {
        for (alias, key) in [("width", "w"), ("height", "h")] {
            if let value = frame.removeValue(forKey: alias) {
                guard frame[key] == nil || frame[key] == value else {
                    throw AIValidationError("Conflicting frame dimensions. Supply only w and h.")
                }
                frame[key] = value
            }
        }
        for key in ["x", "y", "w", "h"] {
            if case .string(let text)? = frame[key],
               let value = Double(text.trimmingCharacters(in: .whitespacesAndNewlines)), value.isFinite {
                frame[key] = .number(value)
            }
        }
    }

    /// A reply without a background has the palette's: `@bg`.
    static func background(_ object: inout [String: JSONValue]) {
        if (object["background"] ?? .null) == .null, object["palette"]?["bg"]?.stringValue != nil {
            object["background"] = ["type": "solid", "color": "@bg"]
        }
    }

    /// `EE` is the short day name in date patterns, as `EEE` is.
    static func dayNames(_ text: String) -> String {
        (1...7).reduce(text) { $0.replacingOccurrences(of: "{{week.d\($1).EE}}", with: "{{week.d\($1).EEE}}") }
    }

    /// `"x": 14, "y": 16, "width": 336, "height": 70` beside the layer's own fields is its frame. Read as a stack child's size, eleven of
    /// sixteen layers of a live answer stood on each other in the corner (eval 2026-12-31).
    private static func ownFrame(_ fields: inout [String: JSONValue]) {
        guard (fields["frame"] ?? .null) == .null else { return }
        var frame: [String: JSONValue] = [:]
        for (key, other) in [("x", "x"), ("y", "y"), ("w", "width"), ("h", "height")] {
            guard let value = [fields[key], fields[other]].compactMap({ $0 }).first(where: { $0 != .null }) else { return }
            frame[key] = value
        }
        for key in ["x", "y", "w", "h", "width", "height"] { fields[key] = nil }
        fields["frame"] = .object(frame)
    }

    /// One layer without a place stands in the corner, as it always did. Two would stand on each other, and only the model knows where
    /// they belong.
    static func placed(_ layers: JSONValue) throws -> JSONValue {
        guard case .array(let layers) = layers else { return layers }
        let lost = layers.indices.filter { index in
            guard case .object(let fields) = layers[index] else { return false }
            return (fields["frame"] ?? .null) == .null
        }
        guard lost.count > 1 else { return .array(layers) }
        throw AIValidationError(lost.map { "layers[\($0)].frame: missing. Give every layer of the widget \"frame\": {x, y, w, h}" }.joined(separator: "\n"))
    }

    /// A stack child has no position: a frame without one gives only its size.
    private static func childFrame(_ frame: [String: JSONValue], in fields: inout [String: JSONValue]) {
        guard (frame["x"] ?? .null) == .null || (frame["y"] ?? .null) == .null else { return }
        for (side, key) in [("w", "width"), ("h", "height")] where (fields[key] ?? .null) == .null {
            if let value = frame[side], value != .null { fields[key] = value }
        }
        fields["frame"] = nil
    }

    /// ADR-042 (eval 2026-12-22): an empty `path` bent straight text into a circle, and a live clock
    /// replaced a value that isn't digits, such as `{{time.words}}`.
    private static func cleanText(_ fields: inout [String: JSONValue]) {
        if case .object(let path)? = fields["path"], path.values.allSatisfy({ $0 == .null }) { fields["path"] = nil }
        // `none`, `title` and the like mean the text as written.
        if let letters = fields["case"], letters != "upper", letters != "lower" { fields["case"] = nil }
        if case .object(let live)? = fields["live"], live["kind"] == "time", let value = fields["value"]?.stringValue,
           value.contains("{{"), !value.contains("{{time.h"), !value.contains("{{time.mm") { fields["live"] = nil }
    }

    /// A masked picture written as a few `1`s means every dot is on.
    private static func fillMask(_ fields: inout [String: JSONValue]) {
        guard fields["mask"]?.stringValue != nil, let values = fields["values"]?.stringValue, !values.isEmpty, values.allSatisfy({ $0 == "1" }),
              let rows = whole(fields["rows"]), let cols = whole(fields["cols"]), (1...60).contains(rows), (1...60).contains(cols) else { return }
        fields["values"] = .string(String(repeating: "1", count: rows * cols))
    }

    private static func whole(_ value: JSONValue?) -> Int? {
        switch value {
        case .int(let number)?: number
        case .number(let number)?: Int(exactly: number)
        default: nil
        }
    }

    static func normalize(_ layers: JSONValue, depth: Int = 0) throws -> JSONValue {
        guard depth <= 8 else { throw AIValidationError("Layers are nested too deeply.") }
        guard case .array(let entries) = layers else { return layers }
        return .array(try entries.map { layer in
            guard case .object(var fields) = layer else { return layer }
            if depth == 0 { ownFrame(&fields) }
            if fields["type"] == "icon", let symbol = fields["symbol"]?.stringValue {
                fields["symbol"] = .string(Self.symbol(symbol))
            }
            if case .object(var frame)? = fields["frame"] {
                try normalizeFrame(&frame)
                fields["frame"] = .object(frame)
                if depth > 0 { childFrame(frame, in: &fields) }
            }
            if fields["type"] == "text" { cleanText(&fields) }
            if fields["type"] == "dotGrid" { fillMask(&fields) }
            // Only a grid reads `columns`: on another stack it changes nothing (it failed 4 of 6 replies).
            if fields["type"] == "stack", fields["axis"] != "grid" { fields["columns"] = nil }
            if let children = fields["children"] {
                fields["children"] = try normalize(children, depth: depth + 1)
            }
            return .object(fields)
        })
    }
}
