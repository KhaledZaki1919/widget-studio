import SwiftUI

/// The colors of a weather symbol with `style: color` (ADR-049). The cloud keeps the layer's color, so it
/// reads on light and dark cards; sun, moon, rain, snow and lightning get their own.
enum WeatherIconColors {
    static let sun = "#F5A623"
    static let moon = "#8FA3E8"
    static let rain = "#3D9BF0"
    static let snow = "#6FC3E8"

    /// The palette in the symbol's layer order; nil for a symbol without colors of its own.
    static func palette(for symbol: String, base: String) -> [String]? {
        let parts = Set(symbol.split(separator: ".").map(String.init))
        if parts.contains("cloud") {
            if parts.contains("bolt") { return parts.contains("rain") ? [base, sun, rain] : [base, sun] }
            if parts.contains("sun") { return parts.contains("rain") ? [base, sun, rain] : [base, sun] }
            if parts.contains("moon") { return parts.contains("rain") ? [base, moon, rain] : [base, moon] }
            if !parts.isDisjoint(with: ["rain", "heavyrain", "drizzle"]) { return [base, rain] }
            if !parts.isDisjoint(with: ["snow", "sleet", "hail"]) { return [base, snow] }
            return nil
        }
        if parts.contains("sun") { return [sun, sun] }
        if parts.contains("moon") { return [moon, moon] }
        if parts.contains("snowflake") { return [snow, snow] }
        return nil
    }
}

/// A symbol in its style: one color, or a weather symbol's own palette. On a Tinted or Clear home screen
/// the system colors it, so it stays in one color there.
struct StyledSymbol: View {
    let name: String
    let color: String
    let style: IconStyle?
    @Environment(\.specAccented) private var accented

    var body: some View {
        if style == .color, !accented, let palette = WeatherIconColors.palette(for: name, base: color) {
            Image(systemName: name)
                .symbolRenderingMode(.palette)
                .foregroundStyle(Color(hex: palette[0]), Color(hex: palette[1]), Color(hex: palette[palette.count - 1]))
        } else {
            Image(systemName: name).foregroundStyle(Color(hex: color))
        }
    }
}

/// The battery icon (ADR-049): filled to the real level, where SF Symbols has only five steps (87% looked like 75%).
/// A bolt shows charging, so color is never the only sign. It keeps its direction in Arabic, like the system's.
struct BatteryIcon: View {
    let level: Double
    let charging: Bool
    let color: String
    let style: IconStyle?
    /// The font size of the symbol it replaces, in points.
    let size: CGFloat
    @Environment(\.specAccented) private var accented

    static let full = "#34C759"
    static let low = "#FF3B30"

    static func fill(level: Double, charging: Bool, color: String, style: IconStyle?) -> String {
        guard style == .color else { return color }
        return charging ? full : level <= 0.2 ? low : color
    }

    /// The filled width of the inside; a sliver stays visible until the battery is empty.
    static func filled(level: Double, inside width: CGFloat) -> CGFloat {
        let share = min(max(level, 0), 1)
        return share == 0 ? 0 : max(width * share, width * 0.06)
    }

    var body: some View {
        let height = size * 0.62
        let width = size * 1.12
        let line = max(size * 0.065, 0.75)
        let gap = line * 1.5
        let inside = width - 2 * gap
        let tint = accented ? color : Self.fill(level: level, charging: charging, color: color, style: style)
        HStack(spacing: size * 0.04) {
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: height * 0.3, style: .continuous)
                    .strokeBorder(Color(hex: color), lineWidth: line)
                RoundedRectangle(cornerRadius: height * 0.16, style: .continuous)
                    .fill(Color(hex: tint).opacity(charging ? 0.45 : 1))
                    .frame(width: Self.filled(level: level, inside: inside), height: height - 2 * gap)
                    .padding(.leading, gap)
                if charging {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: height * 0.62, weight: .bold))
                        .foregroundStyle(Color(hex: color))
                        .frame(width: width)
                }
            }
            .frame(width: width, height: height)
            Capsule().fill(Color(hex: color)).frame(width: size * 0.07, height: height * 0.36)
        }
        .environment(\.layoutDirection, .leftToRight)
    }
}
