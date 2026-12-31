import Foundation

/// A reply with a layout for every size (ADR-043): the main layout at the top level, as before, and the
/// others in `sizes`, keyed by family: `{"medium": {"card", "background", "layers"}, "circular": {"layers"}}`.
/// Each one goes through the same checks, on its own canvas. Home sizes become the spec's `sizes`
/// (ADR-037); the other screen's layouts are kept in `parked`, where the editor finds them (ADR-042).
extension AIWidgetParser {
    static func parseSizes(_ sizes: [String: JSONValue], of root: [String: JSONValue], options: GenerationOptions, id: String,
                           enforceLayout: Bool, autoWire: Bool, reply: String) throws -> Parsed {
        var problems: [String] = []
        var layouts: [SpecFamily: [String: JSONValue]] = [:]
        for (key, value) in sizes.sorted(by: { $0.key < $1.key }) where value != .null {
            guard let family = AIFrameRepair.family(key) else {
                problems.append("sizes.\(key): unknown size; use \(SpecFamily.allCases.map(\.rawValue).joined(separator: ", "))")
                continue
            }
            guard case .object(let layout) = value else {
                problems.append("sizes.\(key): must be an object with \"layers\"")
                continue
            }
            layouts[family] = layout
        }

        // The main layout: the size asked for when the reply has it, else the reply's own.
        let written = root["family"]?.stringValue.flatMap(AIFrameRepair.family) ?? .small
        layouts[written] = root
        let main = options.size.family.flatMap { layouts[$0] == nil ? nil : $0 } ?? written

        func parse(_ family: SpecFamily, shared: [String: String]) throws -> Parsed {
            var object = root
            if let layout = layouts[family], family != written {
                object["card"] = layout["card"]
                object["layers"] = layout["layers"] ?? .array([])
                if let background = layout["background"], background != .null { object["background"] = background }
            }
            object["family"] = .string(family.rawValue)
            object["sizes"] = nil
            var own = options
            // A requested size the reply doesn't have stays missing: the main layout keeps its own size, and only
            // a strict round asks for it again (ADR-047).
            if family != main || !enforceLayout || layouts[options.size.family ?? main] != nil {
                own.size = SizeChoice(rawValue: family.rawValue) ?? .auto
            }
            // What the user asked for may be in any size: checked once below (ADR-066).
            own.instructions = ""
            // What the app saw in the image is about the layout that follows the image.
            if family != written { own.detectedCard = nil }
            return try parseLayout(object, options: own, id: id, enforceLayout: enforceLayout, autoWire: autoWire, reply: reply, shared: shared)
        }

        var first: Parsed?
        do { first = try parse(main, shared: [:]) } catch let error as AIValidationError { problems.append(error.description) }
        var others: [(family: SpecFamily, parsed: Parsed)] = []
        for family in SpecFamily.allCases where family != main && layouts[family] != nil {
            do {
                others.append((family, try parse(family, shared: first?.colors ?? [:])))
            } catch let error as AIValidationError {
                problems += error.description.components(separatedBy: "; ").filter { !$0.hasPrefix("palette") }.map { "sizes.\(family.rawValue): \($0)" }
            }
        }
        guard problems.isEmpty, let first else { throw AIValidationError(problems.joined(separator: "; ")) }
        let whole = assemble(first, others)
        let missing = enforceLayout ? TrackerRequest.missing(whole.spec, options.instructions) : []
        guard missing.isEmpty else { throw AIValidationError(missing.joined(separator: "; ")) }
        return whole
    }

    private static func assemble(_ first: Parsed, _ others: [(family: SpecFamily, parsed: Parsed)]) -> Parsed {
        var fields = first.spec.fields
        for field in others.flatMap({ $0.parsed.spec.fields }) where !fields.contains(where: { $0.key == field.key }) { fields.append(field) }

        // The home layouts as one spec, whichever screen the main layout is for.
        let home = ([(family: first.spec.family, parsed: first)] + others).filter { !$0.family.isLockScreen }
        var homeSpec = home.first?.parsed.spec
        for item in home.dropFirst() { homeSpec?.setLayout(item.parsed.spec, for: item.family) }
        homeSpec?.fields = fields
        let refreshes = Set(home.map { $0.parsed.spec.refresh })
        if let soonest = [RefreshPolicy.minute, .hourly, .daily].first(where: refreshes.contains) { homeSpec?.refresh = soonest }

        var parked: [String: WidgetSpec] = [:]
        for item in others where item.family.isLockScreen {
            var spec = item.parsed.spec
            spec.fields = fields
            parked[item.family.rawValue] = spec
        }
        var spec = first.spec
        spec.fields = fields
        if spec.family.isLockScreen { parked[SavedDesign.homeKey] = homeSpec } else if let homeSpec { spec = homeSpec }

        var layout = first.layout
        for item in others {
            switch (layout, item.parsed.layout) {
            case (.needsEditing(let before), .needsEditing(let more)):
                layout = .needsEditing(before + more.map { "sizes.\(item.family.rawValue): \($0)" })
            case (_, .needsEditing(let more)):
                layout = .needsEditing(more.map { "sizes.\(item.family.rawValue): \($0)" })
            case (.clean, .fixed):
                layout = item.parsed.layout
            default:
                break
            }
        }
        var colors = first.colors
        for item in others { colors.merge(item.parsed.colors) { mine, _ in mine } }
        return Parsed(spec: spec, colors: colors, layout: layout, autoWired: first.autoWired + others.flatMap { $0.parsed.autoWired },
                      reply: first.reply, parked: parked)
    }
}
