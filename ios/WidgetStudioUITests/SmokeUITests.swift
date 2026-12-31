import XCTest

/// Simulator smoke test (brief §9): the app launches in both languages and Diagnostics opens.
final class SmokeUITests: XCTestCase {
    /// Select mode sends designs as one file, and My widgets leads to the backup screen (ADR-047).
    @MainActor
    func testShareSelectionAndBackup() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTesting", "-uiTestingSeedDesigns", "-AppleLanguages", "(en)"]
        app.launch()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 15))
        app.tabBars.firstMatch.buttons.element(boundBy: 1).tap()
        let select = app.buttons["ax.mywidgets.select"]
        XCTAssertTrue(select.waitForExistence(timeout: 5))
        select.tap()
        XCTAssertFalse(app.buttons["ax.mywidgets.shareMany"].isEnabled, "Share is on with nothing selected")
        let cards = app.buttons.matching(identifier: "ax.mywidgets.design")
        cards.element(boundBy: 0).tap()
        cards.element(boundBy: 1).tap()
        XCTAssertTrue(app.buttons["ax.mywidgets.shareMany"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["ax.mywidgets.shareMany"].isHittable && app.buttons["ax.mywidgets.deleteMany"].isHittable)
        select.tap()
        app.buttons["ax.mywidgets.add"].tap()
        let backup = app.buttons["ax.mywidgets.backup"]
        XCTAssertTrue(backup.waitForExistence(timeout: 5))
        backup.tap()
        XCTAssertTrue(app.buttons["ax.share.backup.export"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["ax.share.backup.import"].exists)
    }

    @MainActor
    func testRepeatedBatchSelection() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTesting", "-uiTestingSeedDesigns", "-AppleLanguages", "(en)"]
        app.launch()
        let tabs = app.tabBars.firstMatch
        XCTAssertTrue(tabs.waitForExistence(timeout: 15))
        tabs.buttons.element(boundBy: 1).tap()
        let cards = app.buttons.matching(identifier: "ax.mywidgets.design")
        for round in 1...2 {
            let select = app.buttons["ax.mywidgets.select"]
            XCTAssertTrue(select.waitForExistence(timeout: 5))
            select.tap()
            cards.element(boundBy: 0).tap()
            cards.element(boundBy: 1).tap()
            app.buttons["ax.mywidgets.deleteMany"].tap()
            // iOS 26 exposes the sheet control and its nested button with the same identifier; iOS 17 gives a dialog's
            // button no identifier at all, only its words.
            let named = NSPredicate(format: "identifier == %@ OR label == %@", "ax.mywidgets.deleteMany.confirm", "Delete design")
            let confirm = app.sheets.firstMatch.buttons.matching(named).firstMatch
            guard confirm.waitForExistence(timeout: 5) else {
                let tree = app.debugDescription.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
                let shown = tree.filter { ["Sheet", "Alert", "Popover", "Window", "Button", "Dialog"].contains(where: $0.hasPrefix) || $0.contains("Delete") }
                return XCTFail("round \(round): no delete dialog among the sheets (\(app.sheets.count));\n" + shown.prefix(60).joined(separator: "\n"))
            }
            confirm.tap()
            XCTAssertTrue(confirm.waitForNonExistence(timeout: 5))
            XCTAssertTrue(app.buttons["ax.mywidgets.undo"].waitForExistence(timeout: 5))
        }
        XCTAssertTrue(app.descendants(matching: .any)["ax.mywidgets.empty"].waitForExistence(timeout: 5))
    }

    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func launch(language: String) -> XCUIApplication {
        let app = XCUIApplication()
        // -uiTesting: start without saved designs.
        app.launchArguments = ["-uiTesting", "-AppleLanguages", "(\(language))", "-AppleLocale", language == "ar" ? "ar_EG" : "en_US"]
        app.launch()
        return app
    }

    /// Diagnostics is hidden (M6): Settings → long-press the version row.
    @MainActor
    func openDiagnostics(_ app: XCUIApplication) {
        let tabs = app.tabBars.firstMatch
        XCTAssertTrue(tabs.waitForExistence(timeout: 15), "tab bar not found")
        tabs.buttons.element(boundBy: 4).tap()
        let version = app.descendants(matching: .any)["ax.settings.version"]
        for _ in 0..<12 where !(version.exists && version.isHittable) {
            app.swipeUp()
        }
        XCTAssertTrue(version.waitForExistence(timeout: 5), "version row not found in Settings")
        version.press(forDuration: 1.2)
    }

    @MainActor
    private func opensDiagnostics(language: String) {
        let app = launch(language: language)
        openDiagnostics(app)
        XCTAssertTrue(app.collectionViews["ax.diag.list"].waitForExistence(timeout: 10))
        // List cells exist only on screen, so scroll down to the App Group button.
        let write = app.buttons["ax.diag.writeValue"]
        // Signing sections (app + widget) sit above it since ADR-012.
        for _ in 0..<14 where !write.exists {
            app.collectionViews["ax.diag.list"].swipeUp()
        }
        XCTAssertTrue(write.waitForExistence(timeout: 5))
        write.tap()
    }

    /// Category chips scroll sideways: drag the row slowly (a swipe flings past the chip) toward it.
    @MainActor
    func revealChip(_ chip: XCUIElement, in app: XCUIApplication) {
        XCTAssertTrue(chip.waitForExistence(timeout: 15), "chip not found")
        let row = app.scrollViews["ax.library.chips"]
        let screen = app.windows.firstMatch.frame
        for _ in 0..<10 where !screen.contains(chip.frame) {
            let left = chip.frame.minX > screen.midX
            let start = row.coordinate(withNormalizedOffset: CGVector(dx: left ? 0.75 : 0.25, dy: 0.5))
            let end = row.coordinate(withNormalizedOffset: CGVector(dx: left ? 0.35 : 0.65, dy: 0.5))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.3)
        }
    }

    /// The library filters by category and opens a template's detail with every supported size.
    @MainActor
    private func browsesLibrary(language: String) {
        let app = launch(language: language)
        let chip = app.buttons["ax.library.chip.prayer"]
        revealChip(chip, in: app)
        chip.tap()
        let template = app.buttons["ax.library.template.mono.prayer.day"]
        XCTAssertTrue(template.waitForExistence(timeout: 10), "prayer-day template not found after the chip")
        // Other categories are hidden while a chip is selected.
        XCTAssertFalse(app.buttons["ax.library.template.mono.clock.analog"].exists, "time templates still shown")
        template.tap()
        let medium = app.descendants(matching: .any)["ax.detail.preview.medium"]
        XCTAssertTrue(medium.waitForExistence(timeout: 10), "medium preview missing in detail")
        let large = app.descendants(matching: .any)["ax.detail.preview.large"]
        for _ in 0..<4 where !large.exists { app.swipeUp() }
        XCTAssertTrue(large.exists, "large preview missing in detail")
        // ADR-037: the medium template also has its own small layout.
        XCTAssertTrue(app.descendants(matching: .any)["ax.detail.preview.small"].exists, "small layout missing in detail")
    }

    /// M3: Customize a template, rename it, save, and find it in My widgets.
    @MainActor
    private func customizesAndSaves(language: String, name: String) {
        let app = launch(language: language)
        let chip = app.buttons["ax.library.chip.weather"]
        revealChip(chip, in: app)
        chip.tap()
        let template = app.buttons["ax.library.template.mono.weather.forecast"]
        XCTAssertTrue(template.waitForExistence(timeout: 10), "forecast template not found")
        template.tap()
        let customize = app.buttons["ax.detail.customize"]
        XCTAssertTrue(customize.waitForExistence(timeout: 10), "Customize button not found")
        customize.tap()

        let field = app.textFields["ax.editor.name"]
        XCTAssertTrue(field.waitForExistence(timeout: 10), "name field not found in the editor")
        field.tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 40))
        field.typeText(name)
        let save = app.buttons["ax.editor.save"]
        XCTAssertTrue(save.isEnabled, "Save is disabled for a fresh design")
        save.tap()

        // Save switches to My widgets.
        let row = app.descendants(matching: .any).matching(identifier: "ax.mywidgets.design").firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "saved design not in My widgets")
        XCTAssertTrue(row.label.contains(name), "row label is \(row.label)")
        XCTAssertFalse(app.descendants(matching: .any)["ax.mywidgets.empty"].exists, "empty state still shown")
    }

    /// ADR-042: a home design marked as a Lock Screen widget in the editor lands in that section, and comes back.
    @MainActor
    func testEditorMovesADesignToTheLockScreen() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTesting", "-uiTestingSeedDesigns", "-AppleLanguages", "(en)"]
        app.launch()
        let tabs = app.tabBars.firstMatch
        XCTAssertTrue(tabs.waitForExistence(timeout: 15))
        tabs.buttons.element(boundBy: 1).tap()
        let cards = app.buttons.matching(identifier: "ax.mywidgets.design")
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 10))
        let total = cards.count
        let place = app.segmentedControls["ax.mywidgets.place"]

        func setPlace(_ index: Int) {
            cards.firstMatch.tap()
            let picker = app.segmentedControls["ax.editor.place"]
            XCTAssertTrue(picker.waitForExistence(timeout: 10), "Home / Lock Screen choice missing in the editor")
            picker.buttons.element(boundBy: index).tap()
            XCTAssertEqual(app.segmentedControls["ax.editor.place.shape"].waitForExistence(timeout: 3), index == 1)
            let tap = app.descendants(matching: .any)["ax.editor.tap"].firstMatch
            XCTAssertEqual(tap.waitForExistence(timeout: 3), index == 1, "On tap belongs to Lock Screen widgets")
            if index == 1 {
                // ADR-043, ADR-044: the tap opens what is picked here.
                tap.tap()
                let camera = app.buttons["ax.editor.tap.camera.open"]
                XCTAssertTrue(camera.waitForExistence(timeout: 10), "the app list is missing")
                camera.tap()
                XCTAssertTrue(app.staticTexts["Open the camera"].waitForExistence(timeout: 10), "the picked app is not shown")
            }
            let save = app.buttons["ax.editor.save"]
            XCTAssertTrue(save.isEnabled, "Save is disabled after the move")
            save.tap()
        }

        setPlace(1)
        XCTAssertTrue(place.waitForExistence(timeout: 10))
        XCTAssertTrue(place.buttons.element(boundBy: 2).isSelected, "My widgets did not open the Lock Screen section")
        XCTAssertEqual(cards.count, 1)
        setPlace(0)
        XCTAssertTrue(place.waitForExistence(timeout: 10))
        XCTAssertTrue(place.buttons.element(boundBy: 1).isSelected, "My widgets did not go back to the Home Screen section")
        XCTAssertGreaterThanOrEqual(cards.count, min(total, 2))
    }

    /// M4: the Settings tab shows units, prayer method, step goal and the permissions.
    @MainActor
    func testSettingsTabInArabic() {
        let app = launch(language: "ar")
        let tabs = app.tabBars.firstMatch
        XCTAssertTrue(tabs.waitForExistence(timeout: 15), "tab bar not found")
        tabs.buttons.element(boundBy: 4).tap()
        XCTAssertTrue(app.descendants(matching: .any)["ax.settings.units"].waitForExistence(timeout: 10), "units picker missing")
        XCTAssertTrue(app.descendants(matching: .any)["ax.settings.method"].exists, "prayer method missing")
        // The list only builds rows near the screen, and this one is below the fold on some iPhones.
        let stepGoal = app.descendants(matching: .any)["ax.settings.stepGoal"]
        for _ in 0..<5 where !stepGoal.exists { app.swipeUp() }
        XCTAssertTrue(stepGoal.exists, "step goal missing")
    }

    @MainActor
    func testCustomizeSaveShowsInMyWidgetsInEnglish() {
        customizesAndSaves(language: "en", name: "Forecast EN")
    }

    @MainActor
    func testCustomizeSaveShowsInMyWidgetsInArabic() {
        customizesAndSaves(language: "ar", name: "Forecast AR")
    }

    @MainActor
    func testBrowsesLibraryInEnglish() {
        browsesLibrary(language: "en")
    }

    @MainActor
    func testBrowsesLibraryInArabic() {
        browsesLibrary(language: "ar")
    }

    /// The test designs gallery (now under Diagnostics) renders specs in both languages.
    @MainActor
    func testTestDesignsRenderInBothLanguages() {
        let app = launch(language: "en")
        openDiagnostics(app)
        let link = app.buttons["ax.diag.testSpecs"]
        XCTAssertTrue(link.waitForExistence(timeout: 10))
        link.tap()
        XCTAssertTrue(app.collectionViews["ax.specs.list"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)["ax.specs.preview.test.clock.digital"].waitForExistence(timeout: 10))
        app.buttons["العربية"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["ax.specs.preview.test.clock.digital"].waitForExistence(timeout: 10))
    }

    @MainActor
    func testOpensDiagnosticsInArabic() {
        opensDiagnostics(language: "ar")
    }

    @MainActor
    func testOpensDiagnosticsInEnglish() {
        opensDiagnostics(language: "en")
    }
}
