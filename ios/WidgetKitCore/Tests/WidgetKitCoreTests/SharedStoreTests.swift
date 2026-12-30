import CoreGraphics
import Foundation
import Testing
@testable import WidgetKitCore

private func tempLocation(shared: Bool) throws -> StoreLocation {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("SharedStoreTests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return StoreLocation(directory: url, appGroupID: shared ? "group.com.khaled.widgetstudio" : nil, source: shared ? .compiled : nil)
}

private func template(_ id: String = "mono.weather.forecast") throws -> WidgetSpec {
    try TemplateLibrary.load(id: id).get()
}

/// A 4×4 red test image.
private func redImage() -> CGImage? {
    let context = CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 16,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    context?.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
    context?.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
    return context?.makeImage()
}

/// ADR-015: the same store works with and without an App Group.
struct SharedStoreTests {
    @Test(arguments: [1, 2, 3])
    func batchDelete(count: Int) throws {
        let store = SharedStore(location: try tempLocation(shared: true))
        let spec = try template()
        let designs = (0..<3).map { SavedDesign(name: "Design \($0)", template: spec) }
        for design in designs { try store.save(design) }
        let ids = Set(designs.prefix(count).map(\.id))
        try store.delete(ids: ids)
        try store.delete(ids: ids)
        #expect(Set(store.designs().map(\.id)) == Set(designs.dropFirst(count).map(\.id)))
        #expect(Set(store.bin().map(\.id)) == ids)
        for id in ids { try store.restoreFromBin(id: id) }
        #expect(store.designs().count == 3)
        #expect(store.bin().isEmpty)
    }

    @Test(arguments: [true, false])
    func savesListsAndReloadsDesigns(shared: Bool) throws {
        let store = SharedStore(location: try tempLocation(shared: shared))
        #expect(store.isShared == shared)
        #expect(store.designs().isEmpty)

        var design = SavedDesign.new(from: try template(), language: "en", now: Date(timeIntervalSince1970: 100))
        design.fieldValues["city"] = .localized(en: "Alexandria", ar: "الإسكندرية")
        design.theme = .light
        design.colors["accent"] = "#0A84FF"
        try store.save(design, now: Date(timeIntervalSince1970: 200))

        let reopened = SharedStore(location: store.location)
        let loaded = try #require(reopened.design(id: design.id))
        #expect(loaded.name == "Forecast")
        #expect(loaded.fieldValues["city"] == .localized(en: "Alexandria", ar: "الإسكندرية"))
        #expect(loaded.theme == .light)
        #expect(loaded.colors == ["accent": "#0A84FF"])
        #expect(loaded.spec == design.spec)
        #expect(loaded.updated == Date(timeIntervalSince1970: 200))
    }

    @Test func newestFirstAndReplaceByID() throws {
        let store = SharedStore(location: try tempLocation(shared: false))
        let first = try store.save(SavedDesign.new(from: try template(), language: "en"), now: Date(timeIntervalSince1970: 1))
        let second = try store.save(SavedDesign.new(from: try template("mono.clock.analog"), language: "en"),
                                    now: Date(timeIntervalSince1970: 2))
        #expect(store.designs().map(\.id) == [second.id, first.id])
        var edited = first
        edited.name = "Edited"
        try store.save(edited, now: Date(timeIntervalSince1970: 3))
        #expect(store.designs().map(\.id) == [first.id, second.id])
        #expect(store.designs().count == 2)
        #expect(store.design(id: first.id)?.name == "Edited")
    }

    @Test func renameDuplicateDelete() throws {
        let store = SharedStore(location: try tempLocation(shared: true))
        var design = SavedDesign.new(from: try template("mono.photo.square"), language: "ar")
        let image = try #require(redImage())
        design.imageFile = try store.storeImage(image, designID: design.id, lossless: false)
        try store.save(design)

        try store.rename(id: design.id, to: "صورتي")
        #expect(store.design(id: design.id)?.name == "صورتي")

        let copy = try #require(try store.duplicate(id: design.id, name: "نسخة"))
        #expect(copy.id != design.id)
        #expect(copy.imageFile != nil && copy.imageFile != design.imageFile)
        #expect(store.image(named: copy.imageFile ?? "") != nil)
        #expect(store.designs().count == 2)

        try store.delete(id: design.id)
        #expect(store.designs().map(\.id) == [copy.id])
        // ADR-036: the bin keeps the design and its photo until it's emptied.
        #expect(store.bin().map(\.id) == [design.id])
        #expect(store.image(named: design.imageFile ?? "") != nil)
        try store.restoreFromBin(id: design.id)
        #expect(Set(store.designs().map(\.id)) == [design.id, copy.id])
        #expect(store.bin().isEmpty)
        try store.delete(id: design.id)
        try store.removeFromBin(id: nil)
        #expect(store.bin().isEmpty)
        #expect(store.image(named: design.imageFile ?? "") == nil)
        #expect(store.image(named: copy.imageFile ?? "") != nil)
    }

    @Test func binForgetsAfterThirtyDays() throws {
        let store = SharedStore(location: try tempLocation(shared: false))
        let design = try store.save(SavedDesign(name: "A", template: try #require(TemplateLibrary.template(id: TemplateLibrary.catalogOrder[0]))))
        let then = Date(timeIntervalSince1970: 1_000_000)
        try store.delete(id: design.id, now: then)
        #expect(store.bin(now: then.addingTimeInterval(29 * 86_400)).count == 1)
        #expect(store.bin(now: then.addingTimeInterval(31 * 86_400)).isEmpty)
    }

    @Test func stashKeepsTheNewestPhotos() throws {
        let store = SharedStore(location: try tempLocation(shared: false))
        for index in 0..<(SharedStore.stashLimit + 3) {
            try store.stash(Data([UInt8(index)]), now: Date(timeIntervalSince1970: Double(1_000 + index)))
        }
        let names = store.stashedPhotos()
        #expect(names.count == SharedStore.stashLimit)
        #expect(store.stashedPhoto(names[0]) == Data([UInt8(SharedStore.stashLimit + 2)]))
        store.removeFromStash(names[0])
        #expect(store.stashedPhotos().count == SharedStore.stashLimit - 1)
    }

    @Test func imagesRoundTripInBothFormats() throws {
        let store = SharedStore(location: try tempLocation(shared: false))
        let image = try #require(redImage())
        for lossless in [true, false] {
            let file = try store.storeImage(image, designID: "d", lossless: lossless)
            #expect(file.hasSuffix(lossless ? ".png" : ".jpg"))
            let loaded = try #require(store.image(named: file))
            #expect(loaded.width == 4 && loaded.height == 4)
        }
    }

    @Test func removesUnusedImages() throws {
        let store = SharedStore(location: try tempLocation(shared: false))
        let image = try #require(redImage())
        var design = SavedDesign.new(from: try template("mono.photo.square"), language: "en")
        design.imageFile = try store.storeImage(image, designID: design.id, lossless: false)
        try store.save(design)
        let orphan = try store.storeImage(image, designID: design.id, lossless: false)
        store.removeUnusedImages()
        #expect(store.image(named: orphan) == nil)
        #expect(store.image(named: design.imageFile ?? "") != nil)
    }

    @Test func corruptFileReadsAsEmpty() throws {
        let store = SharedStore(location: try tempLocation(shared: false))
        try FileManager.default.createDirectory(at: store.folder, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: store.designsURL)
        #expect(store.designs().isEmpty)
    }

    @Test func fittingSizesFilterDesigns() throws {
        let store = SharedStore(location: try tempLocation(shared: true))
        try store.save(SavedDesign.new(from: try template("mono.clock.analog"), language: "en"))
        try store.save(SavedDesign.new(from: try template("mono.weather.forecast"), language: "en"))
        // ADR-037: the forecast has a small layout too, so both fit every home size.
        #expect(Set(store.designs(fitting: .small).map(\.templateID)) == ["mono.clock.analog", "mono.weather.forecast"])
        #expect(store.designs(fitting: .medium).count == 2)
        // A design with only a medium layout doesn't fit the small widget.
        var mediumOnly = SavedDesign.new(from: try template("mono.weather.forecast"), language: "en")
        mediumOnly.spec.sizes = nil
        try store.save(mediumOnly)
        #expect(store.designs(fitting: .small).count == 2)
        #expect(store.designs(fitting: .large).count == 3)
    }

    @Test func designContextCarriesEdits() throws {
        var design = SavedDesign.new(from: try template(), language: "en")
        design.fieldValues["city"] = "Aswan"
        design.colors["accent"] = "#00FF00"
        design.theme = .light
        let context = design.renderContext(language: "en", data: .sample())
        #expect(context.theme == .light)
        #expect(context.tokenOverrides["accent"] == "#00FF00")
        #expect(BindingResolver(spec: design.spec, context: context).render("{{field.city}}") == "Aswan")
        let resolved = design.spec.resolvingTokens(theme: context.theme, overrides: context.tokenOverrides)
        let json = String(decoding: try JSONEncoder().encode(resolved), as: UTF8.self)
        #expect(json.contains("#FFFFFF"))  // light @bg
    }
}

extension SharedStoreTests {
    @Test func sharedCopiesKeepScopeLocallyAndNeverExportIt() throws {
        let location = try tempLocation(shared: true)
        let store = SharedStore(location: location)
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/WidgetState")
        let source = try String(contentsOf: folder.appendingPathComponent("water.json"), encoding: .utf8)
        let spec = try ExternalAI.importWidget(source).spec
        let original = try store.save(SavedDesign.new(from: spec, language: "en"))
        let linked = try #require(try store.duplicate(id: original.id, name: "Linked", linked: true))
        let other = try #require(try store.duplicate(id: linked.id, name: "Independent"))
        let third = try #require(try store.duplicate(id: linked.id, name: "Third", linked: true))
        try store.delete(id: original.id)
        let reopened = try #require(SharedStore(location: location).design(id: linked.id))
        #expect(reopened.renderContext(language: "en", data: DataSnapshot()).stateScope == original.id)
        #expect(third.stateScope == original.id)
        #expect(other.stateScope == other.id)
        #expect(other.id != linked.id)
        let bytes = DesignSharing.encode(linked, image: nil)
        #expect(!String(decoding: bytes, as: UTF8.self).contains(original.id))
        let (received, _) = try DesignSharing.decode(bytes)
        #expect(received.stateScope == received.id)
        #expect(received.stateScope != original.id)
    }
}
