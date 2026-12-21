import Foundation

/// Normalize lossless frame spellings only. Never invent a position, action or binding.
enum AIFrameRepair {
    static func normalize(_ layers: JSONValue, depth: Int = 0) throws -> JSONValue {
        guard depth <= 8 else { throw AIValidationError("Layers are nested too deeply.") }
        guard case .array(let entries) = layers else { return layers }
        return .array(try entries.map { layer in
            guard case .object(var fields) = layer else { return layer }
            if case .object(var frame)? = fields["frame"] {
                for (alias, key) in [("width", "w"), ("height", "h")] {
                    if let value = frame.removeValue(forKey: alias) {
                        guard frame[key] == nil || frame[key] == value else {
                            throw AIValidationError("Conflicting frame dimensions. Supply only w and h.")
                        }
                        frame[key] = value
                    }
                }
                for key in ["x", "y", "w", "h"] {
                    if case .string(let text)? = frame[key], let value = Double(text), value.isFinite {
                        frame[key] = .number(value)
                    }
                }
                fields["frame"] = .object(frame)
            }
            if let children = fields["children"] {
                fields["children"] = try normalize(children, depth: depth + 1)
            }
            return .object(fields)
        })
    }
}
