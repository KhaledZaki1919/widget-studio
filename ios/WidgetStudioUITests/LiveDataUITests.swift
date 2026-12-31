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
        // The switch itself; a tap on the middle of a row does nothing.
        let knob = toggle.switches.firstMatch
        (knob.exists ? knob : toggle).tap()
        // One look at the screen can take ten seconds on GitHub's machines.
        let on = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == '1'"), object: toggle)
        guard XCTWaiter().wait(for: [on], timeout: 40) != .completed else { return }
        let notes = app.staticTexts.allElementsBoundByIndex.map { $0.label }.filter { $0.count > 30 }
        XCTFail("\(identifier) didn't switch on: value \(toggle.value ?? "-"), row \(toggle.frame), switch \(knob.exists ? "\(knob.frame)" : "-"), "
            + "screen \(app.windows.firstMatch.frame), notes \(notes)")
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

    // PROBE: what a tap on the switch does, near the bottom of the screen and in the middle. Removed when that is known.
    @MainActor
    private func probeSwitch(_ language: String) {
        let app = launch(language)
        openBatteryDesign(app)
        let toggle = app.switches["ax.editor.refresh.button"].firstMatch, undo = app.buttons["ax.editor.undo"]
        let began = Date()
        // An activity is written to the log at once, with the time.
        func say(_ text: String) { XCTContext.runActivity(named: text) { _ in } }
        func note(_ step: String) {
            let seen = toggle.exists
            say("PROBE \(language) \(Int(Date().timeIntervalSince(began)))s \(step): \(seen ? "value \(toggle.value ?? "-"), row \(toggle.frame)" : "gone"), undo \(undo.isEnabled)")
        }
        func rows() {
            for line in app.debugDescription.split(separator: "\n") where line.contains("ax.editor.") || line.contains("Switch") || line.contains("Sheet") || line.contains("Alert") {
                say("PROBE   \(line.trimmingCharacters(in: .whitespaces).prefix(170))")
            }
        }
        scrollEditor(to: toggle, in: app, down: 14)
        note("in reach")
        let knob = toggle.switches.firstMatch
        let ways: [(String, () -> Void)] = [
            ("tap", { knob.tap() }),
            ("press 0.15 s", { knob.press(forDuration: 0.15) }),
            ("drag", {
                let from = toggle.value as? String == "1" ? 0.8 : 0.2, to = 1 - from
                let left = knob.coordinate(withNormalizedOffset: CGVector(dx: language == "ar" ? to : from, dy: 0.5))
                left.press(forDuration: 0.1, thenDragTo: knob.coordinate(withNormalizedOffset: CGVector(dx: language == "ar" ? from : to, dy: 0.5)))
            }),
        ]
        for round in 1...4 {
            for (name, act) in ways {
                let before = toggle.value as? String
                act()
                note("round \(round), \(name), was \(before ?? "-")")
                if toggle.value as? String == before { sleep(8); note("  8 s later") }
            }
        }
        rows()
    }

    @MainActor
    func testProbeSwitchInArabic() { probeSwitch("ar") }

    @MainActor
    func testProbeSwitchInEnglish() { probeSwitch("en") }
}
