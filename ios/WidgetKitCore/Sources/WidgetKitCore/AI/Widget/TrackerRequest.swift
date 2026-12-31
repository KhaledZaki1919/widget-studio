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

    /// A plus or a minus nobody can see is no button.
    private static func unmarked(_ spec: WidgetSpec) -> [String] {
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
            if isMarked { return nil }
            let icon = symbol == "+=" ? "plus" : "minus"
            return "layers[\(index)]: nothing drawn says that this is a button: put a small shape and a `\(icon)` icon inside its frame, in free space beside the texts and dots"
        }
    }
}
