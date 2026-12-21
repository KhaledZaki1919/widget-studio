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
}
