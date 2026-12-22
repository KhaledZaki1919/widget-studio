import Foundation

/// ADR-035: preset outlines as points in a unit square (0…1, y down). Twin of `ShapePresets` in
/// Kotlin; the tests compare a few points.
public enum ShapePresets {
    public struct Point: Equatable, Sendable {
        public let x: Double
        public let y: Double
    }

    public static func points(_ kind: String, direction: String? = nil) -> [Point] {
        switch kind {
        case "heart":
            return fitted((0..<72).map { step in
                let t = Double(step) / 72 * 2 * .pi
                return (16 * pow(sin(t), 3), -(13 * cos(t) - 5 * cos(2 * t) - 2 * cos(3 * t) - cos(4 * t)))
            })
        case "drop":
            return fitted((0..<72).map { step in
                let t = Double(step) / 72 * 2 * .pi
                return (sin(t) * pow(sin(t / 2), 1.5), -cos(t))
            })
        case "cross":
            let a = 1.0 / 3, b = 2.0 / 3
            return [(a, 0), (b, 0), (b, a), (1, a), (1, b), (b, b), (b, 1), (a, 1), (a, b), (0, b), (0, a), (a, a)].map { Point(x: $0.0, y: $0.1) }
        case "arrow":
            let right: [(Double, Double)] = [(0, 0.3), (0.6, 0.3), (0.6, 0), (1, 0.5), (0.6, 1), (0.6, 0.7), (0, 0.7)]
            return right.map { x, y in
                switch direction {
                case "left": Point(x: 1 - x, y: y)
                case "up": Point(x: y, y: 1 - x)
                case "down": Point(x: y, y: x)
                default: Point(x: x, y: y)
                }
            }
        case "semicircle":
            return arc(180) { t in ((1 - cos(t)) / 2, 1 - sin(t)) }.map { turned($0, direction) }
        case "quarter":
            return (arc(90) { t in (sin(t), 1 - cos(t)) } + [Point(x: 0, y: 1)]).map { turned($0, direction) }
        default: return []
        }
    }

    private static func arc(_ degrees: Int, _ at: (Double) -> (Double, Double)) -> [Point] {
        stride(from: 0, through: degrees, by: 5).map { let p = at(Double($0) * .pi / 180); return Point(x: p.0, y: p.1) }
    }

    /// `up` (`topRight`) as drawn; the others turn it clockwise in the unit square.
    private static func turned(_ p: Point, _ direction: String?) -> Point {
        switch direction {
        case "right", "bottomRight": Point(x: 1 - p.y, y: p.x)
        case "down", "bottomLeft": Point(x: 1 - p.x, y: 1 - p.y)
        case "left", "topLeft": Point(x: p.y, y: 1 - p.x)
        default: p
        }
    }

    /// Scales raw points to fill the unit square.
    static func fitted(_ raw: [(Double, Double)]) -> [Point] {
        let xs = raw.map(\.0), ys = raw.map(\.1)
        let minX = xs.min() ?? 0, maxX = xs.max() ?? 1, minY = ys.min() ?? 0, maxY = ys.max() ?? 1
        return raw.map { Point(x: ($0.0 - minX) / max(maxX - minX, 1e-9), y: ($0.1 - minY) / max(maxY - minY, 1e-9)) }
    }
}
