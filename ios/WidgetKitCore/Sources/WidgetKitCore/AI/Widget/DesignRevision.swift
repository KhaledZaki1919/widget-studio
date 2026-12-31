import Foundation

/// A saved design changed by the user's words (ADR-061). It is a proposal: the editor shows it beside the design, says what
/// changed and what would be lost, and nothing is saved before the user accepts. Twin of `DesignRevision.kt`.
public struct DesignRevision: Sendable, Equatable {
    /// The proposal: the same design, with the same id, photo, logos and history.
    public let design: SavedDesign
    /// What the model says it changed, in the user's language.
    public let changes: [String]
    /// Variables whose saved days would no longer show: removed, or counting something else now.
    public let lost: [String]
    /// Sizes the reply left out; they stay as they were.
    public let kept: [SpecFamily]
    public let model: String
}

extension StateVariable {
    /// Keys of `old` whose history `new` can't show any more: gone, of another type, or starting over at another time.
    public static func lost(from old: [StateVariable], to new: [StateVariable]) -> [String] {
        old.filter { $0.formula == nil }.filter { before in
            guard let after = new.first(where: { $0.key == before.key }) else { return true }
            return after.formula != nil || after.kind != before.kind || after.reset != before.reset
        }.map(\.key)
    }
}

extension SavedDesign {
    /// The design as the model sees it: its texts as the user sees them, but no links, contacts, places or history.
    var writtenForRevision: JSONValue {
        var written = spec
        written.theme = effectiveTheme
        written.fields = spec.fields.map { field in
            var field = field
            switch field.type {
            case .text, .number: field.default = fieldValues[field.key] ?? field.default
            case .url: field.default = nil
            default: break
            }
            return field
        }
        var palette = colors
        for token in ["bg", "fg", "accent"] where palette[token] == nil { palette[token] = SpecTokens.hex(token, theme: effectiveTheme) }
        return WidgetPrompt.writtenSpec(written, palette)
    }

    /// This design with `reply` as its content. Everything the reply can't know stays: id, name, photo, logos, values of
    /// fields it didn't touch, sizes it left out, and the other screen's layouts.
    func revised(by reply: AIWidgetParser.Parsed, changes: [String], model: String) -> DesignRevision {
        var next = self
        next.spec = reply.spec
        next.spec.id = spec.id
        next.spec.name = spec.name
        next.spec.category = spec.category
        next.colors = colors.merging(reply.colors) { $1 }
        for field in spec.fields {
            guard let index = next.spec.fields.firstIndex(where: { $0.key == field.key }) else { continue }
            let wrote = next.spec.fields[index].default
            next.spec.fields[index] = field
            guard field.type == .text || field.type == .number, let wrote, wrote != fieldValues[field.key] ?? field.default else { continue }
            next.fieldValues[field.key] = wrote
        }
        next.fieldValues = next.fieldValues.filter { value in next.spec.field(value.key) != nil }
        var kept: [SpecFamily] = []
        if !spec.family.isLockScreen {
            for family in spec.layoutFamilies where !next.spec.hasLayout(for: family) {
                var candidate = next.spec
                candidate.setLayout(spec.layout(for: family), for: family)
                // A size that shows something the change removed can't stay.
                guard case .success = SpecValidator().validate(candidate) else { continue }
                next.spec = candidate
                kept.append(family)
            }
        }
        return DesignRevision(design: next, changes: changes, lost: StateVariable.lost(from: spec.state ?? [], to: next.spec.state ?? []),
                              kept: kept, model: model)
    }
}

extension WidgetPrompt {
    /// The request that changes a saved design: its content and the user's words, no image and no history.
    public static func revisionRequest(design: SavedDesign, wish: String) -> AIRequest {
        let size = SizeChoice(rawValue: design.spec.family.rawValue) ?? .auto
        let options = GenerationOptions(mode: .edit, size: size, instructions: wish)
        return AIRequest(
            system: system,
            userText: userText(options: options, imageWidth: 0, imageHeight: 0)
                + "\n\n<current_spec>\n" + design.writtenForRevision.jsonString() + "\n</current_spec>",
            schema: AIWidgetSchema.schema(mode: .edit, review: true),
            schemaName: "widget_spec",
            maxOutputTokens: maxOutputTokens,
            timeout: requestTimeout
        )
    }
}

extension WidgetGenerator {
    /// Changes `design` as the user asked. The design itself is untouched; the result is what to show and, if accepted, save.
    public func revise(_ design: SavedDesign, wish: String) async throws -> DesignRevision {
        let options = GenerationOptions(mode: .edit, size: SizeChoice(rawValue: design.spec.family.rawValue) ?? .auto, instructions: wish)
        let round = AttemptCounter()
        let result = try await service.run(request: WidgetPrompt.revisionRequest(design: design, wish: wish), feature: .editWidget) { text in
            let parsed = try AIWidgetParser.parseWidget(text, options: options, id: design.spec.id, enforceLayout: round.next() == 1)
            return (parsed, AIWidgetParser.differences(in: text))
        }
        return design.revised(by: result.value.0, changes: result.value.1, model: result.model)
    }
}
