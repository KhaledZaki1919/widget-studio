import Foundation
import Testing
@testable import WidgetKitCore

/// What the prompt teaches about trackers is what the engine does (ADR-059): every variable, command, formula and reading it
/// shows must work, and every one the engine has must be taught.
struct PromptContractTests {
    private var section: String {
        let text = WidgetPrompt.prompt(WidgetPrompt.version)
        let start = text.range(of: "# Local trackers and habits")?.upperBound ?? text.startIndex
        let end = text.range(of: "\n# ", range: start..<text.endIndex)?.lowerBound ?? text.endIndex
        return String(text[start..<end])
    }

    private var code: [String] {
        section.components(separatedBy: "`").enumerated().filter { $0.offset % 2 == 1 }.map(\.element)
    }

    @Test func everyReadingAndOperatorIsTaught() {
        let words = Set(code.flatMap { $0.split(separator: " ").map(String.init) })
        for reading in StateReading.kinds.keys where !reading.isEmpty && !["day1", "day2", "day3", "day4", "day5"].contains(reading) {
            #expect(words.contains("." + reading), "the prompt never mentions .\(reading)")
        }
        for name in words where name.hasPrefix(".") { #expect(StateReading.kinds[String(name.dropFirst())] != nil, "\(name) is not a reading") }
        for operation in StateMath.operations.keys { #expect(words.contains(operation), "the prompt never mentions \(operation)") }
        for reset in StateVariable.Reset.allCases { #expect(words.contains(reset.rawValue)) }
        for start in StateVariable.WeekStart.allCases { #expect(words.contains(start.rawValue)) }
        for kind in StateVariable.Kind.allCases where kind != .number { #expect(section.contains("\"type\": \"\(kind.rawValue)\""), "\(kind)") }
    }

    @Test func everyExampleWorks() throws {
        let variables = try code.filter { $0.hasPrefix("{\"key\"") }.map { text -> StateVariable in
            let whole = text.replacingOccurrences(of: ", …]", with: ", {\"en\": \"Okay\", \"ar\": \"عادي\"}]")
            return try JSONDecoder().decode(StateVariable.self, from: Data(whole.utf8))
        }
        #expect(variables.map(\.key) == ["cups", "walk", "mood", "focus", "watered", "pending", "doneShare"])
        let commands = code.filter { text in
            [" += ", " -= ", " = "].contains { text.contains($0) } || ["toggle ", "next ", "previous ", "start ", "stop ", "reset "].contains { text.hasPrefix($0) } || text == "undo"
        }
        #expect(commands.count >= 12)
        for command in commands { #expect(StateProgram(command) != nil, "\(command)") }
        let formulas = code.filter { text in
            text.contains(" ") && !text.contains("else") && StateMath.operations.keys.contains { text.hasPrefix($0 + " ") }
                && !text.split(separator: " ").allSatisfy { StateMath.operations[String($0)] != nil }
        }
        #expect(formulas.count >= 2)
        for formula in formulas { #expect(StateMath.parse(formula) != nil, "\(formula)") }
        for symbol in ["checkmark.circle.fill", "circle", "flame.fill"] { #expect(code.contains(symbol) && Icons.isAllowed(symbol)) }
    }

    /// The row the prompt says to copy goes through the importer as it is, needs no repair and works.
    @Test func theHabitRowWorks() throws {
        let start = try #require(section.range(of: "```json\n")), end = try #require(section.range(of: "\n```", range: start.upperBound..<section.endIndex))
        let row = String(section[start.upperBound..<end.lowerBound])
        let reply = """
            {"specVersion": 2, "inventory": [], "wiring": [], "name": {"en": "Walk", "ar": "المشي"}, "family": "large", "theme": "dark",
             "card": {"shape": "roundedRect", "cornerRadius": 28}, "palette": {"bg": "#10231A", "fg": "#F1F6FB", "accent": "#7DDC9A"},
             "background": {"type": "solid", "color": "@bg"}, "state": [{"key": "walk", "type": "flag", "reset": "daily"}],
             "fields": [{"key": "walkName", "type": "text", "label": {"en": "Name", "ar": "الاسم"}, "default": {"en": "Walking", "ar": "المشي"}}],
             "layers": \(row)}
            """
        let widget = try ExternalAI.importWidget(reply)
        #expect(widget.layout == .clean && widget.autoWired.isEmpty)
        #expect(TrackerPress.pressed(widget.spec, language: "ar", taps: 1, history: true).problems.isEmpty)
        let layers = try JSONDecoder().decode(JSONValue.self, from: Data(row.utf8))
        #expect(AIStackRepair.layers(layers) == layers)
    }

    /// Both tasks without an image exist, and the external instructions ask what to remember.
    @Test func theOtherTasksAreThere() {
        #expect(WidgetPrompt.describe.contains("there is no image") && WidgetPrompt.edit.contains("<current_spec>"))
        #expect(ExternalAI.instructions(options: GenerationOptions()).contains("What the widget should remember by itself"))
        #expect(!WidgetPrompt.system.contains("$ICONS$") && WidgetPrompt.system.contains("cup.and.saucer.fill"))
    }
}
