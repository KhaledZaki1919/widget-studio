import Foundation
import Testing
@testable import WidgetKitCore

/// The version 1 format (ADR-060). `reference.json` is the owner's example, unchanged; `reference-cases.json` holds edits of it
/// that both platforms run (`ReferenceFormatTest.kt`), and `converted.json` what both must produce.
struct ReferenceFormatTests {
    struct Case: Decodable {
        var name: String
        /// [path, value]
        var set: [[JSONValue]]
        var ok: Bool?
        /// The path the refusal must name.
        var error: String?
    }

    static let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/WidgetState")

    static func json(_ file: String) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: folder.appendingPathComponent(file)))
    }

    static func edited(_ value: JSONValue, _ path: ArraySlice<JSONValue>, _ new: JSONValue) -> JSONValue {
        guard let step = path.first else { return new }
        switch (value, step) {
        case (.object(var fields), .string(let key)):
            fields[key] = edited(fields[key] ?? .null, path.dropFirst(), new)
            return .object(fields)
        case (.array(var items), .int(let index)) where items.indices.contains(index):
            items[index] = edited(items[index], path.dropFirst(), new)
            return .array(items)
        default: return value
        }
    }

    static func source(_ item: Case) throws -> JSONValue {
        try item.set.reduce(json("reference.json")) { value, edit in
            guard case .array(let path) = edit[0] else { return value }
            return edited(value, path[...], edit[1])
        }
    }

    @Test func theExampleBecomesTheSameWidgetOnBothPlatforms() throws {
        guard case .object(let root) = try Self.json("reference.json") else { return }
        let converted = JSONValue.object(try ReferenceFormat.convert(root))
        if let out = ProcessInfo.processInfo.environment["RENDER_OUT"] {
            try FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
            try converted.jsonData().write(to: URL(fileURLWithPath: out).appendingPathComponent("converted.json"))
        }
        #expect(try converted == Self.json("converted.json"))
    }

    @Test func editsImportOrNameTheirProblem() throws {
        let cases = try JSONDecoder().decode([Case].self, from: Data(contentsOf: Self.folder.appendingPathComponent("reference-cases.json")))
        for item in cases {
            let text = try Self.source(item).jsonString()
            do {
                let widget = try ExternalAI.importWidget(text)
                #expect(item.ok == true, "\(item.name): accepted")
                #expect(widget.spec.state?.isEmpty == false)
            } catch ExternalAI.ImportError.invalid(let message) {
                #expect(item.ok != true, "\(item.name): \(message)")
                if let path = item.error { #expect(message.hasPrefix(path + ":"), "\(item.name): \(message)") }
            }
        }
    }

    /// I01: import, press, save, share, import again; every reading follows, on every size and the Lock Screen.
    @Test func theExampleWorksAsAWidget() throws {
        let widget = try ExternalAI.importWidget(Self.json("reference.json").jsonString())
        var design = SavedDesign(name: "مياه وعادات", template: widget.spec, colors: widget.colors)
        design.parked = widget.parked
        let (copy, _) = try DesignSharing.decode(DesignSharing.encode(design, image: nil))
        #expect(copy.spec == design.spec && copy.parked == design.parked)
        let lock = try #require(copy.parked?["inline"]), medium = copy.spec.layout(for: .medium)
        let zone = try #require(TimeZone(identifier: "Africa/Cairo"))
        var now = try #require(ISO8601DateFormatter().date(from: "2026-12-30T08:00:00Z"))
        var states = WidgetStates()
        func look(_ spec: WidgetSpec) -> [String] {
            var context = RenderContext(date: now, language: "ar", timeZone: zone, data: DataSnapshot()).trying(states, scope: "x")
            context.fieldValues = [:]
            let resolver = BindingResolver(spec: spec, context: context)
            return spec.allLayers.compactMap { layer in
                if let when = layer.when, !resolver.isSatisfied(when) { return nil }
                switch layer.content {
                case .text(let text): return resolver.render(text.value.resolved(language: "ar"))
                case .icon(let icon): return icon.symbol
                case .progressBar(let bar): return bar.progress + "=" + (resolver.number(bar.progress).map { String($0) } ?? "--")
                default: return nil
                }
            }
        }
        func press(_ spec: WidgetSpec, _ label: String) throws {
            let buttons = spec.layers.compactMap { layer -> ButtonLayer? in if case .button(let button) = layer.content { button } else { nil } }
            let button = try #require(buttons.first { button in
                let resolver = BindingResolver(spec: spec, context: RenderContext(language: "ar"))
                return button.label.map { resolver.render($0.resolved(language: "ar")) } == label
            }, "\(label)")
            states.run(StateTap(scope: "x", variables: spec.state ?? [], run: button.arg ?? ""), at: now, zone: zone)
        }
        #expect(look(copy.spec).prefix(3) == ["المياه", "0 من 8", "فاضل 8"])
        #expect(look(lock) == ["العادات الباقية: 3"])
        try press(copy.spec, "زوّد كوب")
        #expect(look(copy.spec).prefix(3) == ["المياه", "1 من 8", "فاضل 7"])
        #expect(look(medium).contains { $0.hasSuffix("=0.125") } && look(medium).contains("1 من 8"))
        try press(medium, "مشي")
        #expect(look(medium).filter { $0 == "checkmark.circle.fill" }.count == 1 && look(lock) == ["العادات الباقية: 2"])
        try press(medium, "مشي")
        #expect(look(medium).filter { $0 == "circle" }.count == 3 && look(lock) == ["العادات الباقية: 3"])
        for _ in 0..<7 { try press(copy.spec, "زوّد كوب") }
        #expect(look(copy.spec).prefix(3) == ["المياه", "8 من 8", "كملت هدفك"])
        try press(medium, "قراية")
        now = now.addingTimeInterval(86_400)
        #expect(look(copy.spec).prefix(3) == ["المياه", "0 من 8", "فاضل 8"] && look(lock) == ["العادات الباقية: 3"])
        #expect(look(medium).contains("1"), "yesterday's streak holds in the morning")
    }
}
