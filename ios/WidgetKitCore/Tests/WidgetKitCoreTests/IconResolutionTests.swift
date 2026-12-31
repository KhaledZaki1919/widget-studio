import Testing
@testable import WidgetKitCore

struct IconResolutionTests {
    @Test func unresolvedValuesNeverBecomeQuestionMarks() {
        for name in ["questionmark", "questionmark.square", "?", "", "{{field.icon}}", "notarealsymbol"] {
            #expect(IconRendering.symbol(name) == nil)
        }
        #expect(IconRendering.resolve("--", binding: "{{media.symbol}}") == "music.note")
        #expect(IconRendering.resolve("--", binding: "{{volume.symbol}}") == "speaker")
        #expect(IconRendering.resolve("--", binding: "{{weather.symbol}}") == "cloud")
        #expect(IconRendering.resolve("--", binding: "{{battery.symbol}}") == nil)
        #expect(IconRendering.resolve("bluetooth", binding: "bluetooth") == "bluetooth")
    }

    /// A name on the list that the system doesn't know would draw nothing, or only its parent (ADR-059).
    @Test func everyAllowedSymbolExists() {
        for name in Icons.whitelist.keys.sorted() where name != "bluetooth" {
            #expect(IconRendering.exists(name), "\(name)")
        }
    }
}
