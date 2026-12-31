import Foundation

/// The layouts of the version 1 format (`ReferenceFormat`): rows, columns and lists become layers with frames, because a
/// native tap area has its own frame. Sizes follow the same rules as SwiftUI stacks: fixed sizes first, then natural
/// ones, and the rest goes to spacers, to "fill" and to texts.
extension ReferenceFormat.Reader {
    static let families: [String: SpecFamily] = [
        "small": .small, "medium": .medium, "large": .large, "xlarge": .xlarge,
        "lockInline": .inline, "lockCircular": .circular, "lockRectangular": .rectangular,
    ]
    private static let common: Set<String> = ["type", "when", "width", "height"]
    private static let properties: [String: Set<String>] = [
        "VStack": ["padding", "spacing", "background", "children", "align"], "HStack": ["padding", "spacing", "background", "children", "align"],
        "ZStack": ["padding", "background", "children"], "Text": ["value", "size", "weight", "color", "align", "lines"], "Icon": ["name", "size", "color"],
        "Button": ["label", "tap", "children"], "Progress": ["value", "color", "track"], "Gauge": ["value", "color", "track", "line"],
        "Circle": ["color"], "List": ["items", "limit", "child", "spacing"], "Spacer": [],
    ]
    static let maxNodeDepth = 10

    mutating func readLayouts(_ palette: Palette) throws -> [SpecFamily: [JSONValue]] {
        let source = try ReferenceFormat.object(root["layouts"], "$.layouts")
        guard !source.isEmpty else { throw ReferenceFormat.refuse("$.layouts", "needs at least one size") }
        var layouts: [SpecFamily: [JSONValue]] = [:]
        for (name, node) in source.sorted(by: { $0.key < $1.key }) {
            let path = "$.layouts.\(name)"
            guard let family = Self.families[name] else {
                throw ReferenceFormat.refuse(path, "unknown size; use \(Self.families.keys.sorted().joined(separator: ", "))")
            }
            var drawing = Drawing(palette: palette, isLock: family.isLockScreen)
            let canvas = family.canvas
            let parsed = try parse(node, nil, path, depth: 0)
            try place(parsed, Box(x: 0, y: 0, w: canvas.width, h: canvas.height), [], &drawing, align: "center")
            guard drawing.layers.count <= SpecValidator.maxLayers else {
                throw ReferenceFormat.refuse(path, "needs \(drawing.layers.count) layers; at most \(SpecValidator.maxLayers)")
            }
            layouts[family] = drawing.layers + drawing.buttons
        }
        return layouts
    }

    struct Box {
        var x: Double, y: Double, w: Double, h: Double

        var json: JSONValue {
            ["x": ReferenceFormat.json(x), "y": ReferenceFormat.json(y), "w": ReferenceFormat.json(w), "h": ReferenceFormat.json(h)]
        }
    }

    struct Drawing {
        let palette: Palette
        let isLock: Bool
        var layers: [JSONValue] = []
        /// Tap areas come last, over everything else.
        var buttons: [JSONValue] = []

        /// A color with the palette's token, so the editor's colors reach it; the Lock Screen has one tint.
        func color(_ hex: String, theme: [String: String]) -> String {
            if isLock { return "#FFFFFF" }
            return palette.tokens.sorted { $0.value < $1.value }.first { theme[$0.key] == hex }?.value ?? hex
        }
    }

    /// A node after its properties were read, with the row of the list it is in.
    final class Node {
        let type: String
        let fields: [String: JSONValue]
        let path: String
        let item: ReferenceFormat.Item?
        var conditions: [String] = []
        var children: [Node] = []
        /// Two neighbors that take turns share one place.
        var other: Node?

        init(type: String, fields: [String: JSONValue], path: String, item: ReferenceFormat.Item?) {
            self.type = type
            self.fields = fields
            self.path = path
            self.item = item
        }

        func number(_ name: String) -> Double? { ReferenceFormat.number(fields[name]) }
        func fills(_ name: String) -> Bool { fields[name] == "fill" }
    }

    // MARK: Reading

    private mutating func parse(_ value: JSONValue, _ item: ReferenceFormat.Item?, _ path: String, depth: Int) throws -> Node {
        guard depth <= Self.maxNodeDepth else { throw ReferenceFormat.refuse(path, "nested too deeply") }
        guard let type = value["type"]?.stringValue, let own = Self.properties[type] else {
            throw ReferenceFormat.refuse(path + ".type", "use \(Self.properties.keys.sorted().joined(separator: ", "))")
        }
        let fields = try ReferenceFormat.object(value, path, allowed: own.union(Self.common))
        for size in ["width", "height"] where fields[size] != nil && fields[size] != "fill" { try check(fields[size], path + "." + size, 0...600) }
        for size in ["padding", "spacing", "size", "line"] where fields[size] != nil { try check(fields[size], path + "." + size, 0...200) }
        let node = Node(type: type, fields: fields, path: path, item: item)
        if let when = fields["when"] {
            let test = try numeric(when, item, path + ".when")
            // A condition that is always true shows the node; one that never is would hide it for good.
            if case .number(let constant) = test {
                if constant == 0 { throw ReferenceFormat.refuse(path + ".when", "is never true") }
            } else {
                node.conditions = [condition(test)]
            }
        }
        switch type {
        case "List": node.children = try rows(node, depth: depth)
        case "VStack", "HStack", "ZStack", "Button":
            guard case .array(let children)? = fields["children"], (1...12).contains(children.count) else { throw ReferenceFormat.refuse(path + ".children", "needs 1 to 12 nodes") }
            for (index, child) in children.enumerated() {
                let parsed = try parse(child, item, path + ".children[\(index)]", depth: depth + 1)
                if let last = node.children.last, last.other == nil, last.conditions.count == 1, parsed.conditions.count == 1,
                   parsed.conditions[0] == Self.opposite(last.conditions[0]) {
                    last.other = parsed
                } else {
                    node.children.append(parsed)
                }
            }
        default: break
        }
        return node
    }

    private func check(_ value: JSONValue?, _ path: String, _ range: ClosedRange<Double>) throws {
        guard let number = ReferenceFormat.number(value), range.contains(number) else {
            throw ReferenceFormat.refuse(path, "must be a number from \(ReferenceFormat.plain(range.lowerBound)) to \(ReferenceFormat.plain(range.upperBound))")
        }
    }

    private mutating func rows(_ node: Node, depth: Int) throws -> [Node] {
        guard let name = node.fields["items"]?.stringValue, name.hasPrefix("$settings."), let items = lists[String(name.dropFirst(10))] else {
            throw ReferenceFormat.refuse(node.path + ".items", "must be a list setting like \"$settings.habits\"")
        }
        guard let child = node.fields["child"] else { throw ReferenceFormat.refuse(node.path + ".child", "is missing") }
        var limit = items.count
        if let value = node.fields["limit"] {
            guard let number = ReferenceFormat.number(value), number >= 1, number == number.rounded() else { throw ReferenceFormat.refuse(node.path + ".limit", "must be a whole number from 1") }
            limit = min(limit, Int(number))
        }
        if limit < items.count { notes.append("\(node.path): shows \(limit) of \(items.count) rows, as its limit says") }
        return try items.prefix(limit).map { try parse(child, $0, node.path + ".child", depth: depth + 1) }
    }

    // MARK: Measuring

    /// The room a node takes when nobody stretches it.
    private func natural(_ node: Node) -> (w: Double, h: Double) {
        let own = naturalContent(node)
        let other: (w: Double, h: Double) = node.other.map { natural($0) } ?? (w: 0, h: 0)
        return (max(node.number("width") ?? own.w, other.w), max(node.number("height") ?? own.h, other.h))
    }

    private func naturalContent(_ node: Node) -> (w: Double, h: Double) {
        let spacing = node.number("spacing") ?? 4, padding = 2 * (node.number("padding") ?? 0)
        switch node.type {
        case "Text":
            let size = node.number("size") ?? 14
            return (textWidth(node, size), (size * 1.3).rounded(.up))
        case "Icon": return ((node.number("size") ?? 18) + 4, (node.number("size") ?? 18) + 4)
        case "Progress": return (40, 8)
        case "Gauge", "Circle": return (24, 24)
        case "Spacer": return (0, 0)
        case "ZStack", "Button":
            let sizes = node.children.map { natural($0) }
            let least: Double = node.type == "Button" ? 44 : 0
            return (max((sizes.map(\.w).max() ?? 0) + padding, least), max((sizes.map(\.h).max() ?? 0) + padding, least))
        default:
            let sizes = node.children.map { natural($0) }
            let gaps = spacing * Double(max(node.children.count - 1, 0))
            if node.type == "HStack" { return (sizes.map(\.w).reduce(0, +) + gaps + padding, (sizes.map(\.h).max() ?? 0) + padding) }
            return ((sizes.map(\.w).max() ?? 0) + padding, sizes.map(\.h).reduce(0, +) + gaps + padding)
        }
    }

    /// About the width of the longest thing this text says.
    private func textWidth(_ node: Node, _ size: Double) -> Double {
        var reader = self
        let texts = (try? reader.choices(node.fields["value"] ?? "", node.item, node.path)) ?? []
        let longest = texts.map { choice -> Int in
            Bindings.tokenize(choice.text).map { token -> Int in
                switch token {
                case .literal(let text): return text.count
                case .binding(let name): return name.hasPrefix("field.") ? fieldLength(name) : 3
                }
            }.reduce(0, +)
        }.max() ?? 0
        return (Double(longest) * size * 0.56 + 4).rounded(.up)
    }

    private func fieldLength(_ name: String) -> Int {
        fields.first { $0["key"]?.stringValue == String(name.dropFirst(6)) }?["default"]?.stringValue?.count ?? 8
    }

    private static func stretches(_ node: Node, _ horizontal: Bool) -> Bool {
        if node.type == "Spacer" || node.fills(horizontal ? "width" : "height") { return true }
        return horizontal && node.type == "Progress" && node.number("width") == nil
    }

    // MARK: Placing

    private mutating func place(_ node: Node, _ box: Box, _ outer: [String], _ drawing: inout Drawing, align: String) throws {
        if let other = node.other { try place(other, box, outer, &drawing, align: align) }
        let conditions = outer + node.conditions.filter { !outer.contains($0) }
        // Something with a size of its own sits in the middle of a larger place.
        let w = node.number("width") ?? box.w, h = node.number("height") ?? box.h
        guard w <= box.w + 0.5, h <= box.h + 0.5 else {
            let free = "\(ReferenceFormat.plain(box.w.rounded(.down))) × \(ReferenceFormat.plain(box.h.rounded(.down)))"
            throw ReferenceFormat.refuse(node.path, "is \(ReferenceFormat.plain(w)) × \(ReferenceFormat.plain(h)) but only \(free) are free")
        }
        let own = Box(x: box.x + (box.w - w) / 2, y: box.y + (box.h - h) / 2, w: w, h: h)
        try background(node, own, conditions, &drawing)
        switch node.type {
        case "VStack", "HStack", "List": try placeStack(node, own, conditions, &drawing)
        case "ZStack":
            let padding = node.number("padding") ?? 0
            for child in node.children {
                try place(child, Box(x: own.x + padding, y: own.y + padding, w: own.w - 2 * padding, h: own.h - 2 * padding), conditions, &drawing, align: "center")
            }
        case "Button": try placeButton(node, own, conditions, &drawing, align: align)
        case "Spacer": break
        default: try draw(node, own, conditions, &drawing, align: align)
        }
    }

    private mutating func background(_ node: Node, _ box: Box, _ conditions: [String], _ drawing: inout Drawing) throws {
        guard let value = node.fields["background"] else { return }
        for choice in try choices(value, node.item, node.path + ".background") {
            guard HexColor.parse(choice.text) != nil else { throw ReferenceFormat.refuse(node.path + ".background", "must be a color") }
            // The root's ground is the widget's own background.
            if drawing.isLock || (choice.when.isEmpty && conditions.isEmpty && drawing.layers.isEmpty && choice.text == drawing.palette.colors["bg"]) { continue }
            drawing.layers.append(Self.layer("shape", box, conditions + choice.when, ["kind": "roundedRect", "cornerRadius": 12,
                                                                                    "fill": .string(drawing.color(choice.text, theme: theme))]))
        }
    }

    private mutating func placeStack(_ node: Node, _ box: Box, _ conditions: [String], _ drawing: inout Drawing) throws {
        let isRow = node.type == "HStack"
        let padding = node.number("padding") ?? 0, spacing = node.number("spacing") ?? 4
        let inner = Box(x: box.x + padding, y: box.y + padding, w: box.w - 2 * padding, h: box.h - 2 * padding)
        let room = (isRow ? inner.w : inner.h) - spacing * Double(node.children.count - 1)
        var lengths = node.children.map { child -> Double in
            if Self.stretches(child, isRow) { return 0 }
            let size = natural(child)
            return isRow ? size.w : size.h
        }
        let stretching = node.children.indices.filter { Self.stretches(node.children[$0], isRow) }
        let soft = node.children.indices.filter { isSoft(node.children[$0], isRow) }
        var free = room - lengths.reduce(0, +)
        if free < 0 {
            // Texts give way first; the renderer then draws them smaller, down to half their size.
            let share = soft.map { lengths[$0] }.reduce(0, +)
            guard share > 0, share + free >= share * 0.6 else {
                throw ReferenceFormat.refuse(node.path, "its parts need \(ReferenceFormat.plain((room - free).rounded(.up))) points and only \(ReferenceFormat.plain(room.rounded(.down))) are free")
            }
            for index in soft { lengths[index] += free * lengths[index] / share }
            free = 0
        } else if !stretching.isEmpty {
            for index in stretching { lengths[index] = free / Double(stretching.count) }
            free = 0
        } else if isRow, !soft.isEmpty {
            let share = soft.map { lengths[$0] }.reduce(0, +)
            for index in soft { lengths[index] += share > 0 ? free * lengths[index] / share : free / Double(soft.count) }
            free = 0
        }
        // Nothing takes the rest: the group sits in the middle.
        var position = (isRow ? inner.x : inner.y) + free / 2
        var isAfterSpacer = false
        for (index, child) in node.children.enumerated() {
            let place = isRow ? Box(x: position, y: inner.y, w: lengths[index], h: inner.h) : Box(x: inner.x, y: position, w: inner.w, h: lengths[index])
            let align = node.fields["align"]?.stringValue ?? (isRow ? (isAfterSpacer ? "trailing" : node.children.count > 1 ? "leading" : "center") : "center")
            try self.place(child, place, conditions, &drawing, align: align)
            isAfterSpacer = isAfterSpacer || child.type == "Spacer"
            position += lengths[index] + spacing
        }
    }

    /// What may be smaller or larger than its natural length.
    private func isSoft(_ node: Node, _ isRow: Bool) -> Bool {
        guard node.number(isRow ? "width" : "height") == nil else { return false }
        return node.type == "Text" || (["VStack", "HStack", "ZStack", "List"].contains(node.type) && node.children.contains { isSoft($0, isRow) })
    }

    private mutating func placeButton(_ node: Node, _ box: Box, _ conditions: [String], _ drawing: inout Drawing, align: String) throws {
        guard box.w >= 44, box.h >= 44 else {
            throw ReferenceFormat.refuse(node.path, "a button needs 44 × 44 points and has \(ReferenceFormat.plain(box.w.rounded(.down))) × \(ReferenceFormat.plain(box.h.rounded(.down)))")
        }
        for child in node.children { try place(child, box, conditions, &drawing, align: align) }
        let tap = try ReferenceFormat.object(node.fields["tap"], node.path + ".tap", allowed: ["action", "args"])
        let command = try command(tap, node)
        var fields: [String: JSONValue] = ["action": "state.run", "arg": .string(command)]
        if let label = node.fields["label"] {
            let texts = try choices(label, node.item, node.path + ".label")
            guard texts.count == 1 else { throw ReferenceFormat.refuse(node.path + ".label", "must be one text") }
            fields["label"] = .string(texts[0].text)
        }
        drawing.buttons.append(Self.layer("button", box, conditions, fields))
    }

    private mutating func command(_ tap: [String: JSONValue], _ node: Node) throws -> String {
        let path = node.path + ".tap"
        guard let name = tap["action"]?.stringValue, let action = actions[name] else {
            throw ReferenceFormat.refuse(path + ".action", "\"\(tap["action"]?.stringValue ?? "")\" is not in \"actions\"")
        }
        usedActions.insert(name)
        let args = try ReferenceFormat.object(tap["args"] ?? [:], path + ".args", allowed: ["key", "value"])
        let target = action["target"]?.stringValue ?? ""
        guard let counter = counters[target] else {
            return "toggle " + flag(target, try logKey(args["key"] ?? .null, node.item, path + ".args.key"))
        }
        let key = counter.variable.key
        switch action["do"]?.stringValue {
        case "reset": return "reset " + key
        case "set":
            guard let value = args["value"] else { throw ReferenceFormat.refuse(path + ".args.value", "set needs a value") }
            return key + " = " + operand(try numeric(value, node.item, path + ".args.value"))
        default:
            let amount = try numeric(action["by"] ?? 1, nil, "$.actions.\(name).by")
            if case .number(let number) = amount { return key + (number < 0 ? " -= " : " += ") + ReferenceFormat.plain(abs(number)) }
            return key + " += " + operand(amount)
        }
    }

    private mutating func operand(_ node: StateMath.Node) -> String {
        switch node {
        case .call: variable(for: node)
        default: Self.formula(node)
        }
    }

    // MARK: Drawing

    private static func layer(_ type: String, _ box: Box, _ conditions: [String], _ fields: [String: JSONValue]) -> JSONValue {
        var layer = fields
        layer["type"] = .string(type)
        layer["frame"] = box.json
        layer["mirror"] = true
        if !conditions.isEmpty { layer["when"] = .string(conditions.joined(separator: " && ")) }
        return .object(layer)
    }

    private mutating func draw(_ node: Node, _ box: Box, _ conditions: [String], _ drawing: inout Drawing, align: String) throws {
        let colors = try choices(node.fields["color"] ?? .string(drawing.palette.colors["fg"] ?? "#FFFFFF"), node.item, node.path + ".color")
        for color in colors where HexColor.parse(color.text) == nil { throw ReferenceFormat.refuse(node.path + ".color", "must be a color") }
        let track = try choices(node.fields["track"] ?? "#FFFFFF33", node.item, node.path + ".track")
        let content = node.type == "Icon" ? "name" : "value"
        let values: [ReferenceFormat.Choice]
        if node.type == "Circle" { values = [ReferenceFormat.Choice(when: [], text: "")] } else {
            guard let value = node.fields[content] else { throw ReferenceFormat.refuse(node.path + "." + content, "is missing") }
            values = try choices(value, node.item, node.path + "." + content)
        }
        for choice in try joined(values, colors, node.path, { $0 + "\u{0}" + $1 }) {
            let parts = choice.text.components(separatedBy: "\u{0}")
            let hex: JSONValue = .string(drawing.color(parts[1], theme: theme))
            let when = conditions + choice.when.filter { !conditions.contains($0) }
            if when.contains(where: { when.contains(Self.opposite($0)) }) { continue }
            let fields: [String: JSONValue]
            switch node.type {
            case "Text":
                fields = ["value": .string(parts[0]), "color": hex, "align": .string(align), "maxLines": node.fields["lines"] ?? 1,
                          "font": ["family": "system", "size": ReferenceFormat.json(max(node.number("size") ?? 14, 11)), "weight": node.fields["weight"] ?? "regular"]]
            case "Icon":
                let symbol = Self.icons[parts[0]] ?? parts[0]
                guard Self.icons[parts[0]] != nil || Icons.isAllowed(symbol) || (symbol.contains(".") && Icons.isSymbolName(symbol)) else {
                    throw ReferenceFormat.refuse(node.path + ".name", "unknown icon \"\(parts[0])\"")
                }
                fields = ["symbol": .string(symbol), "size": ReferenceFormat.json(node.number("size") ?? 18), "color": hex]
            case "Progress":
                fields = ["progress": .string(try level(parts[0], node)), "color": hex, "trackColor": .string(track[0].text)]
            case "Gauge":
                fields = ["progress": .string(try level(parts[0], node)), "color": hex, "trackColor": .string(track[0].text), "lineWidth": node.fields["line"] ?? 6]
            default: fields = ["kind": "circle", "fill": hex]
            }
            var place = box
            // A bar is as thick as it says, in the middle of its place; a ring and a circle are square.
            if node.type == "Progress", node.number("height") == nil { place = Box(x: box.x, y: box.y + (box.h - min(box.h, 8)) / 2, w: box.w, h: min(box.h, 8)) }
            if node.type == "Gauge" || node.type == "Circle" {
                let side = min(box.w, box.h)
                place = Box(x: box.x + (box.w - side) / 2, y: box.y + (box.h - side) / 2, w: side, h: side)
            }
            drawing.layers.append(Self.layer(["Text": "text", "Icon": "icon", "Progress": "progressBar", "Gauge": "ring"][node.type] ?? "shape", place, when, fields))
        }
    }

    private func level(_ text: String, _ node: Node) throws -> String {
        guard Bindings.soleBinding(text) != nil else { throw ReferenceFormat.refuse(node.path + ".value", "must be a calculated share from 0 to 1, not a fixed one") }
        return text
    }

    /// Icon names of the format that aren't SF Symbols.
    static let icons = [
        "check-circle": "checkmark.circle.fill", "check": "checkmark", "x": "xmark", "water": "drop.fill", "droplet": "drop.fill",
        "coffee": "cup.and.saucer.fill", "fire": "flame.fill", "flame": "flame.fill", "book": "book.fill", "walk": "figure.walk", "sleep": "bed.double.fill",
        "reset": "arrow.counterclockwise", "undo": "arrow.uturn.backward", "star": "star.fill", "heart": "heart.fill",
    ]
}
