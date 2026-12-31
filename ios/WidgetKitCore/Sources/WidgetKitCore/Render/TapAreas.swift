import CoreGraphics
import Foundation

/// Where a tap counts (ADR-068). A tap area is invisible, so one that is smaller than a fingertip, or that lies under a picture
/// drawn later, feels like a slow or broken button: the tap lands beside it and opens the app, or does nothing.
/// Small areas grow to Apple's 44 points into the free room around them, up to half way to the next one; what is drawn stays the
/// same. This works on every design, also ones saved long ago. Twin: `TapAreas.kt`; both run `Fixtures/Refresh/tap-areas.json`.
public enum TapAreas {
    /// Apple: "a hit target of at least 44x44 pt". Android's twin asks for 48 dp.
    public static let least = 44.0

    /// `frames` in one coordinate space, as they are shown now. `least` in the same units, per axis.
    public static func grown(_ frames: [Frame], canvas: CGSize, least: CGSize = CGSize(width: least, height: least)) -> [Frame] {
        let wide = frames.map { widened($0, canvas: canvas, least: least) }
        return frames.indices.map { index in
            let own = frames[index]
            var left = wide[index].x, right = left + wide[index].w, top = wide[index].y, bottom = top + wide[index].h
            for other in frames.indices where other != index {
                let next = frames[other]
                let across = max(next.x - (own.x + own.w), own.x - (next.x + next.w))
                let down = max(next.y - (own.y + own.h), own.y - (next.y + next.h))
                // One on top of the other: a whole-widget tap under small buttons. The later one is on top, and stays whole.
                guard max(across, down) >= 0 else { continue }
                if across >= down {
                    if next.x >= own.x + own.w { right = min(right, own.x + own.w + across / 2) } else { left = max(left, own.x - across / 2) }
                } else if next.y >= own.y + own.h {
                    bottom = min(bottom, own.y + own.h + down / 2)
                } else {
                    top = max(top, own.y - down / 2)
                }
            }
            return Frame(x: left, y: top, w: right - left, h: bottom - top)
        }
    }

    /// The area at least `least` wide and high, centered on what it was, and inside the widget.
    private static func widened(_ frame: Frame, canvas: CGSize, least: CGSize) -> Frame {
        func side(_ start: Double, _ length: Double, _ least: Double, _ limit: Double) -> (Double, Double) {
            guard length < least else { return (start, length) }
            let size = min(least, max(limit, length))
            let from = min(max(start - (size - length) / 2, 0), limit - size)
            // Never less than what the design has, also when it hangs over the edge.
            let low = min(from, start), high = max(from + size, start + length)
            return (low, high - low)
        }
        let (x, w) = side(frame.x, frame.w, Double(least.width), Double(canvas.width))
        let (y, h) = side(frame.y, frame.h, Double(least.height), Double(canvas.height))
        return Frame(x: x, y: y, w: w, h: h)
    }

    /// The top-level tap areas of a layout by layer index, for what is visible now.
    static func areas(in spec: WidgetSpec, resolver: BindingResolver, arabic: Bool, least: CGSize) -> [Int: Frame] {
        let canvas = spec.canvas
        let shown = spec.layers.indices.filter { index in
            guard case .button = spec.layers[index].content, spec.layers[index].rotation == nil else { return false }
            return spec.layers[index].when.map(resolver.isSatisfied) ?? true
        }
        let frames = shown.map { index -> Frame in
            let layer = spec.layers[index]
            return arabic && layer.mirror == true ? layer.frame.mirrored(canvasWidth: canvas.width) : layer.frame
        }
        return Dictionary(uniqueKeysWithValues: zip(shown, grown(frames, canvas: canvas, least: least)))
    }
}

extension LayerContent {
    /// Whether taps can be meant for this layer or something in it. Everything else is a picture: a finger goes through it to
    /// the button behind.
    var takesTaps: Bool {
        switch self {
        case .button, .list, .stack, .states: true
        default: false
        }
    }
}
