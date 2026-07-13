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
        XCTAssertEqual(tabBar.buttons.count, 5)
        for label in ["Today", "Quests", "Meal", "Sleep", "More"] {
            XCTAssertTrue(tabBar.buttons[label].exists, "Missing tab label: \(label)")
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
}
