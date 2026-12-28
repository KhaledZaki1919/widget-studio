import CoreGraphics
import Foundation
import Testing
@testable import WidgetKitCore

/// ADR-051: designs reach the widget's edges, the Lock Screen stays white, and waiting has a limit.
struct EdgeToEdgeTests {
    private func rect(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> String {
        """
        {"type":"shape","kind":"rect","fill":"#FFFFFF","frame":{"x":\(x),"y":\(y),"w":\(w),"h":\(h)}}
        """
    }

    private func reply(card: String, _ layers: [String]) -> String {
        """
        {"specVersion":2,"name":{"en":"Hills","ar":"تلال"},"family":"large","theme":"dark",\(card)
        "palette":{"bg":"#101418","fg":"#F5F5F5","accent":"#FF5A36"},"background":{"type":"solid","color":"@bg"},"fields":[],
        "layers":[\(layers.joined(separator: ","))]}
        """
    }

    private func frames(_ text: String) throws -> [Frame] {
        try AIWidgetParser.parseWidget(text, options: GenerationOptions(), id: "gen.edge", enforceLayout: false, autoWire: false).spec.layers.map(\.frame)
    }

    /// The card was square, the canvas isn't: the drawing used to end 18 units above the bottom.
    @Test func aSquareCardFillsTheLargeCanvas() throws {
        let found = try frames(reply(card: #""card":{"shape":"roundedRect","aspect":1},"#, [rect(0, 0, 364, 200), rect(0, 200, 364, 164)]))
        #expect(found[0].y == 0 && abs(found[1].y + found[1].h - 382) < 0.01 && found[1].w == 364)
        #expect(abs(found[0].h - found[1].y) < 0.01)
    }

    @Test func aSmallGapIsClosedAndAMarginIsKept() throws {
        let gap = try frames(reply(card: "", [rect(0, 0, 364, 150), rect(1, 150, 362, 215)]))
        #expect(abs(gap[1].y + gap[1].h - 382) < 0.01)
        // An inset panel, a real distance, and a strip that something else fills all stay.
        let panel = try frames(reply(card: "", [rect(12, 12, 340, 358)]))
        #expect(panel[0] == Frame(x: 12, y: 12, w: 340, h: 358))
        let far = try frames(reply(card: "", [rect(0, 0, 364, 300)]))
        #expect(far[0].h == 300)
        let footer = try frames(reply(card: "", [rect(0, 0, 364, 366), rect(0, 366, 364, 16)]))
        #expect(footer[0].h == 366)
    }

    @Test func layoutsReachTheEdgesOfEveryPhone() throws {
        let spec = try TemplateLibrary.load(id: "mono.clock.digital").get().layout(for: .large)
        let square = try #require(spec.edgeScale(in: CGSize(width: 372, height: 372)))
        #expect(abs(square.width * 364 - 372) < 0.001 && abs(square.height * 382 - 372) < 0.001)
        #expect(spec.edgeScale(in: CGSize(width: 372, height: 580)) == nil)   // quite another shape: centered
        let lock = try TemplateLibrary.load(id: "mono.lock.date").get()
        #expect(lock.edgeScale(in: CGSize(width: 172, height: 76)) == nil)
    }

    @Test func theLockScreenIsAlwaysWhite() throws {
        for spec in TemplateLibrary.all() where spec.family.isLockScreen {
            let light = spec.resolvingTokens(theme: .light, overrides: ["fg": "#101010"])
            #expect(light == spec.resolvingTokens(theme: .dark) && light.theme == .dark, "\(spec.id)")
        }
        // Home designs still follow both, also when the answer comes from memory.
        let home = try TemplateLibrary.load(id: "mono.clock.digital").get()
        #expect(home.resolvingTokens(theme: .light) != home.resolvingTokens(theme: .dark))
        #expect(home.resolvingTokens(theme: .light) == home.resolvingTokens(theme: .light))
        #expect(home.resolvingTokens(theme: .light, overrides: ["fg": "#123456"]) != home.resolvingTokens(theme: .light))
    }

    /// The work can't end before the test lets it, so an answer proves the wait stopped without it. No clock is read:
    /// a busy machine delays both alike.
    @Test(.timeLimit(.minutes(5))) func waitingHasALimit() async {
        let (gate, open) = AsyncStream<Void>.makeStream()
        let (finished, finish) = AsyncStream<Int>.makeStream()
        let slow = await Deadline.value(within: 0.1) { () -> Int in
            for await _ in gate { break }
            finish.yield(1)
            finish.finish()
            return 1
        }
        #expect(slow == nil)
        // The work itself was not cancelled: it still leaves its result.
        open.yield()
        var result: Int?
        for await value in finished { result = value }
        #expect(result == 1)
        let quick = await Deadline.value(within: 240) { 2 }
        #expect(quick == 2)
    }

    @Test func thePlaceholderKnowsASingleDesign() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("LastShown-\(UUID().uuidString)", isDirectory: true)
        let cache = DataCache(directory: folder)
        let now = Date.now
        #expect(LastShown.only(kind: "large", cache: cache, now: now) == nil)
        LastShown.record("design:a", kind: "large", cache: cache, now: now)
        #expect(LastShown.only(kind: "large", cache: cache, now: now) == "design:a")
        #expect(LastShown.only(kind: "small", cache: cache, now: now) == nil)
        LastShown.record("design:b", kind: "large", cache: cache, now: now.addingTimeInterval(60))
        #expect(LastShown.only(kind: "large", cache: cache, now: now.addingTimeInterval(60)) == nil)
        // The first one is gone from the Home Screen: it stops counting after a while.
        LastShown.record("design:b", kind: "large", cache: cache, now: now.addingTimeInterval(9 * 3600))
        #expect(LastShown.only(kind: "large", cache: cache, now: now.addingTimeInterval(9 * 3600)) == "design:b")
    }
}
