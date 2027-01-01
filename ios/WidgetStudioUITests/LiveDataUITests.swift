import XCTest

/// Live Data & Refresh in the editor, the battery page and Widget Diagnostics & Performance (ADR-068), in both languages.
final class LiveDataUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        executionTimeAllowance = 900
    }

    @MainActor
    private func launch(_ language: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTesting", "-AppleLanguages", "(\(language))", "-AppleLocale", language == "ar" ? "ar_EG" : "en_US"]
        app.launch()
        return app
    }

    /// Scrolls the page until the element can be touched.
    @MainActor
    private func reach(_ element: XCUIElement, in app: XCUIApplication, _ message: String) {
        for _ in 0..<14 where !(element.exists && element.isHittable) { app.swipeUp() }
        XCTAssertTrue(element.exists && element.isHittable, message)
    }

    /// Back from a page of the editor. What is under the editor may still be in the tree, so only a button in reach counts.
    @MainActor
    private func back(_ app: XCUIApplication) {
        guard let button = app.navigationBars.buttons.allElementsBoundByIndex.first(where: { $0.isHittable }) else { return XCTFail("no way back") }
        button.tap()
    }

    /// The battery design in the editor. The chips above the gallery are topics.
    @MainActor
    private func openBatteryDesign(_ app: XCUIApplication) {
        let chip = app.buttons["ax.library.chip.battery"]
        XCTAssertTrue(chip.waitForExistence(timeout: 30), "no battery chip")
        let row = app.scrollViews["ax.library.chips"], screen = app.windows.firstMatch.frame
        for _ in 0..<12 where !screen.contains(chip.frame) {
            let left = chip.frame.minX > screen.midX
            row.coordinate(withNormalizedOffset: CGVector(dx: left ? 0.75 : 0.25, dy: 0.5))
                .press(forDuration: 0.05, thenDragTo: row.coordinate(withNormalizedOffset: CGVector(dx: left ? 0.35 : 0.65, dy: 0.5)), withVelocity: .slow, thenHoldForDuration: 0.3)
        }
        chip.tap()
        let template = app.buttons["ax.library.template.mono.battery.gauge"]
        _ = template.waitForExistence(timeout: 10)
        reach(template, in: app, "the battery template can't be reached")
        template.tap()
        let customize = app.buttons["ax.detail.customize"]
        XCTAssertTrue(customize.waitForExistence(timeout: 10), "no Customize button")
        customize.tap()
        XCTAssertTrue(app.textFields["ax.editor.name"].waitForExistence(timeout: 10), "the editor didn't open")
    }

    @MainActor
    private func switchOn(_ identifier: String, in app: XCUIApplication) {
        let toggle = app.switches[identifier].firstMatch
        scrollEditor(to: toggle, in: app, down: 14)
        XCTAssertEqual(toggle.value as? String, "0", "\(identifier) is on before anyone asked")
        let place = toggle.frame.minY
        // The switch itself, not its row, and moved as with a finger. GitHub's simulators are so loaded that a touch without
        // length is lost: of 8 each, 2 taps, 6 presses and 7 drags arrived at this very switch (job 164294655233). Again
        // only while it is still off; a second drag the same way never switches it off.
        let knob = toggle.switches.firstMatch
        XCTAssertTrue(knob.exists, "\(identifier) has no switch")
        for _ in 1...4 where toggle.value as? String != "1" {
            let middle = knob.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            let side: CGFloat = app.launchArguments.contains("(ar)") ? -1 : 1
            middle.withOffset(CGVector(dx: -18 * side, dy: 0)).press(forDuration: 0.15, thenDragTo: middle.withOffset(CGVector(dx: 20 * side, dy: 0)))
            let on = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == '1'"), object: toggle)
            _ = XCTWaiter().wait(for: [on], timeout: 15)
        }
        XCTAssertEqual(toggle.value as? String, "1", "\(identifier) didn't switch on")
        // What it adds to the design is listed below this section: the switch must not move away under the finger.
        XCTAssertEqual(toggle.frame.minY, place, accuracy: 2, "\(identifier) moved when it was switched on")
    }

    @MainActor
    private func liveDataSection(_ language: String) {
        let app = launch(language)
        openBatteryDesign(app)
        switchOn("ax.editor.refresh.button", in: app)
        switchOn("ax.editor.refresh.updated", in: app)

        let sources = app.buttons["ax.editor.refresh.sources"]
        scrollEditor(to: sources, in: app, down: 14)
        sources.tap()
        XCTAssertTrue(sources.waitForNonExistence(timeout: 10), "the sources didn't open")
        back(app)

        let battery = app.buttons["ax.editor.battery"]
        XCTAssertTrue(battery.waitForExistence(timeout: 10))
        scrollEditor(to: battery, in: app, down: 14)
        battery.tap()
        XCTAssertTrue(app.descendants(matching: .any)["ax.settings.battery.now"].firstMatch.waitForExistence(timeout: 10), "the battery page didn't open")
        XCTAssertTrue(app.descendants(matching: .any)["ax.settings.battery.state"].firstMatch.exists, "the charger isn't shown")
        back(app)

        let save = app.buttons["ax.editor.save"]
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        XCTAssertTrue(save.isEnabled, "the design with a refresh button can't be saved")
        save.tap()
        let design = app.descendants(matching: .any).matching(identifier: "ax.mywidgets.design").firstMatch
        XCTAssertTrue(design.waitForExistence(timeout: 10), "the design isn't in My widgets")

        // Opened again, the button is still there.
        design.tap()
        let toggle = app.switches["ax.editor.refresh.button"].firstMatch
        XCTAssertTrue(app.textFields["ax.editor.name"].waitForExistence(timeout: 10))
        scrollEditor(to: toggle, in: app, down: 14)
        XCTAssertEqual(toggle.value as? String, "1", "the refresh button wasn't saved")
    }

    @MainActor
    func testLiveDataSectionInEnglish() { liveDataSection("en") }

    @MainActor
    func testLiveDataSectionInArabic() { liveDataSection("ar") }

    @MainActor
    func testPerformanceScreenOpensAndCanBeShared() {
        let app = launch("ar")
        let tabs = app.tabBars.firstMatch
        XCTAssertTrue(tabs.waitForExistence(timeout: 15))
        tabs.buttons.element(boundBy: 4).tap()
        let version = app.descendants(matching: .any)["ax.settings.version"]
        reach(version, in: app, "no version row")
        version.press(forDuration: 1.2)
        let open = app.buttons["ax.diag.performance.open"]
        XCTAssertTrue(open.waitForExistence(timeout: 10), "no way to the performance screen")
        open.tap()
        XCTAssertTrue(app.collectionViews["ax.diag.performance"].waitForExistence(timeout: 10), "the performance screen didn't open")
        reach(app.buttons["ax.diag.performance.share"], in: app, "the report can't be shared")
    }
}
