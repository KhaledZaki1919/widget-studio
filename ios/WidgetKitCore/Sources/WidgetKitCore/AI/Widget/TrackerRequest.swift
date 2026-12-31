import Foundation

/// What only the first answer is asked to redo (ADR-066): a function the user asked for that isn't there, and a small button with nothing
/// drawn on it. The next answer is taken as it is, so nobody is left without a widget. Twin of `TrackerRequest.kt`; both run
/// `tracker-requests.json`.
enum TrackerRequest {
    static func problems(_ spec: WidgetSpec, instructions: String) -> [String] {
        guard spec.state?.isEmpty == false else { return [] }
        return missing(spec, instructions) + unmarked(spec)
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
        spec.layers.enumerated().compactMap { index, layer in
            guard case .button(let button) = layer.content, button.action.rawValue == "state.run", min(layer.frame.w, layer.frame.h) <= 70,
                  max(layer.frame.w, layer.frame.h) <= 120, let first = button.arg.flatMap(StateProgram.init)?.commands.first,
                  case .assign(let symbol, _) = first.effect, symbol != "=" else { return nil }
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
            return isMarked ? nil : (index, symbol == "+=" ? "plus" : "minus")
        }
    }

    private static func unmarked(_ spec: WidgetSpec) -> [String] {
        bare(spec).map { index, icon in
            "layers[\(index)]: nothing drawn says that this is a button: put a small shape and a `\(icon)` icon inside its frame, in free space beside the texts and dots"
        }
    }

    /// The empty squares of a row under its plus and minus are where the model wanted the signs: they become them.
    private static func inRows(_ spec: WidgetSpec) -> WidgetSpec {
        var result = spec
        let missing = bare(spec)
        for (place, layer) in spec.layers.enumerated() {
            guard case .stack(var stack) = layer.content, stack.axis == .horizontal else { continue }
            let over = missing.filter { SpecLayout.collide(spec.layers[$0.index].frame, layer.frame) && (spec.layers[$0.index].mirror == true) == (layer.mirror == true) }
                .sorted { spec.layers[$0.index].frame.x < spec.layers[$1.index].frame.x }
            let squares = stack.children.indices.filter { index in
                guard case .shape = stack.children[index].content else { return false }
                return min(stack.children[index].frame.w, stack.children[index].frame.h) >= 16 && max(stack.children[index].frame.w, stack.children[index].frame.h) <= 70
            }
            guard !over.isEmpty, over.count == squares.count else { continue }
            for (square, button) in zip(squares, over) {
                let side = min(stack.children[square].frame.w, stack.children[square].frame.h)
                stack.children[square].content = .icon(IconLayer(symbol: "\(button.icon).circle.fill", size: (side * 0.85).rounded(), color: "@fg"))
            }
            result.layers[place].content = .stack(stack)
        }
        return result
    }

    /// Draws the missing signs where the button stands on nothing but a card, so the answer needn't go back.
    static func signed(_ spec: WidgetSpec) -> WidgetSpec {
        guard spec.state?.isEmpty == false, !spec.family.isLockScreen else { return spec }
        let spec = inRows(spec)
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
}
