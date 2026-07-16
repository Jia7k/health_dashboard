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
            "Estimated total",
            "500 kcal",
            "400-600 kcal estimated range",
            "Estimated Medium confidence",
            "Portion is visible",
            "Chicken rice",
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
        XCTAssertTrue(app.textFields["mealReview.mealName"].exists)
        XCTAssertTrue(app.datePickers["mealReview.timestamp"].exists)
        XCTAssertFalse(app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS[c] 'Measured'")
        ).firstMatch.exists)

        let edit = app.buttons["mealReview.item.0.edit"]
        edit.scrollToVisible(in: app)
        edit.tap()
        XCTAssertTrue(app.navigationBars["Edit"].waitForExistence(timeout: 3))
        replaceText(in: app.textFields["mealItem.caloriesBest"], with: "400", app: app)
        app.buttons["Save Item"].tap()

        let recalculatedTotal = app.staticTexts["550 kcal"]
        recalculatedTotal.scrollBackToVisible(in: app)
        XCTAssertTrue(recalculatedTotal.exists)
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
        let clarification = app.buttons["Half plate"]
        clarification.scrollToVisible(in: app)
        clarification.tap()
        XCTAssertTrue(app.staticTexts["Selected: Half plate"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["550 kcal"].exists)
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
        let app = XCUIApplication()
        app.launchArguments = fixtureArguments(resetAIState: true) + ["-FixturePendingMealDraft"]
        app.launch()
        let pending = app.buttons["Meal draft waiting for review"]
        pending.scrollToVisible(in: app)
        pending.tap()

        replaceText(
            in: app.textFields["mealReview.mealName"],
            with: "Saved review estimate",
            app: app
        )
        app.navigationBars["Review Estimate"].buttons["Cancel"].tap()
        app.buttons["Keep Draft"].tap()
        XCTAssertFalse(app.navigationBars["Review Estimate"].waitForExistence(timeout: 2))

        let restored = app.buttons["Meal draft waiting for review"]
        restored.scrollToVisible(in: app)
        restored.tap()
        XCTAssertEqual(
            app.textFields["mealReview.mealName"].value as? String,
            "Saved review estimate"
        )
    }

    func testFailedKeepAndDiscardStayVisibleWithCuratedStorageError() {
        let app = XCUIApplication()
        app.launchArguments = fixtureArguments(resetAIState: true)
            + ["-FixturePendingMealDraft", "-FixturePendingDraftSaveFailure"]
        app.launch()
        let pending = app.buttons["Meal draft waiting for review"]
        pending.scrollToVisible(in: app)
        pending.tap()

        replaceText(
            in: app.textFields["mealReview.mealName"],
            with: "Unsaved review estimate",
            app: app
        )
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
        XCTAssertTrue(app.staticTexts["501 kcal"].exists)

        let remove = app.buttons["mealReview.item.2.remove"]
        remove.scrollToVisible(in: app)
        XCTAssertTrue(remove.label.hasPrefix("Remove estimated item Added item"))
        remove.tap()
        let restoredTotal = app.staticTexts["500 kcal"]
        restoredTotal.scrollBackToVisible(in: app)
        XCTAssertTrue(restoredTotal.exists)
        XCTAssertFalse(app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS[c] 'Measured'")
        ).firstMatch.exists)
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
        field.tap()
        if let current = field.value as? String {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count))
        }
        field.typeText(text)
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
        let restored = XCUIApplication()
        restored.launchArguments = fixtureArguments(resetAIState: true)
            + ["-FixturePendingFailedDraft"]
            + extraArguments
        restored.launch()
        let retryDraft = restored.buttons["Meal draft waiting to retry"]
        retryDraft.scrollToVisible(in: restored)
        retryDraft.tap()
        XCTAssertTrue(restored.navigationBars["Meal Photo"].waitForExistence(timeout: 3))
        try capture(
            restored,
            at: "/private/tmp/task6-review-fix-restored-failed-top-\(suffix).png"
        )
        let restoredNote = restored.textViews["mealCapture.note.input"]
        if suffix == "ax3" {
            restoredNote.scrollToVisible(in: restored)
        }
        XCTAssertEqual(restoredNote.value as? String, "Less rice")
        try capture(
            restored,
            at: "/private/tmp/task6-review-fix-restored-failed-note-\(suffix).png"
        )
        restored.terminate()

        let app = XCUIApplication()
        app.launchArguments = fixtureArguments(resetAIState: true) + ["-FixturePendingMealDraft"] + extraArguments
        app.launch()
        let command = app.buttons["Meal draft waiting for review"]
        command.scrollToVisible(in: app)
        XCTAssertTrue(command.waitForExistence(timeout: 3))
        if suffix == "ax3" {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.72))
                .press(
                    forDuration: 0.1,
                    thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.64)),
                    withVelocity: 100,
                    thenHoldForDuration: 0.5
                )
        }
        try app.screenshot().pngRepresentation.write(
            to: URL(fileURLWithPath: "/private/tmp/task6-today-pending-\(suffix).png")
        )
        command.tap()
        XCTAssertTrue(app.navigationBars["Review Estimate"].waitForExistence(timeout: 3))
        try app.screenshot().pngRepresentation.write(
            to: URL(fileURLWithPath: "/private/tmp/task6-review-\(suffix).png")
        )
        try capture(app, at: "/private/tmp/task6-review-fix-review-\(suffix).png")

        let provenance = app.buttons["mealReview.provenance.edit"]
        provenance.scrollToVisible(in: app)
        waitForReviewToolbar(in: app)
        try capture(app, at: "/private/tmp/task6-rereview-review-\(suffix).png")
        provenance.tap()
        XCTAssertTrue(app.navigationBars["Edit Estimated Provenance"].waitForExistence(timeout: 3))
        try capture(app, at: "/private/tmp/task6-review-fix-provenance-edit-\(suffix).png")
        app.navigationBars["Edit Estimated Provenance"].buttons["Cancel"].tap()

        let add = app.buttons["mealReview.item.add"]
        add.scrollToVisible(in: app)
        add.tap()
        XCTAssertTrue(app.navigationBars["Edit"].waitForExistence(timeout: 3))
        try capture(app, at: "/private/tmp/task6-review-fix-add-item-\(suffix).png")
        app.buttons["Save Item"].tap()
        let remove = app.buttons["mealReview.item.2.remove"]
        remove.scrollToVisible(in: app)
        XCTAssertTrue(remove.exists)
        try capture(app, at: "/private/tmp/task6-review-fix-add-remove-\(suffix).png")
        waitForReviewToolbar(in: app)
        try capture(app, at: "/private/tmp/task6-rereview-add-remove-\(suffix).png")
        remove.tap()
        app.terminate()

        let failedSave = XCUIApplication()
        failedSave.launchArguments = fixtureArguments(resetAIState: true)
            + ["-FixturePendingMealDraft", "-FixturePendingDraftSaveFailure"]
            + extraArguments
        failedSave.launch()
        let failedPending = failedSave.buttons["Meal draft waiting for review"]
        failedPending.scrollToVisible(in: failedSave)
        failedPending.tap()
        failedSave.navigationBars["Review Estimate"].buttons["Cancel"].tap()
        failedSave.buttons["Keep Draft"].tap()
        let persistenceError = failedSave.staticTexts[
            "Meal draft changes could not be saved. Try again."
        ]
        persistenceError.scrollToVisible(in: failedSave)
        XCTAssertTrue(persistenceError.exists)
        try capture(
            failedSave,
            at: "/private/tmp/task6-review-fix-save-failure-\(suffix).png"
        )
        waitForReviewToolbar(in: failedSave)
        try capture(
            failedSave,
            at: "/private/tmp/task6-rereview-save-failure-\(suffix).png"
        )
        failedSave.terminate()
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
            if form.exists {
                form.swipeUp()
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
