import XCTest
@testable import HabitHealthSync

final class DashboardDomainTests: XCTestCase {
    func testPersonalDefaultsAreExplicitAndLocal() {
        XCTAssertEqual(AppProfile.default.birthYear, 2003)
        XCTAssertEqual(AppProfile.default.scheduleType, .regularDaytime)
        XCTAssertEqual(AppProfile.default.heartContext, .personalBaselineOnly)
        XCTAssertEqual(AppProfile.default.sleepTargetMinutes, 480)
        XCTAssertNil(AppProfile.default.dailyCalorieGoal)
    }
}
