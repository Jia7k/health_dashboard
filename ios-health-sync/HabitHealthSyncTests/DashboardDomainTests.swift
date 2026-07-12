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

    func testSleepStartUsesInclusiveEightAMCutoff() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Singapore")!
        let target = calendar.date(from: DateComponents(year: 2026, month: 7, day: 11))!
        let priorDay = calendar.date(from: DateComponents(year: 2026, month: 7, day: 10))!
        let beforeCutoff = calendar.date(from: DateComponents(year: 2026, month: 7, day: 11, hour: 7, minute: 59, second: 59))!
        let cutoff = calendar.date(from: DateComponents(year: 2026, month: 7, day: 11, hour: 8))!
        let afterCutoff = calendar.date(from: DateComponents(year: 2026, month: 7, day: 11, hour: 8, second: 1))!

        XCTAssertEqual(SleepRecordAttribution.attributedDate(targetDate: target, sleepStart: beforeCutoff, calendar: calendar), priorDay)
        XCTAssertEqual(SleepRecordAttribution.attributedDate(targetDate: target, sleepStart: cutoff, calendar: calendar), priorDay)
        XCTAssertEqual(SleepRecordAttribution.attributedDate(targetDate: target, sleepStart: afterCutoff, calendar: calendar), target)
    }
}
