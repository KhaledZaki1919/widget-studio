import Foundation
import Testing
@testable import WidgetKitCore

/// Live data in widgets an AI made (ADR-068): what arrives is drawn with several batteries, and has to follow each of them.
/// `Fixtures/Refresh/live-widgets.zip` holds a careless answer (every value copied from the picture), a good one and a counter
/// beside live data; Android's `LiveWidgetsTest` reads the same file.
struct LiveWidgetsTests {
    /// Draws a layout with three batteries and says what doesn't follow them. Also the check of the manual AI eval.
    static func problems(_ spec: WidgetSpec, language: String) -> [String] {
        let now = Date(timeIntervalSince1970: 1_798_711_200)
        var problems: [String] = []
        var icons: [Set<String>] = []
        for (percent, state) in [(7.0, BatteryReading.State.charging), (43, .unplugged), (100, .full)] {
            var inputs = LiveInputs()
            inputs.device.battery = BatteryReading(level: percent / 100, state: state, measured: now)
            inputs.measured.dates["device"] = now
            let context = RenderContext(date: now, language: language, data: LiveData.snapshot(inputs, now: now, language: language))
            let shown = WidgetScenarioTests.shown(spec, context).compactMap { $0 }.flatMap { $0 }
            // The number itself: the 7 in "76%" is not 7%.
            if !shown.contains(where: { $0.split(whereSeparator: { !$0.isNumber && $0 != "." }).contains { $0 == "\(Int(percent))" } }) { problems.append("\(Int(percent))% isn't shown: \(shown)") }
            let signs = shown.filter { ["bolt.fill", "bolt", "bolt.circle.fill", "Charging", "Charging now", "يشحن", "بيشحن", "جاري الشحن", "جارٍ الشحن", "قيد الشحن"].contains($0) }
            if state != .charging, !signs.isEmpty { problems.append("says charging while \(state.rawValue): \(signs)") }
            // A yes or no written as a text.
            for flag in shown where flag == "1" || flag == "0" || flag == state.rawValue { problems.append("shows \"\(flag)\" to a person") }
            icons.append(Set(shown.filter { $0.hasPrefix("battery.") }))
        }
        if icons.contains(where: { !$0.isEmpty }), Set(icons).count == 1 { problems.append("the battery icon never changes: \(icons[0])") }
        for item in AutoWire.walk(spec.layers) {
            if case .text(let text) = item.layer.content,
               let symbol = Bindings.names(in: text.value.resolved(language: "en")).first(where: { Capabilities.binding($0)?.type == "symbol" }) {
                problems.append("a text with the name of an icon: \(symbol)")
            }
            if case .ring(let ring) = item.layer.content, Bindings.soleBinding(ring.progress) == nil { problems.append("a ring at \(ring.progress)") }
            if case .progressBar(let bar) = item.layer.content, Bindings.soleBinding(bar.progress) == nil { problems.append("a bar at \(bar.progress)") }
        }
        return problems
    }

    static func refreshButtons(_ spec: WidgetSpec) -> [Layer] {
        spec.layers.filter { if case .button(let button) = $0.content { button.action.rawValue == "widget.refresh" } else { false } }
    }

    static func imported() throws -> [SavedDesign] {
        let url = try #require(Bundle.module.url(forResource: "live-widgets", withExtension: "zip", subdirectory: "Fixtures/Refresh"))
        let batch = try BulkImport.contents(data: Data(contentsOf: url), name: "live-widgets.zip")
        let result = BulkImport.run(batch.sources, existing: [], language: "en")
        #expect(result.failed.isEmpty, "\(result.failed)")
        return result.added.map(\.design)
    }

    /// AI-01, AI-03, AI-04, AI-07, AI-08: three widgets in one file; after the import each one follows the battery, in every size.
    @Test func everyImportedWidgetIsLive() throws {
        let designs = try Self.imported()
        try #require(designs.count == 3)
        for design in designs {
            for family in design.spec.layoutFamilies {
                let layout = design.spec.layout(for: family)
                for language in ["en", "ar"] { #expect(Self.problems(layout, language: language) == [], "\(design.name) \(family) \(language)") }
                #expect(DesignRules.check(layout).findings.filter { $0.rule != .interactive }.isEmpty, "\(design.name) \(family)")
            }
        }
        #expect(designs[0].spec.layoutFamilies.count == 3)
    }

    /// The careless answer as it came is refused by the same check: it isn't the check that is blind.
    @Test func theCarelessAnswerIsNotLive() throws {
        let url = try #require(Bundle.module.url(forResource: "live-widgets", withExtension: "zip", subdirectory: "Fixtures/Refresh"))
        let text = try #require(BulkImport.contents(data: Data(contentsOf: url), name: "live-widgets.zip").sources.first { $0.name.contains("001") }?.text)
        let raw = try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
        let layers = try JSONDecoder().decode([Layer].self, from: JSONEncoder().encode(try #require(raw["layers"])))
        let problems = Self.problems(try RefreshPiecesTests.spec(.small, layers), language: "en")
        #expect(problems.contains { $0.hasPrefix("7% isn't shown") } && problems.contains { $0.hasPrefix("says charging while unplugged") })
        #expect(problems.contains { $0.contains("a ring at 0.76") })
    }

    /// AI-05: a drawn circular arrow becomes a button that asks for this widget's own sources; a widget without one gets none.
    @Test func aDrawnRefreshSignWorks() throws {
        let designs = try Self.imported()
        for design in designs.prefix(2) {
            for family in design.spec.layoutFamilies {
                let layout = design.spec.layout(for: family)
                let buttons = Self.refreshButtons(layout)
                #expect(buttons.count == 1, "\(design.name) \(family)")
                guard case .button(let button)? = buttons.first?.content else { continue }
                let resolver = BindingResolver(spec: layout, context: RenderContext(date: .now, language: "en", data: DataSnapshot()))
                let request = try #require(resolver.argument(of: button).flatMap(RefreshRequest.init(payload:)))
                #expect(request.groups.contains(.device) && !request.groups.contains(.weather))
            }
        }
        #expect(Self.refreshButtons(designs[2].spec).isEmpty, "never added by itself")
    }

    /// AI-06: a file and a QR code carry the live parts, the button and the chosen mode.
    @Test func sharingKeepsWhatIsLive() throws {
        for var design in try Self.imported() {
            design.refresh = .saver
            let (copy, _) = try DesignSharing.decode(DesignSharing.encode(design, image: nil))
            #expect(copy.spec == design.spec && copy.refresh == .saver, "\(design.name)")
            let (scanned, _) = try DesignSharing.decodeQR(DesignSharing.qrText(design))
            for family in scanned.spec.layoutFamilies { #expect(Self.problems(scanned.spec.layout(for: family), language: "ar") == [], "\(design.name) \(family)") }
        }
    }

    /// AI-02, AI-05: what a real model answered to "a big level with a ring around it, a sign only while charging, when it was updated,
    /// and a refresh button" in Arabic (run 53013921184). Its charging sign was the value itself: "1".
    @Test func aRealAnswerToArabicWords() throws {
        let url = try #require(Bundle.module.url(forResource: "live-charging-ar-2", withExtension: "json", subdirectory: "Fixtures/Refresh/replies"))
        let widget = try AIWidgetParser.parseWidget(String(contentsOf: url, encoding: .utf8), options: GenerationOptions(mode: .describe, size: .small), id: "t")
        for language in ["en", "ar"] { #expect(Self.problems(widget.spec, language: language) == [], "\(language)") }
        #expect(Self.refreshButtons(widget.spec).count == 1)
        #expect(DataRequirements.names(in: widget.spec).contains("data.lastUpdated"))
    }

    /// The same run: a list that names four things and one empty panel. It passed every check and came out as an empty widget.
    @Test func anAnswerThatDrawsNothingIsAskedForAgain() throws {
        let url = try #require(Bundle.module.url(forResource: "live-battery-en-1", withExtension: "json", subdirectory: "Fixtures/Refresh/replies"))
        let reply = try String(contentsOf: url, encoding: .utf8)
        for enforceLayout in [true, false] {
            do {
                _ = try AIWidgetParser.parseWidget(reply, options: GenerationOptions(mode: .describe, size: .medium), id: "t", enforceLayout: enforceLayout)
                Issue.record("an empty widget was accepted")
            } catch let error as AIValidationError {
                #expect("\(error)".contains("nothing the wiring list names is drawn"), "\(error)")
            }
        }
    }

    /// The second run (53016194602): a good battery widget four times, each with one bracket too many.
    @Test func aBracketTooManyIsNoReasonToRefuse() throws {
        for name in ["live-battery-en-run2-1", "live-battery-en-run2-3"] {
            let url = try #require(Bundle.module.url(forResource: name, withExtension: "txt", subdirectory: "Fixtures/Refresh/replies"))
            let reply = try String(contentsOf: url, encoding: .utf8)
            let widget = try AIWidgetParser.parseWidget(reply, options: GenerationOptions(mode: .describe, size: .medium), id: "t", enforceLayout: false)
            for language in ["en", "ar"] { #expect(Self.problems(widget.spec, language: language) == [], "\(name) \(language)") }
            #expect(Self.refreshButtons(widget.spec).isEmpty)
        }
        #expect(AIReplyRepair.withoutStrayBrackets(#"{"a": ["}", 1]}]"#) == #"{"a": ["}", 1]}"#)
        #expect(AIReplyRepair.withoutStrayBrackets(#"{"a": [1}]}"#) == #"{"a": [1]}"#)
        for refused in [#"{"a": [1, 2"#, #"{"a": 1}{"b": 2}"#, "]", #"{"a": [1}}}]}"#] { #expect(AIReplyRepair.withoutStrayBrackets(refused) == nil, "\(refused)") }
    }

    /// AI-01: real answers to pictures of battery widgets (run 53020020408). The model had them right; the app's own post-pass
    /// turned the label "Battery" into the icon's name and a second percentage, and the phone's battery into the volume.
    @Test func realAnswersToPicturesStayRight() throws {
        func widget(_ name: String) throws -> WidgetSpec {
            let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures/Refresh/replies"))
            return try AIWidgetParser.parseWidget(String(contentsOf: url, encoding: .utf8), options: GenerationOptions(mode: .recreate, size: .medium), id: "t",
                                                  enforceLayout: false).spec
        }
        func texts(_ spec: WidgetSpec, _ language: String) -> [String] {
            spec.allLayers.compactMap { if case .text(let text) = $0.content { text.value.resolved(language: language) } else { nil } }
        }
        for name in ["image-mood", "image-status"] {
            let spec = try widget(name)
            for language in ["en", "ar"] { #expect(Self.problems(spec, language: language) == [], "\(name) \(language)") }
            #expect(texts(spec, "en").contains("Battery") && texts(spec, "ar").contains("البطارية"), "\(name): \(texts(spec, "en"))")
            #expect(texts(spec, "en").filter { $0.contains("battery.level") }.count == 1, "\(name)")
        }
        let devices = try widget("image-batteries"), names = DataRequirements.names(in: devices)
        #expect(names.contains("battery.level") && names.contains("earbuds.level") && !names.contains("volume.level"))
        #expect(!devices.layers.contains { if case .button = $0.content { true } else { false } }, "a phone's sign on its battery isn't a call")
        // No app can read a watch's battery: the copied 40% stays, and the summary says so.
        #expect(DesignRules.check(devices).findings.contains { $0.rule == .live })
    }

    /// AI-02, and what the app tells every model: one source for a battery card, and refresh only when asked for.
    @Test func thePromptTeachesIt() {
        for rule in ["A battery card has one source", "{{battery.charging}}", "widget.refresh", "{{data.lastUpdated}}", "never add a refresh button"] {
            #expect(WidgetPrompt.system.contains(rule), "\(rule)")
            #expect(ExternalAI.instructions(options: GenerationOptions(mode: .recreate, size: .auto, instructions: "")).contains(rule), "\(rule), use another AI")
        }
    }
}
