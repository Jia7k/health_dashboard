import XCTest

@MainActor
final class MealCaptureSmokeTests: XCTestCase {
    func testFixturePhotoRequiresDisclosureAndDeclineKeepsManualEntryAvailable() {
        let app = launchFixture(resetAIState: true)
        app.tabBars.buttons["Meal"].tap()

        for command in ["Take Photo", "Choose Photo", "Use test photo", "Manual Entry"] {
            XCTAssertTrue(app.buttons[command].waitForExistence(timeout: 3), command)
        }
        app.buttons["Use test photo"].tap()

        XCTAssertTrue(app.navigationBars["AI photo consent"].waitForExistence(timeout: 5))
        for disclosure in Self.disclosures {
            XCTAssertTrue(element(label: disclosure, in: app).exists, disclosure)
        }
        XCTAssertTrue(element(label: "Read OpenAI data controls", in: app).exists)
        XCTAssertTrue(app.otherElements["mealCapture.awaitingConsent"].exists)
        XCTAssertFalse(app.progressIndicators["mealCapture.analysis"].exists)

        app.buttons["Not now"].tap()
        XCTAssertTrue(app.navigationBars["Meal Photo"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["0/500 characters"].exists)
        let note = app.textViews["mealCapture.note.input"]
        note.scrollToVisible(in: app)
        XCTAssertTrue(note.isHittable)
        note.tap()
        note.typeText(String(repeating: "a", count: 501))
        XCTAssertTrue(app.staticTexts["500/500 characters"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["Note limited to 500 characters."].exists)
        let manualEntry = app.buttons["mealCapture.manualEntry"]
        manualEntry.scrollToVisible(in: app)
        XCTAssertTrue(manualEntry.exists)
        manualEntry.tap()
        XCTAssertTrue(app.navigationBars["Manual Entry"].waitForExistence(timeout: 3))
    }

    func testConsentPersistsAcrossRelaunchAndRevocationPreservesConfirmedMeal() {
        let app = launchFixture(resetAIState: true, includeMeal: true)
        openFixturePhoto(in: app)
        XCTAssertTrue(app.navigationBars["AI photo consent"].waitForExistence(timeout: 5))
        app.buttons["Allow AI analysis"].tap()
        XCTAssertTrue(app.staticTexts["Photo ready for analysis"].waitForExistence(timeout: 3))
        app.buttons["Close"].tap()

        app.terminate()
        app.launchArguments = fixtureArguments(resetAIState: false, includeMeal: true)
        app.launch()
        openFixturePhoto(in: app)
        XCTAssertTrue(app.staticTexts["Photo ready for analysis"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.navigationBars["AI photo consent"].exists)
        app.buttons["Close"].tap()

        openAISettings(in: app)
        XCTAssertTrue(app.staticTexts["AI consent granted"].waitForExistence(timeout: 3))
        let revoke = app.buttons["Revoke AI consent"]
        revoke.scrollToVisible(in: app)
        revoke.tap()
        XCTAssertTrue(app.buttons["Revoke consent"].waitForExistence(timeout: 3))
        app.buttons["Revoke consent"].tap()
        XCTAssertTrue(app.staticTexts["AI consent not granted"].waitForExistence(timeout: 3))

        app.tabBars.buttons["Meal"].tap()
        XCTAssertTrue(app.staticTexts["Long lunch name that wraps cleanly across multiple lines"].waitForExistence(timeout: 3))
        app.buttons["Use test photo"].tap()
        XCTAssertTrue(app.navigationBars["AI photo consent"].waitForExistence(timeout: 5))
    }

    func testFixtureAISettingsPersistAndResetWithoutPreloadingTokenInput() {
        let app = launchFixture(resetAIState: true)
        openFixturePhoto(in: app)
        app.buttons["Allow AI analysis"].tap()
        app.buttons["Close"].tap()
        openAISettings(in: app)

        let endpoint = "https://example.test/api/meal-estimate"
        let token = UUID().uuidString
        enter(endpoint, in: app.textFields["Vercel HTTPS endpoint"], app: app)
        app.buttons["Save endpoint"].tap()
        enter(token, in: app.secureTextFields["Replacement token"], app: app)
        app.buttons["Save replacement token"].tap()
        XCTAssertTrue(app.staticTexts["Token stored"].waitForExistence(timeout: 3))
        XCTAssertEqual(app.secureTextFields["Replacement token"].value as? String, "Replacement token")

        app.terminate()
        app.launchArguments = fixtureArguments(resetAIState: false)
        app.launch()
        openAISettings(in: app)
        XCTAssertEqual(app.textFields["Vercel HTTPS endpoint"].value as? String, endpoint)
        XCTAssertTrue(app.staticTexts["Token stored"].exists)
        XCTAssertTrue(app.staticTexts["AI consent granted"].exists)
        XCTAssertEqual(app.secureTextFields["Replacement token"].value as? String, "Replacement token")

        app.terminate()
        app.launchArguments = fixtureArguments(resetAIState: true)
        app.launch()
        openAISettings(in: app)
        XCTAssertEqual(app.textFields["Vercel HTTPS endpoint"].value as? String, "Vercel HTTPS endpoint")
        XCTAssertTrue(app.staticTexts["No token stored"].exists)
        XCTAssertTrue(app.staticTexts["AI consent not granted"].exists)
    }

    func testTodayLogMealOffersAllCaptureSourcesAndManualEntry() {
        let app = launchFixture(resetAIState: true)
        let logMeal = app.buttons["Log meal"]
        logMeal.scrollToVisible(in: app)
        logMeal.tap()

        for command in ["Take Photo", "Choose Photo", "Use test photo", "Manual Entry"] {
            XCTAssertTrue(app.buttons[command].waitForExistence(timeout: 3), command)
        }
    }

    func testAISettingsOffersCompleteReadOnlyDisclosureBeforeAndAfterConsent() {
        for hasConsent in [false, true] {
            let app = launchFixture(resetAIState: true)
            if hasConsent {
                openFixturePhoto(in: app)
                XCTAssertTrue(app.navigationBars["AI photo consent"].waitForExistence(timeout: 5))
                app.buttons["Allow AI analysis"].tap()
                app.buttons["Close"].tap()
            }
            openAISettings(in: app)

            let review = app.buttons["Review full AI disclosure"]
            review.scrollToVisible(in: app)
            XCTAssertTrue(review.isHittable)
            review.tap()
            XCTAssertTrue(app.navigationBars["AI disclosure"].waitForExistence(timeout: 3))
            for disclosure in Self.disclosures {
                let statement = element(label: disclosure, in: app)
                statement.scrollToVisible(in: app)
                XCTAssertTrue(statement.exists, disclosure)
            }
            let dataControls = element(label: "Read OpenAI data controls", in: app)
            dataControls.scrollToVisible(in: app)
            XCTAssertTrue(dataControls.exists)
            app.terminate()
        }
    }

    func testTask5CaptureAndConsentVisualQA() throws {
        try captureVisualQA(suffix: "standard", extraArguments: [])
        try captureVisualQA(
            suffix: "ax3",
            extraArguments: [
                "-UIPreferredContentSizeCategoryName",
                "UICTContentSizeCategoryAccessibilityXXXL"
            ]
        )
    }

    private static let disclosures = [
        "Your food photo and optional note are sent through your Vercel endpoint to OpenAI.",
        "The narrow request also includes your locale and language, time zone, local meal time, and a random request ID.",
        "No HealthKit records, profile details, diagnoses, habit data, or prior meals are attached.",
        "This app and its proxy do not retain the photo on a server.",
        "Under default controls, OpenAI may retain API content in abuse-monitoring logs for up to 30 days, with documented legal or safety exceptions.",
        "OpenAI does not use API data to train or improve models unless the account explicitly opts in.",
        "The analysis is an estimate. Review and edit it before confirming a meal."
    ]

    private func launchFixture(resetAIState: Bool, includeMeal: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = fixtureArguments(resetAIState: resetAIState, includeMeal: includeMeal)
        app.launch()
        return app
    }

    private func fixtureArguments(resetAIState: Bool, includeMeal: Bool = false) -> [String] {
        var arguments = ["-FixtureMealPhoto", "-DisableNetwork"]
        if resetAIState { arguments.append("-ResetFixtureStore") }
        if includeMeal { arguments.append("-FixtureNutritionMeal") }
        return arguments
    }

    private func openFixturePhoto(in app: XCUIApplication) {
        app.tabBars.buttons["Meal"].tap()
        let useTestPhoto = app.buttons["Use test photo"]
        useTestPhoto.scrollToVisible(in: app)
        XCTAssertTrue(useTestPhoto.waitForExistence(timeout: 3))
        useTestPhoto.tap()
    }

    private func openAISettings(in app: XCUIApplication) {
        app.tabBars.buttons["More"].tap()
        let settings = app.buttons["AI meal photo settings"]
        settings.scrollToVisible(in: app)
        XCTAssertTrue(settings.waitForExistence(timeout: 3))
        settings.tap()
        XCTAssertTrue(app.navigationBars["AI Meal Photos"].waitForExistence(timeout: 3))
    }

    private func enter(_ text: String, in field: XCUIElement, app: XCUIApplication) {
        field.scrollToVisible(in: app)
        XCTAssertTrue(field.isHittable)
        field.tap()
        field.typeText(text)
        let done = app.buttons["Done"]
        if done.exists { done.tap() }
    }

    private func captureVisualQA(suffix: String, extraArguments: [String]) throws {
        let app = XCUIApplication()
        app.launchArguments = fixtureArguments(resetAIState: true) + extraArguments
        app.launch()
        openFixturePhoto(in: app)
        XCTAssertTrue(app.navigationBars["AI photo consent"].waitForExistence(timeout: 5))
        try app.screenshot().pngRepresentation.write(
            to: URL(fileURLWithPath: "/private/tmp/task5-consent-top-\(suffix).png")
        )

        let decline = app.buttons["Not now"]
        decline.scrollToVisible(in: app)
        XCTAssertTrue(decline.isHittable)
        try app.screenshot().pngRepresentation.write(
            to: URL(fileURLWithPath: "/private/tmp/task5-consent-actions-\(suffix).png")
        )
        decline.tap()

        let note = app.textViews["mealCapture.note.input"]
        note.scrollToVisible(in: app)
        XCTAssertTrue(note.waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["0/500 characters"].exists)
        try app.screenshot().pngRepresentation.write(
            to: URL(fileURLWithPath: "/private/tmp/task5-capture-\(suffix).png")
        )

        app.buttons["Close"].tap()
        openAISettings(in: app)
        try app.screenshot().pngRepresentation.write(
            to: URL(fileURLWithPath: "/private/tmp/task5-settings-\(suffix).png")
        )
        let review = app.buttons["Review full AI disclosure"]
        review.scrollToVisible(in: app)
        XCTAssertTrue(review.isHittable)
        review.tap()
        XCTAssertTrue(app.navigationBars["AI disclosure"].waitForExistence(timeout: 3))
        try app.screenshot().pngRepresentation.write(
            to: URL(fileURLWithPath: "/private/tmp/task5-settings-disclosure-top-\(suffix).png")
        )
        let dataControls = element(label: "Read OpenAI data controls", in: app)
        dataControls.scrollToVisible(in: app)
        XCTAssertTrue(dataControls.exists)
        try app.screenshot().pngRepresentation.write(
            to: URL(fileURLWithPath: "/private/tmp/task5-settings-disclosure-bottom-\(suffix).png")
        )
        app.terminate()
    }

    private func element(label: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@", label))
            .firstMatch
    }
}

private extension XCUIElement {
    func scrollToVisible(in app: XCUIApplication) {
        for _ in 0..<10 where !isHittable {
            let form = app.collectionViews.firstMatch
            if form.exists {
                form.swipeUp()
            } else {
                app.swipeUp()
            }
        }
    }
}
