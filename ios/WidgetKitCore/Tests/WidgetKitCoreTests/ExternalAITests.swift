import Foundation
import Testing
@testable import WidgetKitCore

/// ADR-023: "Use another AI": self-contained instructions and the JSON import.
struct ExternalAITests {
    @Test func lockScreenExamplesRoundTripWithoutHomeControls() throws {
        for size in [SizeChoice.inline, .circular, .rectangular] {
            let sample = ExternalAI.example(for: size)
            let options = GenerationOptions(size: size, detectedCard: .circle)
            let prompt = ExternalAI.instructions(options: options)
            #expect(prompt.contains(sample))
            #expect(!prompt.contains(ExternalAI.example))
            let widget = try AIWidgetParser.parseWidget(sample, options: options, id: "accessory")
            #expect(widget.spec.family == size.family)
            #expect(widget.spec.card == nil)
            #expect(widget.spec.layers.count == 1)
        }
    }

    @Test func repairsOnlyUnambiguousAliases() throws {
        let sample = ExternalAI.example(for: .inline)
        let alias = sample.replacingOccurrences(of: "\"inline\"", with: "\"accessoryInline\"")
        #expect(try ExternalAI.importWidget(alias).spec.family == .inline)
        #expect(AIFrameRepair.symbol(" play_arrow ") == "play.fill")
        #expect(AIFrameRepair.symbol("wb_twilight") == "wb_twilight")
        let bad = sample.replacingOccurrences(of: "\"specVersion\":2", with: "\"specVersion\":true")
        #expect(throws: ExternalAI.ImportError.self) { try ExternalAI.importWidget(bad) }
    }

    @Test func frameSpellingsAndInvalidVersions() throws {
        let variant = ExternalAI.example.replacingOccurrences(of: "\"w\":146", with: "\"width\":\"146\"")
        #expect(variant != ExternalAI.example)
        let widget = try ExternalAI.importWidget(variant)
        #expect(widget.spec.layers.first?.frame.w == 146)
        let future = ExternalAI.example.replacingOccurrences(of: "\"specVersion\":2", with: "\"specVersion\":1e100")
        #expect(throws: ExternalAI.ImportError.self) { try ExternalAI.importWidget(future) }
    }

    /// ADR-042 repairs, from the replies of the 2026-12-22 eval; same cases as SpecParsingTest.kt.
    @Test func repliesAreRepaired() throws {
        let layers: JSONValue = [
            ["type": "text", "value": "{{weather.temp}}°", "case": "none", "path": ["arc": .null, "start": .null]],
            ["type": "text", "value": "{{time.words}}", "case": "lower", "live": ["kind": "time"]],
            ["type": "text", "value": "{{time.hh}}:{{time.mm}}", "live": ["kind": "time"], "path": ["arc": 40]],
            ["type": "dotGrid", "rows": 9, "cols": 10, "mask": "weather", "values": "1"],
            ["type": "stack", "axis": "vertical", "columns": 1, "children": [["type": "text", "value": "Mo", "frame": ["w": 20, "h": 12]]]],
            ["type": "stack", "axis": "grid", "columns": 3, "children": []],
        ]
        guard case .array(let fixed) = try AIFrameRepair.normalize(layers) else { Issue.record("not a list"); return }
        #expect(fixed[0] == ["type": "text", "value": "{{weather.temp}}°"])
        #expect(fixed[1] == ["type": "text", "value": "{{time.words}}", "case": "lower"])
        #expect(fixed[2] == ["type": "text", "value": "{{time.hh}}:{{time.mm}}", "live": ["kind": "time"], "path": ["arc": 40]])
        #expect(fixed[3] == ["type": "dotGrid", "rows": 9, "cols": 10, "mask": "weather", "values": .string(String(repeating: "1", count: 90))])
        #expect(fixed[4] == ["type": "stack", "axis": "vertical", "children": [["type": "text", "value": "Mo", "width": 20, "height": 12]]])
        #expect(fixed[5] == ["type": "stack", "axis": "grid", "columns": 3, "children": []])
        #expect(AIFrameRepair.dayNames("{{week.d1.EE}} {{week.d7.EEE}}") == "{{week.d1.EEE}} {{week.d7.EEE}}")
        var reply: [String: JSONValue] = ["palette": ["bg": "#101010"], "background": .null]
        AIFrameRepair.background(&reply)
        #expect(reply["background"] == ["type": "solid", "color": "@bg"])
    }

    @Test func instructionsAreSelfContained() {
        let text = ExternalAI.instructions(options: GenerationOptions())
        #expect(text.contains("You design home-screen widgets for the app Widget Studio"))
        #expect(text.contains("one downloadable .json file"))
        // ADR-029: a readable reference of the schema, not the JSON Schema itself.
        #expect(text.contains(ExternalAI.schemaReference) && text.contains("Layer, one of") && !text.contains("\"additionalProperties\""))
        #expect(text.contains("\"specVersion\":2,\"inventory\""))               // the example
        #expect(text.contains("\"card.aspect\""))
        var all = GenerationOptions()
        all.allWidgets = true
        let multi = ExternalAI.instructions(options: all)
        #expect(multi.contains("one downloadable .zip archive"))
        #expect(!multi.contains("\"widgets\": [ … ]"))
        #expect(!multi.contains("inside \"widgets\""))
        #expect(!text.contains("0×0"))
        #expect(ExternalAI.instructions(options: GenerationOptions(size: .medium)).contains("\"family\" must be \"medium\""))
        // Photo mode can't travel to a web chat: the task is always to recreate.
        #expect(!ExternalAI.instructions(options: GenerationOptions(mode: .photo)).contains("user_image\" for the photo"))
    }

    @Test func importsAReplyWithFencesAndProse() throws {
        let reply = "Sure! Here is your widget:\n\n```json\n\(ExternalAI.example)\n```\nEnjoy."
        let widget = try ExternalAI.importWidget(reply)
        #expect(widget.spec.id.hasPrefix("ai."))
        #expect(widget.spec.family == .small)
        #expect(widget.model == "external")
        #expect(try ExternalAI.importWidget(ExternalAI.example, size: .medium).spec.family == .medium)
    }

    @Test func clearErrors() throws {
        #expect(throws: ExternalAI.ImportError.empty) { try ExternalAI.importWidget("  \n ") }
        #expect(throws: ExternalAI.ImportError.noJSON) { try ExternalAI.importWidget("I can't see the image.") }
        #expect(throws: ExternalAI.ImportError.tooLarge) {
            try ExternalAI.importWidget("{" + String(repeating: " ", count: ExternalAI.maxImportBytes) + "}")
        }
        let noPalette = ExternalAI.example.replacingOccurrences(of: "\"palette\":{\"bg\":\"#101418\",\"fg\":\"#F5F5F5\",\"accent\":\"#FF5A36\"},", with: "")
        do {
            _ = try ExternalAI.importWidget(noPalette)
            Issue.record("imported a reply without a palette")
        } catch ExternalAI.ImportError.invalid(let problems) {
            #expect(problems.contains("palette"))
            #expect(ExternalAI.fixRequest(for: .invalid(problems)).contains("- palette"))
        }
        // Code is never accepted: a script is not a widget.
        #expect(throws: ExternalAI.ImportError.self) { try ExternalAI.importWidget("function widget() { return 1 }") }
    }

    @Test func importedLayoutsAreRepaired() throws {
        // Two stacks of text on top of each other: imported, then fixed like the app's own results.
        let overlapping = ExternalAI.example.replacingOccurrences(
            of: "\"layers\":[", with: "\"layers\":[{\"type\":\"stack\",\"axis\":\"vertical\",\"frame\":{\"x\":12,\"y\":50,\"w\":146,\"h\":60},"
                + "\"children\":[{\"type\":\"text\",\"value\":{\"en\":\"Hi\",\"ar\":\"أهلا\"},\"font\":{\"family\":\"system\",\"size\":14},"
                + "\"color\":\"@fg\"}]},")
        let widget = try ExternalAI.importWidget(overlapping)
        #expect(SpecLayout.textOverlaps(in: widget.spec.layers).isEmpty)
        #expect(widget.layout != .clean)
    }
}

/// Eval 2026-11-02: invented shape kinds are mapped instead of failing the widget.
struct ShapeKindAliasTests {
    /// ADR-029: `line` is a shape kind of its own now; unknown kinds still fail.
    @Test func lineStaysALine() throws {
        let reply = ExternalAI.example.replacingOccurrences(
            of: "\"layers\":[", with: "\"layers\":[{\"type\":\"shape\",\"kind\":\"line\",\"fill\":\"@fg\",\"frame\":{\"x\":84,\"y\":10,\"w\":2,\"h\":150}},")
        let widget = try ExternalAI.importWidget(reply)
        guard case .shape(let shape) = widget.spec.layers[0].content else {
            Issue.record("the divider is gone")
            return
        }
        #expect(shape.kind == .line)
        #expect(throws: ExternalAI.ImportError.self) {
            try ExternalAI.importWidget(reply.replacingOccurrences(of: "\"kind\":\"line\"", with: "\"kind\":\"hexagon\""))
        }
    }

    @Test func defaultInsideTheLabelMovesOut() throws {
        let reply = ExternalAI.example.replacingOccurrences(
            of: "\"fields\":[]", with: "\"fields\":[{\"key\":\"greeting\",\"type\":\"text\",\"label\":{\"en\":\"Greeting\","
                + "\"default\":{\"en\":\"hello\",\"ar\":\"أهلا\"},\"ar\":\"التحية\"}}]")
        let field = try #require(try ExternalAI.importWidget(reply).spec.fields.first)
        #expect(field.default?.resolved(language: "en") == "hello")
        #expect(field.label.resolved(language: "ar") == "التحية")
    }
}
