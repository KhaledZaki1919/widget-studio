import Foundation

/// Arabic draws layers with `mirror: true` on the other side (ADR-010). When a reply mirrors some layers and forgets one, that one stays
/// behind: a ring lands on the number it stood beside, and a tap area leaves its button. Any layer whose neighbors change in Arabic is
/// mirrored with them (ADR-059). Twin of `AIMirrorFix.kt`.
enum AIMirrorFix {
    /// How a reply's layout becomes one that reads from the right in Arabic.
    enum Source {
        /// Made for both languages at once: only what was left behind follows its neighbors.
        case asWritten
        /// Without an image nothing asks for one side: everything turns (ADR-066).
        case described
        /// Copied from an image that already reads from the right: everything turns, and what was copied is the Arabic side.
        case arabicImage
    }

    static func fix(_ spec: WidgetSpec, _ source: Source) -> WidgetSpec {
        guard source != .asWritten, !spec.family.isLockScreen else { return fix(spec) }
        // Some replies name the side and have turned the rows already; the rows themselves decide (eval 2026-12-31).
        let source = source == .arabicImage && startsAtTheLeft(spec) ? Source.described : source
        var turned = spec
        turned.layers = spec.layers.map { layer in
            // A picture made of dots keeps its shape and its place.
            if case .dotGrid(let grid) = layer.content, !grid.values.contains("{{") { return layer }
            var layer = layer
            layer.mirror = true
            guard source == .arabicImage else { return layer }
            layer.frame = layer.frame.mirrored(canvasWidth: spec.canvas.width)
            return flipped(layer)
        }
        return turned
    }

    /// In most rows with words on one side and readings on the other, the words stand at the left.
    private static func startsAtTheLeft(_ spec: WidgetSpec) -> Bool {
        func hasWords(_ layer: Layer) -> Bool {
            layer.flattened.contains { inner in
                guard case .text(let text) = inner.content else { return false }
                let value = text.value.resolved(language: "ar")
                return value.contains("{{field.") || value.replacingOccurrences(of: #"\{\{[^}]*\}\}"#, with: "", options: .regularExpression).contains { $0.isLetter }
            }
        }
        var left = 0, right = 0
        for layer in spec.layers {
            guard case .stack(let row) = layer.content, row.axis == .horizontal, let gap = row.children.firstIndex(where: { $0.content.typeName == "spacer" }) else { continue }
            let sides = (row.children[..<gap].contains(where: hasWords), row.children[(gap + 1)...].contains(where: hasWords))
            if sides == (true, false) { left += 1 } else if sides == (false, true) { right += 1 }
        }
        return left > right
    }

    /// The same layer read from the other side: rows run the other way, start and end change places.
    private static func flipped(_ layer: Layer) -> Layer {
        var layer = layer
        switch layer.content {
        case .stack(var stack):
            stack.children = stack.children.map(flipped)
            func other(_ side: StackLayer.Align?) -> StackLayer.Align? { side == .start ? .end : side == .end ? .start : side }
            switch stack.axis {
            case .horizontal:
                stack.children.reverse()
                stack.justify = other(stack.justify ?? .start)
                // With a spacer the row fills its frame anyway.
                if stack.children.contains(where: { $0.content.typeName == "spacer" }) { stack.justify = nil }
            case .vertical:
                stack.alignItems = other(stack.alignItems ?? .start)
            case .grid:
                let columns = max(1, min(stack.columns ?? 2, 8))
                stack.children = stride(from: 0, to: stack.children.count, by: columns)
                    .flatMap { stack.children[$0..<min($0 + columns, stack.children.count)].reversed() }
                stack.alignItems = other(stack.alignItems ?? .start)
            case .radial:
                break
            }
            layer.content = .stack(stack)
        case .text(var text):
            text.align = text.align == .leading ? .trailing : text.align == .trailing ? .leading : text.align
            layer.content = .text(text)
        default:
            break
        }
        return layer
    }

    static func fix(_ spec: WidgetSpec) -> WidgetSpec {
        guard spec.layers.contains(where: { $0.mirror == true }) else { return spec }
        var fixed = spec
        let width = spec.canvas.width
        func drawn(_ layer: Layer) -> Frame { layer.mirror == true ? layer.frame.mirrored(canvasWidth: width) : layer.frame }
        // Mirroring one can leave the next one behind, so go on until nothing changes.
        for _ in fixed.layers.indices {
            let behind = fixed.layers.indices.first { index in
                let layer = fixed.layers[index]
                return layer.mirror != true && fixed.layers.contains { other in
                    other.mirror == true && SpecLayout.collide(layer.frame, other.frame) != SpecLayout.collide(layer.frame, drawn(other))
                }
            }
            guard let behind else { break }
            fixed.layers[behind].mirror = true
        }
        return fixed
    }
}
