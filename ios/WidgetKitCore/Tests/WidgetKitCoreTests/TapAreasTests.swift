import CoreGraphics
import Foundation
import Testing
@testable import WidgetKitCore

/// Where taps count (ADR-068). `Fixtures/Refresh/tap-areas.json` is shared with Android's `TapAreasTest`.
struct TapAreasTests {
    struct Cases: Decodable {
        struct Case: Decodable {
            var id: String
            var frames: [[Double]]
            var expected: [[Double]]
        }
        var canvas: [Double]
        var cases: [Case]
    }

    static func numbers(_ frame: Frame) -> [Double] { [frame.x, frame.y, frame.w, frame.h] }

    @Test func growWithoutCrossing() throws {
        let url = try #require(Bundle.module.url(forResource: "tap-areas", withExtension: "json", subdirectory: "Fixtures/Refresh"))
        let file = try JSONDecoder().decode(Cases.self, from: Data(contentsOf: url))
        for item in file.cases {
            let frames = item.frames.map { Frame(x: $0[0], y: $0[1], w: $0[2], h: $0[3]) }
            let grown = TapAreas.grown(frames, canvas: CGSize(width: file.canvas[0], height: file.canvas[1]))
            #expect(grown.map(Self.numbers) == item.expected, "\(item.id)")
        }
    }

    /// Every bundled design, size and language: no area shrinks, none reaches into another, and small ones get bigger.
    @Test func everyTemplateGetsBiggerAreas() {
        var before = 0, after = 0, all = 0
        for template in TemplateLibrary.all() where !template.family.isLockScreen {
            for layout in template.allLayouts {
                for arabic in [false, true] {
                    let context = RenderContext(date: Date(timeIntervalSince1970: 1_798_711_200), language: arabic ? "ar" : "en", data: .sample())
                    let resolver = BindingResolver(spec: layout, context: context)
                    let areas = TapAreas.areas(in: layout, resolver: resolver, arabic: arabic, least: CGSize(width: 44, height: 44))
                    for (index, area) in areas {
                        let layer = layout.layers[index]
                        let own = arabic && layer.mirror == true ? layer.frame.mirrored(canvasWidth: layout.canvas.width) : layer.frame
                        all += 1
                        if min(own.w, own.h) < 44 { before += 1 }
                        if min(area.w, area.h) < 43.99 { after += 1 }
                        #expect(area.x <= own.x + 0.001 && area.y <= own.y + 0.001 && area.x + area.w >= own.x + own.w - 0.001 && area.y + area.h >= own.y + own.h - 0.001,
                                "\(layout.id) \(index)")
                        for (other, second) in areas where other > index {
                            let layer = layout.layers[other]
                            let theirs = arabic && layer.mirror == true ? layer.frame.mirrored(canvasWidth: layout.canvas.width) : layer.frame
                            if RefreshPiece.overlap(own, theirs) == 0 { #expect(RefreshPiece.overlap(area, second) < 0.001, "\(layout.id) \(index)/\(other)") }
                        }
                    }
                }
            }
        }
        print("TAP AREAS \(all) shown, under 44 points: \(before) before, \(after) after")
        #expect(after < before / 2)
    }

    /// Text and pictures let a finger through; what holds buttons doesn't.
    @Test func onlyControlsTakeTaps() {
        #expect(LayerContent.button(ButtonLayer(action: .allCases[0])).takesTaps)
        #expect(!LayerContent.icon(IconLayer(symbol: "plus", size: 10, color: "@fg")).takesTaps)
        #expect(!LayerContent.shape(ShapeLayer(kind: .rect, fill: "@bg")).takesTaps)
    }
}
