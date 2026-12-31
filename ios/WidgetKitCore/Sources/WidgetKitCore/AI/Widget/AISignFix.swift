import Foundation

/// A plus is pressed where it is drawn (ADR-066, seventh live run). A tap area is invisible and stands on its own, so a model that draws
/// its signs inside a stack can only guess where they end up: a tap on the plus took a cup away. This finds the signs whose place in
/// the stack is certain and brings the buttons to them. Twin of `AISignFix.kt`; both run `sign-places.json`.
enum AISignFix {
    /// A drawn plus or minus, where the widget shows it before anything is turned around.
    struct Sign: Equatable {
        let kind: String
        let frame: Frame
        let isMirrored: Bool
        let when: String?
        var center: (x: Double, y: Double) { (frame.x + frame.w / 2, frame.y + frame.h / 2) }
    }

    // MARK: Buttons

    /// The small buttons that add or take away.
    static func steps(_ spec: WidgetSpec) -> [(index: Int, kind: String)] {
        spec.layers.enumerated().compactMap { index, layer in
            guard case .button(let button) = layer.content, button.action.rawValue == "state.run", min(layer.frame.w, layer.frame.h) <= 70,
                  max(layer.frame.w, layer.frame.h) <= 120, let first = button.arg.flatMap(StateProgram.init)?.commands.first,
                  case .assign(let symbol, _) = first.effect, symbol != "=" else { return nil }
            return (index, symbol == "+=" ? "plus" : "minus")
        }
    }

    private static func isOver(_ layer: Layer, _ sign: Sign) -> Bool {
        let (frame, center) = (layer.frame, sign.center)
        return (layer.mirror == true) == sign.isMirrored && layer.when == sign.when
            && center.x >= frame.x && center.x <= frame.x + frame.w && center.y >= frame.y && center.y <= frame.y + frame.h
    }

    /// Buttons that don't stand over a sign of their kind, and signs that no button of their kind covers.
    private static func apart(_ spec: WidgetSpec) -> (buttons: [(index: Int, kind: String)], signs: [Sign]) {
        let steps = steps(spec), signs = steps.isEmpty ? [] : signs(spec)
        return (steps.filter { step in !signs.contains { $0.kind == step.kind && isOver(spec.layers[step.index], $0) } },
                signs.filter { sign in !steps.contains { $0.kind == sign.kind && isOver(spec.layers[$0.index], sign) } })
    }

    /// Row by row, from the left: the order both the signs and their buttons are written in.
    private static func isBefore(_ first: (x: Double, y: Double), _ second: (x: Double, y: Double)) -> Bool {
        let rows = ((first.y / 24).rounded(.down), (second.y / 24).rounded(.down))
        return rows.0 == rows.1 ? first.x < second.x : rows.0 < rows.1
    }

    static func aligned(_ spec: WidgetSpec) -> WidgetSpec {
        guard spec.state?.isEmpty == false, !spec.family.isLockScreen else { return spec }
        let (buttons, signs) = apart(spec)
        guard !buttons.isEmpty else { return spec }
        var result = spec
        var moved = false
        for kind in ["minus", "plus"] {
            func center(_ index: Int) -> (x: Double, y: Double) {
                let frame = spec.layers[index].frame
                return (frame.x + frame.w / 2, frame.y + frame.h / 2)
            }
            let lost = buttons.filter { $0.kind == kind }.sorted { isBefore(center($0.index), center($1.index)) }
            let free = signs.filter { $0.kind == kind }.sorted { isBefore($0.center, $1.center) }
            guard !lost.isEmpty, lost.count == free.count else { continue }
            for (button, sign) in zip(lost, free) {
                let frame = spec.layers[button.index].frame
                let width = min(max(frame.w, 44), 64), height = min(max(frame.h, 44), 64)
                result.layers[button.index].frame = Frame(x: sign.center.x - width / 2, y: sign.center.y - height / 2, w: width, h: height)
                result.layers[button.index].mirror = sign.isMirrored ? true : spec.layers[button.index].mirror == true ? nil : spec.layers[button.index].mirror
                result.layers[button.index].when = sign.when
                moved = true
            }
        }
        guard moved else { return spec }
        separate(steps(result).map(\.index), in: &result)
        let canvas = spec.family.canvas
        for step in steps(result) { result.layers[step.index].frame = result.layers[step.index].frame.clamped(width: canvas.width, height: canvas.height) }
        return result
    }

    /// Neighbors meet halfway, so one tap never has two meanings.
    private static func separate(_ indices: [Int], in spec: inout WidgetSpec) {
        for (position, first) in indices.enumerated() {
            for second in indices[(position + 1)...] where spec.layers[first].when == spec.layers[second].when {
                let (a, b) = (spec.layers[first].frame, spec.layers[second].frame)
                guard a.x < b.x + b.w, b.x < a.x + a.w, a.y < b.y + b.h, b.y < a.y + a.h else { continue }
                let dx = (b.x + b.w / 2) - (a.x + a.w / 2), dy = (b.y + b.h / 2) - (a.y + a.h / 2)
                guard dx != 0 || dy != 0 else { continue }
                let isAcross = abs(dx) >= abs(dy)
                let (low, high) = (isAcross ? dx : dy) > 0 ? (first, second) : (second, first)
                var (near, far) = (spec.layers[low].frame, spec.layers[high].frame)
                if isAcross {
                    let edge = (near.x + near.w / 2 + far.x + far.w / 2) / 2
                    near = Frame(x: near.x, y: near.y, w: edge - near.x, h: near.h)
                    far = Frame(x: edge, y: far.y, w: far.x + far.w - edge, h: far.h)
                } else {
                    let edge = (near.y + near.h / 2 + far.y + far.h / 2) / 2
                    near = Frame(x: near.x, y: near.y, w: near.w, h: edge - near.y)
                    far = Frame(x: far.x, y: edge, w: far.w, h: far.y + far.h - edge)
                }
                spec.layers[low].frame = near
                spec.layers[high].frame = far
            }
        }
    }

    /// Buttons that stand apart from every sign of their kind although such signs are drawn. Nothing is said about signs whose place
    /// depends on the length of a word.
    static func misplaced(_ spec: WidgetSpec) -> [(index: Int, kind: String)] {
        let known = Set(signs(spec).map(\.kind))
        return apart(spec).buttons.filter { known.contains($0.kind) }
    }

    // MARK: Signs

    static func signs(_ spec: WidgetSpec) -> [Sign] {
        spec.layers.flatMap { layer -> [Sign] in
            let isMirrored = layer.mirror == true
            return ([(layer, layer.frame)] + places(layer)).compactMap { item, frame in
                kind(item.content).map { Sign(kind: $0, frame: frame, isMirrored: isMirrored, when: layer.when) }
            }
        }
    }

    static func kind(_ content: LayerContent) -> String? {
        switch content {
        case .icon(let icon):
            let parts = icon.symbol.split(separator: ".").map(String.init)
            return parts.contains("forwardslash") ? nil : parts.first.flatMap { ["plus", "minus"].contains($0) ? $0 : nil }
        case .text(let text):
            switch text.value.resolved(language: "en").trimmingCharacters(in: .whitespaces) {
            case "+": return "plus"
            case "-", "−", "–": return "minus"
            default: return nil
            }
        default: return nil
        }
    }

    /// The children of a row or a column whose place is certain, with those of stacks inside it.
    static func places(_ layer: Layer) -> [(Layer, Frame)] {
        guard case .stack(let stack) = layer.content, stack.axis == .horizontal || stack.axis == .vertical else { return [] }
        let isRow = stack.axis == .horizontal, padding = stack.padding ?? 0, gap = stack.spacing ?? 4
        let area = Frame(x: layer.frame.x + padding, y: layer.frame.y + padding, w: layer.frame.w - 2 * padding, h: layer.frame.h - 2 * padding)
        let items = Self.items(stack)
        let sizes: [Double?] = items.map { isRow ? width($0) : height($0) }
        let room = isRow ? area.w : area.h
        let gaps = gap * Double(max(0, items.count - 1))
        let content: Double = sizes.compactMap { $0 }.reduce(0, +) + gaps
        // More than the room: the whole stack is drawn smaller.
        guard content <= room + 0.5 else { return [] }
        var starts = [Double?](repeating: nil, count: items.count)
        let hasSpacer = items.contains { isSpacer($0) }, justify = stack.justify ?? .start
        if !hasSpacer, justify == .center {
            guard !sizes.contains(where: { $0 == nil }) else { return [] }
            var next = (room - content) / 2
            for index in items.indices {
                starts[index] = next
                next += (sizes[index] ?? 0) + gap
            }
        }
        if hasSpacer || justify == .start {
            var next = 0.0
            for index in items.indices {
                guard !isSpacer(items[index]), let size = sizes[index] else { break }
                starts[index] = next
                next += size + gap
            }
        }
        if hasSpacer || justify == .end {
            var next = room
            for index in items.indices.reversed() {
                guard !isSpacer(items[index]), let size = sizes[index] else { break }
                starts[index] = next - size
                next -= size + gap
            }
        }
        let across = isRow ? area.h : area.w, align = stack.alignItems ?? (isRow ? .center : .start)
        return items.indices.flatMap { index -> [(Layer, Frame)] in
            guard let start = starts[index], let size = sizes[index], items[index].when == nil else { return [] }
            let other = min((isRow ? height(items[index]) : width(items[index], fills: true)) ?? across, across)
            let offset = align == .center ? (across - other) / 2 : align == .end ? across - other : 0
            let frame = isRow ? Frame(x: area.x + start, y: area.y + offset, w: size, h: other) : Frame(x: area.x + offset, y: area.y + start, w: other, h: size)
            var child = items[index]
            child.frame = frame
            return [(child, frame)] + places(child)
        }
    }

    private static func isSpacer(_ layer: Layer) -> Bool { if case .spacer = layer.content { true } else { false } }

    /// Two looks of one place ("done" and "not done") count once.
    private static func items(_ stack: StackLayer) -> [Layer] {
        stack.children.reduce(into: []) { items, child in
            if let last = items.last?.when, let when = child.when, when == "!\(last)" || last == "!\(when)" { return }
            items.append(child)
        }
    }

    /// nil: only drawing it tells. In a column a stack takes the whole width.
    private static func width(_ layer: Layer, fills: Bool = false) -> Double? {
        if layer.frame.w > 0 { return layer.frame.w }
        switch layer.content {
        case .icon(let icon): return icon.size
        case .spacer: return 0
        case .stack(let stack) where !fills: return natural(stack, stack.axis == .horizontal, width: true)
        default: return nil
        }
    }

    private static func height(_ layer: Layer) -> Double? {
        if layer.frame.h > 0 { return layer.frame.h }
        switch layer.content {
        case .icon(let icon): return icon.size
        case .spacer: return 0
        case .text(let text): return text.font.size * 1.2 * Double(max(1, text.maxLines ?? 1))
        case .stack(let stack): return natural(stack, stack.axis == .vertical, width: false)
        default: return nil
        }
    }

    private static func natural(_ stack: StackLayer, _ isAlong: Bool, width isWidth: Bool) -> Double? {
        guard stack.axis == .horizontal || stack.axis == .vertical else { return nil }
        let sizes = items(stack).map { isWidth ? width($0) : height($0) }
        guard !sizes.contains(where: { $0 == nil }) else { return nil }
        let known = sizes.compactMap { $0 }
        let content = isAlong ? known.reduce(0, +) + (stack.spacing ?? 4) * Double(max(0, known.count - 1)) : known.max() ?? 0
        return content + 2 * (stack.padding ?? 0)
    }
}
