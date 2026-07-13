import XCTest

@MainActor
final class DashboardSmokeTests: XCTestCase {
    func testDailyCommandShowsCoreSections() {
        let app = launchFixtureDashboard()

        XCTAssertTrue(app.navigationBars["Good Day Guild"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Readiness"].exists)
        XCTAssertTrue(app.otherElements["today.readiness"].exists)
        XCTAssertTrue(app.otherElements["today.metrics"].exists)
        XCTAssertTrue(app.staticTexts["Daily missions"].exists)
        XCTAssertTrue(app.otherElements["today.missions"].exists)
        XCTAssertTrue(app.staticTexts["Fuel"].exists)
        XCTAssertTrue(app.otherElements["today.fuel"].exists)
        XCTAssertTrue(app.buttons["Log meal"].exists)
    }

    func testDailyCommandShowsFiveStableTabLabels() {
        let app = launchFixtureDashboard()
        let tabBar = app.tabBars.firstMatch

        XCTAssertTrue(tabBar.waitForExistence(timeout: 5))
        assertFiveStableTabLabels(in: tabBar)
    }

    func testFiveStableTabLabelsRemainVisibleAfterSwitchingTabs() {
        let app = launchFixtureDashboard()
        let tabBar = app.tabBars.firstMatch

        XCTAssertTrue(tabBar.waitForExistence(timeout: 5))
        for label in ["Quests", "Sleep", "More"] {
            tabBar.buttons[label].tap()
            XCTAssertTrue(app.navigationBars[label].waitForExistence(timeout: 5))
            assertFiveStableTabLabels(in: tabBar)
        }
    }

    func testMealCommandShowsUnavailableAlertAndReturnsToToday() {
        let app = launchFixtureDashboard()
        let tabBar = app.tabBars.firstMatch
        let today = tabBar.buttons["Today"]

        XCTAssertTrue(today.waitForExistence(timeout: 5))
        XCTAssertTrue(today.isSelected)
        tabBar.buttons["Meal"].tap()

        let alert = app.alerts["Meal entry unavailable"]
        XCTAssertTrue(alert.waitForExistence(timeout: 3))
        alert.buttons["OK"].tap()
        XCTAssertTrue(app.navigationBars["Good Day Guild"].waitForExistence(timeout: 3))
        XCTAssertTrue(today.isSelected)
    }

    func testTodayExposesAccessibleRefreshCommand() {
        let app = launchFixtureDashboard()
        let refresh = app.buttons["today.refresh"]

        XCTAssertTrue(refresh.waitForExistence(timeout: 5))
        XCTAssertEqual(refresh.label, "Refresh dashboard")
        expectation(
            for: NSPredicate(format: "value BEGINSWITH 'Last refreshed'"),
            evaluatedWith: refresh
        )
        waitForExpectations(timeout: 5)
        let automaticRefreshValue = try? XCTUnwrap(refresh.value as? String)

        refresh.tap()
        expectation(
            for: NSPredicate(
                format: "value BEGINSWITH 'Last refreshed' AND value != %@",
                automaticRefreshValue ?? ""
            ),
            evaluatedWith: refresh
        )
        waitForExpectations(timeout: 5)
    }

    func testFixtureRefreshPublishesKnownFreshValuesWithoutStaleCache() {
        let app = launchFixtureDashboard()

        refreshFixtureDashboard(app, expectedSteps: "9,980 steps today")
        XCTAssertEqual(metricValue(app, identifier: "today.metric.move.value"), "24 minutes")
        XCTAssertTrue(
            metricValue(app, identifier: "today.metric.sleep.value")?
                .hasSuffix(", score out of 100") == true
        )
    }

    func testMissingActivityFixtureShowsNoDataForMetricsAndMissions() {
        let app = launchFixtureDashboard(extraArguments: ["-FixtureMissingActivity"])

        refreshFixtureDashboard(app, expectedSteps: "No data")
        XCTAssertEqual(metricValue(app, identifier: "today.metric.move.value"), "No data")
        for identifier in ["today.mission.steps", "today.mission.exercise"] {
            let mission = app.otherElements[identifier]
            XCTAssertTrue(mission.waitForExistence(timeout: 5), "Missing mission: \(identifier)")
            XCTAssertEqual(mission.value as? String, "No data")
            XCTAssertTrue(mission.label.contains("No data"))
        }
    }

    func testMetricsUseCompactLabelsForStableColumns() {
        let app = launchFixtureDashboard()

        XCTAssertTrue(app.otherElements["today.metrics"].waitForExistence(timeout: 5))
        for label in ["Sleep", "Steps", "Move"] {
            XCTAssertTrue(app.staticTexts[label].exists, "Missing compact metric label: \(label)")
        }
    }

    func testFreshnessIconDoesNotOverlapDetailAtLargestContentSize() {
        let app = launchFixtureDashboard(extraArguments: [
            "-UIPreferredContentSizeCategoryName",
            "UICTContentSizeCategoryAccessibilityXXXL"
        ])

        XCTAssertTrue(app.images["today.freshness.icon"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["today.freshness.detail"].waitForExistence(timeout: 5))
        XCTAssertFalse(
            app.images["today.freshness.icon"].frame.intersects(
                app.staticTexts["today.freshness.detail"].frame
            )
        )
    }

    func testFixtureDashboardLaunchIsStableAcrossRelaunch() {
        let app = launchFixtureDashboard()
        XCTAssertTrue(app.otherElements["today.readiness"].waitForExistence(timeout: 5))

        app.terminate()
        app.launch()

        XCTAssertTrue(app.navigationBars["Good Day Guild"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.otherElements["today.fuel"].exists)
    }

    func testQuestCompletionAndSleepNavigation() {
        let app = launchFixtureDashboard()

        app.tabBars.buttons["Quests"].tap()
        app.buttons["Complete Morning walk"].tap()
        XCTAssertTrue(app.staticTexts["1 day streak"].waitForExistence(timeout: 2))

        app.tabBars.buttons["Sleep"].tap()
        XCTAssertTrue(app.staticTexts["Observed continuity"].exists)
        XCTAssertTrue(app.staticTexts["Sleep stages are descriptive estimates"].exists)
    }

    func testQuestCompletionCanBeReversed() {
        let app = launchFixtureDashboard()
        let refresh = app.buttons["today.refresh"]
        XCTAssertTrue(refresh.waitForExistence(timeout: 5))
        let initialRefreshValue = refresh.value as? String

        app.tabBars.buttons["Quests"].tap()
        app.buttons["quests.add"].tap()
        app.textFields["quest.editor.name"].tap()
        app.textFields["quest.editor.name"].typeText("Evening reset")
        app.textFields["quest.editor.category"].tap()
        app.textFields["quest.editor.category"].typeText("Recovery")
        app.buttons["Save quest"].tap()
        XCTAssertTrue(app.staticTexts["Evening reset"].waitForExistence(timeout: 3))

        app.tabBars.buttons["Today"].tap()
        expectation(
            for: NSPredicate(format: "value != %@", initialRefreshValue ?? ""),
            evaluatedWith: refresh
        )
        waitForExpectations(timeout: 5)
        app.tabBars.buttons["Quests"].tap()

        let complete = app.buttons["Complete Morning walk"]
        let totalXP = app.staticTexts["quests.totalXP"]
        XCTAssertTrue(complete.waitForExistence(timeout: 5))
        waitForLabel("0 total XP", on: totalXP)
        complete.tap()
        XCTAssertTrue(app.buttons["Uncomplete Morning walk"].waitForExistence(timeout: 3))
        waitForLabel("25 total XP", on: totalXP)
        XCTAssertTrue(app.staticTexts["1 day streak"].exists)
        app.buttons["Uncomplete Morning walk"].tap()

        waitForLabel("0 total XP", on: totalXP)
        XCTAssertTrue(app.staticTexts["0 day streak"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Complete Morning walk"].exists)
    }

    func testQuestAddEditArchiveAndInlineValidation() throws {
        let app = launchFixtureDashboard()
        app.tabBars.buttons["Quests"].tap()
        app.buttons["quests.add"].tap()

        let save = app.buttons["Save quest"]
        XCTAssertTrue(save.waitForExistence(timeout: 3))
        save.tap()
        XCTAssertTrue(app.staticTexts["Name is required"].exists)
        XCTAssertTrue(app.staticTexts["Category is required"].exists)

        let name = app.textFields["quest.editor.name"]
        let category = app.textFields["quest.editor.category"]
        name.tap()
        name.typeText("Evening stretch")
        category.tap()
        category.typeText("Recovery")
        save.tap()

        XCTAssertTrue(app.staticTexts["Evening stretch"].waitForExistence(timeout: 3))
        app.buttons["Edit Evening stretch"].tap()
        XCTAssertTrue(app.navigationBars["Edit quest"].waitForExistence(timeout: 3))
        let editName = app.textFields["quest.editor.name"]
        editName.tap()
        editName.clearAndEnterText("Evening mobility")
        app.buttons["Save quest"].tap()

        XCTAssertTrue(app.staticTexts["Evening mobility"].waitForExistence(timeout: 3))
        app.buttons["Edit Evening mobility"].tap()
        app.buttons["Archive quest"].tap()
        XCTAssertTrue(app.buttons["Confirm archive"].waitForExistence(timeout: 3))
        app.buttons["Confirm archive"].tap()
        XCTAssertFalse(app.staticTexts["Evening mobility"].waitForExistence(timeout: 1))
        XCTAssertTrue(app.staticTexts["1 archived quest"].exists)
    }

    func testDirtyQuestEditorConfirmsCancelAndPreservesStoredQuest() {
        let app = launchFixtureDashboard()
        app.tabBars.buttons["Quests"].tap()
        app.buttons["Edit Morning walk"].tap()

        let name = app.textFields["quest.editor.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 3))
        name.tap()
        name.clearAndEnterText("Changed morning walk")
        app.buttons["Cancel"].tap()

        XCTAssertTrue(app.alerts["Discard changes?"].waitForExistence(timeout: 3))
        app.buttons["Keep Editing"].tap()
        XCTAssertTrue(app.navigationBars["Edit quest"].exists)
        XCTAssertEqual(name.value as? String, "Changed morning walk")

        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.buttons["Discard Changes"].waitForExistence(timeout: 3))
        app.buttons["Discard Changes"].tap()

        XCTAssertTrue(app.navigationBars["Quests"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["Morning walk"].exists)
        XCTAssertFalse(app.staticTexts["Changed morning walk"].exists)

        app.buttons["Edit Morning walk"].tap()
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.navigationBars["Quests"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.alerts["Discard changes?"].exists)
    }

    func testSleepShowsRequiredMeasurementsAndNeutralLanguage() {
        let app = launchFixtureDashboard()
        app.tabBars.buttons["Sleep"].tap()

        for label in [
            "Sleep score", "Coverage", "Confidence", "Duration",
            "Observed continuity", "Regularity", "Timing", "Sleep stages",
            "7-day schedule", "28-day schedule", "Neutral drivers"
        ] {
            XCTAssertTrue(app.staticTexts[label].waitForExistence(timeout: 3), "Missing Sleep label: \(label)")
        }
        XCTAssertTrue(app.staticTexts["Sleep stages are descriptive estimates"].exists)
        XCTAssertTrue(app.staticTexts["Wearable estimate, not a medical assessment."].exists)
    }

    func testSleepMissingFixtureUsesNoDataWithoutMedicalClaims() {
        let app = launchFixtureDashboard(extraArguments: ["-FixtureNoSleep"])
        app.tabBars.buttons["Sleep"].tap()

        XCTAssertTrue(app.otherElements["sleep.summary"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label == 'No data'")).count >= 4)
        XCTAssertTrue(app.staticTexts["Sleep stages are descriptive estimates"].exists)
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] 'diagnos'")).firstMatch.exists)
    }

    func testMoreSavesSleepTargetRefreshesAndShowsDisclaimer() {
        let app = launchFixtureDashboard()
        app.tabBars.buttons["More"].tap()

        XCTAssertTrue(app.otherElements["more.trends"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Refresh Health permissions and data"].exists)
        XCTAssertTrue(app.staticTexts["For general wellness only. This app does not diagnose medical conditions."].exists)
        app.buttons["Increase sleep target"].tap()
        app.buttons["Save sleep target"].tap()
        XCTAssertTrue(app.staticTexts["Sleep target saved"].waitForExistence(timeout: 3))
        XCTAssertEqual(app.otherElements["more.sleepTarget"].value as? String, "8 hours 15 minutes")
        app.buttons["Refresh Health permissions and data"].tap()
        XCTAssertTrue(app.staticTexts["Dashboard is current"].waitForExistence(timeout: 5))
    }

    func testResetFixtureStoreDoesNotLeakAddedQuestsAcrossRelaunch() {
        let app = launchFixtureDashboard()
        app.tabBars.buttons["Quests"].tap()
        app.buttons["quests.add"].tap()
        app.textFields["quest.editor.name"].tap()
        app.textFields["quest.editor.name"].typeText("Temporary quest")
        app.textFields["quest.editor.category"].tap()
        app.textFields["quest.editor.category"].typeText("Test")
        app.buttons["Save quest"].tap()
        XCTAssertTrue(app.staticTexts["Temporary quest"].waitForExistence(timeout: 3))

        app.terminate()
        app.launch()
        app.tabBars.buttons["Quests"].tap()
        XCTAssertTrue(app.staticTexts["Morning walk"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Temporary quest"].exists)
    }

    func testCaptureTask8VisualQA() throws {
        try captureTask8Screenshots(suffix: "standard-fix", extraArguments: [])
        try captureTask8Screenshots(
            suffix: "ax3-fix",
            extraArguments: [
                "-UIPreferredContentSizeCategoryName",
                "UICTContentSizeCategoryAccessibilityXXXL"
            ]
        )
    }

    private func launchFixtureDashboard(extraArguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-FixtureDashboard", "-ResetFixtureStore"] + extraArguments
        app.launch()
        return app
    }

    private func refreshFixtureDashboard(_ app: XCUIApplication, expectedSteps: String) {
        let refresh = app.buttons["today.refresh"]
        XCTAssertTrue(refresh.waitForExistence(timeout: 5))
        refresh.tap()
        XCTAssertTrue(app.staticTexts["Dashboard is current"].waitForExistence(timeout: 5))
        let steps = app.otherElements["today.metric.steps.value"]
        XCTAssertTrue(steps.waitForExistence(timeout: 5))
        XCTAssertEqual(steps.value as? String, expectedSteps)
    }

    private func metricValue(_ app: XCUIApplication, identifier: String) -> String? {
        let metric = app.otherElements[identifier]
        XCTAssertTrue(metric.waitForExistence(timeout: 5), "Missing metric: \(identifier)")
        return metric.value as? String
    }

    private func assertFiveStableTabLabels(in tabBar: XCUIElement) {
        XCTAssertEqual(tabBar.buttons.count, 5)
        for label in ["Today", "Quests", "Meal", "Sleep", "More"] {
            XCTAssertTrue(tabBar.buttons[label].exists, "Missing tab label: \(label)")
        }
    }

    private func waitForLabel(_ label: String, on element: XCUIElement) {
        expectation(
            for: NSPredicate(format: "label == %@", label),
            evaluatedWith: element
        )
        waitForExpectations(timeout: 5)
    }

    private func captureTask8Screenshots(suffix: String, extraArguments: [String]) throws {
        let app = launchFixtureDashboard(extraArguments: extraArguments)
        XCTAssertTrue(app.navigationBars["Good Day Guild"].waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 0.5)
        try writeScreenshot(app.screenshot(), name: "task8-today-\(suffix).png")

        for tab in ["Quests", "Sleep", "More"] {
            app.tabBars.buttons[tab].tap()
            XCTAssertTrue(app.navigationBars[tab].waitForExistence(timeout: 5))
            Thread.sleep(forTimeInterval: 0.5)
            try writeScreenshot(app.screenshot(), name: "task8-\(tab.lowercased())-\(suffix).png")
        }
        app.terminate()
    }

    private func writeScreenshot(_ screenshot: XCUIScreenshot, name: String) throws {
        try screenshot.pngRepresentation.write(to: URL(fileURLWithPath: "/private/tmp/\(name)"))
    }
}

private extension XCUIElement {
    func clearAndEnterText(_ text: String) {
        guard let current = value as? String else {
            typeText(text)
            return
        }
        typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count))
        typeText(text)
    }
}
