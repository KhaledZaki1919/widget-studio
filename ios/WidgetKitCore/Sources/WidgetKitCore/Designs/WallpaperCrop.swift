import CoreGraphics
import Foundation

/// ADR-033: a "transparent" background. The user takes a screenshot of an empty home screen page
/// (edit mode, swiped past the last icons) and picks where the widget sits; the app cuts that
/// part of the wallpaper and puts it under the design as its photo. The geometry is per screen
/// height in pixels, measured on the home screen (widget side lengths and the left, right, top,
/// middle and bottom origins). Unknown screens use the closest known aspect ratio, scaled; the
/// user can always move the cut by hand.
public enum WallpaperCrop {
    struct Geometry: Equatable {
        /// Small widget side, and origins, in pixels.
        var small: Double
        var left: Double
        var right: Double
        var top: Double
        var middle: Double
        var bottom: Double
        var width: Double
    }

    /// Screen height in pixels → geometry (portrait).
    static let known: [Int: Geometry] = [
        2796: Geometry(small: 510, left: 99, right: 681, top: 282, middle: 918, bottom: 1554, width: 1290),
        2556: Geometry(small: 474, left: 82, right: 622, top: 270, middle: 858, bottom: 1446, width: 1179),
        2778: Geometry(small: 510, left: 96, right: 678, top: 246, middle: 882, bottom: 1518, width: 1284),
        2532: Geometry(small: 474, left: 78, right: 618, top: 231, middle: 819, bottom: 1407, width: 1170),
        2688: Geometry(small: 507, left: 81, right: 654, top: 228, middle: 858, bottom: 1488, width: 1242),
        2436: Geometry(small: 465, left: 69, right: 591, top: 213, middle: 783, bottom: 1353, width: 1125),
        2340: Geometry(small: 436, left: 72, right: 570, top: 212, middle: 756, bottom: 1300, width: 1080),
        1792: Geometry(small: 338, left: 54, right: 436, top: 160, middle: 580, bottom: 1000, width: 828),
    ]

    /// Where the widget sits: rows top, middle, bottom; columns left, right. A medium widget uses
    /// only the row, a large one starts at the top or middle row.
    public enum Row: String, CaseIterable, Sendable { case top, middle, bottom }
    public enum Column: String, CaseIterable, Sendable { case left, right }

    /// The rows a widget of `family` can start on.
    public static func rows(for family: SpecFamily) -> [Row] {
        family == .large || family == .xlarge ? [.top, .middle] : Row.allCases
    }

    /// The part of a screenshot of `size` pixels a widget of `family` covers, or nil for Lock
    /// Screen sizes and screenshots that aren't portrait.
    public static func rect(screen size: CGSize, family: SpecFamily, row: Row, column: Column) -> CGRect? {
        guard size.height > size.width, !family.isLockScreen, let geometry = geometry(for: size) else { return nil }
        let x = family == .small ? (column == .left ? geometry.left : geometry.right) : geometry.left
        let y: Double
        switch row {
        case .top: y = geometry.top
        case .middle: y = geometry.middle
        case .bottom: y = family == .large || family == .xlarge ? geometry.middle : geometry.bottom
        }
        let fullWidth = geometry.right + geometry.small - geometry.left
        let tallHeight = geometry.middle + geometry.small - geometry.top
        let w = family == .small ? geometry.small : fullWidth
        let h: Double
        switch family {
        case .small, .medium: h = geometry.small
        case .large: h = tallHeight
        default: h = min(geometry.bottom + geometry.small - geometry.top, Double(size.height) - geometry.top)
        }
        let origin = family == .xlarge ? geometry.top : y
        return CGRect(x: x, y: origin, width: w, height: h).intersection(CGRect(origin: .zero, size: size)).integral
    }

    /// The known geometry for this screen, or the closest aspect ratio scaled to its width.
    static func geometry(for size: CGSize) -> Geometry? {
        if let exact = known[Int(size.height.rounded())], abs(exact.width - Double(size.width)) < 2 { return exact }
        let aspect = Double(size.height / size.width)
        func ratio(_ entry: (key: Int, value: Geometry)) -> Double { abs(Double(entry.key) / entry.value.width - aspect) }
        guard let closest = known.min(by: { ratio($0) < ratio($1) })?.value else { return nil }
        let factor = Double(size.width) / closest.width
        return Geometry(small: closest.small * factor, left: closest.left * factor, right: closest.right * factor,
                        top: closest.top * factor, middle: closest.middle * factor, bottom: closest.bottom * factor, width: Double(size.width))
    }

    /// `rect` narrowed to the design's card (ADR-029): layers live in the card's canvas.
    public static func cardRect(_ rect: CGRect, spec: WidgetSpec) -> CGRect {
        let width = Double(spec.family.canvas.width)
        let height = Double(spec.family.canvas.height)
        let card = spec.cardFrame
        let x = Double(rect.minX) + Double(rect.width) * card.x / width
        let y = Double(rect.minY) + Double(rect.height) * card.y / height
        return CGRect(x: x, y: y, width: Double(rect.width) * card.w / width, height: Double(rect.height) * card.h / height).integral
    }

    /// The design with a full-card photo layer at the bottom (source `user_image`), or nil when the
    /// design already shows a photo of its own.
    public static func addingBackgroundLayer(to design: SavedDesign) -> SavedDesign? {
        if design.imageLayer != nil {
            return design.spec.layers.first.flatMap { layer in
                guard case .image(let image) = layer.content, image.source == "user_image", Self.isBackground(layer, spec: design.spec) else { return nil }
                return design
            }
        }
        var design = design
        let canvas = design.spec.canvas
        let layer = Layer(frame: Frame(x: 0, y: 0, w: Double(canvas.width), h: Double(canvas.height)),
                          content: .image(ImageLayer(source: "user_image", fit: .fill)))
        design.spec.layers.insert(layer, at: 0)
        return design
    }

    /// Whether `layer` is a full-card background photo (added here before).
    public static func isBackground(_ layer: Layer, spec: WidgetSpec) -> Bool {
        let canvas = spec.canvas
        return layer.frame.x == 0 && layer.frame.y == 0 && layer.frame.w == Double(canvas.width) && layer.frame.h == Double(canvas.height)
    }
}
