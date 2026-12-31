import Foundation

/// What only the first answer is asked to redo (ADR-066): a function the user asked for that isn't there, and a small button with nothing
/// drawn on it. The next answer is taken as it is, so nobody is left without a widget. Twin of `TrackerRequest.kt`; both run
/// `tracker-requests.json`.
enum TrackerRequest {
    static func problems(_ spec: WidgetSpec, instructions: String) -> [String] {
        guard spec.state?.isEmpty == false else { return [] }
        return missing(spec, instructions) + unmarked(spec) + AISignFix.misplaced(spec).map { index, kind in
            "layers[\(index)]: this button isn't where its \(kind) is drawn: draw the shape and the `\(kind)` icon as layers of the widget with the button's own frame, not inside a stack"
        }
    }

    /// A review looks at a picture, and a picture doesn't show what a widget remembers. Its answer may only replace a tracker that keeps
    /// every variable, still changes each of them, and shows no less of what the words ask for; otherwise the first answer stays.
    static func keeps(_ first: WidgetSpec, in next: WidgetSpec, instructions: String) -> Bool {
        guard let variables = first.state, !variables.isEmpty else { return true }
        func changed(_ spec: WidgetSpec) -> [Set<String>] {
            spec.allLayouts.map { layout in
                layout.layers.reduce(into: []) { keys, layer in
                    guard case .button(let button) = layer.content, button.action.rawValue == "state.run", let run = button.arg.flatMap(StateProgram.init) else { return }
                    keys.formUnion(run.targets)
                }
            }
        }
        let needed = changed(first).reduce(into: Set<String>()) { $0.formUnion($1) }
        return StateVariable.lost(from: variables, to: next.state ?? []).isEmpty
            && changed(next).allSatisfy { $0.isSuperset(of: needed) }
            && problems(next, instructions: instructions).count <= problems(first, instructions: instructions).count
    }

    private static let remaining = ["فاضل", "فاضلي", "باقي", "الباقي", "باقيلي", "متبقي", "المتبقي", "ناقص", "ناقصني", "remaining"]
    private static let days = ["ايام", "أيام", "يوم", "اسبوع", "أسبوع", "days", "week"]
    private static let last = ["اخر", "آخر", "last", "past"]

    /// Arabic joins "and" to the next word: وآخر.
    private static func matches(_ word: String, _ list: [String]) -> Bool {
        list.contains(word) || (word.hasPrefix("و") && list.contains(String(word.dropFirst())))
    }

    /// "how many are left", not "on the left side".
    private static func saysLeft(_ words: [String]) -> Bool {
        words.indices.contains { index in
            words[index] == "left" && words[max(0, index - 5)..<index].contains { ["many", "much", "are", "is", "how", "what"].contains($0) }
                && !(index + 1 < words.count && ["side", "corner", "edge", "half"].contains(words[index + 1]))
        }
    }

    /// What the words ask for and no size shows.
    static func missing(_ spec: WidgetSpec, _ instructions: String) -> [String] {
        guard spec.state?.isEmpty == false, !instructions.isEmpty else { return [] }
        let words = instructions.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        let names = Set(spec.allLayouts.flatMap { DataRequirements.bindingNames(in: $0) }.filter { $0.hasPrefix("state.") }.map { String($0.dropFirst(6)) })
        let formulas = Dictionary((spec.state ?? []).compactMap { variable in variable.formula.map { (variable.key, $0) } }) { first, _ in first }
        var problems: [String] = []
        if words.contains(where: { matches($0, remaining) }) || saysLeft(words) {
            let shown = names.contains { name in
                name.hasSuffix(".remaining") || formulas[name].map { $0.hasPrefix("left ") || $0.contains("(left ") || $0.contains("sub ") } == true
            }
            if !shown {
                problems.append("the user asks how many are left, and nothing shows it: add {\"key\": \"pending\", \"formula\": \"left …\"} with the keys of the things, "
                    + "and show {{state.pending}} (or {{state.<key>.remaining}} for one counter); never a date binding such as month.daysLeft")
            }
        }
        let asksForDays = words.indices.contains { index in matches(words[index], last) && words[index...].prefix(4).contains { days.contains($0) } }
        if asksForDays, !names.contains(where: { name in [".history", ".weekHistory", ".chart", ".day1"].contains { name.hasSuffix($0) } }) {
            problems.append("the user asks for the last days, and nothing shows them: add a dotGrid with \"values\": \"{{state.<key>.history}}\" (1 row, 6 columns) to each thing")
        }
        return problems
    }

    private static let signs = ["plus", "minus", "add", "remove", "chevron", "arrow", "circle", "checkmark"]

    /// The small plus and minus buttons with nothing drawn on them: a plus or a minus nobody can see is no button.
    private static func bare(_ spec: WidgetSpec) -> [(index: Int, icon: String)] {
        AISignFix.steps(spec).compactMap { index, kind in
            let layer = spec.layers[index]
            let isMarked = spec.layers.contains { other in
                guard SpecLayout.collide(other.frame, layer.frame) else { return false }
                return other.flattened.contains { inner in
                    switch inner.content {
                    case .icon(let icon): signs.contains { icon.symbol.contains($0) }
                    case .text(let text): text.value.allValues.contains { $0.contains("+") || $0.contains("−") || $0.contains("-") }
                    default: false
                    }
                }
            }
            return isMarked ? nil : (index, kind)
        }
    }

    private static func unmarked(_ spec: WidgetSpec) -> [String] {
        bare(spec).map { index, icon in
            "layers[\(index)]: nothing drawn says that this is a button: put a small shape and a `\(icon)` icon inside its frame, in free space beside the texts and dots"
        }
    }

    /// `[square, minus, square, plus]` in a row draws each sign beside its square: they are one button each.
    private static func joined(_ layer: Layer) -> Layer {
        guard case .stack(var stack) = layer.content else { return layer }
        var children: [Layer] = []
        for child in stack.children.map(joined) {
            guard stack.axis == .horizontal, let kind = AISignFix.kind(child.content), let square = children.last, isSquare(square), square.when == child.when else {
                children.append(child)
                continue
            }
            children[children.count - 1].content = sign(kind, on: square)
        }
        stack.children = children
        var result = layer
        result.content = .stack(stack)
        return result
    }

    private static func isSquare(_ layer: Layer) -> Bool {
        guard case .shape = layer.content else { return false }
        return min(layer.frame.w, layer.frame.h) >= 16 && max(layer.frame.w, layer.frame.h) <= 70
    }

    private static func sign(_ kind: String, on square: Layer) -> LayerContent {
        var isAccent = false
        if case .shape(let shape) = square.content { isAccent = shape.fill == "@accent" }
        return .icon(IconLayer(symbol: "\(kind).circle.fill", size: (min(square.frame.w, square.frame.h) * 0.85).rounded(), color: isAccent ? "@accent" : "@fg"))
    }

    /// The empty squares of a row under its plus and minus are where the model wanted the signs: they become them. Signs it drew over the
    /// row, where it guessed the squares to be, go (eighth live run).
    private static func inRows(_ spec: WidgetSpec) -> WidgetSpec {
        var result = spec
        let missing = Set(bare(spec).map(\.index)), steps = AISignFix.steps(spec)
        var drawn: Set<Int> = []
        for (place, layer) in spec.layers.enumerated() {
            guard case .stack(var stack) = layer.content, stack.axis == .horizontal, !stack.children.contains(where: { AISignFix.kind($0.content) != nil }) else { continue }
            let over = steps.filter { SpecLayout.collide(spec.layers[$0.index].frame, layer.frame) && (spec.layers[$0.index].mirror == true) == (layer.mirror == true) }
                .sorted { spec.layers[$0.index].frame.x < spec.layers[$1.index].frame.x }
            let squares = stack.children.indices.filter { isSquare(stack.children[$0]) }
            guard !over.isEmpty, over.count == squares.count else { continue }
            let loose = spec.layers.indices.filter { isLoose($0, over: layer, in: spec) }.sorted { spec.layers[$0].frame.x < spec.layers[$1].frame.x }
            guard over.allSatisfy({ missing.contains($0.index) }) || loose.map({ AISignFix.kind(spec.layers[$0].content) }) == over.map(\.kind) else { continue }
            for (square, button) in zip(squares, over) {
                stack.children[square].content = sign(button.kind, on: stack.children[square])
            }
            drawn.formUnion(loose)
            result.layers[place].content = .stack(stack)
        }
        result.layers = result.layers.enumerated().filter { !drawn.contains($0.offset) }.map(\.element)
        return result
    }

    /// A sign of the widget itself that stands over a row and on no square of its own.
    private static func isLoose(_ index: Int, over row: Layer, in spec: WidgetSpec) -> Bool {
        let layer = spec.layers[index]
        guard AISignFix.kind(layer.content) != nil, layer.when == row.when else { return false }
        let (x, y) = (layer.frame.x + layer.frame.w / 2, layer.frame.y + layer.frame.h / 2)
        func holds(_ frame: Frame) -> Bool { x >= frame.x && x <= frame.x + frame.w && y >= frame.y && y <= frame.y + frame.h }
        return holds(row.frame) && !spec.layers.contains { isSquare($0) && holds($0.frame) }
    }

    /// Draws the missing signs where the button stands on nothing but a card, so the answer needn't go back.
    static func signed(_ spec: WidgetSpec) -> WidgetSpec {
        guard spec.state?.isEmpty == false, !spec.family.isLockScreen else { return spec }
        var spec = spec
        spec.layers = spec.layers.map(joined)
        // First to the signs that are drawn; only a button without one gets its own.
        spec = cleared(AISignFix.aligned(inRows(spec)))
        var result = spec
        for (index, icon) in bare(spec).reversed() where result.layers.filter({ $0.content.typeName != "button" }).count + 2 <= SpecValidator.maxLayers {
            let button = spec.layers[index]
            let isFree = !spec.layers.contains { other in
                switch other.content {
                case .shape, .button: false
                default: other.frame.x < button.frame.x + button.frame.w && button.frame.x < other.frame.x + other.frame.w
                    && other.frame.y < button.frame.y + button.frame.h && button.frame.y < other.frame.y + other.frame.h
                }
            }
            guard isFree else { continue }
            let frame = button.frame, middle = Frame(x: frame.x + frame.w / 2 - 10, y: frame.y + frame.h / 2 - 10, w: 20, h: 20)
            let card = ShapeLayer(kind: .roundedRect, fill: spec.theme == .light ? "#0000000D" : "#FFFFFF14", cornerRadius: min(frame.w, frame.h) * 0.3)
            result.layers.insert(contentsOf: [
                Layer(frame: frame, mirror: button.mirror, when: button.when, content: .shape(card)),
                Layer(frame: middle, mirror: button.mirror, when: button.when, content: .icon(IconLayer(symbol: icon, size: 18, color: "@fg"))),
            ], at: index)
        }
        return result
    }

    /// Buttons drawn over the end of a row stand on its number and its days: the row ends before them (ninth live run).
    private static func cleared(_ spec: WidgetSpec) -> WidgetSpec {
        var result = spec
        let buttons = AISignFix.steps(spec).map { spec.layers[$0.index] }
        for (place, row) in spec.layers.enumerated() {
            guard case .stack(let stack) = row.content, stack.axis == .horizontal, let spacer = stack.children.lastIndex(where: { $0.content.typeName == "spacer" }),
                  spacer < stack.children.count - 1,
                  // Squares and signs belong under the buttons.
                  stack.children[(spacer + 1)...].allSatisfy({ ["text", "dotGrid"].contains($0.content.typeName) && AISignFix.kind($0.content) == nil }) else { continue }
            let end = row.frame.x + row.frame.w - (stack.padding ?? 0)
            let over = buttons.map(\.frame).enumerated().filter { index, frame in
                let (x, y) = (frame.x + frame.w / 2, frame.y + frame.h / 2)
                return (buttons[index].mirror == true) == (row.mirror == true) && buttons[index].when == row.when
                    && y > row.frame.y && y < row.frame.y + row.frame.h && x > row.frame.x && x < end + 8
            }.map(\.element)
            guard let edge = over.map(\.x).min(), let last = over.map({ $0.x + $0.w }).max(), edge < end, end - last < 44, edge > row.frame.x + row.frame.w * 0.4 else { continue }
            let known = stack.children.reduce(0) { $0 + $1.frame.w }
            guard known + 40 < edge - 8 - row.frame.x else { continue }
            result.layers[place].frame.w = edge - 8 + (stack.padding ?? 0) - row.frame.x
        }
        return result
    }
}
