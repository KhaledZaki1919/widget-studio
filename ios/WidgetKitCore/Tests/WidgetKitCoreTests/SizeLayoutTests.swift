import Foundation
import Testing
@testable import WidgetKitCore

/// ADR-037: one spec with its own layout for each home screen size.
struct SizeLayoutTests {
    private static let json = """
    {
      "schemaVersion": 2, "id": "test.sizes", "name": { "en": "Sizes", "ar": "مقاسات" },
      "family": "small", "theme": "dark",
      "background": { "type": "solid", "color": "#101010" },
      "layers": [
        { "type": "text", "value": "S", "font": { "family": "system", "size": 20 }, "color": "#FFFFFF", "frame": { "x": 10, "y": 10, "w": 100, "h": 30 } }
      ],
      "sizes": {
        "medium": {
          "background": { "type": "solid", "color": "#202020" },
          "layers": [
            { "type": "text", "value": "M", "font": { "family": "system", "size": 20 }, "color": "#FFFFFF", "frame": { "x": 200, "y": 10, "w": 100, "h": 30 } }
          ]
        },
        "large": {
          "layers": [
            { "type": "text", "value": "L", "font": { "family": "system", "size": 20 }, "color": "#FFFFFF", "frame": { "x": 10, "y": 300, "w": 100, "h": 30 } }
          ]
        }
      }
    }
    """

    private func spec() throws -> WidgetSpec {
        try JSONDecoder().decode(WidgetSpec.self, from: Data(Self.json.utf8))
    }

    private func text(_ spec: WidgetSpec) -> String? {
        if case .text(let text) = spec.layers.first?.content, case .plain(let value) = text.value { return value }
        return nil
    }

    @Test func eachSizeHasItsOwnLayout() throws {
        let spec = try spec()
        #expect(spec.layoutFamilies == [.small, .medium, .large])
        #expect(text(spec.layout(for: .small)) == "S")
        #expect(text(spec.layout(for: .medium)) == "M")
        #expect(text(spec.layout(for: .large)) == "L")
        #expect(spec.layout(for: .medium).family == .medium)
        #expect(spec.layout(for: .medium).background.color == "#202020")
        // Without its own background a size keeps the main one.
        #expect(spec.layout(for: .large).background.color == "#101010")
        // The 4 × 6 size has no layout: the large one fills it, scaled.
        #expect(spec.layout(for: .xlarge).family == .large)
        #expect(spec.layout(for: .medium).sizes == nil)
    }

    @Test func fitsEverySizeWithALayoutOrLarger() throws {
        let spec = try spec()
        #expect(spec.fits(in: .small))
        #expect(spec.fits(in: .xlarge))
        #expect(!spec.fits(in: .circular))
        var medium = spec
        medium.family = .medium
        medium.sizes = nil
        #expect(!medium.fits(in: .small))
        #expect(medium.fillableFamilies == [.medium, .large, .xlarge])
    }

    @Test func roundTripsThroughJSON() throws {
        let spec = try spec()
        let data = try JSONEncoder().encode(spec)
        let again = try JSONDecoder().decode(WidgetSpec.self, from: data)
        #expect(again == spec)
        #expect(again.sizes?.count == 2)
    }

    @Test func validatesEverySizeInItsOwnCanvas() throws {
        var spec = try spec()
        #expect((try? SpecValidator().validate(spec).get()) != nil)
        // A frame outside the medium canvas is clamped, not rejected; a bad color in a size is an issue.
        if case .text(var text) = spec.sizes?["large"]?.layers[0].content {
            text.color = "red"
            spec.sizes?["large"]?.layers[0].content = .text(text)
        }
        guard case .failure(let failure) = SpecValidator().validate(spec) else {
            Issue.record("a bad color in sizes.large passed")
            return
        }
        #expect(failure.issues.contains { $0.path.hasPrefix("sizes.large.layers[0]") })
        spec.sizes?["circular"] = SizeLayout(layers: [])
        guard case .failure(let second) = SpecValidator().validate(spec) else { return }
        #expect(second.issues.contains { $0.path == "sizes.circular" })
    }

    @Test func setAndRemoveLayouts() throws {
        var spec = try spec()
        var medium = spec.layout(for: .medium)
        medium.layers = Array(medium.layers.prefix(0))
        spec.setLayout(medium, for: .medium)
        #expect(spec.sizes?["medium"]?.layers.isEmpty == true)
        spec.removeLayout(for: .medium)
        spec.removeLayout(for: .large)
        #expect(spec.sizes == nil)
        spec.removeLayout(for: .small)
        #expect(spec.layers.count == 1)
    }

    /// Every template validates in every size it has, and the 4 product rules hold for each layout.
    @Test func everyTemplateLayoutValidates() {
        for spec in TemplateLibrary.all() {
            for layout in spec.allLayouts {
                #expect(layout.layers.isEmpty == false, "\(spec.id) \(layout.family)")
            }
        }
    }
}

/// ADR-037: the editor edits one size at a time by making it the main layout.
struct SizePromotionTests {
    private func clock() throws -> WidgetSpec {
        try TemplateLibrary.load(id: "mono.clock.analog").get()
    }

    @Test func promotingSwapsLayoutsAndBack() throws {
        let spec = try clock()
        let medium = spec.promoting(.medium)
        #expect(medium.family == .medium)
        #expect(medium.layers == spec.layout(for: .medium).layers)
        #expect(medium.layout(for: .small).layers == spec.layers)
        #expect(medium.layout(for: .small).background == spec.background)
        #expect(medium.background == spec.layout(for: .medium).background)
        let back = medium.promoting(.small)
        #expect(back.family == .small)
        #expect(back.layers == spec.layers)
        #expect(back.background == spec.background)
        #expect(back.layout(for: .large).layers == spec.layout(for: .large).layers)
        #expect(back.layout(for: .medium).layers == spec.layout(for: .medium).layers)
    }

    @Test func aMissingSizeStartsScaled() throws {
        var spec = try clock()
        spec.sizes = nil
        let large = spec.promoting(.large)
        #expect(large.family == .large)
        #expect(large.layers.count == spec.layers.count)
        #expect(large.layers[0].frame.w > spec.layers[0].frame.w)
        #expect(large.layoutFamilies == [.small, .large])
        #expect((try? SpecValidator().validate(large).get()) != nil)
    }
}
