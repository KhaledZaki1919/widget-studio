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
            icons.append(Set(shown.filter { $0.hasPrefix("battery.") }))
        }
        if icons.contains(where: { !$0.isEmpty }), Set(icons).count == 1 { problems.append("the battery icon never changes: \(icons[0])") }
        for item in AutoWire.walk(spec.layers) {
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

    /// AI-02, and what the app tells every model: one source for a battery card, and refresh only when asked for.
    @Test func thePromptTeachesIt() {
        for rule in ["A battery card has one source", "{{battery.charging}}", "widget.refresh", "{{data.lastUpdated}}", "never add a refresh button"] {
            #expect(WidgetPrompt.system.contains(rule), "\(rule)")
            #expect(ExternalAI.instructions(options: GenerationOptions(mode: .recreate, size: .auto, instructions: "")).contains(rule), "\(rule), use another AI")
        }
    }
}
