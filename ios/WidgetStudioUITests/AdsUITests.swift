import XCTest

/// Ads (ADR-054) in the running app, with stand-ins that need no network. The live test asks Google for its test ads.
final class AdsUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor
    private func launch(language: String = "en", membership: String? = "free", _ extra: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTesting", "-uiTestingSampleData", "-uiTestingStubAI",
                               "-AppleLanguages", "(\(language))", "-AppleLocale", language == "ar" ? "ar_EG" : "en_US"]
        if let membership { app.launchArguments += ["-uiTestingMembership", membership] }
        app.launchArguments += extra
        app.launch()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 20))
        return app
    }

    @MainActor
    private func snap(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    private func ad(_ app: XCUIApplication) -> XCUIElement { app.descendants(matching: .any)["ax.ads.native"].firstMatch }

    @MainActor
    private func scroll(_ app: XCUIApplication, to element: XCUIElement, swipes: Int = 8) -> Bool {
        for _ in 0..<swipes {
            if element.exists { return true }
            app.swipeUp()
        }
        return element.waitForExistence(timeout: 2)
    }

    /// Opens a Pro template from the gallery's Pro filter.
    @MainActor
    private func openProTemplate(_ app: XCUIApplication) {
        app.segmentedControls["ax.library.plan"].buttons.element(boundBy: 2).tap()
        let card = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'ax.library.template.pro.'")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        card.tap()
        XCTAssertTrue(app.buttons["ax.detail.customize"].waitForExistence(timeout: 10))
    }

    @MainActor
    func testGalleryShowsLabeledAdsToFreeUsersOnly() {
        for language in ["en", "ar"] {
            let app = launch(language: language, ["-uiTestingAds"])
            XCTAssertTrue(scroll(app, to: ad(app)))
            XCTAssertTrue(app.staticTexts[language == "ar" ? "إعلان" : "Ad"].exists)
            snap("ads-gallery-\(language)")
            app.terminate()
        }
        for membership in ["yearly", "lifetime"] {
            let app = launch(membership: membership, ["-uiTestingAds"])
            XCTAssertFalse(scroll(app, to: ad(app), swipes: 5), "\(membership) sees an ad")
            openProTemplate(app)
            XCTAssertFalse(app.buttons["ax.ads.reward"].exists)
            app.terminate()
        }
    }

    /// A blocker, no fill or no network: the gallery is as if there were no ads.
    @MainActor
    func testNoFillLeavesNoTrace() {
        let app = launch(["-uiTestingAds", "-uiTestingNoFill"])
        XCTAssertFalse(scroll(app, to: ad(app), swipes: 5))
        app.terminate()
        let again = launch(["-uiTestingAds", "-uiTestingNoFill"])
        openProTemplate(again)
        again.buttons["ax.ads.reward"].tap()
        XCTAssertTrue(again.alerts.firstMatch.waitForExistence(timeout: 5))
        again.alerts.buttons["Watch the ad"].tap()
        XCTAssertTrue(again.alerts["No ad right now"].waitForExistence(timeout: 10))
        again.alerts.buttons.firstMatch.tap()
        XCTAssertTrue(again.buttons["ax.detail.customize"].isHittable)
    }

    @MainActor
    func testRewardOpensTheTemplateOnlyWhenEarned() {
        let skipped = launch(["-uiTestingAds", "-uiTestingSkipReward"])
        openProTemplate(skipped)
        skipped.buttons["ax.ads.reward"].tap()
        XCTAssertTrue(skipped.alerts.buttons["Watch the ad"].waitForExistence(timeout: 5))
        snap("ads-reward-offer")
        skipped.alerts.buttons["Watch the ad"].tap()
        XCTAssertTrue(skipped.alerts["The ad wasn't finished"].waitForExistence(timeout: 10))
        skipped.alerts.buttons.firstMatch.tap()
        XCTAssertFalse(skipped.staticTexts["ax.ads.open"].exists)
        skipped.terminate()

        let app = launch(["-uiTestingAds"])
        openProTemplate(app)
        app.buttons["ax.ads.reward"].tap()
        XCTAssertTrue(app.alerts.buttons["Watch the ad"].waitForExistence(timeout: 5))
        app.alerts.buttons["Watch the ad"].tap()
        XCTAssertTrue(app.staticTexts["ax.ads.open"].waitForExistence(timeout: 10))
        snap("ads-reward-open")
        // It opens the editor, not the paywall.
        app.buttons["ax.detail.customize"].tap()
        XCTAssertFalse(app.buttons["ax.pro.buy"].waitForExistence(timeout: 3))
    }

    @MainActor
    func testInterstitialComesOnTheWayBackOnly() {
        let app = launch(["-uiTestingAds", "-uiTestingInterstitial"])
        openProTemplate(app)
        Thread.sleep(forTimeInterval: 2)
        XCTAssertFalse(app.alerts["Test interstitial"].exists)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.alerts["Test interstitial"].waitForExistence(timeout: 5))
        app.alerts.buttons["Close"].tap()
        // One per session.
        openProTemplate(app)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertFalse(app.alerts["Test interstitial"].waitForExistence(timeout: 3))
    }

    @MainActor
    func testAdsAreOffByDefault() {
        let app = launch([])
        XCTAssertFalse(scroll(app, to: ad(app), swipes: 4))
        app.tabBars.firstMatch.buttons.element(boundBy: 4).tap()
        XCTAssertFalse(app.descendants(matching: .any)["ax.settings.adPrivacy"].waitForExistence(timeout: 2))
    }

    /// Google's SDK, consent and test units over the network. Whether an ad arrives isn't up to the app, so without one
    /// it only checks that the gallery goes on; the screenshot shows which it was.
    @MainActor
    func testLiveTestAds() throws {
        let app = launch(["-uiTestingLiveAds"])
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let tracking = springboard.alerts.firstMatch
        if tracking.waitForExistence(timeout: 20) { tracking.buttons.element(boundBy: 0).tap() }
        let arrived = scroll(app, to: ad(app)) || ad(app).waitForExistence(timeout: 20)
        snap("ads-live-\(arrived ? "filled" : "empty")")
        XCTAssertEqual(app.state, .runningForeground)
        app.tabBars.firstMatch.buttons.element(boundBy: 1).tap()
        XCTAssertTrue(app.tabBars.firstMatch.exists)
        if !arrived { throw XCTSkip("Google sent no test ad") }
    }
}
