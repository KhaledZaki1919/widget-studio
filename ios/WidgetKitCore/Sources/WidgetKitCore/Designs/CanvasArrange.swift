import CoreGraphics
import Foundation

/// ADR-032: moving, aligning and distributing top-level layers on the canvas, with snapping to
/// the canvas and to other layers. Pure, so the Swift and Kotlin editors share the behavior
/// (`CanvasArrange.kt`) and the tests check both. Frames stay inside the canvas.
public enum CanvasArrange {
    public enum Edge: String, CaseIterable, Sendable {
        case left, centerX, right, top, centerY, bottom
    }

    public enum Axis: String, CaseIterable, Sendable {
        case horizontal, vertical
    }

    /// Aligns the layers at `indexes`: one layer to the canvas, several to their common bounds.
    public static func align(_ indexes: [Int], to edge: Edge, in layers: inout [Layer], canvas: CGSize) {
        let valid = indexes.filter { layers.indices.contains($0) }
        guard !valid.isEmpty else { return }
        let bounds = valid.count == 1
            ? Frame(x: 0, y: 0, w: Double(canvas.width), h: Double(canvas.height))
            : union(valid.map { layers[$0].frame })
        for index in valid {
            var frame = layers[index].frame
            switch edge {
            case .left: frame.x = bounds.x
            case .centerX: frame.x = bounds.x + (bounds.w - frame.w) / 2
            case .right: frame.x = bounds.x + bounds.w - frame.w
            case .top: frame.y = bounds.y
            case .centerY: frame.y = bounds.y + (bounds.h - frame.h) / 2
            case .bottom: frame.y = bounds.y + bounds.h - frame.h
            }
            layers[index].frame = clamped(rounded(frame), canvas: canvas)
        }
    }

    /// Equal gaps between three or more layers, keeping the first and last in place.
    public static func distribute(_ indexes: [Int], axis: Axis, in layers: inout [Layer]) {
        let valid = indexes.filter { layers.indices.contains($0) }
        guard valid.count >= 3 else { return }
        let sorted = valid.sorted {
            axis == .horizontal ? layers[$0].frame.x < layers[$1].frame.x : layers[$0].frame.y < layers[$1].frame.y
        }
        let frames = sorted.map { layers[$0].frame }
        let size: (Frame) -> Double = { axis == .horizontal ? $0.w : $0.h }
        let start: (Frame) -> Double = { axis == .horizontal ? $0.x : $0.y }
        guard let first = frames.first, let last = frames.last else { return }
        let span = start(last) + size(last) - start(first)
        let gap = (span - frames.map(size).reduce(0, +)) / Double(frames.count - 1)
        var position = start(first)
        for (index, frame) in zip(sorted, frames) {
            if axis == .horizontal { layers[index].frame.x = (position * 2).rounded() / 2 } else { layers[index].frame.y = (position * 2).rounded() / 2 }
            position += size(frame) + gap
        }
    }

    /// A frame after a drag, snapped to the canvas edges and center and to the other frames'
    /// edges and centers within `threshold` canvas units; `guides` are the lines it snapped to.
    public struct Snap: Equatable, Sendable {
        public var frame: Frame
        public var guidesX: [Double]
        public var guidesY: [Double]
    }

    public static func snap(_ frame: Frame, others: [Frame], canvas: CGSize, threshold: Double = 4) -> Snap {
        let xs: [Double] = [0, Double(canvas.width) / 2, Double(canvas.width)] + others.flatMap { [$0.x, $0.x + $0.w / 2, $0.x + $0.w] }
        let ys: [Double] = [0, Double(canvas.height) / 2, Double(canvas.height)] + others.flatMap { [$0.y, $0.y + $0.h / 2, $0.y + $0.h] }
        var result = clamped(frame, canvas: canvas)
        let (dx, gx) = best([result.x, result.x + result.w / 2, result.x + result.w], lines: xs, threshold: threshold)
        let (dy, gy) = best([result.y, result.y + result.h / 2, result.y + result.h], lines: ys, threshold: threshold)
        result.x += dx
        result.y += dy
        result = clamped(rounded(result), canvas: canvas)
        return Snap(frame: result, guidesX: gx.map { [$0] } ?? [], guidesY: gy.map { [$0] } ?? [])
    }

    /// The smallest shift that puts one of `points` on one of `lines`, and that line.
    static func best(_ points: [Double], lines: [Double], threshold: Double) -> (Double, Double?) {
        var shift = 0.0
        var line: Double?
        var distance = threshold + 0.0001
        for point in points {
            for candidate in lines where abs(candidate - point) < distance {
                distance = abs(candidate - point)
                shift = candidate - point
                line = candidate
            }
        }
        return (shift, line)
    }

    /// Moves a frame by a drag, inside the canvas.
    public static func moved(_ frame: Frame, dx: Double, dy: Double, canvas: CGSize) -> Frame {
        clamped(Frame(x: frame.x + dx, y: frame.y + dy, w: frame.w, h: frame.h), canvas: canvas)
    }

    /// Resizes from the bottom-trailing corner, at least 4 units, inside the canvas.
    public static func resized(_ frame: Frame, dw: Double, dh: Double, canvas: CGSize) -> Frame {
        let w = min(max(frame.w + dw, 4), Double(canvas.width) - frame.x)
        let h = min(max(frame.h + dh, 4), Double(canvas.height) - frame.y)
        return rounded(Frame(x: frame.x, y: frame.y, w: w, h: h))
    }

    /// Handle axes are -1 for the leading edge, 0 for stationary and 1 for trailing.
    /// Work in visible coordinates so the opposite corner stays fixed in RTL too.
    public static func resize(_ frame: Frame, x: Int, y: Int, dx: Double, dy: Double,
                              canvas: CGSize, lockAspect: Bool) -> Frame {
        let right = frame.x + frame.w
        let bottom = frame.y + frame.h
        let maxW = x < 0 ? right : Double(canvas.width) - frame.x
        let maxH = y < 0 ? bottom : Double(canvas.height) - frame.y
        var w = x == 0 ? frame.w : min(maxW, max(4, frame.w + Double(x) * dx))
        var h = y == 0 ? frame.h : min(maxH, max(4, frame.h + Double(y) * dy))
        if lockAspect, x != 0, y != 0, frame.w > 0, frame.h > 0 {
            let horizontal = w / frame.w
            let vertical = h / frame.h
            let proposed = abs(horizontal - 1) > abs(vertical - 1) ? horizontal : vertical
            let factor = min(maxW / frame.w, maxH / frame.h, max(proposed, 4 / min(frame.w, frame.h)))
            w = frame.w * factor
            h = frame.h * factor
        }
        return clamped(Frame(x: x < 0 ? right - w : frame.x, y: y < 0 ? bottom - h : frame.y, w: w, h: h), canvas: canvas)
    }

    public static func clamped(_ frame: Frame, canvas: CGSize) -> Frame {
        let w = min(max(frame.w, 0), Double(canvas.width))
        let h = min(max(frame.h, 0), Double(canvas.height))
        return Frame(x: min(max(frame.x, 0), Double(canvas.width) - w), y: min(max(frame.y, 0), Double(canvas.height) - h), w: w, h: h)
    }

    /// Half units: enough precision, short JSON.
    static func rounded(_ frame: Frame) -> Frame {
        func half(_ value: Double) -> Double { (value * 2).rounded() / 2 }
        return Frame(x: half(frame.x), y: half(frame.y), w: half(frame.w), h: half(frame.h))
    }

    static func union(_ frames: [Frame]) -> Frame {
        let minX = frames.map(\.x).min() ?? 0
        let minY = frames.map(\.y).min() ?? 0
        let maxX = frames.map { $0.x + $0.w }.max() ?? 0
        let maxY = frames.map { $0.y + $0.h }.max() ?? 0
        return Frame(x: minX, y: minY, w: maxX - minX, h: maxY - minY)
    }
}

/// ADR-032: undo and redo for the editor, as whole values (a spec is small). At most `limit` steps.
public struct EditHistory<Value: Equatable> {
    public private(set) var past: [Value] = []
    public private(set) var future: [Value] = []
    public let limit: Int

    public init(limit: Int = 50) {
        self.limit = limit
    }

    public var canUndo: Bool { !past.isEmpty }
    public var canRedo: Bool { !future.isEmpty }

    /// Call with the value before a change; a change that equals the last step is ignored.
    public mutating func record(_ before: Value) {
        guard past.last != before else { return }
        past.append(before)
        if past.count > limit { past.removeFirst(past.count - limit) }
        future.removeAll()
    }

    /// The value to go back to, given the current one.
    public mutating func undo(from current: Value) -> Value? {
        guard let previous = past.popLast() else { return nil }
        future.append(current)
        return previous
    }

    public mutating func redo(from current: Value) -> Value? {
        guard let next = future.popLast() else { return nil }
        past.append(current)
        return next
    }
}
