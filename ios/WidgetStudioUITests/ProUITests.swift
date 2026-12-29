import CoreImage.CIFilterBuiltins
import StoreKitTest
import XCTest

/// Widget Studio PRO in the running app (ADR-048), with StoreKit's local test environment. The prices are fixtures.
/// Screenshots of every state stay in the results.
final class ProUITests: XCTestCase {
    private var session: SKTestSession?

    override func setUpWithError() throws {
        continueAfterFailure = false
        // Fixed membership cases never purchase; keep the StoreKit setup for all other cases.
        if name.contains("testMembership") { return }
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "WidgetStudioPro", withExtension: "storekit"))
        let session = try SKTestSession(contentsOf: url)
        session.resetToDefaultState()
        session.disableDialogs = true
        session.clearTransactions()
        self.session = session
    }

    override func tearDown() {
        session?.clearTransactions()
        session = nil
    }

    @MainActor
    private func launch(_ language: String = "en", membership: String? = nil, extra: [String] = [], environment: [String: String] = [:]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTesting", "-uiTestingSampleData", "-uiTestingStubAI", "-uiTestingStoreKit",
                               "-AppleLanguages", "(\(language))", "-AppleLocale", language == "ar" ? "ar_EG" : "en_US"]
        if let membership {
            // A fixed membership: StoreKit isn't asked.
            app.launchArguments.removeAll { $0 == "-uiTestingStoreKit" }
            app.launchArguments += ["-uiTestingMembership", membership]
        }
        app.launchArguments += extra
        app.launchEnvironment = environment
        app.launch()
        return app
    }

    @MainActor
    private func snap(_ name: String) {
        Thread.sleep(forTimeInterval: 1.2)
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    private func tab(_ app: XCUIApplication, _ index: Int) {
        let button = app.tabBars.firstMatch.buttons.element(boundBy: index)
        XCTAssertTrue(button.waitForExistence(timeout: 20))
        button.tap()
    }

    @MainActor
    private func openMembership(_ app: XCUIApplication) {
        tab(app, 4)
        let row = app.descendants(matching: .any)["ax.settings.membership"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        XCTAssertTrue(app.descendants(matching: .any)["ax.membership.status"].firstMatch.waitForExistence(timeout: 10))
    }

    /// Gallery → a free template → Customize → Save.
    @MainActor
    private func saveTemplate(_ app: XCUIApplication) {
        let customize = app.buttons["ax.detail.customize"]
        XCTAssertTrue(customize.waitForExistence(timeout: 10))
        customize.tap()
        let save = app.buttons["ax.editor.save"]
        XCTAssertTrue(save.waitForExistence(timeout: 10))
        save.tap()
    }

    // MARK: Paywall

    @MainActor
    func testPaywallInBothLanguages() {
        let cases: [(String, [String])] = [("en", []), ("ar", []), ("ar", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"])]
        for (language, extra) in cases {
            let app = launch(language, extra: extra)
            openMembership(app)
            app.buttons["ax.membership.upgrade"].tap()
            let yearly = app.buttons["ax.pro.plan.yearly"]
            XCTAssertTrue(yearly.waitForExistence(timeout: 20), "no plans from StoreKit")
            XCTAssertTrue(yearly.isSelected, "yearly isn't chosen by default")
            XCTAssertTrue(app.buttons["ax.pro.continueFree"].isHittable)
            XCTAssertTrue(app.buttons["ax.pro.close"].isHittable)
            let name = "\(language)\(extra.isEmpty ? "" : "-large-text")"
            snap("paywall-\(name)-top")
            app.swipeUp()
            snap("paywall-\(name)-plans")
            app.swipeUp()
            snap("paywall-\(name)-bottom")
            XCTAssertTrue(app.buttons["ax.pro.restore"].exists && app.buttons["ax.pro.redeem"].exists)
            app.buttons["ax.pro.continueFree"].tap()
            XCTAssertTrue(app.buttons["ax.membership.upgrade"].waitForExistence(timeout: 10))
            app.terminate()
        }
    }

    // Each membership has its own XCTest case. A slow accessibility snapshot must not
    // hide the outcomes of the other membership states, and every state still checks both languages.
    @MainActor
    private func checkMembershipScreens(_ membership: String) {
        for language in ["en", "ar"] {
            print("Membership UI state: \(membership), language: \(language)")
            // Starts on Settings, so the gallery's live previews don't compete with the queries on GitHub's slow Intel Macs (ADR-056).
            let app = launch(language, membership: membership, extra: ["-uiTestingSettingsTab"])
            defer { app.terminate() }
            openMembership(app)
            XCTAssertEqual(app.buttons["ax.membership.upgrade"].exists, membership != "lifetime" && membership != "both", membership)
            XCTAssertEqual(app.buttons["ax.membership.manage"].exists, membership != "free" && membership != "lifetime", membership)
            XCTAssertTrue(app.buttons["ax.membership.restore"].exists)
            snap("membership-\(membership)-\(language)-simulated")
        }
    }

    @MainActor
    func testMembershipFree() { checkMembershipScreens("free") }

    @MainActor
    func testMembershipYearly() { checkMembershipScreens("yearly") }

    @MainActor
    func testMembershipLifetime() { checkMembershipScreens("lifetime") }

    @MainActor
    func testMembershipBoth() { checkMembershipScreens("both") }

    @MainActor
    func testMembershipExpired() { checkMembershipScreens("expired") }

    // MARK: The sixth design

    /// Five are free; the sixth asks, a (test) purchase unlocks it, and the interrupted save goes on by itself, once.
    @MainActor
    func testSixthSaveUpgradesAndResumes() {
        let app = launch()
        let template = app.buttons["ax.library.template.mono.clock.digital"].firstMatch
        let first = template.waitForExistence(timeout: 20) ? template : app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'ax.library.template.mono'")).firstMatch
        first.tap()
        for _ in 0..<5 {
            saveTemplate(app)
            XCTAssertTrue(app.buttons["ax.editor.save"].waitForNonExistence(timeout: 10), "a free save was refused")
            // Saving switches to My widgets.
            tab(app, 0)
            if !app.buttons["ax.detail.customize"].waitForExistence(timeout: 4) { first.tap() }
        }
        saveTemplate(app)
        XCTAssertTrue(app.descendants(matching: .any)["ax.pro.reason"].firstMatch.waitForExistence(timeout: 10), "the sixth save didn't ask")
        snap("sixth-save")
        let yearly = app.buttons["ax.pro.plan.yearly"]
        XCTAssertTrue(yearly.waitForExistence(timeout: 20))
        app.buttons["ax.pro.buy"].tap()
        XCTAssertTrue(app.buttons["ax.editor.save"].waitForNonExistence(timeout: 20), "the save didn't go on after the purchase")
        tab(app, 1)
        let cards = app.descendants(matching: .any).matching(identifier: "ax.mywidgets.design")
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 10))
        openMembership(app)
        let status = app.descendants(matching: .any)["ax.membership.status"].firstMatch
        XCTAssertTrue(status.label.contains("Yearly"), status.label)
        snap("membership-yearly-after-test-purchase")
    }

    // MARK: Ads

    /// A free user sees an ad, buys Pro in the running app, and it is gone; the next launch asks for none (ADR-054).
    @MainActor
    func testBuyingProTakesAdsAway() {
        let app = launch(extra: ["-uiTestingAds"])
        let ad = app.descendants(matching: .any)["ax.ads.native"].firstMatch
        tab(app, 0)
        for _ in 0..<8 where !ad.exists { app.swipeUp() }
        XCTAssertTrue(ad.waitForExistence(timeout: 5), "a free user got no ad to begin with")
        snap("ads-before-purchase")
        openMembership(app)
        app.buttons["ax.membership.upgrade"].tap()
        XCTAssertTrue(app.buttons["ax.pro.plan.yearly"].waitForExistence(timeout: 20))
        app.buttons["ax.pro.buy"].tap()
        // The paywall closes by itself once the purchase is verified. The first one on a fresh Simulator has taken over 20 seconds.
        XCTAssertTrue(app.buttons["ax.pro.buy"].waitForNonExistence(timeout: 120), "the test purchase didn't finish")
        let status = app.descendants(matching: .any)["ax.membership.status"].firstMatch
        XCTAssertTrue(status.waitForExistence(timeout: 20))
        XCTAssertTrue(status.label.contains("Yearly"), status.label)
        tab(app, 0)
        XCTAssertFalse(ad.waitForExistence(timeout: 3), "an ad stayed after the purchase")
        snap("ads-after-purchase")
        app.terminate()

        let again = launch(extra: ["-uiTestingAds"])
        tab(again, 0)
        for _ in 0..<6 { again.swipeUp() }
        XCTAssertFalse(again.descendants(matching: .any)["ax.ads.native"].firstMatch.exists, "a member got an ad at the next launch")
    }

    // MARK: Sharing and QR

    /// Long-presses a card until its menu is open. While a slow Simulator still draws the previews, the app can see the
    /// touch begin and end together and take it for a tap, which opens the editor (ADR-056): close it, press longer.
    @MainActor
    private func opensMenu(of card: XCUIElement, with item: XCUIElement, in app: XCUIApplication) -> Bool {
        for seconds in [1.2, 3.0, 5.0] {
            card.press(forDuration: seconds)
            if item.waitForExistence(timeout: 10) { return true }
            let cancel = app.buttons["ax.editor.cancel"]
            print("Card menu: not open after \(seconds) s, editor open: \(cancel.exists)")
            if cancel.exists { cancel.tap() }
            guard card.waitForExistence(timeout: 10) else { return false }
        }
        return false
    }

    @MainActor
    func testShareSheetShowsTheCard() {
        for language in ["en", "ar"] {
            let app = launch(language, membership: "free", extra: ["-uiTestingSeedDesigns"])
            tab(app, 1)
            let card = app.descendants(matching: .any).matching(identifier: "ax.mywidgets.design").firstMatch
            XCTAssertTrue(card.waitForExistence(timeout: 10))
            let share = app.buttons["ax.mywidgets.share"]
            XCTAssertTrue(opensMenu(of: card, with: share, in: app), "a long press didn't open the card's menu")
            share.tap()
            XCTAssertTrue(app.buttons["ax.share.both"].waitForExistence(timeout: 30), "no file + picture share")
            snap("share-\(language)")
            app.buttons["ax.share.both"].tap()
            let sheet = app.descendants(matching: .any)["ActivityListView"].firstMatch
            XCTAssertTrue(sheet.waitForExistence(timeout: 20), "the system share sheet didn't open")
            snap("share-sheet-\(language)")
            app.terminate()
        }
    }

    /// The picture on the same phone → preview → one tap → the editor; the same code again asks instead of adding.
    @MainActor
    func testImportFromAQRPicture() throws {
        let picture = try qrPicture(try designCode())
        for language in ["en", "ar"] {
            let app = launch(language, membership: "free", environment: ["WS_UITEST_QR": picture.path])
            tab(app, 1)
            app.buttons["ax.mywidgets.empty.qr"].tap()
            let confirm = app.buttons["ax.import.confirm"]
            // A busy CI machine was still reading the picture after 20 seconds (run 52496728665).
            XCTAssertTrue(confirm.waitForExistence(timeout: 90), "no preview")
            XCTAssertTrue(app.staticTexts["ax.import.name"].exists)
            snap("qr-preview-\(language)")
            confirm.tap()
            XCTAssertTrue(app.descendants(matching: .any)["ax.editor.imported"].firstMatch.waitForExistence(timeout: 15), "the design didn't open")
            snap("qr-imported-\(language)")
            app.buttons["ax.editor.cancel"].tap()
            app.buttons["ax.import.done"].tap()
            app.buttons["ax.mywidgets.qr"].tap()
            XCTAssertTrue(confirm.waitForExistence(timeout: 90))
            confirm.tap()
            XCTAssertTrue(app.buttons["ax.import.openExisting"].waitForExistence(timeout: 10), "a duplicate wasn't noticed")
            app.terminate()
        }
    }

    @MainActor
    func testForeignCodesAndNoCamera() throws {
        let app = launch(membership: "free", environment: ["WS_UITEST_QR": try qrPicture("https://example.com").path])
        tab(app, 2)
        app.buttons["ax.create.hub.qr"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["ax.qr.problem"].firstMatch.waitForExistence(timeout: 20), "a link was accepted")
        XCTAssertEqual(app.state, .runningForeground, "the link was opened")
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'qr.'")).count, 0, "a raw key is on screen")
        snap("qr-foreign")
        app.buttons["ax.qr.camera"].tap()
        // A Simulator has no camera; a phone shows the scanner here.
        XCTAssertTrue(app.descendants(matching: .any)["ax.qr.camera.unavailable"].firstMatch.waitForExistence(timeout: 10))
        snap("qr-no-camera")
    }

    /// `WS1:` as ADR-036 defines it, built here without the app's code.
    private func designCode() throws -> String {
        let json = """
        {"format":"widgetstudio.design","version":1,"name":"Probe","templateID":"probe","spec":{"id":"probe","name":{"en":"Probe","ar":"Probe"},\
        "schemaVersion":1,"category":"time","family":"small","theme":"dark","refresh":"minute",\
        "background":{"type":"solid","color":"@bg"},"fields":[],"layers":[{"type":"text","value":"{{time.hh}}:{{time.mm}}",\
        "font":{"family":"dot","size":44,"weight":"black"},"color":"@fg","align":"center","maxLines":1,"frame":{"x":12,"y":50,"w":146,"h":70}}]}}
        """
        let packed = try (Data(json.utf8) as NSData).compressed(using: .zlib) as Data
        return "WS1:" + packed.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private func qrPicture(_ text: String) throws -> URL {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "L"
        let code = try XCTUnwrap(filter.outputImage).transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        let page = CIImage(color: .white).cropped(to: code.extent.insetBy(dx: -64, dy: -64))
        let image = try XCTUnwrap(CIContext().createCGImage(code.composited(over: page), from: page.extent))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).png")
        try XCTUnwrap(UIImage(cgImage: image).pngData()).write(to: url)
        return url
    }
}
