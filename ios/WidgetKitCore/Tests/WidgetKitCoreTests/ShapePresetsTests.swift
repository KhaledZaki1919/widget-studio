import Foundation
import Testing
@testable import WidgetKitCore

/// ADR-035: same cases as ShapePresetsTest (FeedsTest.kt), plus the gauge and timeline fields.
struct ShapePresetsTests {
    @Test func presetsFillTheUnitSquare() {
        for kind in ["heart", "drop", "arrow", "cross"] {
            let points = ShapePresets.points(kind)
            #expect(points.count >= 7)
            #expect(abs((points.map(\.x).min() ?? 1) - 0) < 1e-6)
            #expect(abs((points.map(\.x).max() ?? 0) - 1) < 1e-6)
            #expect(abs((points.map(\.y).max() ?? 0) - 1) < 1e-6)
        }
        #expect(ShapePresets.points("arrow", direction: "up")[3] == .init(x: 0.5, y: 0))
        #expect(ShapePresets.points("arrow", direction: "left")[3] == .init(x: 0, y: 0.5))
    }

    @Test func gaugeAndMarkersDecodeAndValidate() throws {
        let json = """
        {"schemaVersion":1,"id":"t","name":{"en":"T","ar":"ت"},"family":"small","background":{"type":"solid","color":"#000000"},"layers":[
          {"type":"ring","progress":"0.5","color":"#FFFFFF","lineWidth":8,"sweep":240,"needle":"#FF0000","ticks":5,"frame":{"x":10,"y":10,"w":100,"h":100}},
          {"type":"progressBar","progress":"0.3","color":"#FFFFFF","markers":"0.25,0.5","markerColor":"#000000","frame":{"x":10,"y":120,"w":100,"h":8}},
          {"type":"shape","kind":"heart","fill":"#FF0000","frame":{"x":120,"y":10,"w":40,"h":40}}]}
        """
        let spec = try JSONDecoder().decode(WidgetSpec.self, from: Data(json.utf8))
        guard case .ring(let ring) = spec.layers[0].content, case .progressBar(let bar) = spec.layers[1].content else {
            Issue.record("wrong layers")
            return
        }
        #expect(ring.sweep == 240 && ring.ticks == 5 && ring.needle == "#FF0000")
        #expect(bar.markers == "0.25,0.5")
        if case .failure(let failure) = SpecValidator().validate(spec) { Issue.record(Comment(rawValue: String(describing: failure.issues))) }
        let again = try JSONDecoder().decode(WidgetSpec.self, from: JSONEncoder().encode(spec))
        #expect(again == spec)
    }
}
