import XCTest

@MainActor
final class MealCaptureSmokeTests: XCTestCase {
    func testNativeFocusFixtureSupportsCancelLibraryAndCaptureWithoutLogging() {
        let app = launchFixture(resetAIState: true)
        app.tabBars.buttons["Meal"].tap()
        app.buttons["Take Photo"].tap()

        for identifier in [
            "mealCamera.close",
            "mealCamera.flash",
            "mealCamera.instruction",
            "mealCamera.library",
            "mealCamera.shutter",
            "mealCamera.switch"
        ] {
            XCTAssertTrue(app.descendants(matching: .any)[identifier].waitForExistence(timeout: 3))
        }

        app.buttons["mealCamera.close"].tap()
        XCTAssertTrue(app.navigationBars["Meal Photo"].waitForExistence(timeout: 3))
        app.navigationBars["Meal Photo"].buttons["Close"].tap()
        app.tabBars.buttons["Today"].tap()
        XCTAssertEqual(app.staticTexts["fuel.calories"].label, "0 kcal")
        XCTAssertFalse(app.buttons["Meal draft waiting for review"].exists)

        app.tabBars.buttons["Meal"].tap()
        app.buttons["Take Photo"].tap()
        app.buttons["mealCamera.shutter"].tap()
        XCTAssertTrue(app.otherElements["mealCapture.photo"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.navigationBars["AI photo consent"].waitForExistence(timeout: 5))
    }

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
        XCTAssertTrue(app.buttons["Discard Photo"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Keep Editing"].exists)
        tapDiscardPreparedPhoto(in: app)
        XCTAssertTrue(app.navigationBars["Manual Entry"].waitForExistence(timeout: 3))
    }

    func testPreparedPhotoCollapsesSourcesAndRequiresExplicitDiscard() {
        let app = launchFixture(resetAIState: true)
        openFixturePhoto(in: app)
        XCTAssertTrue(app.navigationBars["AI photo consent"].waitForExistence(timeout: 5))
        app.buttons["Not now"].tap()

        XCTAssertFalse(app.otherElements["mealCapture.sources"].exists)
        XCTAssertTrue(app.buttons["mealCapture.replacePhoto"].exists)
        app.navigationBars["Meal Photo"].buttons["Close"].tap()

        XCTAssertTrue(app.buttons["Discard Photo"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Keep Editing"].exists)
        app.buttons["Keep Editing"].tap()
        XCTAssertTrue(app.otherElements["mealCapture.photo"].exists)

        app.navigationBars["Meal Photo"].buttons["Close"].tap()
        tapDiscardPreparedPhoto(in: app)
        XCTAssertFalse(app.navigationBars["Meal Photo"].waitForExistence(timeout: 2))
        app.tabBars.buttons["Today"].tap()
        XCTAssertEqual(app.staticTexts["fuel.calories"].label, "0 kcal")
    }

    func testReplacingPreparedPhotoReturnsToExplicitSourceChoice() {
        let app = launchFixture(resetAIState: true)
        openFixturePhoto(in: app)
        XCTAssertTrue(app.navigationBars["AI photo consent"].waitForExistence(timeout: 5))
        app.buttons["Not now"].tap()
        app.buttons["mealCapture.replacePhoto"].tap()

        XCTAssertTrue(app.buttons["Take New Photo"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Choose Different Photo"].exists)
        XCTAssertTrue(app.buttons["Cancel"].exists)
    }

    func testReplacementCameraCancellationKeepsPreparedPhoto() {
        let app = launchFixture(resetAIState: true)
        openFixturePhoto(in: app)
        XCTAssertTrue(app.navigationBars["AI photo consent"].waitForExistence(timeout: 5))
        app.buttons["Not now"].tap()
        app.buttons["mealCapture.replacePhoto"].tap()
        app.buttons["Take New Photo"].tap()
        app.buttons["mealCamera.close"].tap()

        XCTAssertTrue(app.otherElements["mealCapture.photo"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["mealCapture.replacePhoto"].exists)
    }

    func testFixtureConsentIsProcessLocalAndRevocationPreservesConfirmedMeal() {
        let app = launchFixture(resetAIState: true, includeMeal: true)
        openFixturePhoto(in: app)
        XCTAssertTrue(app.navigationBars["AI photo consent"].waitForExistence(timeout: 5))
        app.buttons["Allow AI analysis"].tap()
        XCTAssertTrue(app.staticTexts["Photo ready for analysis"].waitForExistence(timeout: 3))
        discardPreparedPhotoAndClose(in: app)

        openFixturePhoto(in: app)
        XCTAssertTrue(app.staticTexts["Photo ready for analysis"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.navigationBars["AI photo consent"].exists)
        discardPreparedPhotoAndClose(in: app)

        app.terminate()
        app.launchArguments = fixtureArguments(resetAIState: false, includeMeal: true)
        app.launch()
        openFixturePhoto(in: app)
        XCTAssertTrue(app.navigationBars["AI photo consent"].waitForExistence(timeout: 5))
        app.buttons["Allow AI analysis"].tap()
        XCTAssertTrue(app.staticTexts["Photo ready for analysis"].waitForExistence(timeout: 3))
        discardPreparedPhotoAndClose(in: app)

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

    func testFixtureAISettingsPersistOnlyWithinProcessWithoutPreloadingTokenInput() {
        let app = launchFixture(resetAIState: true)
        openFixturePhoto(in: app)
        app.buttons["Allow AI analysis"].tap()
        discardPreparedPhotoAndClose(in: app)
        openAISettings(in: app)

        let endpoint = "https://example.test/api/meal-estimate"
        let token = UUID().uuidString
        enter(endpoint, in: app.textFields["Vercel HTTPS endpoint"], app: app)
        app.buttons["Save endpoint"].tap()
        enter(token, in: app.secureTextFields["Replacement token"], app: app)
        app.buttons["Save replacement token"].tap()
        XCTAssertTrue(app.staticTexts["Token stored"].waitForExistence(timeout: 3))
        XCTAssertEqual(app.secureTextFields["Replacement token"].value as? String, "Replacement token")

        app.navigationBars["AI Meal Photos"].buttons["More"].tap()
        openAISettings(in: app)
        XCTAssertEqual(app.textFields["Vercel HTTPS endpoint"].value as? String, endpoint)
        XCTAssertTrue(app.staticTexts["Token stored"].exists)
        XCTAssertTrue(app.staticTexts["AI consent granted"].exists)
        XCTAssertEqual(app.secureTextFields["Replacement token"].value as? String, "Replacement token")

        app.terminate()
        app.launchArguments = fixtureArguments(resetAIState: false)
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
                discardPreparedPhotoAndClose(in: app)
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

    func testStructuredReviewShowsEveryEstimateFieldRecalculatesAndConfirmsOnce() {
        let app = launchFixture(resetAIState: true)
        openFixturePhoto(in: app)
        XCTAssertTrue(app.navigationBars["AI photo consent"].waitForExistence(timeout: 5))
        app.buttons["Allow AI analysis"].tap()
        let analyze = app.buttons["mealCapture.analyze"]
        analyze.scrollToVisible(in: app)
        analyze.tap()

        XCTAssertTrue(app.navigationBars["Review Estimate"].waitForExistence(timeout: 5))
        for label in [
            "Nutrition estimate",
            "500 kcal estimated",
            "400–600 kcal estimated range",
            "Estimated Medium confidence",
            "Portion is visible",
            "one plate",
            "350 kcal estimated; 300-400 range",
            "Protein 20 g",
            "Carbohydrate 45 g",
            "Fat 10 g",
            "Fibre 4 g",
            "Skin partly eaten"
        ] {
            let value = app.descendants(matching: .any)[label]
            value.scrollToVisible(in: app)
            XCTAssertTrue(value.exists, label)
        }
        XCTAssertEqual(app.staticTexts["mealReview.summary.name"].label, "Chicken rice")
        XCTAssertTrue(
            app.otherElements["mealReview.item.0.row"].staticTexts["Chicken rice"].exists
        )
        XCTAssertTrue(app.staticTexts["mealReview.summary.timestamp"].exists)
        XCTAssertFalse(app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS[c] 'Measured'")
        ).firstMatch.exists)

        let edit = app.buttons["mealReview.item.0.edit"]
        edit.scrollToVisible(in: app)
        edit.tap()
        XCTAssertTrue(app.navigationBars["Edit"].waitForExistence(timeout: 3))
        replaceText(in: app.textFields["mealItem.caloriesBest"], with: "400", app: app)
        app.buttons["Save Item"].tap()

        let recalculatedTotal = app.staticTexts["mealReview.summary.calories"]
        recalculatedTotal.scrollBackToVisible(in: app)
        XCTAssertEqual(recalculatedTotal.label, "550 kcal estimated")
        for label in [
            "Cucumber",
            "small side",
            "150 kcal estimated; 100-200 range",
            "Protein 5 g",
            "Carbohydrate 20 g",
            "Fat 3 g",
            "Fibre 2 g",
            "How much rice?",
            "Rice changes calories most."
        ] {
            let value = app.descendants(matching: .any)[label]
            value.scrollToVisible(in: app)
            XCTAssertTrue(value.exists, label)
        }
        let clarification = app.buttons["mealReview.clarification.option.0"]
        clarification.scrollToVisible(in: app)
        clarification.tap()
        XCTAssertTrue(app.staticTexts["Selected: Half plate"].waitForExistence(timeout: 3))
        XCTAssertEqual(app.staticTexts["mealReview.summary.calories"].label, "550 kcal estimated")
        for label in ["Standard preparation", "Single photo estimate"] {
            let value = app.descendants(matching: .any)[label]
            value.scrollToVisible(in: app)
            XCTAssertTrue(value.exists, label)
        }

        let confirm = app.buttons["mealReview.confirm"]
        confirm.scrollToVisible(in: app)
        XCTAssertTrue(confirm.isEnabled)
        confirm.tap()
        XCTAssertFalse(app.navigationBars["Review Estimate"].waitForExistence(timeout: 2))

        app.tabBars.buttons["Today"].tap()
        let calories = app.staticTexts["fuel.calories"]
        calories.scrollToVisible(in: app)
        XCTAssertEqual(calories.label, "550 kcal")
        XCTAssertFalse(app.buttons["Meal draft waiting for review"].exists)
    }

    func testSummaryAppearsBeforeItemsAndExposesEveryNutritionMetric() {
        let app = launchFixture(resetAIState: true)
        openFixtureReview(in: app)

        let summary = app.otherElements["mealReview.summary"]
        let items = app.otherElements["mealReview.items"]
        XCTAssertTrue(summary.waitForExistence(timeout: 3))
        XCTAssertTrue(items.exists)
        XCTAssertLessThan(summary.frame.minY, items.frame.minY)

        for identifier in [
            "mealReview.summary.calories",
            "mealReview.summary.range",
            "mealReview.summary.macro.protein",
            "mealReview.summary.macro.carbs",
            "mealReview.summary.macro.fat",
            "mealReview.summary.macro.fibre"
        ] {
            XCTAssertTrue(app.staticTexts[identifier].exists, identifier)
        }
    }

    func testMealLevelEditorPrefillsAndSavesAllSevenNutritionValuesAndNote() {
        let app = launchPendingReviewFixture()
        openPendingReview(in: app)
        app.buttons["mealReview.editValues"].tap()

        XCTAssertTrue(app.navigationBars["Edit Meal Values"].waitForExistence(timeout: 3))
        XCTAssertEqual(app.textFields["mealNutritionEditor.mealName"].value as? String, "Chicken rice")
        XCTAssertEqual(app.textViews["mealNutritionEditor.note"].value as? String, "Less rice")
        XCTAssertEqual(app.textFields["mealNutritionEditor.caloriesBest"].value as? String, "500")
        XCTAssertEqual(app.textFields["mealNutritionEditor.caloriesLower"].value as? String, "400")
        XCTAssertEqual(app.textFields["mealNutritionEditor.caloriesUpper"].value as? String, "600")
        let timestamp = app.datePickers["mealNutritionEditor.timestamp"]
        XCTAssertTrue(timestamp.waitForExistence(timeout: 3))
        let timestampButtons = timestamp.buttons.allElementsBoundByIndex
        guard timestampButtons.count >= 3 else {
            XCTFail("Expected DatePicker wrapper, date, and time buttons")
            return
        }
        let dateLabel = timestampButtons[timestampButtons.count - 2].label
        for component in ["Jul", "13", "2026"] {
            XCTAssertTrue(dateLabel.contains(component), dateLabel)
        }
        let timeLabel = timestampButtons[timestampButtons.count - 1].label
        XCTAssertTrue(timeLabel.contains("12:30"), timeLabel)
        assertValue("25.0", in: app.textFields["mealNutritionEditor.protein"], app: app)
        assertValue("65.0", in: app.textFields["mealNutritionEditor.carbs"], app: app)
        assertValue("13.0", in: app.textFields["mealNutritionEditor.fat"], app: app)
        assertValue("6.0", in: app.textFields["mealNutritionEditor.fibre"], app: app)

        let note = app.textViews["mealNutritionEditor.note"]
        note.scrollBackToVisible(in: app)
        replaceText(in: note, with: "Extra sauce", app: app)
        replaceText(in: app.textFields["mealNutritionEditor.caloriesLower"], with: "500", app: app)
        replaceText(in: app.textFields["mealNutritionEditor.caloriesBest"], with: "620", app: app)
        replaceText(in: app.textFields["mealNutritionEditor.caloriesUpper"], with: "760", app: app)
        replaceText(in: app.textFields["mealNutritionEditor.protein"], with: "31", app: app)
        replaceText(in: app.textFields["mealNutritionEditor.carbs"], with: "72", app: app)
        replaceText(in: app.textFields["mealNutritionEditor.fat"], with: "18", app: app)
        replaceText(in: app.textFields["mealNutritionEditor.fibre"], with: "8", app: app)
        app.buttons["mealNutritionEditor.save"].tap()

        XCTAssertEqual(app.staticTexts["mealReview.summary.calories"].label, "620 kcal estimated")
        XCTAssertEqual(app.staticTexts["mealReview.summary.range"].label, "500–760 kcal estimated range")
        XCTAssertTrue(app.staticTexts["Meal totals edited separately from detected items"].exists)
    }

    func testMealLevelEditorBlocksInvalidRangeAndMacro() {
        let app = launchFixture(resetAIState: true)
        openFixtureReview(in: app)
        app.buttons["mealReview.editValues"].tap()
        replaceText(in: app.textFields["mealNutritionEditor.caloriesLower"], with: "700", app: app)
        replaceText(in: app.textFields["mealNutritionEditor.caloriesBest"], with: "600", app: app)
        replaceText(in: app.textFields["mealNutritionEditor.protein"], with: "1001", app: app)

        XCTAssertTrue(app.staticTexts["mealNutritionEditor.calories.error"].exists)
        XCTAssertTrue(app.staticTexts["mealNutritionEditor.macros.error"].exists)
        XCTAssertFalse(app.buttons["mealNutritionEditor.save"].isEnabled)
    }

    func testItemEditRetainsMealOverrideUntilUseItemSum() {
        let app = launchFixture(resetAIState: true)
        openFixtureReview(in: app)
        app.buttons["mealReview.editValues"].tap()
        replaceText(in: app.textFields["mealNutritionEditor.caloriesBest"], with: "620", app: app)
        replaceText(in: app.textFields["mealNutritionEditor.caloriesUpper"], with: "760", app: app)
        app.buttons["mealNutritionEditor.save"].tap()

        app.buttons["mealReview.item.0.edit"].tap()
        replaceText(in: app.textFields["mealItem.caloriesBest"], with: "400", app: app)
        app.buttons["Save Item"].tap()

        XCTAssertEqual(app.staticTexts["mealReview.summary.calories"].label, "620 kcal estimated")
        XCTAssertTrue(app.staticTexts["Meal totals edited separately from detected items"].exists)
        app.buttons["mealReview.override.useItemSum"].tap()
        XCTAssertEqual(app.staticTexts["mealReview.summary.calories"].label, "550 kcal estimated")
        XCTAssertFalse(app.staticTexts["Meal totals edited separately from detected items"].exists)
    }

    func testMacroOnlyOverrideShowsDetectedItemSumDisclosure() {
        let app = launchFixture(resetAIState: true)
        openFixtureReview(in: app)
        app.buttons["mealReview.editValues"].tap()
        replaceText(in: app.textFields["mealNutritionEditor.protein"], with: "31", app: app)
        app.buttons["mealNutritionEditor.save"].tap()

        XCTAssertTrue(app.staticTexts["mealReview.override.notice"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["mealReview.override.itemSum"].exists)
        XCTAssertEqual(app.staticTexts["mealReview.summary.calories"].label, "500 kcal estimated")
    }

    func testInvalidEstimatedItemEditShowsFieldErrorAndBlocksSave() {
        let app = launchFixture(resetAIState: true)
        openFixtureReview(in: app)

        let edit = app.buttons["mealReview.item.0.edit"]
        edit.scrollToVisible(in: app)
        edit.tap()
        XCTAssertTrue(app.staticTexts["Estimated item name"].exists)
        replaceText(in: app.textFields["mealItem.caloriesBest"], with: "-1", app: app)

        XCTAssertTrue(app.staticTexts["mealItem.caloriesBest.error"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["Save Item"].isEnabled)
        XCTAssertTrue(app.navigationBars["Edit"].buttons["Cancel"].isHittable)
    }

    func testFailedAnalysisOffersRetryManualEntryAndUsesSameFixtureDraft() {
        let app = XCUIApplication()
        app.launchArguments = fixtureArguments(resetAIState: true) + ["-FixtureMealAnalysisFailOnce"]
        app.launch()
        openFixturePhoto(in: app)
        app.buttons["Allow AI analysis"].tap()
        let analyze = app.buttons["mealCapture.analyze"]
        analyze.scrollToVisible(in: app)
        analyze.tap()

        XCTAssertTrue(app.staticTexts["Analysis unavailable"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["mealCapture.retry"].exists)
        XCTAssertTrue(app.buttons["mealCapture.manualEntry"].exists)
        app.buttons["mealCapture.retry"].tap()
        XCTAssertTrue(app.navigationBars["Review Estimate"].waitForExistence(timeout: 5))
    }

    func testTodayRestoresPendingReviewCommandAndOpensDraft() {
        let app = XCUIApplication()
        app.launchArguments = fixtureArguments(resetAIState: true) + ["-FixturePendingMealDraft"]
        app.launch()

        let command = app.buttons["Meal draft waiting for review"]
        command.scrollToVisible(in: app)
        XCTAssertTrue(command.waitForExistence(timeout: 3))
        XCTAssertEqual(app.staticTexts["fuel.calories"].label, "0 kcal")
        command.tap()
        XCTAssertTrue(app.navigationBars["Review Estimate"].waitForExistence(timeout: 3))
    }

    func testClosingOrReplacingPersistedDraftRequiresExplicitChoice() {
        let app = XCUIApplication()
        app.launchArguments = fixtureArguments(resetAIState: true) + ["-FixturePendingMealDraft"]
        app.launch()
        let pending = app.buttons["Meal draft waiting for review"]
        pending.scrollToVisible(in: app)
        pending.tap()

        app.navigationBars["Review Estimate"].buttons["Cancel"].tap()
        XCTAssertTrue(app.buttons["Keep Draft"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Discard Draft"].exists)
        app.buttons["Keep Draft"].tap()
        XCTAssertFalse(app.navigationBars["Review Estimate"].waitForExistence(timeout: 2))

        app.tabBars.buttons["Meal"].tap()
        app.buttons["Use test photo"].tap()
        XCTAssertTrue(app.buttons["Review Draft"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Discard and Replace"].exists)
    }

    func testRestoredFailedDraftShowsExactPhotoAndNoteAndLocksReplacementInputs() {
        let app = XCUIApplication()
        app.launchArguments = fixtureArguments(resetAIState: true) + ["-FixturePendingFailedDraft"]
        app.launch()

        let pending = app.buttons["Meal draft waiting to retry"]
        pending.scrollToVisible(in: app)
        XCTAssertTrue(pending.waitForExistence(timeout: 3))
        pending.tap()

        XCTAssertTrue(app.navigationBars["Meal Photo"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.otherElements["mealCapture.photo"].waitForExistence(timeout: 3))
        let note = app.textViews["mealCapture.note.input"]
        XCTAssertEqual(note.value as? String, "Less rice")
        XCTAssertFalse(note.isEnabled)
        XCTAssertFalse(app.otherElements["mealCapture.sources"].exists)
        XCTAssertTrue(app.buttons["mealCapture.retry"].exists)
    }

    func testManualEntryKeepDecisionPreservesPendingDraft() {
        let app = XCUIApplication()
        app.launchArguments = fixtureArguments(resetAIState: true) + ["-FixturePendingFailedDraft"]
        app.launch()
        let pending = app.buttons["Meal draft waiting to retry"]
        pending.scrollToVisible(in: app)
        pending.tap()
        XCTAssertTrue(app.navigationBars["Meal Photo"].waitForExistence(timeout: 3))

        let manualEntry = app.buttons["mealCapture.manualEntry"]
        manualEntry.scrollToVisible(in: app)
        manualEntry.tap()

        XCTAssertTrue(app.buttons["Keep Draft"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Discard Draft"].exists)
        XCTAssertFalse(app.navigationBars["Manual Entry"].exists)
        app.buttons["Keep Draft"].tap()
        XCTAssertTrue(app.navigationBars["Manual Entry"].waitForExistence(timeout: 3))
        app.navigationBars["Manual Entry"].buttons["Cancel"].tap()

        let restored = app.buttons["Meal draft waiting to retry"]
        restored.scrollToVisible(in: app)
        XCTAssertTrue(restored.waitForExistence(timeout: 3))
    }

    func testManualEntryDiscardDecisionRemovesPendingDraft() {
        let app = XCUIApplication()
        app.launchArguments = fixtureArguments(resetAIState: true) + ["-FixturePendingFailedDraft"]
        app.launch()
        let pending = app.buttons["Meal draft waiting to retry"]
        pending.scrollToVisible(in: app)
        pending.tap()
        XCTAssertTrue(app.navigationBars["Meal Photo"].waitForExistence(timeout: 3))

        let manualEntry = app.buttons["mealCapture.manualEntry"]
        manualEntry.scrollToVisible(in: app)
        manualEntry.tap()

        XCTAssertTrue(app.buttons["Discard Draft"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Keep Draft"].exists)
        XCTAssertFalse(app.navigationBars["Manual Entry"].exists)
        app.buttons["Discard Draft"].tap()
        XCTAssertTrue(app.navigationBars["Manual Entry"].waitForExistence(timeout: 3))
        app.navigationBars["Manual Entry"].buttons["Cancel"].tap()

        XCTAssertFalse(app.buttons["Meal draft waiting to retry"].waitForExistence(timeout: 2))
    }

    func testKeepDraftPersistsReviewEditsBeforeDismissalAndReopen() {
        let app = launchPendingReviewFixture()
        let pending = app.buttons["Meal draft waiting for review"]
        pending.scrollToVisible(in: app)
        pending.tap()

        app.buttons["mealReview.editValues"].tap()
        XCTAssertTrue(app.navigationBars["Edit Meal Values"].waitForExistence(timeout: 3))
        replaceText(in: app.textFields["mealNutritionEditor.mealName"], with: "Saved review estimate", app: app)
        let expectedTimestampValue = changeEditorTime(in: app)
        replaceText(in: app.textViews["mealNutritionEditor.note"], with: "Extra sauce", app: app)
        replaceText(in: app.textFields["mealNutritionEditor.caloriesLower"], with: "500", app: app)
        replaceText(in: app.textFields["mealNutritionEditor.caloriesBest"], with: "620", app: app)
        replaceText(in: app.textFields["mealNutritionEditor.caloriesUpper"], with: "760", app: app)
        replaceText(in: app.textFields["mealNutritionEditor.protein"], with: "31", app: app)
        replaceText(in: app.textFields["mealNutritionEditor.carbs"], with: "72", app: app)
        replaceText(in: app.textFields["mealNutritionEditor.fat"], with: "18", app: app)
        replaceText(in: app.textFields["mealNutritionEditor.fibre"], with: "8", app: app)
        app.buttons["mealNutritionEditor.save"].tap()

        XCTAssertEqual(app.staticTexts["mealReview.summary.calories"].label, "620 kcal estimated")
        app.navigationBars["Review Estimate"].buttons["Cancel"].tap()
        app.buttons["Keep Draft"].tap()
        XCTAssertFalse(app.navigationBars["Review Estimate"].waitForExistence(timeout: 2))

        let restored = app.buttons["Meal draft waiting for review"]
        restored.scrollToVisible(in: app)
        restored.tap()
        XCTAssertEqual(app.staticTexts["mealReview.summary.calories"].label, "620 kcal estimated")
        app.buttons["mealReview.editValues"].tap()
        XCTAssertTrue(app.navigationBars["Edit Meal Values"].waitForExistence(timeout: 3))
        assertValue("Saved review estimate", in: app.textFields["mealNutritionEditor.mealName"], app: app)
        assertTimestamp(
            expectedTimestampValue,
            in: app.datePickers["mealNutritionEditor.timestamp"],
            app: app
        )
        assertValue("Extra sauce", in: app.textViews["mealNutritionEditor.note"], app: app)
        assertValue("500", in: app.textFields["mealNutritionEditor.caloriesLower"], app: app)
        assertValue("620", in: app.textFields["mealNutritionEditor.caloriesBest"], app: app)
        assertValue("760", in: app.textFields["mealNutritionEditor.caloriesUpper"], app: app)
        assertValue("31.0", in: app.textFields["mealNutritionEditor.protein"], app: app)
        assertValue("72.0", in: app.textFields["mealNutritionEditor.carbs"], app: app)
        assertValue("18.0", in: app.textFields["mealNutritionEditor.fat"], app: app)
        assertValue("8.0", in: app.textFields["mealNutritionEditor.fibre"], app: app)
    }

    func testEditorBackgroundAutosaveRecordsExactWriteBeforeAnyLaterSave() {
        let app = launchPendingReviewFixture(extraArguments: ["-FixturePendingDraftRecording"])
        openPendingReview(in: app)
        assertPendingDraftRecording(
            in: app,
            saveCount: 0,
            mealName: "Chicken rice",
            timestamp: "2026-07-13T04:30:00Z",
            note: "Less rice",
            caloriesLower: "400",
            caloriesBest: "500",
            caloriesUpper: "600",
            protein: "25.0",
            carbs: "65.0",
            fat: "13.0",
            fibre: "6.0",
            overrideState: "nil"
        )
        app.buttons["mealReview.editValues"].tap()
        XCTAssertTrue(app.navigationBars["Edit Meal Values"].waitForExistence(timeout: 3))

        replaceText(in: app.textFields["mealNutritionEditor.mealName"], with: "Background saved meal", app: app)
        _ = changeEditorTime(in: app)
        replaceText(in: app.textViews["mealNutritionEditor.note"], with: "Background note", app: app)
        replaceText(in: app.textFields["mealNutritionEditor.caloriesLower"], with: "500", app: app)
        replaceText(in: app.textFields["mealNutritionEditor.caloriesBest"], with: "620", app: app)
        replaceText(in: app.textFields["mealNutritionEditor.caloriesUpper"], with: "760", app: app)
        replaceText(in: app.textFields["mealNutritionEditor.protein"], with: "31", app: app)
        replaceText(in: app.textFields["mealNutritionEditor.carbs"], with: "72", app: app)
        replaceText(in: app.textFields["mealNutritionEditor.fat"], with: "18", app: app)
        replaceText(in: app.textFields["mealNutritionEditor.fibre"], with: "8", app: app)

        backgroundAndActivate(app)
        XCTAssertTrue(app.navigationBars["Edit Meal Values"].waitForExistence(timeout: 3))
        app.navigationBars["Edit Meal Values"].buttons["Cancel"].tap()
        XCTAssertTrue(app.navigationBars["Review Estimate"].waitForExistence(timeout: 3))

        assertPendingDraftRecording(
            in: app,
            saveCount: 1,
            mealName: "Background saved meal",
            timestamp: "2026-07-13T05:45:00Z",
            note: "Background note",
            caloriesLower: "500",
            caloriesBest: "620",
            caloriesUpper: "760",
            protein: "31.0",
            carbs: "72.0",
            fat: "18.0",
            fibre: "8.0",
            overrideState: "present"
        )
    }

    func testInvalidEditorBackgroundDoesNotWriteOrMutatePersistedDraft() {
        let app = launchPendingReviewFixture(extraArguments: ["-FixturePendingDraftRecording"])
        openPendingReview(in: app)
        app.buttons["mealReview.editValues"].tap()
        XCTAssertTrue(app.navigationBars["Edit Meal Values"].waitForExistence(timeout: 3))
        replaceText(in: app.textFields["mealNutritionEditor.caloriesLower"], with: "700", app: app)
        replaceText(in: app.textFields["mealNutritionEditor.caloriesBest"], with: "600", app: app)

        backgroundAndActivate(app)
        app.navigationBars["Edit Meal Values"].buttons["Cancel"].tap()
        XCTAssertTrue(app.navigationBars["Review Estimate"].waitForExistence(timeout: 3))
        assertPendingDraftRecording(
            in: app,
            saveCount: 0,
            mealName: "Chicken rice",
            timestamp: "2026-07-13T04:30:00Z",
            note: "Less rice",
            caloriesLower: "400",
            caloriesBest: "500",
            caloriesUpper: "600",
            protein: "25.0",
            carbs: "65.0",
            fat: "13.0",
            fibre: "6.0",
            overrideState: "nil"
        )
    }

    func testFailedEditorBackgroundAutosaveRevealsErrorOnForegroundInsideEditor() {
        let app = launchPendingReviewFixture(extraArguments: ["-FixturePendingDraftSaveFailure"])
        openPendingReview(in: app)
        app.buttons["mealReview.editValues"].tap()
        XCTAssertTrue(app.navigationBars["Edit Meal Values"].waitForExistence(timeout: 3))

        backgroundAndActivate(app)

        XCTAssertTrue(app.navigationBars["Edit Meal Values"].waitForExistence(timeout: 3))
        let error = app.staticTexts["mealNutritionEditor.autosave.error"]
        XCTAssertTrue(error.waitForExistence(timeout: 3))
        XCTAssertTrue(error.isHittable)
        XCTAssertEqual(error.label, "Meal draft changes could not be saved. Try again.")
    }

    func testFailedKeepAndDiscardStayVisibleWithCuratedStorageError() {
        let app = XCUIApplication()
        app.launchArguments = fixtureArguments(resetAIState: true)
            + ["-FixturePendingMealDraft", "-FixturePendingDraftSaveFailure"]
        app.launch()
        let pending = app.buttons["Meal draft waiting for review"]
        pending.scrollToVisible(in: app)
        pending.tap()

        app.buttons["mealReview.editValues"].tap()
        XCTAssertTrue(app.navigationBars["Edit Meal Values"].waitForExistence(timeout: 3))
        replaceText(
            in: app.textFields["mealNutritionEditor.mealName"],
            with: "Unsaved review estimate",
            app: app
        )
        app.buttons["mealNutritionEditor.save"].tap()
        XCTAssertTrue(app.navigationBars["Review Estimate"].waitForExistence(timeout: 3))
        app.navigationBars["Review Estimate"].buttons["Cancel"].tap()
        app.buttons["Keep Draft"].tap()

        XCTAssertTrue(app.navigationBars["Review Estimate"].waitForExistence(timeout: 3))
        let error = app.staticTexts["Meal draft changes could not be saved. Try again."]
        error.scrollToVisible(in: app)
        XCTAssertTrue(error.exists)
    }

    func testFailedDiscardKeepsCaptureAndPersistedDraftVisible() {
        let app = XCUIApplication()
        app.launchArguments = fixtureArguments(resetAIState: true)
            + ["-FixturePendingFailedDraft", "-FixturePendingDraftDeleteFailure"]
        app.launch()
        let pending = app.buttons["Meal draft waiting to retry"]
        pending.scrollToVisible(in: app)
        pending.tap()

        app.navigationBars["Meal Photo"].buttons["Close"].tap()
        app.buttons["Discard Draft"].tap()

        XCTAssertTrue(app.navigationBars["Meal Photo"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["Meal draft changes could not be saved. Try again."].exists)
        XCTAssertTrue(app.otherElements["mealCapture.photo"].exists)
    }

    func testEstimatedProvenanceAndItemCountAreEditableWithDuplicateRows() {
        let app = XCUIApplication()
        app.launchArguments = fixtureArguments(resetAIState: true) + ["-FixturePendingMealDraft"]
        app.launch()
        let pending = app.buttons["Meal draft waiting for review"]
        pending.scrollToVisible(in: app)
        pending.tap()

        let provenance = app.buttons["mealReview.provenance.edit"]
        provenance.scrollToVisible(in: app)
        provenance.tap()
        XCTAssertTrue(app.navigationBars["Edit Estimated Provenance"].waitForExistence(timeout: 3))
        app.buttons["Low"].tap()
        replaceText(
            in: app.textViews["mealProvenance.confidenceReasons"],
            with: "Repeated reason\nRepeated reason",
            app: app
        )
        replaceText(
            in: app.textViews["mealProvenance.assumptions"],
            with: "Repeated assumption\nRepeated assumption",
            app: app
        )
        replaceText(
            in: app.textViews["mealProvenance.warnings"],
            with: "Repeated warning\nRepeated warning",
            app: app
        )
        app.buttons["Save Estimated Provenance"].tap()

        for identifier in [
            "mealReview.confidenceReason.0",
            "mealReview.confidenceReason.1",
            "mealReview.assumption.0",
            "mealReview.assumption.1",
            "mealReview.warning.0",
            "mealReview.warning.1"
        ] {
            let row = app.staticTexts[identifier]
            row.scrollToVisible(in: app)
            XCTAssertTrue(row.exists, identifier)
        }

        let add = app.buttons["mealReview.item.add"]
        add.scrollToVisible(in: app)
        add.tap()
        XCTAssertTrue(app.navigationBars["Edit"].waitForExistence(timeout: 3))
        replaceText(in: app.textFields["mealItem.name"], with: "Added item", app: app)
        app.buttons["Save Item"].tap()
        for _ in 0..<8 { app.swipeDown() }
        XCTAssertEqual(app.staticTexts["mealReview.summary.calories"].label, "501 kcal estimated")

        let remove = app.buttons["mealReview.item.2.remove"]
        remove.scrollToVisible(in: app)
        XCTAssertTrue(remove.label.hasPrefix("Remove estimated item Added item"))
        remove.tap()
        let restoredTotal = app.staticTexts["mealReview.summary.calories"]
        restoredTotal.scrollBackToVisible(in: app)
        XCTAssertEqual(restoredTotal.label, "500 kcal estimated")
        XCTAssertFalse(app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS[c] 'Measured'")
        ).firstMatch.exists)
    }

    func testReviewedOverrideLogsFuelExactlyOnceAndClearsDraft() {
        let app = launchPendingReviewFixture()
        openPendingReview(in: app)

        app.buttons["mealReview.editValues"].tap()
        XCTAssertTrue(app.navigationBars["Edit Meal Values"].waitForExistence(timeout: 3))
        replaceText(
            in: app.textFields["mealNutritionEditor.caloriesBest"],
            with: "620",
            app: app
        )
        replaceText(
            in: app.textFields["mealNutritionEditor.caloriesUpper"],
            with: "760",
            app: app
        )
        app.buttons["mealNutritionEditor.save"].tap()

        XCTAssertFalse(app.navigationBars["Edit Meal Values"].waitForExistence(timeout: 2))
        XCTAssertTrue(app.navigationBars["Review Estimate"].waitForExistence(timeout: 3))
        XCTAssertEqual(
            app.staticTexts["mealReview.summary.range"].label,
            "400–760 kcal estimated range"
        )
        app.buttons["mealReview.confirm"].tap()

        XCTAssertFalse(app.navigationBars["Review Estimate"].waitForExistence(timeout: 2))
        XCTAssertFalse(app.buttons["today.pendingMealDraft"].waitForExistence(timeout: 2))

        let sync = app.staticTexts["fuel.sync"]
        sync.scrollToVisible(in: app)
        assertLabel("All meals synced", for: sync)
        assertLabel("Health", for: app.staticTexts["fuel.provenance"])
        XCTAssertEqual(app.staticTexts["fuel.calories"].label, "620 kcal")
        XCTAssertEqual(app.staticTexts["fuel.range"].label, "400-760 estimated range")

        app.tabBars.buttons["Meal"].tap()
        let mealIdentifier = "meal.40000000-0000-4000-8000-000000000001"
        let row = app.otherElements[mealIdentifier]
        row.scrollToVisible(in: app)
        XCTAssertTrue(row.waitForExistence(timeout: 3))
        XCTAssertEqual(app.otherElements.matching(identifier: mealIdentifier).count, 1)
    }

    func testSummaryFirstReviewAtAccessibilityXXXLKeepsControlsReachable() {
        let app = launchPendingReviewFixture(extraArguments: [
            "-UIPreferredContentSizeCategoryName",
            "UICTContentSizeCategoryAccessibilityXXXL"
        ])
        openPendingReview(in: app)
        XCTAssertTrue(app.scrollViews["mealReview.scroll"].waitForExistence(timeout: 3))

        for identifier in [
            "mealReview.summary.calories",
            "mealReview.summary.range",
            "mealReview.summary.macro.protein",
            "mealReview.summary.macro.carbs",
            "mealReview.summary.macro.fat",
            "mealReview.summary.macro.fibre"
        ] {
            assertVisibleText(app.staticTexts[identifier], identifier: identifier, in: app)
        }

        for identifier in [
            "mealReview.item.0.edit",
            "mealReview.item.add",
            "mealReview.clarification.option.0",
            "mealReview.provenance.edit",
            "mealReview.confirm"
        ] {
            assertReachableControl(app.buttons[identifier], identifier: identifier, in: app)
        }

        let editValues = app.buttons["mealReview.editValues"]
        assertVisibleHittableControl(editValues, identifier: "mealReview.editValues", in: app)
        editValues.tap()
        XCTAssertTrue(app.navigationBars["Edit Meal Values"].waitForExistence(timeout: 3))

        assertVisibleHittableControl(
            app.textFields["mealNutritionEditor.mealName"],
            identifier: "mealNutritionEditor.mealName",
            in: app
        )
        assertVisibleHittableControl(
            app.datePickers["mealNutritionEditor.timestamp"],
            identifier: "mealNutritionEditor.timestamp",
            in: app
        )
        assertVisibleHittableControl(
            app.textViews["mealNutritionEditor.note"],
            identifier: "mealNutritionEditor.note",
            in: app
        )
        for identifier in [
            "mealNutritionEditor.caloriesLower",
            "mealNutritionEditor.caloriesBest",
            "mealNutritionEditor.caloriesUpper",
            "mealNutritionEditor.protein",
            "mealNutritionEditor.carbs",
            "mealNutritionEditor.fat",
            "mealNutritionEditor.fibre"
        ] {
            assertVisibleHittableControl(
                app.textFields[identifier],
                identifier: identifier,
                in: app
            )
        }

        let reviewItems = app.buttons["mealNutritionEditor.items"]
        assertReachableControl(reviewItems, identifier: "mealNutritionEditor.items", in: app)
        assertOperableSystemControl(
            app.buttons["mealNutritionEditor.save"],
            identifier: "mealNutritionEditor.save",
            in: app
        )
        let editorCancel = app.navigationBars["Edit Meal Values"].buttons["Cancel"]
        assertOperableSystemControl(
            editorCancel,
            identifier: "Edit Meal Values.Cancel",
            in: app
        )
        editorCancel.tap()
        XCTAssertTrue(app.navigationBars["Review Estimate"].waitForExistence(timeout: 3))

        assertVisibleHittableControl(
            app.buttons["mealReview.editValues"],
            identifier: "mealReview.editValues after Cancel",
            in: app
        )
        app.buttons["mealReview.editValues"].tap()
        XCTAssertTrue(app.navigationBars["Edit Meal Values"].waitForExistence(timeout: 3))
        let save = app.buttons["mealNutritionEditor.save"]
        assertOperableSystemControl(
            save,
            identifier: "mealNutritionEditor.save reopened",
            in: app
        )
        save.tap()
        XCTAssertTrue(app.navigationBars["Review Estimate"].waitForExistence(timeout: 3))

        assertVisibleHittableControl(
            app.buttons["mealReview.editValues"],
            identifier: "mealReview.editValues after Save",
            in: app
        )
        app.buttons["mealReview.editValues"].tap()
        XCTAssertTrue(app.navigationBars["Edit Meal Values"].waitForExistence(timeout: 3))
        let reopenedReviewItems = app.buttons["mealNutritionEditor.items"]
        assertReachableControl(
            reopenedReviewItems,
            identifier: "mealNutritionEditor.items reopened",
            in: app
        )
        reopenedReviewItems.tap()
        XCTAssertFalse(app.navigationBars["Edit Meal Values"].waitForExistence(timeout: 2))
        XCTAssertTrue(app.navigationBars["Review Estimate"].waitForExistence(timeout: 3))
        assertReachableControl(
            app.buttons["mealReview.item.0.edit"],
            identifier: "mealReview.item.0.edit after Review Items",
            in: app
        )
    }

    func testTask6ReviewAndPendingDraftVisualQA() throws {
        try captureTask6VisualQA(suffix: "standard", extraArguments: [])
        try captureTask6VisualQA(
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

    private func launchPendingReviewFixture(extraArguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = fixtureArguments(resetAIState: true) + [
            "-FixturePendingMealDraft",
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_US"
        ] + extraArguments
        app.launchEnvironment["TZ"] = "Asia/Singapore"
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

    private func discardPreparedPhotoAndClose(in app: XCUIApplication) {
        app.navigationBars["Meal Photo"].buttons["Close"].tap()
        tapDiscardPreparedPhoto(in: app)
        XCTAssertFalse(app.navigationBars["Meal Photo"].waitForExistence(timeout: 2))
    }

    private func tapDiscardPreparedPhoto(in app: XCUIApplication) {
        let discard = app.buttons["mealCapture.discardPreparedPhoto"].firstMatch
        XCTAssertTrue(discard.waitForExistence(timeout: 3))
        XCTAssertTrue(discard.isHittable)
        discard.tap()
    }

    private func openFixtureReview(in app: XCUIApplication) {
        openFixturePhoto(in: app)
        XCTAssertTrue(app.navigationBars["AI photo consent"].waitForExistence(timeout: 5))
        app.buttons["Allow AI analysis"].tap()
        let analyze = app.buttons["mealCapture.analyze"]
        analyze.scrollToVisible(in: app)
        analyze.tap()
        XCTAssertTrue(app.navigationBars["Review Estimate"].waitForExistence(timeout: 5))
    }

    private func openPendingReview(in app: XCUIApplication) {
        let pending = app.buttons["today.pendingMealDraft"]
        pending.scrollToVisible(in: app)
        XCTAssertTrue(pending.waitForExistence(timeout: 3))
        pending.tap()
        XCTAssertTrue(app.navigationBars["Review Estimate"].waitForExistence(timeout: 3))
    }

    private func backgroundAndActivate(_ app: XCUIApplication) {
        XCUIDevice.shared.press(.home)
        let backgrounded = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in
                app.state == .runningBackground || app.state == .runningBackgroundSuspended
            },
            object: app
        )
        XCTAssertEqual(XCTWaiter.wait(for: [backgrounded], timeout: 5), .completed)
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))
    }

    private func assertPendingDraftRecording(
        in app: XCUIApplication,
        saveCount: Int,
        mealName: String,
        timestamp: String,
        note: String,
        caloriesLower: String,
        caloriesBest: String,
        caloriesUpper: String,
        protein: String,
        carbs: String,
        fat: String,
        fibre: String,
        overrideState: String
    ) {
        let saveCounter = app.staticTexts["fixture.pendingDraft.saveCount"]
        guard saveCounter.waitForExistence(timeout: 3) else {
            XCTFail("fixture.pendingDraft.saveCount")
            return
        }
        let values = [
            "fixture.pendingDraft.saveCount": String(saveCount),
            "fixture.pendingDraft.mealName": mealName,
            "fixture.pendingDraft.timestamp": timestamp,
            "fixture.pendingDraft.note": note,
            "fixture.pendingDraft.caloriesLower": caloriesLower,
            "fixture.pendingDraft.caloriesBest": caloriesBest,
            "fixture.pendingDraft.caloriesUpper": caloriesUpper,
            "fixture.pendingDraft.protein": protein,
            "fixture.pendingDraft.carbs": carbs,
            "fixture.pendingDraft.fat": fat,
            "fixture.pendingDraft.fibre": fibre,
            "fixture.pendingDraft.override": overrideState
        ]
        for (identifier, expected) in values {
            let value = app.staticTexts[identifier]
            XCTAssertTrue(value.exists, identifier)
            XCTAssertEqual(value.label, expected, identifier)
        }
    }

    private func enter(_ text: String, in field: XCUIElement, app: XCUIApplication) {
        field.scrollToVisible(in: app)
        XCTAssertTrue(field.isHittable)
        field.tap()
        field.typeText(text)
        let done = app.buttons["Done"]
        if done.exists { done.tap() }
    }

    private func replaceText(in field: XCUIElement, with text: String, app: XCUIApplication) {
        field.scrollToVisible(in: app)
        if !field.exists {
            field.scrollBackToVisible(in: app)
        }
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        if !field.isHittable {
            dismissKeyboard(in: app)
            field.scrollToVisible(in: app)
        }
        field.tap()
        if field.elementType == .textView,
           let current = field.value as? String {
            field.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.85)).tap()
            // XCUITest text-view replacement has occasionally left the first
            // character after deleting exactly current.count characters. One
            // extra delete is harmless once the caret reaches the beginning.
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count + 1))
        } else if let current = field.value as? String {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count))
        }
        field.typeText(text)
        dismissKeyboard(in: app)
        XCTAssertEqual(field.value as? String, text)
    }

    private func assertValue(_ expected: String, in element: XCUIElement, app: XCUIApplication) {
        element.scrollToVisible(in: app)
        if !element.exists {
            element.scrollBackToVisible(in: app)
        }
        XCTAssertTrue(element.waitForExistence(timeout: 3))
        XCTAssertEqual(element.value as? String, expected)
    }

    private func dismissKeyboard(in app: XCUIApplication) {
        guard app.keyboards.firstMatch.exists else { return }
        let done = app.buttons["Done"]
        if done.exists && done.isHittable {
            done.tap()
        } else {
            app.swipeDown()
        }
    }

    private func changeEditorTime(
        in app: XCUIApplication
    ) -> (pickerValue: String, timeButtonLabel: String) {
        let picker = app.datePickers["mealNutritionEditor.timestamp"]
        XCTAssertTrue(picker.waitForExistence(timeout: 3))
        let timeButton = picker.buttons.allElementsBoundByIndex.last
        XCTAssertNotNil(timeButton)
        XCTAssertTrue(timeButton?.isHittable == true)
        let originalTimeLabel = timeButton?.label
        timeButton?.tap()

        XCTAssertTrue(app.pickerWheels.firstMatch.waitForExistence(timeout: 3))
        let wheels = app.pickerWheels.allElementsBoundByIndex
        if wheels.count == 3 {
            wheels[0].adjust(toPickerWheelValue: "1")
            wheels[1].adjust(toPickerWheelValue: "45")
            wheels[2].adjust(toPickerWheelValue: "PM")
        } else if wheels.count == 2 {
            wheels[0].adjust(toPickerWheelValue: "13")
            wheels[1].adjust(toPickerWheelValue: "45")
        } else {
            XCTFail("Expected two or three time picker wheels, found \(wheels.count)")
        }
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).tap()
        XCTAssertTrue(picker.waitForExistence(timeout: 3))
        let changedTimeButton = picker.buttons.allElementsBoundByIndex.last
        XCTAssertNotNil(changedTimeButton)
        XCTAssertNotEqual(changedTimeButton?.label, originalTimeLabel)
        return (
            picker.value as? String ?? "",
            changedTimeButton?.label ?? ""
        )
    }

    private func assertTimestamp(
        _ expected: (pickerValue: String, timeButtonLabel: String),
        in picker: XCUIElement,
        app: XCUIApplication
    ) {
        picker.scrollToVisible(in: app)
        if !picker.exists {
            picker.scrollBackToVisible(in: app)
        }
        XCTAssertTrue(picker.waitForExistence(timeout: 3))
        XCTAssertEqual(picker.value as? String, expected.pickerValue)
        XCTAssertEqual(
            picker.buttons.allElementsBoundByIndex.last?.label,
            expected.timeButtonLabel
        )
    }

    private func assertLabel(
        _ expectedLabel: String,
        for element: XCUIElement,
        timeout: TimeInterval = 10
    ) {
        XCTAssertTrue(element.waitForExistence(timeout: 3), expectedLabel)
        let expectation = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == %@", expectedLabel),
            object: element
        )
        XCTAssertEqual(
            XCTWaiter.wait(for: [expectation], timeout: timeout),
            .completed,
            "Expected \(expectedLabel), found \(element.label)"
        )
    }

    private func assertVisibleText(
        _ element: XCUIElement,
        identifier: String,
        in app: XCUIApplication
    ) {
        scrollTask6ElementToVisible(element, in: app)
        XCTAssertTrue(element.waitForExistence(timeout: 3), identifier)
        scrollTask6ElementToVisible(element, in: app)
        XCTAssertFalse(
            element.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            identifier
        )
        assertVisibleFrame(of: element, identifier: identifier, in: app)
    }

    private func assertReachableControl(
        _ element: XCUIElement,
        identifier: String,
        in app: XCUIApplication
    ) {
        let avoidsFixedConfirmation = identifier != "mealReview.confirm"
        scrollTask6ElementToVisible(
            element,
            in: app,
            avoidingFixedConfirmation: avoidsFixedConfirmation
        )
        XCTAssertTrue(element.waitForExistence(timeout: 3), identifier)
        scrollTask6ElementToVisible(
            element,
            in: app,
            avoidingFixedConfirmation: avoidsFixedConfirmation
        )
        assertVisibleFrame(
            of: element,
            identifier: identifier,
            in: app,
            avoidingFixedConfirmation: avoidsFixedConfirmation
        )
        XCTAssertTrue(element.isHittable, identifier)
        XCTAssertGreaterThanOrEqual(element.frame.width, 44, identifier)
        XCTAssertGreaterThanOrEqual(element.frame.height, 44, identifier)
    }

    private func assertOperableSystemControl(
        _ element: XCUIElement,
        identifier: String,
        in app: XCUIApplication
    ) {
        assertVisibleHittableControl(element, identifier: identifier, in: app)
    }

    private func assertVisibleHittableControl(
        _ element: XCUIElement,
        identifier: String,
        in app: XCUIApplication
    ) {
        scrollTask6ElementToVisible(element, in: app)
        XCTAssertTrue(element.waitForExistence(timeout: 3), identifier)
        scrollTask6ElementToVisible(element, in: app)
        nudgeTask6ElementToHittable(element, in: app)
        assertVisibleFrame(of: element, identifier: identifier, in: app)
        XCTAssertTrue(element.isHittable, identifier)
    }

    private func nudgeTask6ElementToHittable(
        _ element: XCUIElement,
        in app: XCUIApplication
    ) {
        for _ in 0..<4 {
            if element.isHittable { return }
            let expectation = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "isHittable == true"),
                object: element
            )
            if XCTWaiter.wait(for: [expectation], timeout: 0.5) == .completed {
                return
            }

            let visibleFrame = task6VisibleFrame(
                in: app,
                avoidingFixedConfirmation: true
            )
            let shouldScrollBack = element.exists
                && !element.frame.isEmpty
                && element.frame.midY < visibleFrame.midY
            let reviewScroll = app.scrollViews["mealReview.scroll"]
            let form = app.collectionViews.firstMatch
            if !app.navigationBars["Edit Meal Values"].exists, reviewScroll.exists {
                shouldScrollBack
                    ? reviewScroll.swipeDown(velocity: .slow)
                    : reviewScroll.swipeUp(velocity: .slow)
            } else if form.exists {
                shouldScrollBack
                    ? form.swipeDown(velocity: .slow)
                    : form.swipeUp(velocity: .slow)
            } else {
                shouldScrollBack
                    ? app.swipeDown(velocity: .slow)
                    : app.swipeUp(velocity: .slow)
            }
            scrollTask6ElementToVisible(element, in: app)
        }
    }

    private func assertVisibleFrame(
        of element: XCUIElement,
        identifier: String,
        in app: XCUIApplication,
        avoidingFixedConfirmation: Bool = true
    ) {
        let frame = element.frame
        let visibleFrame = task6VisibleFrame(
            in: app,
            avoidingFixedConfirmation: avoidingFixedConfirmation
        )
        let intersection = visibleFrame.intersection(frame)
        let requiredWidth = min(frame.width, 44)
        let requiredHeight = min(frame.height, 44)
        XCTAssertFalse(frame.isEmpty, identifier)
        XCTAssertFalse(intersection.isNull, "\(identifier) is outside \(visibleFrame): \(frame)")
        XCTAssertGreaterThanOrEqual(intersection.width, requiredWidth, identifier)
        XCTAssertGreaterThanOrEqual(intersection.height, requiredHeight, identifier)
    }

    private func scrollTask6ElementToVisible(
        _ element: XCUIElement,
        in app: XCUIApplication,
        avoidingFixedConfirmation: Bool = true
    ) {
        let visibleFrame = task6VisibleFrame(
            in: app,
            avoidingFixedConfirmation: avoidingFixedConfirmation
        )
        for _ in 0..<14 {
            let exists = element.exists
            if exists {
                let frame = element.frame
                let intersection = visibleFrame.intersection(frame)
                if !frame.isEmpty,
                   !intersection.isNull,
                   intersection.width >= min(frame.width, 44),
                   intersection.height >= min(frame.height, 44) {
                    return
                }
            }

            let shouldScrollBack = exists
                && !element.frame.isEmpty
                && element.frame.midY < visibleFrame.minY
            let reviewScroll = app.scrollViews["mealReview.scroll"]
            let form = app.collectionViews.firstMatch
            if !app.navigationBars["Edit Meal Values"].exists, reviewScroll.exists {
                shouldScrollBack
                    ? reviewScroll.swipeDown(velocity: .slow)
                    : reviewScroll.swipeUp(velocity: .slow)
            } else if form.exists {
                shouldScrollBack
                    ? form.swipeDown(velocity: .slow)
                    : form.swipeUp(velocity: .slow)
            } else {
                shouldScrollBack
                    ? app.swipeDown(velocity: .slow)
                    : app.swipeUp(velocity: .slow)
            }
        }
    }

    private func task6VisibleFrame(
        in app: XCUIApplication,
        avoidingFixedConfirmation: Bool
    ) -> CGRect {
        var visibleFrame = app.frame.insetBy(dx: 0, dy: 64)
        guard avoidingFixedConfirmation,
              app.navigationBars["Review Estimate"].exists,
              !app.navigationBars["Edit Meal Values"].exists else {
            return visibleFrame
        }

        let confirmation = app.buttons["mealReview.confirm"]
        guard confirmation.exists else { return visibleFrame }
        let contentMaxY = min(visibleFrame.maxY, confirmation.frame.minY - 12)
        if contentMaxY > visibleFrame.minY {
            visibleFrame.size.height = contentMaxY - visibleFrame.minY
        }
        return visibleFrame
    }

    private func captureVisualQA(suffix: String, extraArguments: [String]) throws {
        let app = XCUIApplication()
        app.launchArguments = fixtureArguments(resetAIState: true) + extraArguments
        app.launch()
        app.tabBars.buttons["Meal"].tap()
        let takePhoto = app.buttons["Take Photo"]
        takePhoto.scrollToVisible(in: app)
        XCTAssertTrue(takePhoto.waitForExistence(timeout: 3))
        XCTAssertTrue(takePhoto.isHittable)
        takePhoto.tap()

        assertNativeFocusCamera(
            in: app,
            accessibilityXXXL: suffix == "ax3"
        )
        try capture(app, at: "/private/tmp/native-focus-camera-\(suffix).png")

        app.buttons["mealCamera.shutter"].tap()
        XCTAssertTrue(app.otherElements["mealCapture.photo"].waitForExistence(timeout: 5))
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
        try capture(app, at: "/private/tmp/native-focus-prepared-\(suffix).png")

        discardPreparedPhotoAndClose(in: app)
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

    private func assertNativeFocusCamera(
        in app: XCUIApplication,
        accessibilityXXXL: Bool
    ) {
        for identifier in [
            "mealCamera.close",
            "mealCamera.flash",
            "mealCamera.library",
            "mealCamera.shutter",
            "mealCamera.switch"
        ] {
            XCTAssertTrue(
                app.buttons[identifier].waitForExistence(timeout: 3),
                identifier
            )
        }

        let shutter = app.buttons["mealCamera.shutter"]
        XCTAssertTrue(shutter.isHittable)

        guard accessibilityXXXL else { return }

        let visibleBounds = app.frame
        for identifier in [
            "mealCamera.close",
            "mealCamera.library",
            "mealCamera.shutter",
            "mealCamera.switch"
        ] {
            let control = app.buttons[identifier]
            XCTAssertTrue(control.isHittable, identifier)
            XCTAssertFalse(control.frame.isEmpty, identifier)
            XCTAssertGreaterThanOrEqual(control.frame.width, 44, identifier)
            XCTAssertGreaterThanOrEqual(control.frame.height, 44, identifier)
            XCTAssertLessThanOrEqual(control.frame.width, 96, identifier)
            XCTAssertLessThanOrEqual(control.frame.height, 96, identifier)
            XCTAssertTrue(
                visibleBounds.contains(control.frame),
                "\(identifier) frame \(control.frame) is outside \(visibleBounds)"
            )
        }

        let close = app.buttons["mealCamera.close"]
        let library = app.buttons["mealCamera.library"]
        let switchCamera = app.buttons["mealCamera.switch"]
        XCTAssertLessThanOrEqual(close.frame.minX, visibleBounds.minX + 24)
        XCTAssertLessThanOrEqual(library.frame.minX, visibleBounds.minX + 24)
        XCTAssertGreaterThanOrEqual(
            switchCamera.frame.maxX,
            visibleBounds.maxX - 24
        )
        XCTAssertEqual(shutter.frame.midX, visibleBounds.midX, accuracy: 1)

        let instruction = app.staticTexts["mealCamera.instruction"]
        XCTAssertTrue(instruction.waitForExistence(timeout: 3))
        XCTAssertEqual(instruction.label, "Keep the whole plate visible")
        XCTAssertFalse(instruction.frame.isEmpty)
        XCTAssertTrue(
            visibleBounds.contains(instruction.frame),
            "Instruction frame \(instruction.frame) is outside \(visibleBounds)"
        )
    }

    private func captureTask6VisualQA(suffix: String, extraArguments: [String]) throws {
        let app = XCUIApplication()
        app.launchArguments = fixtureArguments(resetAIState: true)
            + ["-FixturePendingMealDraft"]
            + extraArguments
        app.launch()
        openPendingReview(in: app)

        let summary = app.staticTexts["mealReview.summary.calories"]
        assertVisibleText(summary, identifier: "mealReview.summary.calories", in: app)
        try captureFresh(app, at: "/private/tmp/meal-review-summary-\(suffix).png")

        let editValues = app.buttons["mealReview.editValues"]
        assertVisibleHittableControl(editValues, identifier: "mealReview.editValues", in: app)
        editValues.tap()
        XCTAssertTrue(app.navigationBars["Edit Meal Values"].waitForExistence(timeout: 3))
        assertVisibleHittableControl(
            app.textFields["mealNutritionEditor.mealName"],
            identifier: "mealNutritionEditor.mealName",
            in: app
        )
        try captureFresh(app, at: "/private/tmp/meal-review-editor-\(suffix).png")

        replaceText(
            in: app.textFields["mealNutritionEditor.caloriesBest"],
            with: "620",
            app: app
        )
        let validationError = app.staticTexts["mealNutritionEditor.calories.error"]
        assertVisibleText(
            validationError,
            identifier: "mealNutritionEditor.calories.error",
            in: app
        )
        assertFullyVisibleForCapture(
            validationError,
            identifier: "mealNutritionEditor.calories.error",
            in: app
        )
        XCTAssertFalse(app.buttons["mealNutritionEditor.save"].isEnabled)
        try captureFresh(app, at: "/private/tmp/meal-review-validation-\(suffix).png")

        let editorCancel = app.navigationBars["Edit Meal Values"].buttons["Cancel"]
        XCTAssertTrue(editorCancel.waitForExistence(timeout: 3))
        XCTAssertTrue(editorCancel.isHittable)
        editorCancel.tap()
        XCTAssertTrue(app.navigationBars["Review Estimate"].waitForExistence(timeout: 3))

        let reopenValues = app.buttons["mealReview.editValues"]
        assertVisibleHittableControl(
            reopenValues,
            identifier: "mealReview.editValues after validation",
            in: app
        )
        reopenValues.tap()
        XCTAssertTrue(app.navigationBars["Edit Meal Values"].waitForExistence(timeout: 3))
        replaceText(
            in: app.textFields["mealNutritionEditor.caloriesBest"],
            with: "620",
            app: app
        )
        replaceText(
            in: app.textFields["mealNutritionEditor.caloriesUpper"],
            with: "760",
            app: app
        )
        XCTAssertFalse(validationError.waitForExistence(timeout: 2))
        let reviewItems = app.buttons["mealNutritionEditor.items"]
        assertReachableControl(reviewItems, identifier: "mealNutritionEditor.items", in: app)
        reviewItems.tap()

        XCTAssertTrue(app.navigationBars["Review Estimate"].waitForExistence(timeout: 3))
        let itemEdit = app.buttons["mealReview.item.0.edit"]
        assertReachableControl(itemEdit, identifier: "mealReview.item.0.edit", in: app)
        try captureFresh(app, at: "/private/tmp/meal-review-items-\(suffix).png")

        let clarification = app.buttons["mealReview.clarification.option.0"]
        assertReachableControl(
            clarification,
            identifier: "mealReview.clarification.option.0",
            in: app
        )
        waitForReviewToolbar(in: app)
        try captureFresh(app, at: "/private/tmp/meal-review-clarification-\(suffix).png")

        let provenance = app.buttons["mealReview.provenance.edit"]
        assertReachableControl(provenance, identifier: "mealReview.provenance.edit", in: app)
        assertReachableControl(
            app.buttons["mealReview.confirm"],
            identifier: "mealReview.confirm",
            in: app
        )
        waitForReviewToolbar(in: app)
        try captureFresh(app, at: "/private/tmp/meal-review-confirm-\(suffix).png")
        app.terminate()
    }

    private func captureFresh(_ app: XCUIApplication, at path: String) throws {
        let url = URL(fileURLWithPath: path)
        try? FileManager.default.removeItem(at: url)
        XCTAssertEqual(app.state, .runningForeground)
        _ = XCUIScreen.main.screenshot()
        Thread.sleep(forTimeInterval: 0.5)
        try XCUIScreen.main.screenshot().pngRepresentation.write(to: url)
        XCTAssertTrue(FileManager.default.fileExists(atPath: path), path)
    }

    private func capture(_ app: XCUIApplication, at path: String) throws {
        try app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: path))
    }

    private func waitForReviewToolbar(in app: XCUIApplication) {
        let navigationBar = app.navigationBars["Review Estimate"]
        XCTAssertTrue(navigationBar.waitForExistence(timeout: 3))
        XCTAssertTrue(navigationBar.buttons["Cancel"].waitForExistence(timeout: 3))
        XCTAssertTrue(navigationBar.staticTexts["Review Estimate"].waitForExistence(timeout: 3))
        Thread.sleep(forTimeInterval: 0.5)
    }

    private func assertFullyVisibleForCapture(
        _ element: XCUIElement,
        identifier: String,
        in app: XCUIApplication
    ) {
        XCTAssertTrue(element.waitForExistence(timeout: 3), identifier)
        let navigationBar = app.navigationBars["Edit Meal Values"]
        let topInset = navigationBar.exists ? navigationBar.frame.maxY + 8 : app.frame.minY + 24
        let visibleFrame = CGRect(
            x: app.frame.minX,
            y: topInset,
            width: app.frame.width,
            height: max(0, app.frame.maxY - 24 - topInset)
        )

        let form = app.collectionViews.firstMatch
        for _ in 0..<8 {
            guard element.exists, !element.frame.isEmpty else { break }
            if visibleFrame.contains(element.frame) { return }
            if element.frame.maxY > visibleFrame.maxY {
                form.exists
                    ? form.swipeUp(velocity: .slow)
                    : app.swipeUp(velocity: .slow)
            } else if element.frame.minY < visibleFrame.minY {
                form.exists
                    ? form.swipeDown(velocity: .slow)
                    : app.swipeDown(velocity: .slow)
            } else {
                break
            }
        }
        XCTAssertTrue(
            visibleFrame.contains(element.frame),
            "\(identifier) frame \(element.frame) is not fully inside \(visibleFrame)"
        )
    }

    private func element(label: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@", label))
            .firstMatch
    }
}

private extension XCUIElement {
    func scrollToVisible(in app: XCUIApplication) {
        let visibleFrame = app.frame.insetBy(dx: 0, dy: 64)
        for _ in 0..<10 {
            if isHittable || (exists && !frame.isEmpty && visibleFrame.contains(frame)) {
                return
            }
            let form = app.collectionViews.firstMatch
            let shouldScrollBack = exists && !frame.isEmpty && frame.midY < visibleFrame.minY
            if form.exists && shouldScrollBack {
                form.swipeDown()
            } else if form.exists {
                form.swipeUp()
            } else if shouldScrollBack {
                app.swipeDown()
            } else {
                app.swipeUp()
            }
        }
    }

    func scrollBackToVisible(in app: XCUIApplication) {
        let visibleFrame = app.frame.insetBy(dx: 0, dy: 64)
        for _ in 0..<10 {
            if isHittable || (exists && !frame.isEmpty && visibleFrame.contains(frame)) {
                return
            }
            let form = app.collectionViews.firstMatch
            if form.exists {
                form.swipeDown()
            } else {
                app.swipeDown()
            }
        }
    }
}
