import CoreGraphics
import Foundation
import Testing
@testable import WidgetKitCore

/// Same cases as CanvasArrangeTest.kt (ADR-032).
struct CanvasArrangeTests {
    static let canvas = CGSize(width: 170, height: 170)

    static func box(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> Layer {
        Layer(frame: Frame(x: x, y: y, w: w, h: h), content: .spacer(SpacerLayer()))
    }

    @Test func oneLayerAlignsToTheCanvas() {
        var layers = [Self.box(10, 10, 50, 20)]
        CanvasArrange.align([0], to: .centerX, in: &layers, canvas: Self.canvas)
        #expect(layers[0].frame == Frame(x: 60, y: 10, w: 50, h: 20))
        CanvasArrange.align([0], to: .bottom, in: &layers, canvas: Self.canvas)
        #expect(layers[0].frame.y == 150)
    }

    @Test func severalLayersAlignToTheirBounds() {
        var layers = [Self.box(10, 10, 50, 20), Self.box(40, 60, 100, 20)]
        CanvasArrange.align([0, 1], to: .right, in: &layers, canvas: Self.canvas)
        #expect(layers[0].frame.x == 90)
        #expect(layers[1].frame.x == 40)
    }

    @Test func distributeMakesEqualGaps() {
        var layers = [Self.box(0, 0, 20, 10), Self.box(30, 0, 20, 10), Self.box(130, 0, 20, 10)]
        CanvasArrange.distribute([2, 0, 1], axis: .horizontal, in: &layers)
        #expect(layers[0].frame.x == 0)
        #expect(layers[1].frame.x == 65)
        #expect(layers[2].frame.x == 130)
    }

    @Test func snapsToCenterAndOtherEdges() {
        let snap = CanvasArrange.snap(Frame(x: 58, y: 101, w: 50, h: 20), others: [Frame(x: 0, y: 122, w: 30, h: 10)], canvas: Self.canvas)
        #expect(snap.frame.x == 60)
        #expect(snap.guidesX == [85])
        #expect(snap.frame.y == 102)
        #expect(snap.guidesY == [122])
    }

    @Test func farFromLinesDoesNotSnap() {
        let snap = CanvasArrange.snap(Frame(x: 40, y: 40, w: 20, h: 20), others: [], canvas: Self.canvas)
        #expect(snap.frame == Frame(x: 40, y: 40, w: 20, h: 20))
        #expect(snap.guidesX.isEmpty && snap.guidesY.isEmpty)
    }

    @Test func movesStayInsideTheCanvas() {
        #expect(CanvasArrange.moved(Frame(x: 150, y: 0, w: 40, h: 10), dx: 30, dy: -5, canvas: Self.canvas) == Frame(x: 130, y: 0, w: 40, h: 10))
        #expect(CanvasArrange.resized(Frame(x: 150, y: 0, w: 10, h: 10), dw: 50, dh: -20, canvas: Self.canvas) == Frame(x: 150, y: 0, w: 20, h: 4))
    }

    @Test func historyUndoesAndRedoes() {
        var history = EditHistory<Int>(limit: 2)
        history.record(1)
        history.record(2)
        history.record(3)
        #expect(history.past == [2, 3])
        #expect(history.undo(from: 4) == 3)
        #expect(history.redo(from: 3) == 4)
        history.record(4)
        #expect(!history.canRedo)
    }
}

struct PaletteTests {
    @Test func palettesLoadWithValidColors() {
        #expect(Palette.all.count >= 8)
        for palette in Palette.all {
            #expect(Self.isPair(palette.name), "\(palette.id)")
            for (token, hex) in palette.colors {
                #expect(SpecTokens.names.contains(token), "\(palette.id).\(token)")
                #expect(HexColor.parse(hex) != nil, "\(palette.id).\(token)")
            }
        }
        #expect(Set(Palette.all.map(\.id)).count == Palette.all.count)
    }

    static func isPair(_ text: LocalizedText) -> Bool {
        if case .localized = text { return true }
        return false
    }
}

struct HandleTests {
    @Test func oppositeEdgeAndRatio() {
        let start = Frame(x: 20, y: 20, w: 40, h: 20)
        let size = CGSize(width: 100, height: 100)
        let edge = CanvasArrange.resize(start, x: -1, y: 0, dx: -90, dy: 5, canvas: size, lockAspect: false)
        #expect(edge == Frame(x: 0, y: 20, w: 60, h: 20))
        let corner = CanvasArrange.resize(start, x: -1, y: -1, dx: -20, dy: 0, canvas: size, lockAspect: true)
        #expect(corner == Frame(x: 0, y: 10, w: 60, h: 30))
    }
}
