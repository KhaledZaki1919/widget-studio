import XCTest

/// A tracker from words to My widgets, with the canned provider (ADR-061, ADR-062): describe it, press it on the preview, go to
/// the next day, change its goal, save it, open it again.
final class TrackerUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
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
        scroll(to: trial, in: app)
        trial.tap()
        let preview = app.descendants(matching: .any).matching(identifier: "ax.editor.preview").firstMatch
        let more = app.buttons["One cup more"], less = app.buttons["One cup less"]
        for _ in 0..<8 where !(more.exists && more.isHittable) { app.swipeDown() }
        XCTAssertTrue(more.waitForExistence(timeout: 5) && less.exists, "the widget's buttons can't be reached on the preview")
        let empty = preview.screenshot().pngRepresentation
        more.tap()
        let one = preview.screenshot().pngRepresentation
        XCTAssertNotEqual(empty, one, "a press on the preview changes nothing")
        less.tap()
        let next = app.buttons["ax.editor.try.nextDay"]
        scroll(to: next, in: app)
        next.tap()
        let end = app.buttons["ax.editor.try.end"]
        scroll(to: end, in: app)
        end.tap()
        XCTAssertTrue(trial.waitForExistence(timeout: 5), "the trial didn't end")

        // The goal, in the variable's own page.
        let cups = app.descendants(matching: .any).matching(identifier: "ax.editor.var.cups").firstMatch
        scroll(to: cups, in: app)
        cups.tap()
        let goal = app.descendants(matching: .any).matching(identifier: "ax.editor.var.goal").firstMatch
        XCTAssertTrue(goal.waitForExistence(timeout: 10), "no goal to change")
        let field = goal.elementType == .textField ? goal : goal.textFields.firstMatch
        field.tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 4) + "10\n")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(save.waitForExistence(timeout: 10), "didn't return to the editor")
        save.tap()

        let row = app.descendants(matching: .any).matching(identifier: "ax.mywidgets.design").firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "the tracker isn't in My widgets")
        XCTAssertTrue(row.label.contains("Stub Water"), "row label is \(row.label)")
    }

    @MainActor
    private func scroll(to element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<10 where !(element.exists && element.isHittable) { app.swipeUp() }
        XCTAssertTrue(element.exists, "\(element) not found")
    }
}
