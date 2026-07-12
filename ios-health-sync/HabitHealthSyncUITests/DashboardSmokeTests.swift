import XCTest

final class DashboardSmokeTests: XCTestCase {
    func testLaunches() {
        let app = XCUIApplication()
        app.launch()

        XCTAssertTrue(app.navigationBars["Health Sync"].waitForExistence(timeout: 5))
    }
}
