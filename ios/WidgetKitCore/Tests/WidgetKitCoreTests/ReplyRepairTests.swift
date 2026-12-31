import Foundation
import Testing
@testable import WidgetKitCore

/// What real models get wrong and what becomes of it (ADR-065, ADR-066). `ReplyRepairTest.kt` runs the same files.
struct ReplyRepairTests {
    private static let folder = WidgetScenarioTests.folder
    static let demo = "عايز أتابع شرب المياه والمشي والقراية والنوم بدري، وكل يوم أعرف فاضلي كام وآخر ست أيام"

    private static func file(_ name: String) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: folder.appendingPathComponent(name)))
    }

    private static func list(_ value: JSONValue?) -> [JSONValue] {
        guard case .array(let items)? = value else { return [] }
        return items
    }

    @Test func calculationsBecomeVariables() throws {
        let cases = Self.list(try Self.file("stack-repair.json")["calculations"])
        #expect(cases.count >= 6)
        for item in cases {
            guard case .object(let root)? = item["in"] else { throw AIValidationError("no input") }
            #expect(JSONValue.object(AIReplyRepair.calculations(root)) == item["out"], "\(item["name"]?.stringValue ?? "")")
        }
    }

    @Test func aLayersOwnFieldsAreItsFrame() throws {
        let cases = Self.list(try Self.file("stack-repair.json")["frames"])
        #expect(cases.count >= 4)
        for item in cases {
            let name = item["name"]?.stringValue ?? "", layers = item["in"] ?? .null, expected = Self.list(item["error"]).compactMap(\.stringValue)
            do {
                let read = try AIFrameRepair.placed(AIFrameRepair.normalize(layers))
                #expect(expected.isEmpty && read == item["out"], "\(name): \(read)")
            } catch let error as AIValidationError {
                #expect(!expected.isEmpty && expected.allSatisfy { error.description.contains($0) }, "\(name): \(error.description)")
            }
        }
    }

    /// The seventh live run: the plus was drawn inside a stack and its button stood beside it.
    @Test func aButtonStandsOverItsSign() throws {
        struct Case: Decodable {
            let name: String, family: SpecFamily, layers: [Layer], buttons: [[Double]], misplaced: Int, icons: [String]?, rows: [[Double]]?
        }
        let cases = try JSONDecoder().decode([Case].self, from: Data(contentsOf: Self.folder.appendingPathComponent("sign-places.json")))
        #expect(cases.count >= 7)
        for item in cases {
            var spec = try WidgetScenarioTests.design("water").spec
            spec.family = item.family
            spec.layers = item.layers
            let fixed = TrackerRequest.signed(spec)
            let buttons = fixed.layers.filter { $0.content.typeName == "button" }.map { [$0.frame.x, $0.frame.y, $0.frame.w, $0.frame.h] }
            #expect(buttons == item.buttons, "\(item.name): \(buttons)")
            #expect(AISignFix.misplaced(fixed).count == item.misplaced, "\(item.name)")
            #expect(TrackerRequest.signed(fixed) == fixed, "\(item.name) again")
            if let rows = item.rows {
                #expect(fixed.layers.filter { $0.content.typeName == "stack" }.map { [$0.frame.x, $0.frame.y, $0.frame.w, $0.frame.h] } == rows, "\(item.name)")
            }
            if let icons = item.icons {
                #expect(fixed.allLayers.compactMap { if case .icon(let icon) = $0.content { "\(icon.symbol) \(icon.color)" } else { nil } } == icons, "\(item.name)")
            }
        }
    }

    @Test func namesBelongToAChoice() throws {
        for item in Self.list(try Self.file("stack-repair.json")["variables"]) {
            #expect(item["in"].map(AIStackRepair.variables) == item["out"], "\(item["name"]?.stringValue ?? "")")
        }
    }

    @Test func commonWordsGetTheirArabic() throws {
        let cases = Self.list(try Self.file("stack-repair.json")["words"])
        #expect(cases.count >= 10)
        for item in cases {
            let pair = Self.list(item)
            #expect(AIReplyRepair.arabic(pair[0].stringValue ?? "") == pair[1].stringValue, "\(pair[0])")
        }
    }

    @Test func theFirstAnswerIsAskedForWhatIsMissing() throws {
        let cases = Self.list(try Self.file("tracker-requests.json"))
        #expect(cases.count >= 7)
        for item in cases {
            let name = item["name"]?.stringValue ?? "", expected = Self.list(item["problems"]).compactMap(\.stringValue)
            var text = try String(contentsOf: Self.folder.appendingPathComponent("designs/\(item["design"]?.stringValue ?? "").json"), encoding: .utf8)
            let swap = Self.list(item["replace"]).compactMap(\.stringValue)
            if swap.count == 2 {
                #expect(text.contains(swap[0]), "\(name)")
                text = text.replacingOccurrences(of: swap[0], with: swap[1])
            }
            let spec = try AIWidgetParser.parseWidget(text, options: GenerationOptions(), id: "t", enforceLayout: false).spec
            let problems = TrackerRequest.problems(spec, instructions: item["words"]?.stringValue ?? "")
            #expect(problems.count == expected.count && zip(problems, expected).allSatisfy { $0.contains($1) }, "\(name): \(problems)")
        }
    }

    private struct Answer {
        let name: String, mode: GenerationMode, size: SizeChoice, language: String, taps: Int
        init(_ name: String, _ mode: GenerationMode, _ size: SizeChoice, _ language: String, taps: Int) {
            (self.name, self.mode, self.size, self.language, self.taps) = (name, mode, size, language, taps)
        }
    }

    /// First answers of `gemini-3.5-flash-lite` to the owner's words. The two made from the image were refused before; now they come in as
    /// they are, every button works, and what is left is counted.
    @Test func realFirstAnswersWork() throws {
        let answers = [
            Answer("image-ar-1", .recreate, .large, "ar", taps: 4), Answer("image-ar-2", .recreate, .large, "ar", taps: 4), Answer("image-ar-3", .recreate, .large, "ar", taps: 4),
            Answer("image-ar-4", .recreate, .large, "ar", taps: 4), Answer("words-ar-2", .describe, .large, "ar", taps: 5), Answer("image-ar-5", .recreate, .large, "ar", taps: 4),
            Answer("words-ar-3", .describe, .large, "ar", taps: 5), Answer("words-ar-4", .describe, .large, "ar", taps: 5), Answer("words-ar-5", .describe, .large, "ar", taps: 5),
            Answer("words-ar-6", .describe, .large, "ar", taps: 5), Answer("words-ar-7", .describe, .large, "ar", taps: 5), Answer("words-en-2", .describe, .medium, "en", taps: 2),
            Answer("words-en-3", .describe, .medium, "en", taps: 2), Answer("words-en-4", .describe, .medium, "en", taps: 2), Answer("image-ar-6", .recreate, .large, "ar", taps: 4),
            Answer("words-ar", .describe, .large, "ar", taps: 5), Answer("words-en", .describe, .medium, "en", taps: 2),
        ]
        for answer in answers {
            let name = answer.name, mode = answer.mode
            let reply = try String(contentsOf: Self.folder.appendingPathComponent("replies/\(name).json"), encoding: .utf8)
            let widget = try AIWidgetParser.parseWidget(reply, options: GenerationOptions(mode: mode, size: answer.size), id: "t", enforceLayout: false)
            let result = TrackerPress.pressed(widget.spec, language: answer.language, taps: answer.taps, history: true)
            #expect(result.problems.isEmpty, "\(name): \(result.problems)")
            #expect(!TrackerRequest.problems(widget.spec, instructions: Self.demo).contains { $0.contains("how many are left") || $0.contains("last days") }, "\(name)")
            if name == "words-ar-4" || name == "words-en-3" { #expect(!TrackerRequest.problems(widget.spec, instructions: Self.demo).contains { $0.contains("nothing drawn") }, "\(name)") }
            // No word bent by an arc without a size, none left in English in the Arabic widget.
            for layer in widget.spec.allLayers {
                guard case .text(let text) = layer.content else { continue }
                #expect(text.path == nil, "\(name)")
                let arabic = text.value.resolved(language: "ar").replacingOccurrences(of: #"\{\{[^}]*\}\}"#, with: "", options: .regularExpression)
                #expect(!arabic.contains { $0.isASCII && $0.isLetter }, "\(name): \(arabic)")
            }
            if mode == .describe { #expect(widget.spec.layers.allSatisfy { $0.mirror == true }, "\(name)") }
        }
    }

    /// A row copied from an Arabic image is the Arabic side of the widget; English gets it turned around.
    @Test func anArabicImageIsTurnedAround() throws {
        let reply = """
            {"specVersion": 2, "inventory": [], "wiring": [], "name": {"en": "Walk", "ar": "المشي"}, "family": "medium", "theme": "dark", "imageDirection": "rtl",
             "card": {"shape": "roundedRect"}, "palette": {"bg": "#10231A", "fg": "#F1F6FB", "accent": "#7DDC9A"}, "background": {"type": "solid", "color": "@bg"},
             "fields": [], "layers": [
              {"type": "ring", "progress": "{{battery.level}}", "color": "@accent", "trackColor": "@dim", "lineWidth": 5, "frame": {"x": 14, "y": 14, "w": 44, "h": 44}},
              {"type": "stack", "axis": "horizontal", "frame": {"x": 14, "y": 80, "w": 300, "h": 50}, "children": [
                {"type": "text", "value": "{{battery.level}}%", "font": {"family": "system", "size": 16}, "color": "@fg", "maxLines": 1},
                {"type": "spacer"},
                {"type": "stack", "axis": "vertical", "alignItems": "end", "children": [
                  {"type": "text", "value": {"en": "Battery", "ar": "البطارية"}, "font": {"family": "system", "size": 16}, "color": "@fg", "align": "trailing", "maxLines": 1}]}]}]}
            """
        let spec = try ExternalAI.importWidget(reply).spec
        #expect(spec.layers.allSatisfy { $0.mirror == true })
        #expect(spec.layers[0].frame.x == 364 - 14 - 44 && spec.layers[1].frame.x == 364 - 14 - 300)
        guard case .stack(let row) = spec.layers[1].content, case .stack(let column) = row.children[0].content, case .text(let text) = column.children[0].content else {
            Issue.record("the row didn't turn")
            return
        }
        #expect(row.children.map(\.content.typeName) == ["stack", "spacer", "text"])
        #expect((column.alignItems ?? .start) == .start && text.align == .leading)
        let plain = try ExternalAI.importWidget(reply.replacingOccurrences(of: "\"rtl\"", with: "null")).spec
        #expect(plain.layers[0].frame.x == 14)
    }

    /// The first real reply had turned its rows already: naming the side must not turn them back.
    @Test func aLayoutAlreadyTurnedStays() throws {
        let reply = try String(contentsOf: Self.folder.appendingPathComponent("replies/image-ar-1.json"), encoding: .utf8)
        let written = try ExternalAI.importWidget(reply).spec
        let named = try ExternalAI.importWidget(reply.replacingOccurrences(of: "{\"specVersion\": 2,", with: "{\"specVersion\": 2, \"imageDirection\": \"rtl\",")).spec
        #expect(named.layers.map(\.frame) == written.layers.map(\.frame))
        #expect(named.layers.allSatisfy { $0.mirror == true })
    }

    /// The model is shown its own reply, so it changes one thing instead of starting again.
    @Test func aRetryShowsThePreviousReply() {
        let request = AIRequest(system: "s", userText: "u", schema: .null, schemaName: "n", maxOutputTokens: 1)
        let again = request.withRetryNote("layers[0].progress: no", previous: "{\"layers\": []}")
        #expect(again.userText.contains("<previous_reply>{\"layers\": []}</previous_reply>") && again.userText.contains("layers[0].progress: no"))
        #expect(!request.withRetryNote("x", previous: "sorry, I can't").userText.contains("previous_reply"))
        #expect(!request.withRetryNote("x", previous: "{" + String(repeating: "y", count: 70_000)).userText.contains("previous_reply"))
    }
}
