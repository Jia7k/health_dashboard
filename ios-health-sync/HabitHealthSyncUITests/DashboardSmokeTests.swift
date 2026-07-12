import XCTest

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

        XCTAssertTrue(app.buttons["today.refresh"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["today.refresh"].label, "Refresh dashboard")
    }

    func testMetricsUseCompactLabelsForStableColumns() {
        let app = launchFixtureDashboard()

        XCTAssertTrue(app.otherElements["today.metrics"].waitForExistence(timeout: 5))
        for label in ["Sleep", "Steps", "Move"] {
            XCTAssertTrue(app.staticTexts[label].exists, "Missing compact metric label: \(label)")
        }
    }

    func testFixtureDashboardLaunchIsStableAcrossRelaunch() {
        let app = launchFixtureDashboard()
        XCTAssertTrue(app.otherElements["today.readiness"].waitForExistence(timeout: 5))

        app.terminate()
        app.launch()

        XCTAssertTrue(app.navigationBars["Good Day Guild"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.otherElements["today.fuel"].exists)
    }

    private func launchFixtureDashboard() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-FixtureDashboard"]
        app.launch()
        return app
    }
}
