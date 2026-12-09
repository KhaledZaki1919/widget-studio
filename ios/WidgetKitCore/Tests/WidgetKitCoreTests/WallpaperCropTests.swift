import CoreGraphics
import Foundation
import Testing
@testable import WidgetKitCore

struct WallpaperCropTests {
    let pro = CGSize(width: 1179, height: 2556)

    @Test func smallWidgetsSitInTheGrid() {
        #expect(WallpaperCrop.rect(screen: pro, family: .small, row: .top, column: .left) == CGRect(x: 82, y: 270, width: 474, height: 474))
        #expect(WallpaperCrop.rect(screen: pro, family: .small, row: .bottom, column: .right) == CGRect(x: 622, y: 1446, width: 474, height: 474))
    }

    @Test func mediumAndLargeSpanBothColumns() {
        let medium = WallpaperCrop.rect(screen: pro, family: .medium, row: .middle, column: .right)
        #expect(medium == CGRect(x: 82, y: 858, width: 1014, height: 474))
        let large = WallpaperCrop.rect(screen: pro, family: .large, row: .bottom, column: .left)
        #expect(large == CGRect(x: 82, y: 858, width: 1014, height: 1062))
        #expect(WallpaperCrop.rows(for: .large) == [.top, .middle])
    }

    @Test func unknownScreensScaleTheClosestOne() throws {
        let rect = try #require(WallpaperCrop.rect(screen: CGSize(width: 1206, height: 2622), family: .small, row: .top, column: .left))
        #expect(abs(rect.width - 485) <= 2)
        #expect(rect.maxX < 1206 && rect.maxY < 2622)
    }

    @Test func landscapeAndLockScreenHaveNoRect() {
        #expect(WallpaperCrop.rect(screen: CGSize(width: 2556, height: 1179), family: .small, row: .top, column: .left) == nil)
        #expect(WallpaperCrop.rect(screen: pro, family: .circular, row: .top, column: .left) == nil)
    }

    @Test func backgroundLayerIsAddedOnce() throws {
        let spec = try #require(TemplateLibrary.template(id: "mono.clock.digital"))
        let design = SavedDesign(name: "x", template: spec)
        let added = try #require(WallpaperCrop.addingBackgroundLayer(to: design))
        #expect(added.spec.layers.count == spec.layers.count + 1)
        #expect(added.imageLayer?.frame == Frame(x: 0, y: 0, w: spec.canvas.width, h: spec.canvas.height))
        let again = try #require(WallpaperCrop.addingBackgroundLayer(to: added))
        #expect(again.spec.layers.count == added.spec.layers.count)
        let photo = try #require(TemplateLibrary.template(id: "mono.photo.circle"))
        #expect(WallpaperCrop.addingBackgroundLayer(to: SavedDesign(name: "p", template: photo)) == nil)
    }
}
