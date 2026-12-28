import CoreGraphics
import Foundation

/// Designs reach the widget's edges (ADR-051). iPhones give a size slightly different proportions (a large widget
/// is square on some, 364 x 382 on others), and scaling the canvas by one factor left a strip of background beside
/// the artwork. Twin: `edgeScale` and `keepsShape` in SpecRenderer.kt.
extension WidgetSpec {
    /// The furthest the two sides may be scaled apart; beyond it the layout is centered, as before (ADR-011).
    static let widestStretch = 1.15

    /// Scale of layer positions per axis, when the layout fills the widget; nil when it is scaled evenly and
    /// centered: cards with their own outline, Lock Screen sizes, and widgets of quite another shape.
    func edgeScale(in size: CGSize) -> CGSize? {
        let canvas = self.canvas
        guard !family.isLockScreen, card?.hasOuter != true, background.outerColor == nil, canvas == family.canvas,
              size.width > 0, size.height > 0 else { return nil }
        let x = size.width / canvas.width
        let y = size.height / canvas.height
        return max(x, y) / min(x, y) <= Self.widestStretch ? CGSize(width: x, height: y) : nil
    }
}

extension Layer {
    /// Shapes that would look wrong a few percent wider. Circles, rings and clocks already fit their frame.
    var keepsShape: Bool {
        guard case .shape(let shape) = content else { return false }
        switch shape.kind {
        case .star, .scallop, .sector, .semicircle, .quarter, .heart, .drop, .arrow, .cross: return true
        case .polygon: return (shape.points?.count ?? 0) < 3
        default: return false
        }
    }
}

/// An imported design is made to reach the edges (ADR-051). Twin: `AIEdgeFit` in Generation.kt.
enum AIEdgeFit {
    /// A gap up to this share of the side is a slip, not a margin.
    static let slip = 0.06
    static let touching = 2.0

    /// The canvas a reply drew on, when it names a rounded card of nearly the family's shape: the card is dropped
    /// (`cardSpec`), but its layers were placed in the card's own canvas.
    static func ownCanvas(_ card: JSONValue?, family: SpecFamily) -> CGSize? {
        guard !family.isLockScreen, case .object(let raw)? = card, ["roundedRect", nil].contains(raw["shape"]?.stringValue) else { return nil }
        let aspect: Double
        switch raw["aspect"] {
        case .number(let number)?: aspect = number
        case .int(let number)?: aspect = Double(number)
        default: return nil
        }
        guard aspect.isFinite, aspect > 0 else { return nil }
        let frame = CardSpec(shape: .roundedRect, aspect: aspect).frame(in: family.canvas)
        return CGSize(width: frame.w, height: frame.h)
    }

    static func fit(_ spec: WidgetSpec, drawnOn own: CGSize?) -> WidgetSpec {
        guard !spec.family.isLockScreen, spec.card == nil, spec.background.outerColor == nil else { return spec }
        let width = Double(spec.canvas.width)
        let height = Double(spec.canvas.height)
        var spec = spec
        if let own, own != spec.canvas {
            let right = spec.layers.map { $0.frame.x + $0.frame.w }.max() ?? 0
            let bottom = spec.layers.map { $0.frame.y + $0.frame.h }.max() ?? 0
            // A layer beyond the card's canvas means the reply used the whole one after all.
            if right <= Double(own.width) + 0.5, bottom <= Double(own.height) + 0.5 {
                let x = width / Double(own.width)
                let y = height / Double(own.height)
                for index in spec.layers.indices {
                    let frame = spec.layers[index].frame
                    spec.layers[index].frame = Frame(x: frame.x * x, y: frame.y * y, w: frame.w * x, h: frame.h * y)
                }
            }
        }
        for index in spec.layers.indices where isArtwork(spec.layers[index]) {
            var frame = spec.layers[index].frame
            let others = spec.layers.enumerated().filter { $0.offset != index && $0.element.content.typeName != "button" }.map(\.element.frame)
            func isFree(_ gap: Frame) -> Bool {
                !others.contains { $0.x < gap.x + gap.w && gap.x < $0.x + $0.w && $0.y < gap.y + gap.h && gap.y < $0.y + $0.h }
            }
            func isSlip(_ gap: Double, of side: Double, _ strip: Frame) -> Bool {
                gap > 0 && (gap <= touching || gap <= side * slip && isFree(strip))
            }
            // Only artwork that already runs from one side to the other: an inset panel keeps its margin.
            if frame.x <= touching, frame.x + frame.w >= width - touching, frame.h >= height * 0.15 {
                let bottom = height - frame.y - frame.h
                if isSlip(bottom, of: height, Frame(x: 0, y: height - bottom, w: width, h: bottom)) { frame.h += bottom }
                if isSlip(frame.y, of: height, Frame(x: 0, y: 0, w: width, h: frame.y)) { frame.h += frame.y; frame.y = 0 }
            }
            if frame.y <= touching, frame.y + frame.h >= height - touching, frame.w >= width * 0.15 {
                let right = width - frame.x - frame.w
                if isSlip(right, of: width, Frame(x: width - right, y: 0, w: right, h: height)) { frame.w += right }
                if isSlip(frame.x, of: width, Frame(x: 0, y: 0, w: frame.x, h: height)) { frame.w += frame.x; frame.x = 0 }
            }
            spec.layers[index].frame = frame
        }
        return spec
    }

    private static func isArtwork(_ layer: Layer) -> Bool {
        guard layer.rotation == nil else { return false }
        switch layer.content {
        case .image: return true
        case .shape(let shape): return shape.kind == .rect || shape.kind == .roundedRect || shape.kind == .polygon && !layer.keepsShape
        default: return false
        }
    }
}
