import CoreGraphics
import Foundation
import Testing
@testable import WidgetKitCore

/// One widget with live data and buttons, used the way a person uses it (ADR-068): a finger comes down on a point, the button
/// under it runs on the stored record, and the next picture shows the change beside the battery of that moment.
/// `Fixtures/Refresh/deck.json` is shared with Android's `DeckTest`; the step names carry the numbers of the acceptance list.
struct DeckTests {
    struct File: Decodable {
        struct Battery: Decodable {
            var percent: Double
            var state: BatteryReading.State?
            var ageMinutes: Double
        }

        struct Step: Decodable {
            var id: String
            var after: Double?
            var size: SpecFamily?
            var language: String?
            /// nil: no change; a null in the file: no reading.
            var battery: Battery??
            var press: String?
            var times: Int?
            var finger: [Double]?
            var hits: String?
            var absent: String?
            var texts: [String]?
            var hidden: [String]?
            var shows: [String: String]?

            enum CodingKeys: String, CodingKey { case id, after, size, language, battery, press, times, finger, hits, absent, texts, hidden, shows }

            init(from decoder: Decoder) throws {
                let box = try decoder.container(keyedBy: CodingKeys.self)
                id = try box.decode(String.self, forKey: .id)
                after = try box.decodeIfPresent(Double.self, forKey: .after)
                size = try box.decodeIfPresent(SpecFamily.self, forKey: .size)
                language = try box.decodeIfPresent(String.self, forKey: .language)
                battery = box.contains(.battery) ? .some(try box.decodeIfPresent(Battery.self, forKey: .battery)) : nil
                press = try box.decodeIfPresent(String.self, forKey: .press)
                times = try box.decodeIfPresent(Int.self, forKey: .times)
                finger = try box.decodeIfPresent([Double].self, forKey: .finger)
                hits = try box.decodeIfPresent(String.self, forKey: .hits)
                absent = try box.decodeIfPresent(String.self, forKey: .absent)
                texts = try box.decodeIfPresent([String].self, forKey: .texts)
                hidden = try box.decodeIfPresent([String].self, forKey: .hidden)
                shows = try box.decodeIfPresent([String: String].self, forKey: .shows)
            }
        }

        var start: Double
        var zone: String
        var design: WidgetSpec
        var steps: [Step]
    }

    static func file() throws -> File {
        let url = try #require(Bundle.module.url(forResource: "deck", withExtension: "json", subdirectory: "Fixtures/Refresh"))
        return try JSONDecoder().decode(File.self, from: Data(contentsOf: url))
    }

    /// The button a finger at a point of the canvas reaches: the topmost visible area, as `SpecView` lays them out.
    static func button(at point: (x: Double, y: Double), in spec: WidgetSpec, _ context: RenderContext) -> ButtonLayer? {
        let resolver = BindingResolver(spec: spec, context: context)
        let areas = TapAreas.areas(in: spec, resolver: resolver, arabic: context.isArabic, least: CGSize(width: TapAreas.least, height: TapAreas.least))
        for index in spec.layers.indices.reversed() {
            let layer = spec.layers[index]
            // What takes no taps lets the finger through.
            guard layer.content.takesTaps, let area = areas[index], case .button(let button) = layer.content else { continue }
            if point.x >= area.x, point.x < area.x + area.w, point.y >= area.y, point.y < area.y + area.h { return button }
        }
        return nil
    }

    static func middle(of label: String, in spec: WidgetSpec, _ context: RenderContext) -> (x: Double, y: Double)? {
        let resolver = BindingResolver(spec: spec, context: context)
        for layer in spec.layers {
            guard case .button(let button) = layer.content, button.label?.resolved(language: context.language) == label, layer.when.map(resolver.isSatisfied) ?? true else { continue }
            let frame = context.isArabic && layer.mirror == true ? layer.frame.mirrored(canvasWidth: spec.canvas.width) : layer.frame
            return (frame.x + frame.w / 2, frame.y + frame.h / 2)
        }
        return nil
    }

    @Test func aFingerOnTheButtonsAndTheBatteryBesideThem() throws {
        let file = try Self.file()
        if case .failure(let error) = SpecValidator().validate(file.design) { Issue.record("\(error.issues)") }
        let zone = try #require(TimeZone(identifier: file.zone)), store = StateStore(StateStoreTests.cache())
        var date = Date(timeIntervalSince1970: file.start), battery: BatteryReading?, language = "en", age = 0.0
        for step in file.steps {
            date.addTimeInterval(step.after ?? 0)
            if let changed = step.battery {
                battery = changed.flatMap { BatteryReading(level: $0.percent / 100, state: $0.state, measured: date.addingTimeInterval(-$0.ageMinutes * 60)) }
                age = changed?.ageMinutes ?? 0
            }
            // Between two steps the battery is read again, unless the step is about an old reading.
            if age == 0, let current = battery { battery = BatteryReading(level: current.level, state: current.state, measured: date) }
            language = step.language ?? "en"
            let spec = file.design.layout(for: step.size ?? .small)
            func context() -> RenderContext {
                var inputs = LiveInputs()
                inputs.device.battery = battery
                inputs.measured.dates["device"] = battery?.levelMeasured
                var data = LiveData.snapshot(inputs, now: date, language: language)
                data.states = store.load(["deck"])
                var context = RenderContext(date: date, language: language, timeZone: zone, data: data)
                context.stateScope = "deck"
                return context
            }
            if let label = step.absent { #expect(Self.middle(of: label, in: spec, context()) == nil, "\(step.id): \(label) should be hidden") }
            if let finger = step.finger {
                #expect(Self.button(at: (finger[0], finger[1]), in: spec, context())?.label?.resolved(language: language) == step.hits, "\(step.id)")
            }
            if let label = step.press {
                for _ in 0..<(step.times ?? 1) {
                    let now = context()
                    let point = try #require(Self.middle(of: label, in: spec, now), "\(step.id): no button \(label)")
                    let button = try #require(Self.button(at: point, in: spec, now), "\(step.id): nothing under the finger")
                    #expect(button.label?.resolved(language: language) == label, "\(step.id): another button is on top")
                    // The payload a real tap carries, back through the intent's own path.
                    let payload = try #require(BindingResolver(spec: spec, context: now).argument(of: button))
                    try store.run(try #require(StateTap(payload: payload)), at: date, zone: zone)
                }
            }
            let resolver = BindingResolver(spec: spec, context: context())
            let visible = WidgetScenarioTests.shown(spec, context()).compactMap { $0 }.flatMap { $0 }
            for text in step.texts ?? [] { #expect(visible.contains(text), "\(step.id): \(text) is missing from \(visible)") }
            for text in step.hidden ?? [] { #expect(!visible.contains(text), "\(step.id): \(text) still shows") }
            for (text, expected) in step.shows ?? [:] { #expect(resolver.render(text) == expected, "\(step.id): \(text)") }
        }
    }

    /// The proof that the walk above would notice: the same widget with a frozen percentage, a bolt that is always there, a
    /// button under another one and a button that isn't drawn must each fail one of its checks.
    @Test func brokenWidgetsAreNoticed() throws {
        let file = try Self.file()
        var data = LiveData.snapshot(LiveInputs(), now: .now, language: "en")
        data.states = WidgetStates()
        let context = RenderContext(date: Date(timeIntervalSince1970: file.start), language: "en", data: data)
        func visible(_ spec: WidgetSpec) -> [String] { WidgetScenarioTests.shown(spec, context).compactMap { $0 }.flatMap { $0 } }

        var frozen = file.design
        frozen.layers[0].content = .text(TextLayer(value: .localized(en: "87%", ar: "87%"), font: FontSpec(family: "system", size: 14), color: "@fg"))
        #expect(visible(frozen).contains("87%") && !visible(file.design).contains("87%"))
        #expect(DesignRules.check(frozen).findings.contains { $0.rule == .live })

        var bolt = file.design
        bolt.layers[2].when = nil
        #expect(visible(bolt).contains("bolt.fill") && !visible(file.design).contains("bolt.fill"))
        #expect(DesignRules.check(bolt).findings.contains { $0.rule == .alive && $0.element == "bolt.fill" })
        #expect(DesignRules.check(file.design).findings.filter { $0.rule == .alive || $0.rule == .live }.isEmpty)

        var covered = file.design
        let plus = try #require(Self.middle(of: "Add a cup", in: file.design, context))
        let action = try #require(ButtonLayer.Action(rawValue: "open.app"))
        covered.layers.append(Layer(frame: Frame(x: plus.x - 30, y: plus.y - 30, w: 60, h: 60), content: .button(ButtonLayer(action: action))))
        #expect(Self.button(at: plus, in: covered, context)?.action.rawValue == "open.app")
        #expect(Self.button(at: plus, in: file.design, context)?.arg == "cups += 1")

        var missing = file.design
        missing.layers.removeAll { if case .button(let button) = $0.content { button.arg == "cups += 1" } else { false } }
        #expect(Self.button(at: plus, in: missing, context) == nil)
    }
}
