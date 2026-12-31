import Foundation

/// A number as people type it, on an Arabic keyboard too: "10", "١٠", "٧٫٥", "1,000". `TypedNumber.kt` runs the same `typed-numbers.json`.
public enum TypedNumber {
    /// nil when it doesn't read as one number.
    public static func read(_ text: String) -> Double? {
        var plain = ""
        for character in text.trimmingCharacters(in: .whitespacesAndNewlines) {
            switch character {
            case "٫": plain += "."
            case "٬", "\u{200E}", "\u{200F}": continue
            case "−": plain += "-"
            default:
                if let digit = character.wholeNumberValue, (0...9).contains(digit), character.unicodeScalars.count == 1, character.isNumber { plain += String(digit) } else { plain.append(character) }
            }
        }
        if plain.range(of: #"^-?[0-9]{1,3}(,[0-9]{3})+$"#, options: .regularExpression) != nil { plain = plain.replacingOccurrences(of: ",", with: "") }
        plain = plain.replacingOccurrences(of: ",", with: ".")
        guard plain.range(of: #"^-?[0-9]{1,12}(\.[0-9]{0,6})?$"#, options: .regularExpression) != nil else { return nil }
        return Double(plain.hasSuffix(".") ? String(plain.dropLast()) : plain)
    }

    /// The number the way a field shows it, so that reading it back gives the same.
    public static func text(_ value: Double?) -> String {
        guard let value else { return "" }
        return Int(exactly: value).map(String.init) ?? String(value)
    }
}
