import XCTest

@MainActor
final class NutritionSmokeTests: XCTestCase {
    func testManualMealUpdatesFuelWithoutNetwork() {
        let app = launchNutritionFixture()
        openManualEntry(in: app)
        enter("Lunch", in: "Meal name", app: app)
        enter("650", in: "Best calories", app: app)
        XCTAssertEqual(app.textFields["Lower calories"].value as? String, "650")
        XCTAssertEqual(app.textFields["Upper calories"].value as? String, "650")
        enter("550", in: "Lower calories", app: app)
        enter("780", in: "Upper calories", app: app)
        XCTAssertEqual(app.textFields["Lower calories"].value as? String, "550")
        XCTAssertEqual(app.textFields["Upper calories"].value as? String, "780")
        replace("700", in: "Best calories", app: app)
        XCTAssertEqual(app.textFields["Lower calories"].value as? String, "550")
        XCTAssertEqual(app.textFields["Upper calories"].value as? String, "780")
        enter("35", in: "Protein grams", app: app)
        enter("70", in: "Carbohydrate grams", app: app)
        enter("20", in: "Fat grams", app: app)
        enter("8", in: "Fibre grams", app: app)
        app.buttons["Confirm meal"].tap()

        XCTAssertTrue(app.staticTexts["700 kcal"].waitForExistence(timeout: 3))
        let range = app.staticTexts["fuel.range"]
        XCTAssertTrue(range.exists)
        XCTAssertEqual(range.label, "550-780 estimated range")
        XCTAssertTrue(app.staticTexts["35 g"].exists)
        XCTAssertTrue(app.staticTexts["70 g"].exists)
    }

    func testBestCaloriesPopulateUntouchedRangeDefaultsAndValidationIsInline() {
        let app = launchNutritionFixture()
        openManualEntry(in: app)

        let confirmMeal = app.buttons["Confirm meal"]
        XCTAssertFalse(confirmMeal.isEnabled)
        app.textFields["Meal name"].tap()
        XCTAssertTrue(app.staticTexts["Meal name is required"].exists)
        XCTAssertTrue(app.staticTexts["Best calories must be between 1 and 10,000"].exists)

        enter("Boundary snack", in: "Meal name", app: app)
        enter("10000", in: "Best calories", app: app)
        enter("12000", in: "Upper calories", app: app)
        XCTAssertTrue(confirmMeal.isEnabled)
        confirmMeal.tap()

        XCTAssertTrue(app.staticTexts["10,000 kcal"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["10,000-12,000 estimated range"].exists)
    }

    func testUntouchedRangeFocusAndBlurKeepsFollowingBest() {
        let app = launchNutritionFixture()
        openManualEntry(in: app)
        enter("Focus-only snack", in: "Meal name", app: app)
        enter("650", in: "Best calories", app: app)
        XCTAssertEqual(app.textFields["Lower calories"].value as? String, "650")
        XCTAssertEqual(app.textFields["Upper calories"].value as? String, "650")

        focusAndBlur("Lower calories", app: app)
        focusAndBlur("Upper calories", app: app)
        replace("700", in: "Best calories", app: app)

        XCTAssertEqual(app.textFields["Lower calories"].value as? String, "700")
        XCTAssertEqual(app.textFields["Upper calories"].value as? String, "700")
        XCTAssertTrue(app.buttons["Confirm meal"].isEnabled)
    }

    func testHealthKitFailureRemainsVisibleAndRetryDoesNotDuplicateMeal() {
        let app = launchNutritionFixture(extraArguments: ["-FixtureNutritionHealthKitFailure"])
        addMeal(named: "Retry lunch", best: "480", lower: "430", upper: "540", in: app)

        app.tabBars.buttons["Meal"].tap()
        XCTAssertTrue(app.staticTexts["Health sync failed"].waitForExistence(timeout: 5))
        app.buttons["Retry Health sync Retry lunch"].tap()
        XCTAssertTrue(app.staticTexts["Health synced"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label == 'Retry lunch'")).count, 1)

        app.tabBars.buttons["Today"].tap()
        XCTAssertTrue(app.staticTexts["480 kcal"].waitForExistence(timeout: 3))
    }

    func testEditCreatesNewRevisionAndDeleteRemovesFuelImmediately() {
        let app = launchNutritionFixture(extraArguments: ["-FixtureNutritionDeleteFailureAfterEdit"])
        addMeal(named: "Lunch", best: "650", lower: "550", upper: "780", in: app)

        app.tabBars.buttons["Meal"].tap()
        XCTAssertTrue(app.staticTexts["Lunch"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["Health synced"].waitForExistence(timeout: 5))
        let originalRow = app.otherElements.matching(
            NSPredicate(format: "identifier BEGINSWITH 'meal.'")
        ).firstMatch
        XCTAssertTrue(originalRow.exists)
        let originalIdentifier = originalRow.identifier
        app.buttons["Edit Lunch"].tap()
        enter("Updated in the edit flow", in: "Meal note", app: app)
        replace("500", in: "Lower calories", app: app)
        replace("900", in: "Upper calories", app: app)
        app.buttons["Confirm meal"].tap()

        XCTAssertTrue(app.staticTexts["Lunch"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["Revision 2"].exists)
        XCTAssertTrue(app.staticTexts["Health synced"].waitForExistence(timeout: 5))
        let editedRow = app.otherElements[originalIdentifier]
        XCTAssertTrue(editedRow.exists)
        app.tabBars.buttons["Today"].tap()
        XCTAssertTrue(app.staticTexts["650 kcal"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["500-900 estimated range"].exists)

        app.tabBars.buttons["Meal"].tap()
        app.buttons["Delete Lunch"].tap()
        XCTAssertTrue(app.alerts["Delete meal?"].waitForExistence(timeout: 3))
        app.buttons["Delete meal"].tap()
        XCTAssertFalse(app.otherElements[originalIdentifier].waitForExistence(timeout: 1))
        let retryDeletion = app.buttons["Retry Health deletion Lunch"]
        XCTAssertTrue(retryDeletion.waitForExistence(timeout: 3))
        app.tabBars.buttons["Today"].tap()
        XCTAssertTrue(app.staticTexts["0 kcal"].waitForExistence(timeout: 3))
        app.tabBars.buttons["Meal"].tap()
        retryDeletion.tap()
        XCTAssertFalse(retryDeletion.waitForExistence(timeout: 3))
    }

    func testMealSurfacePreservesFiveStableTabs() {
        let app = launchNutritionFixture()
        let tabBar = app.tabBars.firstMatch

        XCTAssertTrue(tabBar.waitForExistence(timeout: 5))
        tabBar.buttons["Meal"].tap()
        XCTAssertTrue(app.navigationBars["Meals"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Manual Entry"].exists)
        for label in ["Today", "Quests", "Meal", "Sleep", "More"] {
            XCTAssertTrue(tabBar.buttons[label].exists, "Missing tab: \(label)")
        }

        app.terminate()
        let noDashboard = launchNutritionFixture(extraArguments: [
            "-FixtureNoDashboard",
            "-FixtureNutritionMeal"
        ])
        noDashboard.tabBars.buttons["More"].tap()
        XCTAssertTrue(noDashboard.staticTexts["No data"].waitForExistence(timeout: 3))
        let mealSync = noDashboard.descendants(matching: .any)["more.mealSync"]
        XCTAssertTrue(mealSync.exists)
        XCTAssertTrue(mealSync.label.contains("Meal sync"))
    }

    func testLargestDynamicTypeFuelAndMealActionsDoNotOverlap() {
        let app = launchNutritionFixture(extraArguments: [
            "-UIPreferredContentSizeCategoryName",
            "UICTContentSizeCategoryAccessibilityXXXL",
            "-FixtureNutritionMeal"
        ])

        let fuel = app.otherElements["today.fuel"]
        for _ in 0..<8 where !fuel.exists {
            app.swipeUp()
        }
        XCTAssertTrue(fuel.exists)
        fuel.scrollToVisible(in: app)
        let calories = app.staticTexts["fuel.calories"]
        let range = app.staticTexts["fuel.range"]
        let logMeal = app.buttons["Log meal"]
        XCTAssertTrue(calories.exists)
        XCTAssertTrue(range.exists)
        XCTAssertTrue(logMeal.exists)
        XCTAssertFalse(calories.frame.intersects(range.frame))
        XCTAssertFalse(range.frame.intersects(logMeal.frame))

        app.tabBars.buttons["Meal"].tap()
        let manualEntry = app.buttons["Manual Entry"]
        XCTAssertTrue(manualEntry.waitForExistence(timeout: 3))
        XCTAssertFalse(manualEntry.frame.intersects(app.staticTexts["Meal actions"].frame))

        let deleteMeal = app.buttons["Delete Long lunch name that wraps cleanly across multiple lines"]
        deleteMeal.scrollToVisible(in: app)
        XCTAssertTrue(deleteMeal.isHittable)
        XCTAssertLessThanOrEqual(deleteMeal.frame.maxY, app.tabBars.firstMatch.frame.minY)
    }

    func testCaptureTask5VisualQA() throws {
        try captureTask5Screenshots(suffix: "standard", extraArguments: [])
        try captureTask5Screenshots(
            suffix: "ax3",
            extraArguments: [
                "-UIPreferredContentSizeCategoryName",
                "UICTContentSizeCategoryAccessibilityXXXL"
            ]
        )
    }

    private func launchNutritionFixture(extraArguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-FixtureDashboard",
            "-ResetFixtureStore",
            "-DisableNetwork"
        ] + extraArguments
        app.launch()
        return app
    }

    private func openManualEntry(in app: XCUIApplication) {
        let logMeal = app.buttons["Log meal"]
        for _ in 0..<8 where !logMeal.exists {
            app.swipeUp()
        }
        XCTAssertTrue(logMeal.waitForExistence(timeout: 5))
        logMeal.scrollToVisible(in: app)
        logMeal.tap()
        let manualEntry = app.buttons["Manual Entry"]
        XCTAssertTrue(manualEntry.waitForExistence(timeout: 3))
        manualEntry.tap()
        XCTAssertTrue(app.navigationBars["Manual Entry"].waitForExistence(timeout: 3))
    }

    private func addMeal(
        named name: String,
        best: String,
        lower: String,
        upper: String,
        in app: XCUIApplication
    ) {
        openManualEntry(in: app)
        enter(name, in: "Meal name", app: app)
        enter(best, in: "Best calories", app: app)
        enter(lower, in: "Lower calories", app: app)
        enter(upper, in: "Upper calories", app: app)
        app.buttons["Confirm meal"].tap()
        XCTAssertTrue(app.staticTexts["\(best) kcal"].waitForExistence(timeout: 3))
    }

    private func captureTask5Screenshots(suffix: String, extraArguments: [String]) throws {
        let app = launchNutritionFixture(extraArguments: extraArguments + ["-FixtureNutritionMeal"])
        let fuel = app.otherElements["today.fuel"]
        for _ in 0..<8 where !fuel.exists { app.swipeUp() }
        XCTAssertTrue(fuel.exists)
        fuel.scrollToVisible(in: app)
        XCTAssertTrue(app.staticTexts["640 kcal"].waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 0.5)
        try writeScreenshot(app.screenshot(), name: "task5-fuel-\(suffix).png")

        app.tabBars.buttons["Meal"].tap()
        XCTAssertTrue(app.navigationBars["Meals"].waitForExistence(timeout: 3))
        let mealName = app.staticTexts["Long lunch name that wraps cleanly across multiple lines"]
        for _ in 0..<8 where !mealName.exists { app.swipeUp() }
        XCTAssertTrue(mealName.waitForExistence(timeout: 3))
        Thread.sleep(forTimeInterval: 0.5)
        try writeScreenshot(app.screenshot(), name: "task5-meals-\(suffix).png")
        app.terminate()
    }

    private func writeScreenshot(_ screenshot: XCUIScreenshot, name: String) throws {
        try screenshot.pngRepresentation.write(to: URL(fileURLWithPath: "/private/tmp/\(name)"))
    }

    private func enter(_ text: String, in field: String, app: XCUIApplication) {
        let textField = app.textFields[field]
        textField.scrollToVisible(in: app)
        XCTAssertTrue(textField.isHittable, "Field is not hittable: \(field)")
        textField.tap()
        textField.typeText(text)
        let done = app.buttons["Done"]
        if done.exists {
            done.tap()
        }
    }

    private func replace(_ text: String, in field: String, app: XCUIApplication) {
        let textField = app.textFields[field]
        textField.scrollToVisible(in: app)
        XCTAssertTrue(textField.isHittable, "Field is not hittable: \(field)")
        textField.tap(withNumberOfTaps: 3, numberOfTouches: 1)
        textField.typeText(text)
        let done = app.buttons["Done"]
        if done.exists {
            done.tap()
        }
    }

    private func focusAndBlur(_ field: String, app: XCUIApplication) {
        let textField = app.textFields[field]
        textField.scrollToVisible(in: app)
        XCTAssertTrue(textField.isHittable, "Field is not hittable: \(field)")
        textField.tap()
        let done = app.buttons["Done"]
        XCTAssertTrue(done.waitForExistence(timeout: 2))
        done.tap()
    }
}

private extension XCUIElement {
    func scrollToVisible(in app: XCUIApplication) {
        for _ in 0..<8 where !isHittable {
            let form = app.collectionViews.firstMatch
            if form.exists {
                form.swipeUp()
            } else {
                app.swipeUp()
            }
        }
    }
}
