import Foundation
import Testing
@testable import WidgetKitCore

/// ADR-036: the portable design format; DesignSharingTest.kt reads the same fixture.
struct DesignSharingTests {
    func design() throws -> SavedDesign {
        var design = SavedDesign(name: "Trip", template: try #require(TemplateLibrary.template(id: "mono.countdown.trip")),
                                 fieldValues: ["line1": .localized(en: "ROME", ar: "روما")], theme: .light, colors: ["accent": "#FF0000"])
        design.clockFormat = .h24
        return design
    }

    @Test func designFileRoundTrip() throws {
        let original = try design()
        let data = DesignSharing.encode(original, image: Data([1, 2, 3]))
        let (copy, image) = try DesignSharing.decode(data)
        #expect(copy.id != original.id)
        #expect(copy.name == "Trip" && copy.spec == original.spec && copy.fieldValues == original.fieldValues)
        #expect(copy.theme == .light && copy.colors == ["accent": "#FF0000"] && copy.clockFormat == .h24)
        #expect(copy.templateID == "mono.countdown.trip")
        #expect(image == Data([1, 2, 3]))
    }

    @Test func qrRoundTrip() throws {
        let original = try design()
        let text = try DesignSharing.qrText(original)
        #expect(text.hasPrefix("WS1:") && text.utf8.count <= DesignSharing.qrLimit)
        let (copy, image) = try DesignSharing.decodeQR(text)
        #expect(copy.spec == original.spec && image == nil)
        #expect(throws: DesignSharing.ImportError.notWidgetStudio) { try DesignSharing.decodeQR("hello") }
    }

    @Test func backupRoundTripAndSkipsInvalid() throws {
        let one = try design()
        var two = try design()
        two.name = "Two"
        let data = DesignSharing.backup([one, two]) { $0.name == "Two" ? Data([9]) : nil }
        let restored = try DesignSharing.restore(data)
        #expect(restored.designs.map(\.0.name) == ["Trip", "Two"])
        #expect(restored.designs[1].1 == Data([9]) && restored.skipped == 0)
        // A design file restores as one design.
        #expect(try DesignSharing.restore(DesignSharing.encode(one, image: nil)).designs.count == 1)
        #expect(throws: DesignSharing.ImportError.notWidgetStudio) { try DesignSharing.restore(Data("{}".utf8)) }
    }

    /// Written by Android (DesignSharingTest.kt makes the same bytes' structure): the formats agree.
    @Test func readsTheSharedFixture() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/Sharing/design.json")
        let (design, _) = try DesignSharing.decode(try Data(contentsOf: url))
        #expect(design.name == "Fixture" && design.spec.id == "fixture.sharing")
        #expect(design.fieldValues["title"] == .localized(en: "Hello", ar: "مرحبا"))
    }
}
