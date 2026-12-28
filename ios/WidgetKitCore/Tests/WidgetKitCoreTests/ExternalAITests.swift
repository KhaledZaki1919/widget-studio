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
        // ADR-043: every size in one file, working buttons, a self-test, one ZIP.
        #expect(text.contains(ExternalAI.fileContract) && text.contains("one downloadable .zip file") && text.contains("Never claim a test you did not run"))
        #expect(SpecFamily.allCases.allSatisfy { ExternalAI.fileContract.contains("`\($0.rawValue)` \(Int($0.canvas.width)) × \(Int($0.canvas.height))") })
        #expect(!ExternalAI.instructions(options: GenerationOptions(size: .circular)).contains("No buttons."))
        // ADR-029: a readable reference of the schema, not the JSON Schema itself.
        #expect(text.contains(ExternalAI.schemaReference) && text.contains("Layer, one of") && !text.contains("\"additionalProperties\""))
        #expect(text.contains("\"specVersion\":2,\"inventory\""))               // the example
        #expect(text.contains("\"card.aspect\""))
        var all = GenerationOptions()
        all.allWidgets = true
        let multi = ExternalAI.instructions(options: all)
        #expect(multi.contains("each in its own independent file"))
        #expect(!multi.contains("\"widgets\": [ … ]"))
        #expect(!multi.contains("inside \"widgets\""))
        #expect(!text.contains("0×0"))
        #expect(ExternalAI.instructions(options: GenerationOptions(size: .medium)).contains("\"family\" must be \"medium\""))
        // ADR-047: the scope says one thing, and nothing contradicts it.
        #expect(multi.contains("Recreate every widget in the image") && multi.contains("the widgets they want") && !multi.contains("Recreate one widget only"))
        #expect(text.contains("Recreate one widget only") && !text.contains("Recreate every widget in the image"))
        for assembled in [text, multi] {
            #expect(!assembled.contains("36 × 36") && !assembled.contains("listed before the smaller buttons"))
            #expect(!assembled.contains("biggest or most central one, unless"))
            #expect(assembled.contains("Widget-Studio-Collection.zip") && assembled.contains("001-digital-clock.json"))
        }
        // ADR-052: the chat asks before it builds; the app's own prompt can't, so it never says so.
        for assembled in [text, multi] {
            #expect(assembled.contains("Before you make anything, ask the user") && assembled.contains("# First message: ask, don't build"))
        }
        #expect(!WidgetPrompt.system.contains("ask, don't build"))
        #expect(!WidgetPrompt.system.contains(".zip"))
        // Photo mode can't travel to a web chat: the task is always to recreate.
        #expect(!ExternalAI.instructions(options: GenerationOptions(mode: .photo)).contains("user_image\" for the photo"))
    }

    /// ADR-043: the reply's layouts for the other sizes; same cases as SpecParsingTest.kt.
    static let allSizes = String(ExternalAI.example.dropLast()) + "," + ExternalAI.sizesExample + "}"

    @Test func oneFileHoldsEverySize() throws {
        let widget = try ExternalAI.importWidget(Self.allSizes)
        #expect(widget.spec.family == .small && widget.spec.layoutFamilies == [.small, .medium])
        #expect(widget.spec.layers == (try ExternalAI.importWidget(ExternalAI.example)).spec.layers)
        #expect(widget.parked.keys.sorted() == ["rectangular"])
        let design = widget.design(language: "en")
        #expect(DesignEditing.validate(design).isEmpty)
        // The editor's Lock Screen switch uses the reply's layout, with its tap.
        let lock = design.moved(to: .rectangular)
        #expect(lock.spec.family == .rectangular && lock.spec.layers == widget.parked["rectangular"]?.layers)
        #expect(WidgetTap.action(in: lock.spec) == "clock.open")
        #expect(lock.moved(to: nil).spec == design.spec)
    }

    @Test func aSizePickedInTheAppIsTheMainLayout() throws {
        let medium = try ExternalAI.importWidget(Self.allSizes, size: .medium).spec
        #expect(medium.family == .medium && medium.layoutFamilies == [.small, .medium])
        let lock = try ExternalAI.importWidget(Self.allSizes, size: .rectangular)
        #expect(lock.spec.family == .rectangular)
        #expect(lock.parked["home"]?.layoutFamilies == [.small, .medium])
        #expect(DesignEditing.validate(lock.design(language: "ar").moved(to: nil)).isEmpty)
    }

    @Test func aBrokenSizeIsNamed() throws {
        let broken = Self.allSizes.replacingOccurrences(of: "\"sizes\":{\"medium\"", with: "\"sizes\":{\"huge\":{\"layers\":[]},\"medium\"")
            .replacingOccurrences(of: "\"w\":172,\"h\":76}}]}}", with: "\"w\":172,\"h\":76}},{\"type\":\"button\",\"action\":\"fly.away\",\"arg\":null,"
                + "\"frame\":{\"x\":0,\"y\":0,\"w\":50,\"h\":50}}]}}")
        do {
            _ = try ExternalAI.importWidget(broken)
            Issue.record("imported a broken size")
        } catch ExternalAI.ImportError.invalid(let problems) {
            #expect(problems.contains("sizes.huge: unknown size") && problems.contains("sizes.rectangular: "), "\(problems)")
        }
    }

    /// ADR-047: another size than the one asked for sends the retry; the last round keeps the reply's size.
    @Test func aReplyInAnotherSizeIsNeverRelabeled() throws {
        let options = GenerationOptions(size: .medium)
        do {
            _ = try AIWidgetParser.parseWidget(ExternalAI.example, options: options, id: "x", enforceLayout: true)
            Issue.record("a small layout passed as medium")
        } catch let error as AIValidationError {
            #expect(error.description.contains("family: must be \"medium\""))
        }
        #expect(try AIWidgetParser.parseWidget(ExternalAI.example, options: options, id: "x", enforceLayout: false).spec.family == .small)
        // Without a family the requested one is used; an unknown one is reported.
        let unnamed = ExternalAI.example.replacingOccurrences(of: "\"family\":\"small\",", with: "")
        #expect(try ExternalAI.importWidget(unnamed, size: .medium).spec.family == .medium)
        let unknown = ExternalAI.example.replacingOccurrences(of: "\"family\":\"small\"", with: "\"family\":\"giant\"")
        #expect(throws: ExternalAI.ImportError.self) { try ExternalAI.importWidget(unknown, size: .medium) }
    }

    /// The Lock Screen layouts survive saving, switching, sharing and importing again.
    @Test func parkedLayoutsSurviveARoundTrip() throws {
        let design = try ExternalAI.importWidget(Self.allSizes).design(language: "en")
        let saved = try JSONDecoder().decode(SavedDesign.self, from: JSONEncoder().encode(design))
        let shared = try DesignSharing.decode(DesignSharing.encode(saved, image: nil)).0
        #expect(shared.parked == design.parked && shared.spec == design.spec)
        let lock = shared.moved(to: .rectangular)
        #expect(lock.spec.layers == design.parked?["rectangular"]?.layers)
        let back = try DesignSharing.decode(DesignSharing.encode(lock, image: nil)).0.moved(to: nil)
        #expect(back.spec.layoutFamilies == design.spec.layoutFamilies)
    }

    @Test func importsAReplyWithFencesAndProse() throws {
        let reply = "Sure! Here is your widget:\n\n```json\n\(ExternalAI.example)\n```\nEnjoy."
        let widget = try ExternalAI.importWidget(reply)
        #expect(widget.spec.id.hasPrefix("ai."))
        #expect(widget.spec.family == .small)
        #expect(widget.model == "external")
        // The frames were made for a small canvas: picking medium never renames them (ADR-047).
        #expect(try ExternalAI.importWidget(ExternalAI.example, size: .medium).spec.family == .small)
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
