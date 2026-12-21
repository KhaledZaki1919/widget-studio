import Foundation
import Testing
@testable import WidgetKitCore

/// Developer mode's "My widget" picker (M6 item 10): saved designs from SharedStore, then
/// templates, searchable; never an automatic choice.
struct WidgetPickerTests {
    @Test func independentAccessorySelectionsAndLegacyIDs() throws {
        let store = try store()
        for family in SpecFamily.lockScreen {
            let spec = try TemplateLibrary.load(id: TemplateLibrary.defaultID(for: family)).get()
            let first = try store.save(SavedDesign(name: "First", template: spec), now: Date(timeIntervalSince1970: 100))
            let second = try store.save(SavedDesign(name: "Second", template: spec), now: Date(timeIntervalSince1970: 200))
            let items = WidgetPicker.choices(for: family, store: store)
            #expect(items.allSatisfy { $0.family == family })
            #expect(WidgetPicker.canonical(first.id, in: items) == "design:" + first.id)
            let firstSaved = try #require(store.design(id: first.id))
            #expect(WidgetPicker.resolve(itemID: first.id.lowercased(), store: store) == .design(firstSaved))
            let secondSaved = try #require(store.design(id: second.id))
            #expect(WidgetPicker.resolve(itemID: "design:" + second.id, store: store) == .design(secondSaved))
            try store.delete(id: first.id)
            #expect(WidgetPicker.resolve(itemID: "design:" + first.id, store: store) == .missingDesign)
            #expect(WidgetPicker.resolve(itemID: "design:" + second.id, store: store) == .design(secondSaved))
            #expect(!WidgetPicker.compatible(spec, with: .small))
        }
        #expect(WidgetPicker.resolve(itemID: nil, store: store) == .none)
        #expect(WidgetPicker.choices(for: .small, store: store).allSatisfy { !$0.family.isLockScreen })
    }

    @Test func invalidSiblingDoesNotHideOrOverwriteGoodDesign() throws {
        let (store, clock, _) = try filled()
        let data = try Data(contentsOf: store.designsURL)
        var rows = try #require(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        rows.append(["id": "unreadable"])
        let mixed = try JSONSerialization.data(withJSONObject: rows)
        try mixed.write(to: store.designsURL)
        #expect(store.design(id: clock.id) != nil)
        #expect(throws: (any Error).self) { try store.save(clock) }
        #expect(try Data(contentsOf: store.designsURL) == mixed)
    }

    @Test func originalMusicCardUpgradesWithoutTakingOverCustomLinks() throws {
        let file = BulkImportTests.folder.appendingPathComponent("legacy-music.json")
        let original = try JSONDecoder().decode(WidgetSpec.self, from: Data(contentsOf: file))
        let store = try store()
        let card = try store.save(SavedDesign(name: "Legacy", template: original))
        let live = try #require(store.design(id: card.id))
        #expect(live.spec.fields.isEmpty)
        #expect(live.upgradingMusicCard() == live)
        let custom = SavedDesign(name: "Custom", template: original, fieldValues: ["url": "https://example.org"])
        #expect(custom.upgradingMusicCard() == custom)
    }

    @Test func resizePreservesEveryMusicControl() throws {
        for id in ["mono.media.player", "mono.music.card"] {
            let spec = try TemplateLibrary.load(id: id).get()
            for size in [SpecFamily.small, .medium, .large, .small] {
                let layout = spec.layout(for: size)
                #expect(WidgetPicker.compatible(spec, with: size))
                let actions = layout.allLayers.compactMap { layer -> String? in
                    guard case .button(let button) = layer.content else { return nil }
                    return button.action.rawValue
                }
                #expect(actions.contains("media.playPause"))
                for action in actions where MediaControl.isTransport(action) {
                    #expect(ShortcutLinks.fallback(action: action, argument: "shortcut") == nil)
                }
            }
        }
    }

    func store() throws -> SharedStore {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("WidgetPickerTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return SharedStore(location: StoreLocation(directory: url, appGroupID: "group.com.khaled.widgetstudio", source: .compiled))
    }

    /// One customized template and one AI-made design, both small.
    func filled() throws -> (SharedStore, SavedDesign, SavedDesign) {
        let store = try store()
        let clock = try store.save(SavedDesign(name: "My clock", template: TemplateLibrary.load(id: "mono.clock.digital").get()))
        let reply = String(decoding: try aiFixture("spec-recreate"), as: UTF8.self)
        let generated = try AIWidgetParser.parse(reply, options: GenerationOptions(), id: "gen.test1234")
        let ai = try store.save(GeneratedWidget(spec: generated.spec, colors: generated.colors, model: "m", attempts: 1).design(language: "en"))
        return (store, clock, ai)
    }

    @Test func listsSavedDesignsFromSharedStoreFirst() throws {
        let (store, clock, ai) = try filled()
        let items = WidgetPicker.items(size: .small, store: store)
        let designs = items.filter(\.isDesign)
        #expect(Set(designs.map(\.id)) == ["design:\(clock.id)", "design:\(ai.id)"])
        let firstTwo = items.prefix(2).filter { $0.isDesign }.count
        #expect(firstTwo == 2)
        #expect(items.contains { $0.id == "template:mono.clock.digital" && !$0.isDesign })
        // Medium widgets list the small designs too (they fit), large templates never fit small ones.
        #expect(WidgetPicker.items(size: .medium, store: store).filter(\.isDesign).count == 2)
        #expect(!items.contains { $0.family == .large })
    }

    @Test func searchMatchesBothLanguagesAndCategories() throws {
        let (store, clock, _) = try filled()
        let items = WidgetPicker.items(size: .small, store: store)
        #expect(WidgetPicker.search("my clock", in: items).map(\.id) == ["design:\(clock.id)"])
        #expect(WidgetPicker.search("ساعة", in: items).contains { $0.id == "template:mono.clock.digital" })
        #expect(WidgetPicker.search("  ", in: items).count == items.count)
    }

    @Test func nothingIsChosenAutomatically() throws {
        let (store, clock, _) = try filled()
        #expect(WidgetPicker.resolve(itemID: nil, store: store) == .none)
        // Read back from disk (dates lose sub-second precision), so compare by id.
        if case .design(let found) = WidgetPicker.resolve(itemID: "design:\(clock.id)", store: store) {
            #expect(found.id == clock.id && found.name == "My clock")
        } else {
            Issue.record("saved design not resolved")
        }
        #expect(WidgetPicker.resolve(itemID: "design:deleted", store: store) == .missingDesign)
        if case .template(let spec) = WidgetPicker.resolve(itemID: "template:mono.clock.digital", store: store) {
            #expect(spec.id == "mono.clock.digital")
        } else {
            Issue.record("template not resolved")
        }
    }
}
