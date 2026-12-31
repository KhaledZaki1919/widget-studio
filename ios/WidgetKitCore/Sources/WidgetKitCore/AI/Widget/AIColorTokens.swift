import Foundation

/// AI output to theme tokens (M6.1): models often write the palette as plain hex, which the
/// editor's color pickers can't reach. Every hex close to `bg`, `fg` or `accent` becomes that
/// token, and the most frequent grayish secondary text color becomes `@muted` (with its value
/// kept as the design's `muted` override), so the global pickers work as they do for templates.
public enum AIColorTokens {
    /// How close (0…√3 in RGB) a color must be to count as the palette color.
    static let tolerance = 0.09

    public static func tokenize(_ value: JSONValue, colors: inout [String: String]) -> JSONValue {
        let palette: [(String, HexColor)] = ["accent", "bg", "fg"].compactMap { token in colors[token].flatMap(HexColor.parse).map { (token, $0) } }
        if colors["muted"] == nil, let muted = secondaryColor(in: value, palette: palette.map(\.1)) {
            colors["muted"] = muted
        }
        readableMuted(uses: value, &colors)
        var all = palette
        if let muted = colors["muted"].flatMap(HexColor.parse) { all.append(("muted", muted)) }
        return replace(value, with: all, ink: inkOnAccent(colors))
    }

    /// `@onAccent` is white, which disappears on a light accent such as lime or amber. There it becomes the card's own
    /// dark (or light) color, whichever reads better (ADR-059).
    static func inkOnAccent(_ colors: [String: String]) -> String {
        guard let accent = colors["accent"].flatMap(HexColor.parse), let white = HexColor.parse("#FFFFFF"),
              AIWidgetParser.contrast(white, accent) < AIWidgetParser.minimumContrast else { return "@onAccent" }
        func reads(_ token: String) -> Double { colors[token].flatMap(HexColor.parse).map { AIWidgetParser.contrast($0, accent) } ?? 0 }
        let best = reads("bg") >= reads("fg") ? "bg" : "fg"
        return reads(best) >= AIWidgetParser.minimumContrast ? "@" + best : "#0E0E0E"
    }

    /// `@muted` without a color of its own is the main text color, faded toward this card as far as it stays readable
    /// (4.5:1): the theme's gray is made for black and white cards. A muted color from the image only changes when it is
    /// too faint to read (3:1), ADR-059.
    static func readableMuted(uses value: JSONValue, _ colors: inout [String: String]) {
        guard let bg = colors["bg"].flatMap(HexColor.parse), let fg = colors["fg"].flatMap(HexColor.parse) else { return }
        let own = colors["muted"].flatMap(HexColor.parse)
        guard own != nil || mentions("@muted", value) else { return }
        let least = own == nil ? 4.5 : AIWidgetParser.minimumContrast
        let start = own ?? mix(fg, bg, 0.45)
        if own != nil, AIWidgetParser.contrast(start, bg) >= least { return }
        let steps = (0...10).map { mix(start, fg, Double($0) / 10) }
        colors["muted"] = hex(steps.first { AIWidgetParser.contrast($0, bg) >= least } ?? fg)
    }

    private static func mentions(_ token: String, _ value: JSONValue) -> Bool {
        switch value {
        case .string(let text): text == token
        case .array(let items): items.contains { mentions(token, $0) }
        case .object(let fields): fields.values.contains { mentions(token, $0) }
        default: false
        }
    }

    /// `share` of the way from one color to another, as whole channel values.
    private static func mix(_ from: HexColor, _ to: HexColor, _ share: Double) -> HexColor {
        func channel(_ a: Double, _ b: Double) -> Double { ((a + (b - a) * share) * 255).rounded() / 255 }
        return HexColor(red: channel(from.red, to.red), green: channel(from.green, to.green), blue: channel(from.blue, to.blue), alpha: 1)
    }

    private static func hex(_ color: HexColor) -> String {
        "#" + [color.red, color.green, color.blue].map { value -> String in
            let digits = String(Int((value * 255).rounded()), radix: 16, uppercase: true)
            return digits.count == 1 ? "0" + digits : digits
        }.joined()
    }

    static func replace(_ value: JSONValue, with palette: [(String, HexColor)], ink: String = "@onAccent") -> JSONValue {
        switch value {
        case .string("@onAccent"):
            return .string(ink)
        case .string(let text):
            guard let color = opaque(text), let match = palette.min(by: { distance($0.1, color) < distance($1.1, color) }),
                  distance(match.1, color) <= tolerance else { return value }
            return .string("@" + match.0)
        case .array(let items):
            return .array(items.map { replace($0, with: palette, ink: ink) })
        case .object(let fields):
            return .object(fields.mapValues { replace($0, with: palette, ink: ink) })
        default:
            return value
        }
    }

    /// The most used text color that isn't a palette color and is grayish (low saturation).
    static func secondaryColor(in value: JSONValue, palette: [HexColor]) -> String? {
        var counts: [String: Int] = [:]
        func visit(_ value: JSONValue) {
            switch value {
            case .object(let fields):
                if case .string("text")? = fields["type"], let hex = fields["color"]?.stringValue, let color = opaque(hex),
                   !palette.contains(where: { distance($0, color) <= tolerance }), isGrayish(color) {
                    counts[hex.uppercased(), default: 0] += 1
                }
                fields.values.forEach(visit)
            case .array(let items):
                items.forEach(visit)
            default:
                break
            }
        }
        visit(value)
        return counts.max { $0.value < $1.value || ($0.value == $1.value && $0.key > $1.key) }?.key
    }

    static func opaque(_ text: String) -> HexColor? {
        guard let color = HexColor.parse(text), color.alpha > 0.99 else { return nil }
        return color
    }

    static func isGrayish(_ color: HexColor) -> Bool {
        let high = max(color.red, color.green, color.blue)
        let low = min(color.red, color.green, color.blue)
        return high - low < 0.12
    }

    static func distance(_ first: HexColor, _ second: HexColor) -> Double {
        let red = first.red - second.red
        let green = first.green - second.green
        let blue = first.blue - second.blue
        return (red * red + green * green + blue * blue).squareRoot()
    }
}
