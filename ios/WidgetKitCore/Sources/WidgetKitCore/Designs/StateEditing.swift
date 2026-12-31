import Foundation

/// What the editor does to a widget's variables (ADR-062): where one is used, taking one out with everything that shows it,
/// and the list of rows or tiles many trackers are (add one like another, reorder them). Keys never change, so the saved
/// days stay with the right one. Twin of `StateEditing.kt`; both run `Fixtures/WidgetState/editing.json`.
public enum StateEditing {
    /// A place that reads or changes a variable.
    public enum Use: Sendable, Equatable {
        case layer(SpecFamily, Int)
        /// A calculated variable, by key.
        case formula(String)
    }

    /// One thing on the card: the button that changes only this variable, and what is drawn inside its frame.
    struct Block {
        var button: Int
        var layers: [Int]
        var frame: Frame
        var isPaged: Bool
        var all: [Int] { layers + [button] }
    }

    // MARK: Reading

    /// The variables a layer reads or changes.
    static func keys(in layer: Layer) -> Set<String> {
        let names = DataRequirements.bindingNames(in: layer).compactMap { raw -> String? in
            guard case .state(let key, metric: _)? = Bindings.Name(raw) else { return nil }
            return key
        }
        guard case .button(let button) = layer.content, let program = program(button) else { return Set(names) }
        return program.keys.union(names)
    }

    private static func program(_ button: ButtonLayer) -> StateProgram? {
        button.action.rawValue == "state.run" ? button.arg.flatMap(StateProgram.init) : nil
    }

    public static func uses(of key: String, in spec: WidgetSpec) -> [Use] {
        spec.allLayouts.flatMap { layout in
            layout.layers.indices.filter { layout.layers[$0].flattened.contains { keys(in: $0).contains(key) } }.map { Use.layer(layout.family, $0) }
        } + (spec.state ?? []).filter { variable in
            variable.formula.flatMap(StateMath.parse).map { StateMath.references($0).contains { $0.key == key } } ?? false
        }.map { .formula($0.key) }
    }

    /// What people call a variable: the name written beside its button, else that button's label, else its key.
    public static func name(of key: String, in design: SavedDesign, language: String) -> String {
        let resolver = BindingResolver(spec: design.spec, context: RenderContext(language: language, fieldValues: design.fieldValues))
        for layout in design.spec.allLayouts {
            for block in blocks(in: layout)[key] ?? [] {
                let texts = block.layers.flatMap { layout.layers[$0].flattened }.compactMap { layer -> String? in
                    guard case .text(let text) = layer.content, text.value.allValues.contains(where: { $0.contains("{{field.") }) else { return nil }
                    return resolver.render(text.value.resolved(language: language))
                }
                if let text = texts.first, !text.isEmpty { return text }
                if case .button(let button) = layout.layers[block.button].content, let label = button.label {
                    let text = resolver.render(label.resolved(language: language))
                    if !text.isEmpty { return text }
                }
            }
        }
        return key
    }

    /// What a variable can show, as a binding with its title: only readings it has, and only those this kind of layer draws.
    public static func readings(of variable: StateVariable, for layer: String? = nil) -> [(binding: String, title: LocalizedText)] {
        Capabilities.bindings.filter { $0.parametric && $0.id.hasPrefix("state.<key>") && (layer == nil || $0.layers.contains(layer ?? "")) }.compactMap { capability in
            let reading = capability.id == "state.<key>" ? "" : String(capability.id.dropFirst("state.<key>.".count))
            guard StateReading.problem(reading, of: variable) == nil else { return nil }
            return ("state.\(variable.key)" + (reading.isEmpty ? "" : ".\(reading)"), capability.title)
        }
    }

    /// A `state.run` button as it is drawn now, for the preview's "Try it": where (in the widget's canvas), what it runs and says.
    public struct TapArea: Sendable, Equatable, Identifiable {
        /// The layer's index.
        public let id: Int
        public let frame: Frame
        public let run: String
        public let label: String
    }

    public static func tapAreas(in spec: WidgetSpec, context: RenderContext) -> [TapArea] {
        let resolver = BindingResolver(spec: spec, context: context)
        let card = spec.cardFrame
        return spec.layers.indices.compactMap { index in
            let layer = spec.layers[index]
            guard case .button(let button) = layer.content, button.action.rawValue == "state.run", let run = button.arg,
                  layer.when.map(resolver.isSatisfied) ?? true else { return nil }
            let frame = context.isArabic && layer.mirror == true ? layer.frame.mirrored(canvasWidth: spec.canvas.width) : layer.frame
            return TapArea(id: index, frame: Frame(x: frame.x + card.x, y: frame.y + card.y, w: frame.w, h: frame.h), run: run,
                           label: button.label.map { resolver.render($0.resolved(language: context.language)) } ?? run)
        }
    }

    /// Each variable's blocks. A button that changes two variables is nobody's.
    static func blocks(in spec: WidgetSpec) -> [String: [Block]] {
        let layers = spec.layers
        let owners = layers.indices.compactMap { index -> (index: Int, key: String)? in
            guard case .button(let button) = layers[index].content, let program = program(button), program.targets.count == 1,
                  let key = program.targets.first, layers[index].frame.w * layers[index].frame.h < spec.canvas.width * spec.canvas.height * 0.7 else { return nil }
            return (index, key)
        }
        var result: [String: [Block]] = [:]
        for owner in owners {
            let button = layers[owner.index]
            let frame = button.frame
            // A page's rows share their cards with the other pages'.
            let shared = owners.contains { $0.key != owner.key && layers[$0.index].frame == frame }
            let known = keys(in: button)
            let inside = layers.indices.filter { index in
                let layer = layers[index]
                if case .button = layer.content { return false }
                guard contains(frame, layer.frame) else { return false }
                let read = Set(layer.flattened.flatMap { keys(in: $0) })
                return read.isSubset(of: known) && (!shared || read.contains(owner.key))
            }
            result[owner.key, default: []].append(Block(button: owner.index, layers: inside, frame: frame, isPaged: button.when != nil))
        }
        return result
    }

    private static func contains(_ outer: Frame, _ inner: Frame) -> Bool {
        inner.x >= outer.x - 1 && inner.y >= outer.y - 1 && inner.x + inner.w <= outer.x + outer.w + 1 && inner.y + inner.h <= outer.y + outer.h + 1
    }

    // MARK: Taking one out

    /// The spec without a variable: its buttons, what is drawn for it, its place in the totals, and names nothing shows any
    /// more. The rows left spread over its place.
    public static func removing(_ key: String, from spec: WidgetSpec) -> WidgetSpec {
        var result = spec
        var gone: Set<String> = [key]
        var variables = (spec.state ?? []).filter { $0.key != key }
        while true {
            var broken: [String] = []
            for index in variables.indices {
                guard let node = variables[index].formula.flatMap(StateMath.parse), StateMath.references(node).contains(where: { gone.contains($0.key) }) else { continue }
                if let left = StateMath.dropping(gone, from: node) { variables[index].formula = StateMath.text(left) } else { broken.append(variables[index].key) }
            }
            if broken.isEmpty { break }
            gone.formUnion(broken)
            variables.removeAll { broken.contains($0.key) }
        }
        let before = fieldsUsed(spec)
        for family in layouts(spec) {
            var layout = spec.layout(for: family)
            let rows = rows(in: layout)
            let own = Set(gone.flatMap { key in (blocks(in: layout)[key] ?? []).flatMap(\.all) + panel(of: key, in: layout) })
            let frames = rows.map { row in row.filter { $0.key != key }.map(\.key) }
            // Tiles after the gap move up one place, so the empty one is the last.
            if let rows, region(rows) == nil, let place = rows.firstIndex(where: { $0.key == key }) {
                for index in rows.indices where index > place {
                    let from = rows[index].block, to = rows[index - 1].block.frame
                    for layer in from.all { layout.layers[layer].frame.x += to.x - from.frame.x; layout.layers[layer].frame.y += to.y - from.frame.y }
                }
            }
            layout.layers = layout.layers.indices.filter { !own.contains($0) }.compactMap { without(gone, layout.layers[$0]) }
            if let keys = frames, let region = region(rows), keys.count == (rows?.count ?? 0) - 1, !keys.isEmpty {
                layout = spread(keys, over: region.frame, gap: region.gap, tallest: region.height * 1.3, in: layout) ?? layout
            }
            set(layout, for: family, in: &result)
        }
        result.state = variables.isEmpty ? nil : variables
        let after = fieldsUsed(result)
        result.fields.removeAll { before.contains($0.key) && !after.contains($0.key) }
        return result
    }

    /// The card a variable has to itself (a coffee panel beside a water panel), with its title and icon: the smallest shape
    /// around all its buttons, unless another variable is on it too.
    private static func panel(of key: String, in spec: WidgetSpec) -> [Int] {
        let layers = spec.layers
        let blocks = blocks(in: spec)
        guard let own = blocks[key], own.count > 1 else { return [] }
        let cards = layers.indices.filter { index in
            guard case .shape = layers[index].content, layers[index].frame.w * layers[index].frame.h < spec.canvas.width * spec.canvas.height * 0.6 else { return false }
            return own.allSatisfy { contains(layers[index].frame, $0.frame) }
        }
        guard let card = cards.min(by: { layers[$0].frame.w * layers[$0].frame.h < layers[$1].frame.w * layers[$1].frame.h }) else { return [] }
        let frame = layers[card].frame
        let inside = layers.indices.filter { contains(frame, layers[$0].frame) }
        let others = inside.contains { index in !Set(layers[index].flattened.flatMap { keys(in: $0) }).subtracting([key]).isEmpty }
        return others ? [] : Array(inside)
    }

    /// The layer without what reads `gone`: nil when nothing of it is left.
    private static func without(_ gone: Set<String>, _ layer: Layer) -> Layer? {
        var layer = layer
        if case .stack(var stack) = layer.content {
            if !keys(inCondition: layer.when).isDisjoint(with: gone) { return nil }
            let children = stack.children.compactMap { without(gone, $0) }
            if children.count == stack.children.count, children == stack.children { return layer }
            guard children.contains(where: { if case .spacer = $0.content { false } else { true } }) else { return nil }
            stack.children = children
            layer.content = .stack(stack)
            return layer
        }
        if case .button(var button) = layer.content, let run = button.arg, let program = program(button) {
            if !keys(inCondition: layer.when).isDisjoint(with: gone) { return nil }
            if program.keys.isDisjoint(with: gone) { return layer }
            let kept = run.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { StateProgram($0).map { $0.keys.isDisjoint(with: gone) } ?? false }
            guard !kept.isEmpty else { return nil }
            button.arg = kept.joined(separator: "; ")
            layer.content = .button(button)
            return layer
        }
        return keys(in: layer).isDisjoint(with: gone) ? layer : nil
    }

    private static func keys(inCondition when: String?) -> Set<String> {
        guard let when else { return [] }
        return Set(Bindings.names(in: when).compactMap { raw in
            guard case .state(let key, metric: _)? = Bindings.Name(raw) else { return nil }
            return key
        })
    }

    private static func fieldsUsed(_ spec: WidgetSpec) -> Set<String> {
        Set(spec.allLayouts.flatMap(\.allLayers).flatMap { DataRequirements.bindingNames(in: $0) + buttonLabel($0) }.compactMap { raw in
            guard case .field(let key)? = Bindings.Name(raw) else { return nil }
            return key
        })
    }

    private static func buttonLabel(_ layer: Layer) -> [String] {
        guard case .button(let button) = layer.content else { return [] }
        return (button.label?.allValues ?? []).flatMap(Bindings.names)
    }

    // MARK: The list

    /// The variables that make the widget's list, in the order they are drawn: equal rows or tiles, one button each. Nil
    /// when this layout has no such list (or pages it).
    public static func list(in spec: WidgetSpec) -> [String]? { rows(in: spec)?.map(\.key) }

    private struct Row {
        var key: String
        var block: Block
    }

    private static func rows(in spec: WidgetSpec) -> [Row]? {
        let single = blocks(in: spec).filter { $0.value.count == 1 && !$0.value[0].isPaged }.map { Row(key: $0.key, block: $0.value[0]) }
        // The biggest group of equal frames.
        let groups = Dictionary(grouping: single) { [$0.block.frame.w, $0.block.frame.h] }.values.filter { $0.count >= 2 }
        guard let rows = groups.max(by: { ($0.count, -$0[0].block.frame.y) < ($1.count, -$1[0].block.frame.y) }) else { return nil }
        return rows.sorted { ($0.block.frame.y, $0.block.frame.x) < ($1.block.frame.y, $1.block.frame.x) }
    }

    /// One column of rows: where they are, the space between them and their height.
    private static func region(_ rows: [Row]?) -> (frame: Frame, gap: Double, height: Double)? {
        guard let rows, let first = rows.first?.block.frame, let last = rows.last?.block.frame,
              rows.allSatisfy({ $0.block.frame.x == first.x }) else { return nil }
        let gap = rows.count > 1 ? rows[1].block.frame.y - first.y - first.h : 8
        return (Frame(x: first.x, y: first.y, w: first.w, h: last.y + last.h - first.y), max(gap, 2), first.h)
    }

    /// Two neighbors in the list change places in every size that lists both.
    public static func swapping(_ first: String, _ second: String, in spec: WidgetSpec) -> WidgetSpec {
        var result = spec
        for family in layouts(spec) {
            var layout = spec.layout(for: family)
            guard let rows = rows(in: layout), let a = rows.first(where: { $0.key == first }), let b = rows.first(where: { $0.key == second }) else { continue }
            let dx = b.block.frame.x - a.block.frame.x, dy = b.block.frame.y - a.block.frame.y
            for index in a.block.all { layout.layers[index].frame.x += dx; layout.layers[index].frame.y += dy }
            for index in b.block.all { layout.layers[index].frame.x -= dx; layout.layers[index].frame.y -= dy }
            set(layout, for: family, in: &result)
        }
        return result
    }

    public struct Addition: Sendable, Equatable {
        public let spec: WidgetSpec
        public let key: String
        /// The field holding its name.
        public let field: String?
        /// Sizes with no room for one more; they still count it.
        public let full: [SpecFamily]
    }

    /// The smallest row a finger still hits.
    static let shortest = 44.0

    /// One more thing like `key`: its own variable, name and row, counted in the same totals. Nil when no size has room.
    /// `returning`: a variable that was taken out comes back as itself, with its own key.
    public static func adding(like key: String, named name: LocalizedText, returning: StateVariable? = nil, to spec: WidgetSpec) -> Addition? {
        guard let model = spec.state?.first(where: { $0.key == key }), (spec.state?.count ?? 0) < StateCheck.maxVariables else { return nil }
        let new = returning?.key ?? newKey(like: key, in: spec)
        guard spec.state?.contains(where: { $0.key == new }) != true else { return nil }
        var variable = returning ?? model
        variable.key = new
        var result = spec
        result.state = (spec.state ?? []).map { item in
            guard let node = item.formula.flatMap(StateMath.parse) else { return item }
            var item = item
            item.formula = StateMath.text(StateMath.adding(new, beside: key, to: node))
            return item
        }
        let at = (result.state?.lastIndex { $0.formula == nil && $0.kind == model.kind && $0.reset == model.reset } ?? -1) + 1
        result.state?.insert(variable, at: at)

        var names: [String: String] = [:]
        var full: [SpecFamily] = []
        for family in layouts(spec) {
            var layout = spec.layout(for: family)
            guard let rows = rows(in: layout), let row = rows.first(where: { $0.key == key }), let region = region(rows) else { full.append(family); continue }
            let count = Double(rows.count + 1)
            guard (region.frame.h - region.gap * (count - 1)) / count >= shortest else { full.append(family); continue }
            for index in row.block.layers {
                for field in layout.layers[index].flattened.flatMap({ DataRequirements.bindingNames(in: $0) }) where names[field] == nil {
                    if case .field(let old)? = Bindings.Name(field), spec.field(old)?.type == .text { names[field] = "field.\(new)Name" + (names.isEmpty ? "" : "\(names.count + 1)") }
                }
            }
            // Beside the canvas until every row has its place, so it never counts as part of the row it was made from.
            let copies = row.block.all.compactMap { index -> Layer? in
                var layer = copy(layout.layers[index], from: key, to: new, fields: names)
                layer?.frame.y += 10_000
                return layer
            }
            guard copies.count == row.block.all.count else { return nil }
            let firstButton = layout.layers.firstIndex { if case .button = $0.content { true } else { false } } ?? layout.layers.count
            layout.layers.insert(contentsOf: copies.dropLast(), at: firstButton)
            if let button = copies.last { layout.layers.append(button) }
            guard layout.layers.filter({ if case .button = $0.content { false } else { true } }).count <= SpecValidator.maxLayers,
                  let placed = spread(rows.map(\.key) + [new], over: region.frame, gap: region.gap, tallest: region.height, in: layout) else {
                full.append(family)
                continue
            }
            set(placed, for: family, in: &result)
        }
        guard full.count < layouts(spec).count else { return nil }
        for (index, pair) in names.sorted(by: { $0.value < $1.value }).enumerated() {
            guard let old = spec.field(String(pair.key.dropFirst(6))) else { continue }
            result.fields.append(FieldSpec(key: String(pair.value.dropFirst(6)), type: .text, label: index == 0 ? name : old.label, default: index == 0 ? name : old.default))
        }
        return Addition(spec: result, key: new, field: names.isEmpty ? nil : new + "Name", full: full)
    }

    /// `walk2`, `walk3`… : a key nobody has, also not a name field's.
    public static func newKey(like key: String, in spec: WidgetSpec) -> String {
        let base = String(key.reversed().drop { $0.isNumber }.reversed())
        let taken = Set((spec.state ?? []).map(\.key))
        var number = 2
        while taken.contains("\(base)\(number)") || spec.field("\(base)\(number)Name") != nil { number += 1 }
        return "\(base)\(number)"
    }

}

extension StateEditing {
    // MARK: Out and back

    /// The design without a variable; it can come back with its days (`restoring`).
    public static func shelving(_ key: String, in design: SavedDesign) -> SavedDesign {
        guard let variable = design.spec.state?.first(where: { $0.key == key }) else { return design }
        var next = design
        if variable.formula == nil {
            let name = LocalizedText.localized(en: name(of: key, in: design, language: "en"), ar: name(of: key, in: design, language: "ar"))
            next.shelf = (design.shelf ?? []).filter { $0.variable.key != key } + [ShelvedVariable(variable: variable, name: name)]
        }
        next.spec = removing(key, from: design.spec)
        next.parked = design.parked?.mapValues { removing(key, from: $0) }
        next.fieldValues = design.fieldValues.filter { next.spec.field($0.key) != nil || design.spec.field($0.key) == nil }
        return next
    }

    /// Puts a shelved variable back: as a row beside the others when the widget is a list with room, else as a variable to
    /// place by hand. Nil when its key is taken or there are too many.
    public static func restoring(_ key: String, in design: SavedDesign) -> SavedDesign? {
        guard let shelved = design.shelf?.first(where: { $0.variable.key == key }), design.spec.state?.contains(where: { $0.key == key }) != true,
              (design.spec.state?.count ?? 0) < StateCheck.maxVariables else { return nil }
        var next = design
        next.shelf = design.shelf.map { $0.filter { $0.variable.key != key } }.flatMap { $0.isEmpty ? nil : $0 }
        let neighbor = layouts(design.spec).lazy.compactMap { list(in: design.spec.layout(for: $0)) }.joined()
            .first { other in design.spec.state?.contains { $0.key == other && $0.kind == shelved.variable.kind } ?? false }
        if let neighbor, let addition = adding(like: neighbor, named: shelved.name, returning: shelved.variable, to: design.spec) {
            next.spec = addition.spec
        } else {
            next.spec.state = (design.spec.state ?? []) + [shelved.variable]
        }
        return next
    }

    private static func copy(_ layer: Layer, from old: String, to new: String, fields: [String: String]) -> Layer? {
        guard var text = (try? JSONEncoder().encode(layer)).flatMap({ String(data: $0, encoding: .utf8) }) else { return nil }
        text = replacing("state\\.\(old)(?=[.}\\s])", with: "state.\(new)", in: text)
        for (before, after) in fields { text = replacing(before.replacingOccurrences(of: ".", with: "\\.") + "(?=[}\\s])", with: after, in: text) }
        guard var copy = try? JSONDecoder().decode(Layer.self, from: Data(text.utf8)) else { return nil }
        if case .button(var button) = copy.content {
            button.arg = button.arg.map { replacing("(?<![A-Za-z0-9_.])\(old)(?![A-Za-z0-9_])", with: new, in: $0) }
            copy.content = .button(button)
        }
        return copy
    }

    private static func replacing(_ pattern: String, with new: String, in text: String) -> String {
        text.replacingOccurrences(of: pattern, with: new, options: .regularExpression)
    }

    /// Puts the rows of `keys` one under the other over `frame`, evenly, each at most `tallest` high. What is in a row keeps
    /// its place across, and stays centered or fills it as before. Nil when a row is missing.
    private static func spread(_ keys: [String], over frame: Frame, gap: Double, tallest: Double, in spec: WidgetSpec) -> WidgetSpec? {
        let all = blocks(in: spec)
        var result = spec
        let height = min(((frame.h - gap * Double(keys.count - 1)) / Double(keys.count)).rounded(.down), tallest)
        for (position, key) in keys.enumerated() {
            guard let block = all[key]?.first else { return nil }
            let top = frame.y + Double(position) * (height + gap)
            for index in block.all {
                let old = result.layers[index].frame
                let share = old.h / block.frame.h
                // Something as high as the row stays so; a mark or a line of text keeps its own height.
                let new = share > 0.7 ? (height * share).rounded() : min(old.h, height)
                let middle = (old.y + old.h / 2 - block.frame.y) / block.frame.h
                result.layers[index].frame.y = min(max(top + middle * height - new / 2, top), top + height - new).rounded()
                result.layers[index].frame.h = new
            }
        }
        return result
    }

    private static func layouts(_ spec: WidgetSpec) -> [SpecFamily] { spec.family.isLockScreen ? [spec.family] : spec.layoutFamilies }

    private static func set(_ layout: WidgetSpec, for family: SpecFamily, in spec: inout WidgetSpec) {
        if family == spec.family { spec.layers = layout.layers } else { spec.setLayout(layout, for: family) }
    }

    // MARK: Commands to pick from

    /// The taps that make sense for a variable, as commands.
    public static func commands(for variable: StateVariable) -> [String] {
        guard variable.formula == nil else { return [] }
        let key = variable.key
        switch variable.kind {
        case .flag: return ["toggle \(key)"]
        case .choice: return ["next \(key)", "previous \(key)"]
        case .timer: return ["toggle \(key)", "reset \(key)"]
        case .date: return ["\(key) = now", "reset \(key)"]
        case .number: return ["\(key) += 1", "\(key) -= 1", "\(key) += 5", "reset \(key)"]
        }
    }

    /// A new variable of a kind, with the everyday values.
    public static func make(_ kind: StateVariable.Kind, in spec: WidgetSpec) -> StateVariable {
        let base: String
        switch kind {
        case .number: base = "count"
        case .flag: base = "done"
        case .choice: base = "choice"
        case .timer: base = "timer"
        case .date: base = "moment"
        }
        let taken = Set((spec.state ?? []).map(\.key))
        let key = taken.contains(base) ? newKey(like: base, in: spec) : base
        switch kind {
        case .number: return StateVariable(key: key, min: 0, max: 20, reset: .daily, goal: 8)
        case .flag: return StateVariable(key: key, reset: .daily, type: .flag)
        case .choice: return StateVariable(key: key, type: .choice, options: [.localized(en: "One", ar: "الأول"), .localized(en: "Two", ar: "الثاني")])
        case .timer: return StateVariable(key: key, goal: 1500, type: .timer)
        case .date: return StateVariable(key: key, type: .date)
        }
    }
}

extension StateMath {
    /// Operations that take any number of things, so one can leave or join.
    private static let lists: Set<String> = ["sum", "avg", "min", "max", "left", "count", "and", "or"]

    /// A formula as it is written.
    static func text(_ node: Node) -> String {
        func write(_ node: Node, isRoot: Bool) -> String {
            switch node {
            case .number(let value): return value == value.rounded() ? String(Int(value)) : "\(value)"
            case .reference(let key, let reading): return reading.isEmpty ? key : "\(key).\(reading)"
            case .call(let name, let arguments):
                let text = ([name] + arguments.map { write($0, isRoot: false) }).joined(separator: " ")
                return isRoot ? text : "(\(text))"
            }
        }
        return write(node, isRoot: true)
    }

    /// The formula without these variables; nil when it can't be calculated without them.
    static func dropping(_ gone: Set<String>, from node: Node) -> Node? {
        switch node {
        case .number: return node
        case .reference(let key, _): return gone.contains(key) ? nil : node
        case .call(let name, let arguments):
            // "done out of how many": the number follows the list.
            if name == "div", arguments.count == 2, case .call(let list, let items) = arguments[0], lists.contains(list),
               arguments[1] == .number(Double(items.count)), let left = dropping(gone, from: arguments[0]), case .call(_, let kept) = left {
                return .call(name, [left, .number(Double(kept.count))])
            }
            let kept = arguments.compactMap { dropping(gone, from: $0) }
            if kept.count == arguments.count { return .call(name, kept) }
            guard lists.contains(name), let allowed = operations[name], allowed.contains(kept.count),
                  kept.contains(where: { !references($0).isEmpty }) else { return nil }
            return .call(name, kept)
        }
    }

    /// The formula with `new` in every list that has `key`.
    static func adding(_ new: String, beside key: String, to node: Node) -> Node {
        guard case .call(let name, let arguments) = node else { return node }
        if name == "div", arguments.count == 2, case .call(let list, let items) = arguments[0], lists.contains(list),
           arguments[1] == .number(Double(items.count)), case .call(_, let grown) = adding(new, beside: key, to: arguments[0]) {
            return .call(name, [.call(list, grown), .number(Double(grown.count))])
        }
        var result = arguments.map { adding(new, beside: key, to: $0) }
        if lists.contains(name), arguments.contains(.reference(key, "")), result.count < 24 { result.append(.reference(new, "")) }
        return .call(name, result)
    }
}
