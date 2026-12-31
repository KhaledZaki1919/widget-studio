import XCTest

/// A tracker from words to My widgets, with the canned provider (ADR-061, ADR-062): describe it, press it on the preview, go to
/// the next day, change its goal, save it, open it again.
final class TrackerUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        // The longest path of all UI tests: up to seventeen minutes on GitHub's slower machines.
        executionTimeAllowance = 1500
    }

    @MainActor
    func testATrackerFromWordsCanBeTriedAndEdited() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTesting", "-uiTestingStubAI", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()

        let create = app.buttons["ax.library.create"]
        XCTAssertTrue(create.waitForExistence(timeout: 15), "Create card missing in the Library")
        create.tap()
        let source = app.segmentedControls["ax.create.source"]
        XCTAssertTrue(source.waitForExistence(timeout: 10), "no choice between an image and a description")
        source.buttons["A description"].tap()
        let words = app.descendants(matching: .any).matching(identifier: "ax.create.words").firstMatch
        XCTAssertTrue(words.waitForExistence(timeout: 5), "no field for the description")
        words.tap()
        words.typeText("Count my water, 8 cups a day")

        let generate = app.buttons["ax.create.generate"]
        for _ in 0..<6 where !(generate.exists && generate.isHittable) { app.swipeUp() }
        XCTAssertTrue(generate.waitForExistence(timeout: 5) && generate.isEnabled, "Create widget is disabled after describing one")
        generate.tap()
        let allow = app.buttons["ax.create.consent.allow"]
        XCTAssertTrue(allow.waitForExistence(timeout: 10), "words are sent without asking")
        allow.tap()

        let save = app.buttons["ax.editor.save"]
        XCTAssertTrue(save.waitForExistence(timeout: 30), "editor didn't open with the result")

        // Two presses, the next day, then the end of the trial: the picture follows each.
        let trial = app.buttons["ax.editor.try.start"]
        scrollEditor(to: trial, in: app)
        trial.tap()
        let preview = app.descendants(matching: .any).matching(identifier: "ax.editor.preview").firstMatch
        // On the picture: the form below lists the same buttons by the same names, to edit them.
        func onPicture(_ label: String) -> XCUIElement {
            app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'ax.preview.tap.' AND label == %@", label)).element
        }
        let more = onPicture("One cup more"), less = onPicture("One cup less")
        XCTAssertTrue(more.waitForExistence(timeout: 5) && less.exists, "the widget's buttons can't be reached on the preview")
        let empty = preview.screenshot().pngRepresentation
        more.tap()
        let one = preview.screenshot().pngRepresentation
        XCTAssertNotEqual(empty, one, "a press on the preview changes nothing")
        less.tap()
        let next = app.buttons["ax.editor.try.nextDay"]
        scrollEditor(to: next, in: app)
        next.tap()
        let end = app.buttons["ax.editor.try.end"]
        scrollEditor(to: end, in: app)
        end.tap()
        XCTAssertTrue(trial.waitForExistence(timeout: 20), "the trial didn't end")

        // The goal, in the variable's own page.
        let cups = app.descendants(matching: .any).matching(identifier: "ax.editor.var.cups").firstMatch
        scrollEditor(to: cups, in: app)
        cups.tap()
        let field = app.textFields["ax.editor.var.goal"]
        XCTAssertTrue(field.waitForExistence(timeout: 10), "no goal to change")
        // A slow simulator can drop the first tap while the page is still sliding in.
        func isFocused() -> Bool { field.value(forKey: "hasKeyboardFocus") as? Bool ?? false }
        for _ in 0..<4 where !isFocused() {
            field.tap()
            let deadline = Date.now.addingTimeInterval(8)
            while !isFocused(), Date.now < deadline { RunLoop.current.run(until: Date.now.addingTimeInterval(0.5)) }
        }
        // As a person does it: to the end of the number, take it out, write the new one, return.
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5)).tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 3))
        field.typeText("10")
        XCTAssertEqual(field.value as? String, "10", "the goal's field while typing")
        field.typeText("\n")
        XCTAssertEqual(field.value as? String, "10", "the goal's field after return")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(save.waitForExistence(timeout: 20), "didn't return to the editor")
        XCTAssertTrue(cups.waitForExistence(timeout: 20), "the variable's row is gone")
        XCTAssertTrue(cups.label.split { !$0.isNumber }.contains("10"), "the new goal isn't on the row: \(cups.label)")
        save.tap()

        let row = app.descendants(matching: .any).matching(identifier: "ax.mywidgets.design").firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20), "the tracker isn't in My widgets")
        XCTAssertTrue(row.label.contains("Stub Water"), "row label is \(row.label)")
    }
}
