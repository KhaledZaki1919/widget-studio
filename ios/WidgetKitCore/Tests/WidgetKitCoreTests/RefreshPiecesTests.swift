import Foundation
import Testing
@testable import WidgetKitCore

/// The refresh button and marks the user can add (ADR-068). `Fixtures/Refresh/pieces.json` is shared with Android's
/// `RefreshPiecesTest`.
struct RefreshPiecesTests {
    struct Cases: Decodable {
        struct Case: Decodable {
            var id: String
            var family: SpecFamily
            var layers: [Layer]
            var background: Background?
            var button: [Double]?
            var updated: [Double]?
            var stale: [Double]?
        }
        var cases: [Case]
    }

    static func spec(_ family: SpecFamily, _ layers: [Layer]) throws -> WidgetSpec {
        let json = """
        {"schemaVersion": 1, "id": "test.pieces", "name": {"en": "P", "ar": "ق"}, "family": "\(family.rawValue)", "theme": "dark",
         "background": {"type": "solid", "color": "@bg"}, "layers": []}
        """
        var spec = try JSONDecoder().decode(WidgetSpec.self, from: Data(json.utf8))
        spec.layers = layers
        return spec
    }

    @Test func goWhereTheyCoverLeast() throws {
        let url = try #require(Bundle.module.url(forResource: "pieces", withExtension: "json", subdirectory: "Fixtures/Refresh"))
        let cases = try JSONDecoder().decode(Cases.self, from: Data(contentsOf: url)).cases
        #expect(cases.count == 6)
        for item in cases {
            var spec = try Self.spec(item.family, item.layers)
            if let background = item.background { spec.background = background }
            for (piece, place) in [(RefreshPiece.button, item.button), (.updated, item.updated), (.stale, item.stale)] {
                let added = piece.added(to: spec)
                let frame = added?.layers.last.map { [$0.frame.x, $0.frame.y, $0.frame.w, $0.frame.h] }
                #expect(frame == place, "\(item.id): \(piece.rawValue)")
                if let added {
                    #expect(piece.isOn(added) && !piece.isOn(spec))
                    #expect(piece.removed(from: added) == spec, "\(item.id): \(piece.rawValue) comes off whole")
                    #expect(piece.added(to: added) == added, "a second one is never added")
                }
            }
        }
    }

    /// On every home template and size: a valid design, no tap area on another in either language, and nothing else touched.
    @Test func fitEveryTemplate() {
        var placed = 0, full: [String] = []
        for template in TemplateLibrary.all() where !template.family.isLockScreen {
            for size in [SpecFamily.small, .medium, .large] {
                let layout = template.layout(for: size)
                for piece in RefreshPiece.allCases where !piece.isOn(layout) {
                    guard let added = piece.added(to: layout) else {
                        full.append("\(template.id) \(size.rawValue)")
                        continue
                    }
                    placed += 1
                    #expect(Array(added.layers.prefix(layout.layers.count)) == layout.layers)
                    let before = Self.issues(layout)
                    let issues = Self.issues(added).filter { !before.contains($0) }
                    #expect(issues.isEmpty, "\(template.id) \(size.rawValue) \(piece.rawValue): \(issues)")
                    #expect(piece.removed(from: added) == layout)
                    if piece == .button { #expect(Self.crossings(added).filter { !Self.crossings(layout).contains($0) }.isEmpty, "\(template.id) \(size.rawValue)") }
                }
            }
        }
        #expect(placed > 300)
        print("PIECES placed \(placed), no room for a button: \(full)")
    }

    @Test func aLockScreenDesignTakesNone() throws {
        for piece in RefreshPiece.allCases { #expect(piece.added(to: try Self.spec(.rectangular, [])) == nil) }
    }

    static func issues(_ spec: WidgetSpec) -> [String] {
        if case .failure(let error) = SpecValidator().validate(spec) { return error.issues.map(\.description) }
        return []
    }

    /// Pairs of tap areas that lie on each other, in English or in Arabic; one on the whole widget is meant to be under the others.
    static func crossings(_ spec: WidgetSpec) -> [String] {
        let width = Double(spec.family.canvas.width)
        let whole = width * Double(spec.family.canvas.height) * 0.6
        let taps = spec.layers.enumerated().filter { if case .button = $0.element.content { $0.element.frame.w * $0.element.frame.h <= whole } else { false } }
        var found: [String] = []
        for (position, first) in taps.enumerated() {
            for second in taps.dropFirst(position + 1) {
                func shown(_ layer: Layer, _ arabic: Bool) -> Frame { arabic && layer.mirror == true ? layer.frame.mirrored(canvasWidth: width) : layer.frame }
                for arabic in [false, true] where RefreshPiece.overlap(shown(first.element, arabic), shown(second.element, arabic)) > 0.5 {
                    found.append("\(first.offset)-\(second.offset)-\(arabic)")
                }
            }
        }
        return found
    }
}

/// What the performance report says, and what it must never say (ADR-068).
struct PerformanceReportTests {
    let cache = DataCache(directory: TapLatencyTests.folder())
    let now = Date(timeIntervalSince1970: 1_798_711_200)

    @Test func countsAndTimesOnly() throws {
        TapTrace.record(.init(action: "state.run", kind: "my.small", at: now, saved: 4, returned: 6, revision: 3, outcome: .changed), cache: cache)
        TapTrace.record(.init(action: "torch.toggle", kind: "my.small", at: now.addingTimeInterval(20), outcome: .failed), cache: cache)
        TapTrace.answered("my.small", cache: cache, now: now.addingTimeInterval(0.05))
        ReloadLog.record(kind: "my.small", reason: "timeline", entries: 60, next: now.addingTimeInterval(900), cache: cache, now: now)
        WidgetIndex.record(kind: "my.small", item: "design:1", scope: "mine", sources: [.device, .health], cache: cache, now: now)
        try cache.write(try #require(BatteryReading(level: 0.43, state: .unplugged, measured: now, exact: true)), BatteryReading.cacheName)
        AutomationReport(at: now, level: 43, result: .saved, native: nil).save(cache)
        AutomationReport(at: now.addingTimeInterval(60), level: 42, result: .saved, native: nil).save(cache)

        let report = PerformanceReport(cache: cache, shared: true, lowPower: false)
        #expect(report.count(.changed) == 1 && report.count(.failed) == 1)
        #expect(report.timelines.count == 1)
        let text = report.text(version: "1.0 (1)", system: "iOS 27.1", now: now)
        for expected in ["1 changed, 0 unchanged, 0 refused, 1 failed", "saved: median 4.0 ms", "state.run my.small changed", "rev 3",
                         "my.small: 1 design(s), reads device,health", "60 entries", "exact", "2 run(s)", "shared container: yes"] {
            #expect(text.contains(expected), "\(expected)")
        }
        // The battery level and the record's name stay on the phone.
        for secret in ["43", "42", "mine", "design:1"] { #expect(!text.contains(secret), "\(secret)") }
    }

    @Test func staysShort() {
        for index in 0..<500 {
            TapTrace.record(.init(action: "state.run", kind: "my.small", at: now.addingTimeInterval(Double(index)), saved: 1, outcome: .changed), cache: cache)
            ReloadLog.record(kinds: ["my.small", "my.medium"], reason: "tap", cache: cache, now: now)
        }
        let report = PerformanceReport(cache: cache, shared: false, lowPower: true)
        #expect(report.taps.taps.count == 30 && report.reloads.count == 60)
        #expect(report.text(version: "1", system: "iOS").utf8.count < 12_000)
    }

    @Test func nothingStoredIsSaidPlainly() {
        let text = PerformanceReport(cache: cache, shared: false, lowPower: false).text(version: "1", system: "iOS")
        #expect(text.contains("last reading: none") && text.contains("automation: never ran"))
    }
}
