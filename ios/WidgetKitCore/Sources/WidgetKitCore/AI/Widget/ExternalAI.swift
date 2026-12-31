import Foundation

/// "Use another AI" (ADR-023): the user copies self-contained instructions into ChatGPT, Claude or
/// Gemini on the web together with their image, and imports the JSON that comes back. The reply
/// goes through exactly the checks of the app's own AI flow: fences and extra text are stripped,
/// it is validated in AI mode (recreate only: the external AI never sends a photo), and the
/// layout is repaired locally (`AILayoutFix`). It is only ever a widget spec, never code.
public enum ExternalAI {
    /// Larger replies are rejected before parsing (a widget spec is a few KB).
    public static let maxImportBytes = 200_000

    public enum ImportError: Error, Equatable, Sendable {
        case empty
        case tooLarge
        /// No `{ … }` object in the text.
        case noJSON
        /// The JSON failed the checks; the text says what (English, for the fix request).
        case invalid(String)
        /// A picked or shared file couldn't be read.
        case unreadable
    }

    /// Everything the external AI needs, in one paste: our rules (the app's system prompt), the
    /// task for `options`, the JSON Schema of the answer, a short example and the reply rules.
    public static func instructions(options: GenerationOptions, today: Date = .now) -> String {
        var recreate = options
        // Words alone are the request (ADR-061); an image is always recreated here.
        let described = options.mode == .describe && !options.instructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        recreate.mode = described ? .describe : .recreate
        var task = WidgetPrompt.userText(options: recreate, imageWidth: 0, imageHeight: 0, today: today)
        if recreate.size.family == nil, let line = task.components(separatedBy: "\n\n").first(where: { $0.hasPrefix("Size: the image is") }) {
            task = task.replacingOccurrences(of: line, with: "Size: pick \"family\" and \"card.aspect\" from the card's shape in the image "
                + "(see Card and canvas).")
        }
        // ADR-029: a readable reference of the schema instead of the 30 000-character JSON Schema on one line,
        // so any chat model (ChatGPT, Claude, Gemini) can follow it.
        let scope = described ? "Make one widget: the one the user describes." : recreate.allWidgets ? "Recreate every widget in the image, each in its own file (see Which widgets to make)."
            : "Recreate one widget only: the one in the image, or the biggest one when there are several."
        let rules = WidgetPrompt.system.components(separatedBy: "\n").filter {
            !$0.contains("Reply with exactly one JSON object") && !$0.contains("then see \"Several widgets\"")
                && !$0.hasPrefix("# Several widgets") && !$0.hasPrefix("When the task asks for every widget")
        }.joined(separator: "\n")
        task = task.replacingOccurrences(of: "each in its own object inside \"widgets\"", with: "each in its own independent file")
            // Every Lock Screen layout opens an app (see "Every button works").
            .replacingOccurrences(of: " No buttons.", with: "")
        let source = described ? "The user describes the widget they want in the task below; there is no image."
            : "The user attached an image of " + (recreate.allWidgets ? "the widgets they want." : "the widget they want.")
        return [
            "You are designing a widget for the app Widget Studio (iPhone and Android). " + source
                + " Before you make anything, ask the user about it (see \"First message: ask, don't build\") and wait for the answer. "
                + "Then follow every rule below and deliver files that the app imports.",
            rules,
            "# Task\n\n" + task + "\n" + scope,
            fileContract,
            schemaReference,
            "# Example of the shape (not of the design)\n\n" + example(for: recreate.size)
                + "\n\nThe same file also has `sizes`, each with its own layers. For example, two of them:\n\n" + sizesExample,
        ].joined(separator: "\n\n")
    }

    /// The request that changes a saved design, for an AI outside the app (ADR-061): one object back, no questions and no ZIP.
    public static func revisionRequest(design: SavedDesign, wish: String) -> String {
        [
            "You are changing a widget made with the app Widget Studio (iPhone and Android). Don't ask questions and don't make a file: reply "
                + "with the whole changed JSON object in one code block. Add `differences` to it: a list of short sentences, one for each change.",
            WidgetPrompt.system,
            "# Task\n\n" + WidgetPrompt.revisionRequest(design: design, wish: wish).userText,
            schemaReference,
        ].joined(separator: "\n\n")
    }

    /// The answer to `revisionRequest`, checked like any reply: a proposal to look at, nothing saved.
    public static func revision(of design: SavedDesign, from text: String) throws -> DesignRevision {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ImportError.empty }
        guard trimmed.utf8.count <= maxImportBytes else { throw ImportError.tooLarge }
        guard StructuredAI.extractJSON(trimmed) != nil else { throw ImportError.noJSON }
        let options = GenerationOptions(mode: .edit, size: SizeChoice(rawValue: design.spec.family.rawValue) ?? .auto)
        do {
            let parsed = try AIWidgetParser.parseWidget(trimmed, options: options, id: design.spec.id, enforceLayout: false)
            return design.revised(by: parsed, changes: AIWidgetParser.differences(in: trimmed), model: "external")
        } catch let error as AIValidationError {
            throw ImportError.invalid(error.description)
        }
    }

    /// All sizes in one file, working buttons, the self-test and the ZIP (ADR-043). A file, because Android
    /// shows the same text (`Resources/Spec/ai/external_rules.md`).
    public static let fileContract: String = Bundle.module.url(forResource: "external_rules", withExtension: "md", subdirectory: "Spec/ai")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""

    /// The schema as the copied instructions show it (exported for Android as `schema_reference.md`).
    public static var schemaReference: String { AISchemaReference.text(AIWidgetSchema.schema(mode: .recreate)) }

    static func example(for size: SizeChoice) -> String {
        guard let family = size.family, family.isLockScreen else { return example }
        let canvas = family.canvas
        return """
        {"specVersion":2,"inventory":["weekday"],"wiring":[{"element":"weekday","shows":"{{date.EEEE}}","tap":null,"states":null,"decorative":null}],\
        "name":{"en":"Day","ar":"\u{627}\u{644}\u{64A}\u{648}\u{645}"},"family":"\(family.rawValue)","theme":"dark",\
        "palette":{"bg":"#000000","fg":"#FFFFFF","accent":"#FFFFFF"},"background":{"type":"solid","color":"@bg"},"fields":[],\
        "layers":[{"type":"text","value":"{{date.EEEE}}","font":{"family":"system","size":12,"weight":"medium"},"color":"@fg","align":"center",\
        "frame":{"x":0,"y":0,"w":\(Int(canvas.width)),"h":\(Int(canvas.height))}}]}
        """
    }

    /// The `sizes` property of the example (ADR-043): one Home and one Lock Screen layout.
    static let sizesExample = """
    "sizes":{"medium":{"layers":[{"type":"stack","axis":"horizontal","spacing":16,"alignItems":"center","justify":"center",\
    "frame":{"x":16,"y":30,"w":332,"h":110},"children":[{"type":"text","value":"{{time.hh}}:{{time.mm}}",\
    "font":{"family":"dot","size":72,"weight":"black"},"color":"@fg","maxLines":1},\
    {"type":"text","value":"{{date.EEEE}}","font":{"family":"system","size":18,"weight":"semibold"},"color":"@accent","maxLines":1}]},\
    {"type":"button","action":"clock.open","arg":null,"frame":{"x":0,"y":0,"w":364,"h":170}}]},\
    "rectangular":{"layers":[{"type":"stack","axis":"vertical","spacing":2,"alignItems":"start","justify":"center",\
    "frame":{"x":4,"y":4,"w":164,"h":68},"children":[{"type":"text","value":"{{time.hh}}:{{time.mm}}",\
    "font":{"family":"system","size":28,"weight":"bold"},"color":"#FFFFFF","maxLines":1},\
    {"type":"text","value":"{{date.EEEE}}","font":{"family":"system","size":14,"weight":"medium"},"color":"#FFFFFF","maxLines":1}]},\
    {"type":"button","action":"clock.open","arg":null,"frame":{"x":0,"y":0,"w":172,"h":76}}]}}
    """

    /// A small valid answer (texts inside a stack, palette tokens), so the external AI sees the exact shape.
    /// A small valid v2 answer (ADR-029): a card with its ratio, texts in a stack, a run with a raised "AM",
    /// a plain string where both languages agree, palette tokens and a tap action.
    static let example = """
    {"specVersion":2,"inventory":["big dot-matrix time, digits 0.3 of the height, with a small raised AM","weekday under it, accent color"],\
    "wiring":[{"element":"big time","shows":"{{time.hh}}:{{time.mm}}","tap":"clock.open","states":null,"decorative":null},\
    {"element":"weekday","shows":"{{date.EEEE}}","tap":null,"states":null,"decorative":null}],\
    "name":{"en":"Clock","ar":"الساعة"},"family":"small","theme":"dark","card":{"shape":"roundedRect","aspect":1,"cornerRadius":28},\
    "palette":{"bg":"#101418","fg":"#F5F5F5","accent":"#FF5A36"},"background":{"type":"solid","color":"@bg"},"fields":[],\
    "layers":[{"type":"stack","axis":"vertical","spacing":4,"alignItems":"center","justify":"center","frame":{"x":12,"y":40,"w":146,"h":90},\
    "children":[{"type":"text","spans":[{"text":"{{time.hh}}:{{time.mm}}"},\
    {"text":"{{time.ampm}}","font":{"family":"system","size":13,"weight":"bold"},"baselineOffset":18,"color":"@accent"}],\
    "font":{"family":"dot","size":56,"weight":"black"},"color":"@fg","align":"center","maxLines":1},\
    {"type":"text","value":"{{date.EEEE}}","font":{"family":"system","size":14,"weight":"semibold"},"color":"@accent","align":"center"}]},\
    {"type":"button","action":"clock.open","arg":null,"frame":{"x":0,"y":0,"w":170,"h":170}}]}
    """

    /// Every widget of a reply: one object or `{"widgets": [...]}` (ADR-029). All widgets' problems come back
    /// at once, each named with its widget and path.
    public static func importAll(_ text: String, size: SizeChoice = .auto) throws -> [GeneratedWidget] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ImportError.empty }
        guard trimmed.utf8.count <= maxImportBytes else { throw ImportError.tooLarge }
        guard StructuredAI.extractJSON(trimmed) != nil else { throw ImportError.noJSON }
        let id = "ai." + UUID().uuidString.prefix(8).lowercased()
        do {
            let parsed = try AIWidgetParser.parseAll(trimmed, options: GenerationOptions(mode: .recreate, size: size), idPrefix: id,
                                                     enforceLayout: false)
            return parsed.map { item in
                GeneratedWidget(spec: item.spec, colors: item.colors, model: "external", attempts: 1, layout: item.layout, autoWired: item.autoWired,
                                parked: item.parked)
            }
        } catch let error as AIValidationError {
            if error.description.contains("no JSON object found") { throw ImportError.noJSON }
            throw ImportError.invalid(error.description)
        }
    }

    /// The pasted or opened reply → a validated widget, with the layout repaired like the app's
    /// own AI results. Throws `ImportError`.
    public static func importWidget(_ text: String, size: SizeChoice = .auto) throws -> GeneratedWidget {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ImportError.empty }
        guard trimmed.utf8.count <= maxImportBytes else { throw ImportError.tooLarge }
        guard StructuredAI.extractJSON(trimmed) != nil else { throw ImportError.noJSON }
        let id = "ai." + UUID().uuidString.prefix(8).lowercased()
        do {
            let parsed = try AIWidgetParser.parseWidget(trimmed, options: GenerationOptions(mode: .recreate, size: size), id: id,
                                                        enforceLayout: false)
            return GeneratedWidget(spec: parsed.spec, colors: parsed.colors, model: "external", attempts: 1, layout: parsed.layout,
                                   autoWired: parsed.autoWired, parked: parsed.parked)
        } catch let error as AIValidationError {
            if error.description.contains("no JSON object found") { throw ImportError.noJSON }
            throw ImportError.invalid(error.description)
        }
    }

    /// What the user sends back to the external AI when the import fails.
    public static func fixRequest(for error: ImportError) -> String {
        switch error {
        case .empty, .noJSON:
            return "Reply again with only the widget JSON object, exactly as the schema in my first message describes: "
                + "no explanation, no code fences."
        case .unreadable:
            return "The file could not be read. Reply again with the whole JSON object as text."
        case .tooLarge:
            return "That reply is too long. Simplify the design (fewer layers) and reply with only the JSON object."
        case .invalid(let problems):
            // ADR-029: every problem at once, one per line, with its widget and path.
            let lines = problems.split(whereSeparator: { $0 == "\n" }).flatMap { $0.components(separatedBy: "; ") }
                .map { "- " + $0.trimmingCharacters(in: .whitespaces) }
            return "Widget Studio could not import your JSON. Fix every problem below (each names its widget or its path), keep "
                + "everything else, and reply with the whole corrected JSON only:\n\n" + lines.joined(separator: "\n")
        }
    }

    /// ADR-029: sent with a render of the imported widget, so the other AI can compare it with the original image.
    public static func previewRequest(names: [String], notes: [String] = []) -> String {
        var text = "The picture shows how Widget Studio draws your JSON"
            + (names.count > 1 ? " (\(names.count) widgets: \(names.joined(separator: ", ")))" : "") + ". Compare it with my original "
            + "image, element by element: position, size (font size ≈ 1.4 × cap height), font, color, card shape and ratio, missing or "
            + "extra elements, and live data. Fix every difference and reply with the whole corrected JSON only, in the same format."
        if !notes.isEmpty { text += "\n\nThe app also noted:\n" + notes.map { "- " + $0 }.joined(separator: "\n") }
        return text
    }
}
