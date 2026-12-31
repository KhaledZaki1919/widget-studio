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

    /// The battery design in the editor.
    @MainActor
    private func openBatteryDesign(_ app: XCUIApplication) {
        let chip = app.buttons["ax.library.chip.tiles"]
        XCTAssertTrue(chip.waitForExistence(timeout: 15), "no tiles chip")
        let row = app.scrollViews["ax.library.chips"], screen = app.windows.firstMatch.frame
        for _ in 0..<12 where !screen.contains(chip.frame) {
            let left = chip.frame.minX > screen.midX
            row.coordinate(withNormalizedOffset: CGVector(dx: left ? 0.75 : 0.25, dy: 0.5))
                .press(forDuration: 0.05, thenDragTo: row.coordinate(withNormalizedOffset: CGVector(dx: left ? 0.35 : 0.65, dy: 0.5)), withVelocity: .slow, thenHoldForDuration: 0.3)
        }
        chip.tap()
        let template = app.buttons["ax.library.template.mono.battery.gauge"]
        XCTAssertTrue(template.waitForExistence(timeout: 10), "no battery template")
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
        reach(toggle, in: app, "\(identifier) isn't in the editor")
        XCTAssertEqual(toggle.value as? String, "0", "\(identifier) is on before anyone asked")
        // The switch itself; a tap on the middle of a row does nothing.
        let knob = toggle.switches.firstMatch
        (knob.exists ? knob : toggle).tap()
        let on = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == '1'"), object: toggle)
        XCTAssertEqual(XCTWaiter().wait(for: [on], timeout: 5), .completed, "\(identifier) didn't switch on")
    }

    @MainActor
    private func liveDataSection(_ language: String) {
        let app = launch(language)
        openBatteryDesign(app)
        switchOn("ax.editor.refresh.button", in: app)
        switchOn("ax.editor.refresh.updated", in: app)

        let sources = app.buttons["ax.editor.refresh.sources"]
        reach(sources, in: app, "no way to the sources")
        sources.tap()
        let back = app.navigationBars.buttons.element(boundBy: 0)
        XCTAssertTrue(sources.waitForNonExistence(timeout: 5), "the sources didn't open")
        back.tap()

        let battery = app.buttons["ax.editor.battery"]
        XCTAssertTrue(battery.waitForExistence(timeout: 5))
        reach(battery, in: app, "no way to the battery page")
        battery.tap()
        XCTAssertTrue(app.descendants(matching: .any)["ax.settings.battery.now"].firstMatch.waitForExistence(timeout: 10), "the battery page didn't open")
        XCTAssertTrue(app.descendants(matching: .any)["ax.settings.battery.state"].firstMatch.exists, "the charger isn't shown")
        app.navigationBars.buttons.element(boundBy: 0).tap()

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
        reach(toggle, in: app, "the section is gone after saving")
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
