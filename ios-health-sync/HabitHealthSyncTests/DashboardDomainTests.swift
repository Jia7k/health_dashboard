import XCTest
import SwiftData
@testable import HabitHealthSync

final class DashboardDomainTests: XCTestCase {
    @MainActor
    func testProfileDefaultsThenUpdatesSingleStoredProfile() throws {
        let store = try SwiftDataAppStore.inMemory()
        XCTAssertEqual(try store.loadProfile(), .default)

        let first = AppProfile(
            sleepTargetMinutes: 420,
            dailyCalorieGoal: 500,
            birthYear: 1900,
            scheduleType: .regularDaytime,
            heartContext: .personalBaselineOnly,
            updatedAt: Date(timeIntervalSince1970: 1)
        )
        let updated = AppProfile(
            sleepTargetMinutes: 540,
            dailyCalorieGoal: 10_000,
            birthYear: Calendar.current.component(.year, from: .now),
            scheduleType: .regularDaytime,
            heartContext: .personalBaselineOnly,
            updatedAt: Date(timeIntervalSince1970: 2)
        )

        try store.saveProfile(first)
        try store.saveProfile(updated)

        XCTAssertEqual(try store.loadProfile(), updated)
        XCTAssertEqual(try store.storedProfileCount(), 1)
    }

    @MainActor
    func testProfileValidationRejectsValuesOutsideInclusiveBounds() throws {
        let store = try SwiftDataAppStore.inMemory()
        let currentYear = Calendar.current.component(.year, from: .now)

        for profile in [
            profile(sleepTargetMinutes: 419),
            profile(sleepTargetMinutes: 541),
            profile(dailyCalorieGoal: 499),
            profile(dailyCalorieGoal: 10_001),
            profile(birthYear: 1899),
            profile(birthYear: currentYear + 1)
        ] {
            XCTAssertThrowsError(try store.saveProfile(profile))
        }
        XCTAssertEqual(try store.loadProfile(), .default)
    }

    @MainActor
    func testHabitValidationTrimsNamesAndEnforcesBoundaries() throws {
        let store = try SwiftDataAppStore.inMemory()
        let now = Date(timeIntervalSince1970: 1)

        try store.saveHabit(Habit(
            id: String(repeating: "i", count: 128),
            name: "  Walk  ",
            category: String(repeating: "c", count: 128),
            active: true,
            createdAt: now,
            archivedAt: nil
        ))
        XCTAssertEqual(try store.loadHabits().first?.name, "Walk")

        let invalidHabits = [
            Habit(id: "", name: "Walk", category: "Movement", active: true, createdAt: now, archivedAt: nil),
            Habit(id: String(repeating: "i", count: 129), name: "Walk", category: "Movement", active: true, createdAt: now, archivedAt: nil),
            Habit(id: "blank-name", name: " \n ", category: "Movement", active: true, createdAt: now, archivedAt: nil),
            Habit(id: "long-name", name: String(repeating: "n", count: 257), category: "Movement", active: true, createdAt: now, archivedAt: nil),
            Habit(id: "blank-category", name: "Walk", category: "", active: true, createdAt: now, archivedAt: nil),
            Habit(id: "long-category", name: "Walk", category: String(repeating: "c", count: 129), active: true, createdAt: now, archivedAt: nil)
        ]
        for habit in invalidHabits {
            XCTAssertThrowsError(try store.saveHabit(habit), habit.id)
        }
    }

    @MainActor
    func testHabitIDsUpsertAndHabitsSortByCreationThenID() throws {
        let store = try SwiftDataAppStore.inMemory()
        let earlier = Date(timeIntervalSince1970: 1)
        let later = Date(timeIntervalSince1970: 2)

        try store.saveHabit(Habit(id: "z", name: "Zed", category: "Growth", active: true, createdAt: later, archivedAt: nil))
        try store.saveHabit(Habit(id: "b", name: "Bee", category: "Growth", active: true, createdAt: earlier, archivedAt: nil))
        try store.saveHabit(Habit(id: "a", name: "Aye", category: "Growth", active: true, createdAt: earlier, archivedAt: nil))
        try store.saveHabit(Habit(id: "z", name: "Updated", category: "Movement", active: true, createdAt: later, archivedAt: nil))

        let habits = try store.loadHabits()
        XCTAssertEqual(habits.map(\.id), ["a", "b", "z"])
        XCTAssertEqual(habits.last?.name, "Updated")
        XCTAssertEqual(habits.count, 3)
    }

    @MainActor
    func testHabitIDsAndCategoriesAreCanonicalBeforeValidationAndUpsert() throws {
        let store = try SwiftDataAppStore.inMemory()
        let createdAt = Date(timeIntervalSince1970: 1)

        try store.saveHabit(Habit(
            id: " walk ",
            name: "  Morning Walk  ",
            category: " Movement ",
            active: true,
            createdAt: createdAt,
            archivedAt: nil
        ))
        try store.saveHabit(Habit(
            id: "walk",
            name: "Evening Walk",
            category: " Recovery ",
            active: false,
            createdAt: createdAt,
            archivedAt: Date(timeIntervalSince1970: 2)
        ))

        XCTAssertEqual(try store.loadHabits(), [
            Habit(
                id: "walk",
                name: "Evening Walk",
                category: "Recovery",
                active: false,
                createdAt: createdAt,
                archivedAt: Date(timeIntervalSince1970: 2)
            )
        ])
        XCTAssertThrowsError(
            try store.saveHabit(Habit(id: " \n ", name: "Walk", category: "Movement", active: true, createdAt: createdAt, archivedAt: nil))
        ) { XCTAssertEqual($0 as? AppStoreError, .invalidHabitID) }
        XCTAssertThrowsError(
            try store.saveHabit(Habit(id: "read", name: "Read", category: " \n ", active: true, createdAt: createdAt, archivedAt: nil))
        ) { XCTAssertEqual($0 as? AppStoreError, .invalidHabitCategory) }
    }

    @MainActor
    func testEntryValidationCanonicalizesIDsAndEnforcesBoundaries() throws {
        let store = try SwiftDataAppStore.inMemory()
        let thousandIDs = (0..<1_000).map { "habit-\($0)" }

        try store.saveEntry(HabitEntry(
            date: "2024-02-29",
            completedHabitIDs: ["walk", "walk"],
            activeHabitIDs: thousandIDs + [thousandIDs[0]]
        ))
        let stored = try XCTUnwrap(store.loadEntries().first)
        XCTAssertEqual(stored.completedHabitIDs, ["walk"])
        XCTAssertEqual(stored.activeHabitIDs.count, 1_000)

        for entry in [
            HabitEntry(date: "2026-7-013", completedHabitIDs: [], activeHabitIDs: []),
            HabitEntry(date: "2026-02-29", completedHabitIDs: [], activeHabitIDs: []),
            HabitEntry(date: "2026-07-13", completedHabitIDs: [""], activeHabitIDs: []),
            HabitEntry(date: "2026-07-13", completedHabitIDs: [String(repeating: "i", count: 129)], activeHabitIDs: []),
            HabitEntry(date: "2026-07-13", completedHabitIDs: (0...1_000).map { "completed-\($0)" }, activeHabitIDs: []),
            HabitEntry(date: "2026-07-13", completedHabitIDs: [], activeHabitIDs: (0...1_000).map { "active-\($0)" })
        ] {
            XCTAssertThrowsError(try store.saveEntry(entry), entry.date)
        }
    }

    @MainActor
    func testEntryIDsCanonicalizeBeforeDeduplicationAndUniqueLimits() throws {
        let store = try SwiftDataAppStore.inMemory()
        let thousandIDs = (0..<1_000).map { "habit-\($0)" }

        try store.saveEntry(HabitEntry(
            date: "2026-07-13",
            completedHabitIDs: ["walk", " walk "],
            activeHabitIDs: thousandIDs + thousandIDs.map { " \($0) " }
        ))

        let entry = try XCTUnwrap(store.loadEntries().first)
        XCTAssertEqual(entry.completedHabitIDs, ["walk"])
        XCTAssertEqual(entry.activeHabitIDs, thousandIDs.sorted())
        XCTAssertThrowsError(
            try store.saveEntry(HabitEntry(date: "2026-07-14", completedHabitIDs: [" \n "], activeHabitIDs: []))
        ) { XCTAssertEqual($0 as? AppStoreError, .invalidHabitID) }
        XCTAssertThrowsError(
            try store.saveEntry(HabitEntry(date: "2026-07-14", completedHabitIDs: [], activeHabitIDs: [" \t "]))
        ) { XCTAssertEqual($0 as? AppStoreError, .invalidHabitID) }
    }

    @MainActor
    func testInvalidSingletonAndSameIdentityUpsertsPreserveEveryOriginalValue() throws {
        let store = try SwiftDataAppStore.inMemory()
        let originalProfile = profile(dailyCalorieGoal: 2_000)
        let originalHabit = Habit(
            id: "walk",
            name: "Walk",
            category: "Movement",
            active: true,
            createdAt: Date(timeIntervalSince1970: 1),
            archivedAt: nil
        )
        let originalEntry = HabitEntry(
            date: "2026-07-13",
            completedHabitIDs: ["walk"],
            activeHabitIDs: ["read", "walk"]
        )
        try store.saveProfile(originalProfile)
        try store.saveHabit(originalHabit)
        try store.saveEntry(originalEntry)

        var invalidProfile = originalProfile
        invalidProfile.sleepTargetMinutes = 419
        invalidProfile.updatedAt = Date(timeIntervalSince1970: 99)
        XCTAssertThrowsError(try store.saveProfile(invalidProfile))
        XCTAssertThrowsError(try store.saveHabit(Habit(
            id: " walk ",
            name: "Changed",
            category: " \n ",
            active: false,
            createdAt: Date(timeIntervalSince1970: 2),
            archivedAt: Date(timeIntervalSince1970: 3)
        )))
        XCTAssertThrowsError(try store.saveEntry(HabitEntry(
            date: originalEntry.date,
            completedHabitIDs: [" \n "],
            activeHabitIDs: ["changed"]
        )))

        XCTAssertEqual(try store.loadProfile(), originalProfile)
        XCTAssertEqual(try store.storedProfileCount(), 1)
        XCTAssertEqual(try store.loadHabits(), [originalHabit])
        XCTAssertEqual(try store.loadEntries(), [originalEntry])
    }

    @MainActor
    func testEntryDatesUpsertAndSortAscending() throws {
        let store = try SwiftDataAppStore.inMemory()
        try store.saveEntry(HabitEntry(date: "2026-07-14", completedHabitIDs: [], activeHabitIDs: ["read"]))
        try store.saveEntry(HabitEntry(date: "2026-07-13", completedHabitIDs: ["walk"], activeHabitIDs: ["walk"]))
        try store.saveEntry(HabitEntry(date: "2026-07-14", completedHabitIDs: ["read"], activeHabitIDs: ["read"]))

        let entries = try store.loadEntries()
        XCTAssertEqual(entries.map(\.date), ["2026-07-13", "2026-07-14"])
        XCTAssertEqual(entries.last?.completedHabitIDs, ["read"])
        XCTAssertEqual(entries.count, 2)
    }

    @MainActor
    func testCompletionSnapshotsActiveHabitIDsAndDeduplicatesUpdates() throws {
        let store = try SwiftDataAppStore.inMemory()
        let now = Date(timeIntervalSince1970: 1)
        try store.saveHabit(Habit(id: "walk", name: "Walk", category: "Movement", active: true, createdAt: now, archivedAt: nil))
        try store.saveHabit(Habit(id: "read", name: "Read", category: "Growth", active: true, createdAt: now, archivedAt: nil))

        try store.setCompletion(habitID: "walk", date: "2026-07-13", completed: true)
        try store.setCompletion(habitID: "walk", date: "2026-07-13", completed: true)

        XCTAssertEqual(try store.loadEntries(), [
            HabitEntry(date: "2026-07-13", completedHabitIDs: ["walk"], activeHabitIDs: ["read", "walk"])
        ])
    }

    @MainActor
    func testCompletionCanonicalizesHabitIDBeforeLookupAndPersistence() throws {
        let store = try SwiftDataAppStore.inMemory()
        try store.saveHabit(Habit(
            id: " walk ",
            name: "Walk",
            category: " Movement ",
            active: true,
            createdAt: Date(timeIntervalSince1970: 1),
            archivedAt: nil
        ))

        try store.setCompletion(habitID: " walk ", date: "2026-07-13", completed: true)

        XCTAssertEqual(try store.loadEntries(), [
            HabitEntry(date: "2026-07-13", completedHabitIDs: ["walk"], activeHabitIDs: ["walk"])
        ])
        XCTAssertThrowsError(try store.setCompletion(habitID: " \n ", date: "2026-07-14", completed: true)) {
            XCTAssertEqual($0 as? AppStoreError, .invalidHabitID)
        }
        XCTAssertEqual(try store.loadEntries().count, 1)
    }

    @MainActor
    func testCompletionRejectsMoreThanOneThousandActiveHabitsWithoutCreatingEntry() throws {
        let store = try SwiftDataAppStore.inMemory()
        for index in 0...1_000 {
            try store.saveHabit(Habit(
                id: "habit-\(index)",
                name: "Habit \(index)",
                category: "Test",
                active: true,
                createdAt: Date(timeIntervalSince1970: TimeInterval(index)),
                archivedAt: nil
            ))
        }

        XCTAssertThrowsError(try store.setCompletion(habitID: "habit-0", date: "2026-07-13", completed: true)) {
            XCTAssertEqual($0 as? AppStoreError, .tooManyActiveHabitIDs)
        }
        XCTAssertTrue(try store.loadEntries().isEmpty)
    }

    @MainActor
    func testCompletionRejectsUnknownHabitOnFreshDateWithoutCreatingEntry() throws {
        let store = try SwiftDataAppStore.inMemory()

        XCTAssertThrowsError(try store.setCompletion(habitID: "unknown", date: "2026-07-13", completed: true)) {
            XCTAssertEqual($0 as? AppStoreError, .habitNotActiveOnDate)
        }
        XCTAssertTrue(try store.loadEntries().isEmpty)
    }

    @MainActor
    func testCompletionCanBeAddedAndRemovedForArchivedHistoricalHabit() throws {
        let store = try SwiftDataAppStore.inMemory()
        let createdAt = Date(timeIntervalSince1970: 1)
        try store.saveHabit(Habit(id: "walk", name: "Walk", category: "Movement", active: true, createdAt: createdAt, archivedAt: nil))
        try store.setCompletion(habitID: "walk", date: "2026-07-13", completed: false)

        try store.saveHabit(Habit(
            id: "walk",
            name: "Walk",
            category: "Movement",
            active: false,
            createdAt: createdAt,
            archivedAt: Date(timeIntervalSince1970: 2)
        ))
        try store.setCompletion(habitID: "walk", date: "2026-07-13", completed: true)
        try store.setCompletion(habitID: "walk", date: "2026-07-13", completed: false)

        XCTAssertEqual(try store.loadEntries(), [
            HabitEntry(date: "2026-07-13", completedHabitIDs: [], activeHabitIDs: ["walk"])
        ])
        XCTAssertThrowsError(try store.setCompletion(habitID: "walk", date: "2026-07-14", completed: true))
        XCTAssertEqual(try store.loadEntries().count, 1)
    }

    @MainActor
    func testLaterHabitChangesDoNotCorruptHistoricalActiveSnapshot() throws {
        let store = try SwiftDataAppStore.inMemory()
        let createdAt = Date(timeIntervalSince1970: 1)
        try store.saveHabit(Habit(id: "walk", name: "Walk", category: "Movement", active: true, createdAt: createdAt, archivedAt: nil))
        try store.setCompletion(habitID: "walk", date: "2026-07-13", completed: true)
        try store.saveHabit(Habit(id: "read", name: "Read", category: "Growth", active: true, createdAt: createdAt, archivedAt: nil))
        try store.setCompletion(habitID: "walk", date: "2026-07-13", completed: false)

        XCTAssertEqual(try store.loadEntries().first?.activeHabitIDs, ["walk"])
        XCTAssertThrowsError(try store.setCompletion(habitID: "read", date: "2026-07-13", completed: true))
    }

    @MainActor
    func testInMemoryStoresAreIsolated() throws {
        let first = try SwiftDataAppStore.inMemory()
        let second = try SwiftDataAppStore.inMemory()
        try first.saveHabit(Habit(id: "walk", name: "Walk", category: "Movement", active: true, createdAt: .now, archivedAt: nil))

        XCTAssertEqual(try first.loadHabits().map(\.id), ["walk"])
        XCTAssertTrue(try second.loadHabits().isEmpty)
    }

    @MainActor
    func testContainerUsesVersionedLocalOnlyConfiguration() throws {
        let container = try AppModelContainer.makeInMemory()
        let configuration = try XCTUnwrap(container.configurations.first)

        XCTAssertEqual(AppSchemaV1.versionIdentifier, Schema.Version(1, 0, 0))
        XCTAssertEqual(AppSchemaV2.versionIdentifier, Schema.Version(2, 0, 0))
        XCTAssertEqual(AppSchemaV3.versionIdentifier, Schema.Version(3, 0, 0))
        XCTAssertEqual(AppMigrationPlan.schemas.count, 3)
        XCTAssertTrue(AppMigrationPlan.schemas.contains { $0.versionIdentifier == AppSchemaV1.versionIdentifier })
        XCTAssertTrue(AppMigrationPlan.schemas.contains { $0.versionIdentifier == AppSchemaV2.versionIdentifier })
        XCTAssertTrue(AppMigrationPlan.schemas.contains { $0.versionIdentifier == AppSchemaV3.versionIdentifier })
        XCTAssertEqual(AppMigrationPlan.stages.count, 2)
        XCTAssertEqual(AppModelContainer.storageMode, .localOnly)
        XCTAssertTrue(configuration.isStoredInMemoryOnly)
        XCTAssertNil(configuration.cloudKitContainerIdentifier)
    }

    func testProjectAndEntitlementsContainNoICloudOrCloudKitCapability() throws {
        let bundle = Bundle(for: DashboardDomainTests.self)
        let projectURL = try XCTUnwrap(bundle.url(forResource: "project", withExtension: "pbxproj"))
        let entitlementURL = try XCTUnwrap(bundle.url(forResource: "HabitHealthSync", withExtension: "entitlements"))
        let project = try String(contentsOf: projectURL, encoding: .utf8)
        let entitlementData = try Data(contentsOf: entitlementURL)
        let entitlements = try XCTUnwrap(
            PropertyListSerialization.propertyList(from: entitlementData, format: nil) as? [String: Any]
        )
        let entitlementDescription = String(describing: entitlements)

        for forbidden in ["icloud", "cloudkit", "ubiquity"] {
            XCTAssertFalse(project.localizedCaseInsensitiveContains(forbidden))
            XCTAssertFalse(entitlementDescription.localizedCaseInsensitiveContains(forbidden))
        }
        XCTAssertFalse(entitlements.keys.contains { $0.localizedCaseInsensitiveContains("icloud") })
        XCTAssertFalse(entitlements.keys.contains { $0.localizedCaseInsensitiveContains("ubiquity") })
    }

    func testHealthSummaryActivityProvenancePreservesTransportSchemaAndFixturePresence() throws {
        let sparseHelper = health(date: "2026-07-10")
        XCTAssertFalse(sparseHelper.stepsObserved)
        XCTAssertFalse(sparseHelper.exerciseMinutesObserved)
        XCTAssertFalse(sparseHelper.activeEnergyObserved)

        let explicitFixture = try JSONDecoder().decode(
            FixtureHealthSummary.self,
            from: Data(#"{"date":"2026-07-10","steps":0,"exerciseMinutes":0,"activeEnergy":0}"#.utf8)
        ).healthSummary
        XCTAssertTrue(explicitFixture.stepsObserved)
        XCTAssertTrue(explicitFixture.exerciseMinutesObserved)
        XCTAssertTrue(explicitFixture.activeEnergyObserved)

        let omittedFixture = try JSONDecoder().decode(
            FixtureHealthSummary.self,
            from: Data(#"{"date":"2026-07-10"}"#.utf8)
        ).healthSummary
        XCTAssertFalse(omittedFixture.stepsObserved)
        XCTAssertFalse(omittedFixture.exerciseMinutesObserved)
        XCTAssertFalse(omittedFixture.activeEnergyObserved)

        let encoded = try JSONEncoder().encode(explicitFixture)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        XCTAssertEqual(Set(object.keys), [
            "date", "sleepMinutes", "steps", "exerciseMinutes", "activeEnergy", "source"
        ])
        XCTAssertNil(object["stepsObserved"])
        XCTAssertNil(object["exerciseMinutesObserved"])
        XCTAssertNil(object["activeEnergyObserved"])

        let decoded = try JSONDecoder().decode(HealthSummary.self, from: encoded)
        XCTAssertEqual(decoded, explicitFixture)
        XCTAssertTrue(decoded.stepsObserved)
        XCTAssertTrue(decoded.exerciseMinutesObserved)
        XCTAssertTrue(decoded.activeEnergyObserved)

        let direct = directActivityHealth(
            date: "2026-07-11",
            exerciseMinutes: 0,
            activeEnergy: 450
        )
        let directData = try JSONEncoder().encode(direct)
        let directObject = try XCTUnwrap(JSONSerialization.jsonObject(with: directData) as? [String: Any])
        XCTAssertTrue(direct.stepsObserved)
        XCTAssertNil(directObject["stepsObserved"])
        XCTAssertNil(directObject["exerciseMinutesObserved"])
        XCTAssertNil(directObject["activeEnergyObserved"])
        XCTAssertEqual(try JSONDecoder().decode(HealthSummary.self, from: directData), direct)
    }

    func testCumulativeQuantityObservationRequiresAnActualFiniteSum() {
        XCTAssertEqual(CumulativeQuantityObservation.from(sum: nil), .unobserved)
        XCTAssertEqual(CumulativeQuantityObservation.from(sum: .nan), .unobserved)
        XCTAssertEqual(CumulativeQuantityObservation.from(sum: .infinity), .unobserved)
        XCTAssertEqual(CumulativeQuantityObservation.from(sum: 0), .init(value: 0, observed: true))
        XCTAssertEqual(CumulativeQuantityObservation.from(sum: 42.5), .init(value: 42.5, observed: true))
    }

    func testMissionStateSeparatesUnavailableFromInProgressAccessibility() {
        XCTAssertEqual(MissionState.complete.accessibilityValue, "Complete")
        XCTAssertEqual(MissionState.inProgress.accessibilityValue, "In progress")
        XCTAssertEqual(MissionState.unavailable.accessibilityValue, "No data")
    }

    func testMetricAccessibilityValuesIncludeUnitsAndKeepUnavailableExact() {
        XCTAssertEqual(DashboardMetricAccessibility.sleep(score: 95), "95, score out of 100")
        XCTAssertEqual(DashboardMetricAccessibility.steps(count: 9_980), "9,980 steps today")
        XCTAssertEqual(DashboardMetricAccessibility.move(minutes: 24), "24 minutes")
        XCTAssertEqual(DashboardMetricAccessibility.sleep(score: nil), "No data")
        XCTAssertEqual(DashboardMetricAccessibility.steps(count: nil), "No data")
        XCTAssertEqual(DashboardMetricAccessibility.move(minutes: nil), "No data")
    }

    func testFreshRefreshAccessibilityValueChangesAtMillisecondPrecision() {
        let first = DashboardFreshness
            .fresh(Date(timeIntervalSince1970: 100))
            .refreshAccessibilityValue
        let second = DashboardFreshness
            .fresh(Date(timeIntervalSince1970: 100.125))
            .refreshAccessibilityValue

        XCTAssertTrue(first.hasPrefix("Last refreshed"))
        XCTAssertTrue(first.contains("100000"))
        XCTAssertTrue(second.contains("100125"))
        XCTAssertNotEqual(first, second)
    }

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

    func testHealthStatisticsMatchNodeVectors() throws {
        XCTAssertNil(HealthStatistics.median([]))
        XCTAssertEqual(HealthStatistics.median([3, .nan, 1, 2]), 2)
        XCTAssertEqual(HealthStatistics.median([1, 2, 3, 4]), 2.5)
        XCTAssertEqual(HealthStatistics.median([Double.greatestFiniteMagnitude, Double.greatestFiniteMagnitude]), Double.greatestFiniteMagnitude)
        XCTAssertEqual(HealthStatistics.medianAbsoluteDeviation([1, 2, 2, 4, 6]), 1)
        XCTAssertEqual(try XCTUnwrap(HealthStatistics.robustZScore(6, values: [1, 2, 2, 4, 6])), 2.6979590007843268, accuracy: 1e-12)
        XCTAssertNil(HealthStatistics.robustZScore(3, values: [3, 3, 3]))

        XCTAssertEqual(HealthStatistics.averageRanks([10, 20, 20, 40]), [1, 2.5, 2.5, 4])
        XCTAssertEqual(try XCTUnwrap(HealthStatistics.spearmanCorrelation([1, 2, 3, 4], [4, 3, 2, 1])), -1, accuracy: 1e-12)
        XCTAssertNil(HealthStatistics.spearmanCorrelation([1], [1]))

        let pairs = [1, 3, 2, 5, 4, 7, 6, 9, 8, 10, 12, 11]
            .enumerated().map { (Double($0.offset + 1), Double($0.element)) }
        let interval = try XCTUnwrap(HealthStatistics.bootstrapSpearman(pairs, iterations: 1_000, seed: 7))
        XCTAssertEqual(interval.low, 0.8181818181818182, accuracy: 1e-12)
        XCTAssertEqual(interval.high, 1, accuracy: 1e-12)
    }

    func testSleepScoreParityFixture() throws {
        let fixture = try ParityFixture.load()
        XCTAssertEqual(fixture.statistics.count, 1)
        XCTAssertEqual(fixture.recovery.count, 2)
        XCTAssertEqual(fixture.gamification.count, 2)
        XCTAssertEqual(fixture.sleepScores.map(\.id), [
            "duration-only", "missing-duration", "partial-continuity", "regularity-midnight"
        ])

        for item in fixture.sleepScores {
            let result = SleepScoreCalculator.compute(
                record: item.record?.healthSummary,
                history: item.history.map(\.healthSummary),
                sleepTargetMinutes: 480
            )
            XCTAssertEqual(result.score, item.expected.score.map { Int($0.rounded()) }, item.id)

            if let expected = item.expected.duration {
                assertOptionalDouble(result.components.duration.totalMinutes, expected.totalMinutes, item.id)
                assertOptionalDouble(result.components.duration.nightlyPoints, expected.nightlyPoints, item.id)
                XCTAssertEqual(result.components.duration.rollingValidDays, expected.rollingValidDays, item.id)
                assertOptionalDouble(result.components.duration.rollingPoints, expected.rollingPoints, item.id)
                assertOptionalDouble(result.components.duration.points, expected.points, item.id)
            }
            if let expected = item.expected.confidence {
                XCTAssertEqual(result.confidence.score, expected.score, accuracy: 1e-10, item.id)
                XCTAssertEqual(result.confidence.label, expected.label, item.id)
            }
            if let expected = item.expected.continuity {
                XCTAssertEqual(result.components.continuity.method, expected.method, item.id)
                assertOptionalDouble(result.components.continuity.asleepMinutes, expected.asleepMinutes, item.id)
                assertOptionalDouble(result.components.continuity.segmentCoverage, expected.segmentCoverage, item.id)
                assertOptionalDouble(result.components.continuity.awakePoints, expected.awakePoints, item.id)
            }
            if let expected = item.expected.rawSegmentCoverage {
                assertOptionalDouble(result.analysis.dataQuality.rawSegmentCoverage, expected, item.id)
            }
            if let expected = item.expected.regularity {
                assertOptionalDouble(result.components.regularity.sri, expected.sri, item.id)
                XCTAssertEqual(result.components.regularity.validPairs, expected.validPairs, item.id)
                assertOptionalDouble(result.components.regularity.points, expected.points, item.id)
            }
            if let expected = item.expected.regularityDriver {
                let driver = result.drivers.first { $0.id == "regularity" }
                XCTAssertEqual(driver?.message, expected.message, item.id)
                assertOptionalDouble(driver?.lostPoints, expected.lostPoints, item.id)
            }
        }
    }

    func testCoverageAndLabelAreProducedOutsideSparseFixtureShape() {
        let record = HealthSummary.scoredFixture()
        let result = SleepScoreCalculator.compute(record: record, history: [record], sleepTargetMinutes: 480)

        XCTAssertEqual(result.coverage, 60)
        XCTAssertEqual(result.score, 100)
        XCTAssertEqual(result.label, "Very High")
        XCTAssertEqual(result.confidence.componentCoverage, 60)
        XCTAssertEqual(result.confidence.validSleepDatesInLast14, 1)
        XCTAssertNil(result.confidence.segmentCoverage)
    }

    func testSleepScoreLabelUsesUnroundedAggregateAcrossThreshold() {
        let record = HealthSummary.scoredFixture(sleepMinutes: 314)
        let result = SleepScoreCalculator.compute(record: record, history: [record])

        XCTAssertEqual(result.score, 80)
        XCTAssertEqual(result.label, "High")
    }

    func testRawSleepScorePrecisionFlowsToRecoveryAndRelationshipPairs() throws {
        let scoredRecord = HealthSummary.scoredFixture(sleepMinutes: 314)
        let sleepScore = SleepScoreCalculator.compute(record: scoredRecord, history: [scoredRecord])

        XCTAssertEqual(sleepScore.score, 80)
        XCTAssertEqual(try XCTUnwrap(sleepScore.rawScore), 80.3703703704, accuracy: 1e-10)

        let recoveryDate = "2026-07-30"
        let recoveryHistory = makeHealthHistory(targetDate: recoveryDate, count: 28) { _, date in
            health(date: date)
        }
        let recovery = RecoveryCalculator.compute(
            record: health(date: recoveryDate),
            history: recoveryHistory,
            sleepScore: sleepScore
        )
        XCTAssertEqual(recovery.components.sleep.points, sleepScore.rawScore)
        XCTAssertEqual(recovery.score, sleepScore.rawScore)

        let records = makeHealthHistory(targetDate: "2026-07-31", count: 28) { index, date in
            health(
                date: date,
                sleepMinutes: 300 + index % 5,
                exerciseMinutes: index + 1,
                sleepStart: "\(shiftDateKey(date, by: -1))T23:00:00+08:00",
                sleepEnd: "\(date)T07:00:00+08:00",
                longAwakenings: 0
            )
        }
        let pairs = try XCTUnwrap(HabitHealthAnalyzer.buildPairSets(
            healthRecords: records,
            entries: [],
            startDate: records[0].date,
            endDate: records[27].date
        )["exercise-next-sleep-score"])

        XCTAssertEqual(pairs.count, 28)
        for pair in pairs {
            let record = try XCTUnwrap(records.first { $0.date == pair.date })
            let expected = try XCTUnwrap(SleepScoreCalculator.compute(record: record, history: records).rawScore)
            XCTAssertEqual(pair.y, expected, accuracy: 1e-10, pair.date)
        }
        let displayedScoreGroups = Dictionary(grouping: pairs, by: { Int($0.y.rounded()) })
        XCTAssertTrue(displayedScoreGroups.values.contains { rows in
            Set(rows.map(\.y)).count > 1
        })
    }

    func testOptionalSecondTimestampsPreserveTimingScheduleAndScore() {
        let record = HealthSummary.scoredFixture(
            sleepStart: "2026-07-13T23:00+08:00",
            sleepEnd: "2026-07-14T07:00+08:00"
        )
        let result = SleepScoreCalculator.compute(record: record, history: [record])

        XCTAssertEqual(result.components.timing.overlapMinutes, 120)
        XCTAssertEqual(result.coverage, 60)
        XCTAssertEqual(result.score, 100)
        XCTAssertEqual(result.analysis.schedule.current.bedtimeMinutes, 1_380)
        XCTAssertEqual(result.analysis.schedule.current.wakeTimeMinutes, 420)
        XCTAssertEqual(result.analysis.schedule.current.midpointMinutes, 180)
        XCTAssertEqual(result.analysis.schedule.windows.sevenDay.validNights, 1)
    }

    func testUnsupportedTimestampSuffixDoesNotCreateScheduleObservations() {
        let record = HealthSummary.scoredFixture(
            sleepStart: "2026-07-13T23:00:00+0800",
            sleepEnd: "2026-07-14T07:00:00+0800"
        )
        let result = SleepScoreCalculator.compute(record: record, history: [record])

        XCTAssertNil(result.analysis.schedule.current.bedtimeMinutes)
        XCTAssertNil(result.analysis.schedule.current.wakeTimeMinutes)
        XCTAssertNil(result.analysis.schedule.current.midpointMinutes)
        XCTAssertEqual(result.analysis.schedule.windows.sevenDay.validNights, 0)
        XCTAssertEqual(result.analysis.schedule.windows.twentyEightDay.validNights, 0)
    }

    func testDuplicateHistoryDatesUseTheLastObservation() {
        let first = HealthSummary.durationFixture(date: "2026-07-13", minutes: 300)
        let last = HealthSummary.durationFixture(date: "2026-07-13", minutes: 420)
        let record = HealthSummary.durationFixture(date: "2026-07-14", minutes: 480)

        let result = SleepScoreCalculator.compute(record: record, history: [first, last, record])

        XCTAssertEqual(result.components.duration.rollingValidDays, 2)
        XCTAssertEqual(result.components.duration.rollingAverageMinutes, 450)
    }

    func testStageSubstitutionCannotChangePoints() {
        let first = HealthSummary.fixture(core: 300, deep: 60, rem: 60)
        let second = HealthSummary.fixture(core: 60, deep: 300, rem: 60)
        let firstResult = SleepScoreCalculator.compute(record: first, history: [first])
        let secondResult = SleepScoreCalculator.compute(record: second, history: [second])

        XCTAssertEqual(firstResult.score, secondResult.score)
        XCTAssertEqual(firstResult.components.duration.points, secondResult.components.duration.points)
        XCTAssertNotEqual(firstResult.analysis.stages.current.core.percentage, secondResult.analysis.stages.current.core.percentage)
    }

    func testRecoveryAndGamificationParityFixture() throws {
        let fixture = try ParityFixture.load()

        for item in fixture.recovery {
            let result = RecoveryCalculator.compute(
                record: item.record.healthSummary,
                history: item.history.map(\.healthSummary),
                sleepScore: item.sleepScore.score
            )
            XCTAssertEqual(result.status.rawValue, item.expected.status, item.id)
            XCTAssertEqual(result.daysCollected, item.expected.daysCollected, item.id)
            XCTAssertEqual(result.daysRequired, item.expected.daysRequired, item.id)
            assertOptionalDouble(result.score, item.expected.score, item.id)
            XCTAssertEqual(result.availableWeight, item.expected.availableWeight, accuracy: 1e-10, item.id)
            XCTAssertEqual(result.baselineMaturity, item.expected.baselineMaturity, accuracy: 1e-10, item.id)
            assertOptionalDouble(result.confidence.score, item.expected.confidence.score, item.id)
            XCTAssertEqual(result.confidence.label, item.expected.confidence.label, item.id)
        }

        for item in fixture.gamification {
            XCTAssertEqual(
                Gamification.progress(habits: item.habits, entries: item.entries, through: item.date),
                item.expectedProgress,
                item.id
            )
            if let habitID = item.habitId, let expected = item.expectedStreak {
                XCTAssertEqual(
                    Gamification.streak(entries: item.entries, habitID: habitID, through: item.date),
                    .init(current: expected.current, best: expected.best),
                    item.id
                )
            }
        }
    }

    func testPersonalBaselineRequiresFourteenDistinctPriorDatesAndGuardsZeroMAD() throws {
        let target = "2026-07-30"
        let fourteen = makeHealthHistory(targetDate: target, count: 14) { index, date in
            health(date: date, restingHeartRate: 60 + index)
        }
        let baseline = try XCTUnwrap(RecoveryCalculator.personalBaseline(
            records: fourteen,
            field: .restingHeartRate,
            date: target
        ))
        XCTAssertEqual(baseline.sampleCount, 14)
        XCTAssertTrue(baseline.canScore)

        let thirteenWithDuplicate = Array(fourteen.dropFirst()) + [health(date: fourteen[1].date, restingHeartRate: 99)]
        XCTAssertNil(RecoveryCalculator.personalBaseline(
            records: thirteenWithDuplicate,
            field: .restingHeartRate,
            date: target
        ))

        let flat = makeHealthHistory(targetDate: target, count: 28) { _, date in
            health(date: date, restingHeartRate: 64)
        }
        let flatBaseline = try XCTUnwrap(RecoveryCalculator.personalBaseline(
            records: flat,
            field: .restingHeartRate,
            date: target
        ))
        XCTAssertEqual(flatBaseline.mad, 0)
        XCTAssertNil(flatBaseline.scale)
        XCTAssertFalse(flatBaseline.canScore)
        XCTAssertEqual(
            RecoveryCalculator.describeBaselineDeviation(value: 64, baseline: flatBaseline),
            "Near your recent personal baseline."
        )
    }

    func testRecoveryUsesExactCalendarWindowAndRenormalizesMissingComponents() {
        let target = "2024-03-01"
        var history = makeHealthHistory(targetDate: target, count: 27) { index, date in
            health(
                date: date,
                exerciseMinutes: 20 + index,
                activeEnergy: 300 + index * 10,
                restingHeartRate: 55 + index,
                heartRateVariability: 42 + Double(index)
            )
        }
        history.append(health(date: "2024-02-01"))
        let record = health(
            date: target,
            exerciseMinutes: 0,
            activeEnergy: 0,
            restingHeartRate: 63
        )

        XCTAssertEqual(
            RecoveryCalculator.compute(record: record, history: history, sleepScore: 80).status,
            .calibrating
        )

        history.append(health(date: "2024-02-02"))
        let ready = RecoveryCalculator.compute(record: record, history: history, sleepScore: 80)
        XCTAssertEqual(ready.status, .ready)
        XCTAssertNil(ready.components.heartRateVariability.points)
        XCTAssertEqual(ready.components.previousDayActivity.points, 75)
        XCTAssertEqual(ready.availableWeight, 80)
        XCTAssertNotEqual(ready.score, 0)
        XCTAssertEqual(ready.disclaimer, "Recovery Context is a wellness estimate, not a medical assessment.")
    }

    func testRecoveryCalibrationRejectsNoncanonicalDatesAndAcceptsCanonicalLeapDays() {
        let target = "2024-03-01"
        var history = makeHealthHistory(targetDate: target, count: 27) { _, date in
            health(date: date)
        }
        XCTAssertEqual(history.first?.date, "2024-02-03")
        XCTAssertEqual(history.last?.date, "2024-02-29")

        history.append(health(date: "2024-2-002"))
        let malformed = RecoveryCalculator.compute(
            record: health(date: target),
            history: history,
            sleepScore: 80
        )
        XCTAssertEqual(malformed.status, .calibrating)
        XCTAssertEqual(malformed.daysCollected, 27)

        history.append(health(date: "2024-02-02"))
        let canonical = RecoveryCalculator.compute(
            record: health(date: target),
            history: history,
            sleepScore: 80
        )
        XCTAssertEqual(canonical.status, .ready)
        XCTAssertEqual(canonical.daysCollected, 28)
    }

    func testRecoveryUsesPreviousDayActivityValuesIncludingObservedZero() throws {
        let target = "2026-07-30"
        let history = makeHealthHistory(targetDate: target, count: 28) { index, date in
            health(
                date: date,
                exerciseMinutes: 20 + index,
                activeEnergy: 300 + index * 10,
                restingHeartRate: 55 + index,
                heartRateVariability: 42 + Double(index)
            )
        }
        let record = health(
            date: target,
            exerciseMinutes: 33 + Int((1.4826 * 7).rounded()),
            activeEnergy: 0,
            restingHeartRate: 63,
            heartRateVariability: 56
        )
        let result = RecoveryCalculator.compute(record: record, history: history, sleepScore: 80)
        let activity = result.components.previousDayActivity

        XCTAssertEqual(activity.date, target)
        XCTAssertTrue(activity.metrics.exerciseMinutes.available)
        XCTAssertTrue(activity.metrics.activeEnergy.available)
        XCTAssertNotNil(activity.points)
        XCTAssertEqual(activity.metrics.activeEnergy.value, 0)
    }

    func testObservedZeroActivityParticipatesInRecoveryAndTwentyEightPairs() throws {
        let target = "2026-07-30"
        let history = makeHealthHistory(targetDate: target, count: 28) { index, date in
            directActivityHealth(
                date: date,
                exerciseMinutes: index + 1,
                activeEnergy: (index + 1) * 10
            )
        }
        XCTAssertTrue(history[0].exerciseMinutesObserved)
        XCTAssertTrue(history[0].activeEnergyObserved)
        let recovery = RecoveryCalculator.compute(
            record: directActivityHealth(date: target, exerciseMinutes: 0, activeEnergy: 0),
            history: history,
            sleepScore: 80
        )
        let activity = recovery.components.previousDayActivity

        XCTAssertEqual(activity.metrics.exerciseMinutes.baseline?.sampleCount, 28)
        XCTAssertEqual(activity.metrics.activeEnergy.baseline?.sampleCount, 28)
        XCTAssertEqual(activity.metrics.exerciseMinutes.value, 0)
        XCTAssertEqual(activity.metrics.activeEnergy.value, 0)
        XCTAssertTrue(activity.metrics.exerciseMinutes.available)
        XCTAssertTrue(activity.metrics.activeEnergy.available)
        XCTAssertEqual(activity.loadDeviation, 0)
        XCTAssertEqual(activity.points, 75)

        let records = makeHealthHistory(targetDate: "2026-07-31", count: 28) { index, date in
            directActivityHealth(
                date: date,
                exerciseMinutes: index,
                activeEnergy: index * 10
            )
        }
        let pairs = try XCTUnwrap(HabitHealthAnalyzer.buildPairSets(
            healthRecords: records,
            entries: [],
            startDate: records[0].date,
            endDate: records[27].date
        )["exercise-next-sleep-score"])
        XCTAssertEqual(pairs.count, 28)
        XCTAssertEqual(pairs.first?.x, 0)
    }

    func testDefaultedZeroActivityRemainsUnavailableInRecoveryAndPairSets() {
        let target = "2026-07-30"
        let history = makeHealthHistory(targetDate: target, count: 28) { index, date in
            health(date: date, exerciseMinutes: index + 1, activeEnergy: (index + 1) * 10)
        }
        let missingActivity = health(date: target)
        let recovery = RecoveryCalculator.compute(
            record: missingActivity,
            history: history,
            sleepScore: 80
        )
        let activity = recovery.components.previousDayActivity

        XCTAssertFalse(missingActivity.exerciseMinutesObserved)
        XCTAssertFalse(missingActivity.activeEnergyObserved)
        XCTAssertNil(activity.metrics.exerciseMinutes.value)
        XCTAssertNil(activity.metrics.activeEnergy.value)
        XCTAssertFalse(activity.metrics.exerciseMinutes.available)
        XCTAssertFalse(activity.metrics.activeEnergy.available)
        XCTAssertNil(activity.points)

        let records = makeHealthHistory(targetDate: "2026-07-31", count: 28) { index, date in
            health(
                date: date,
                sleepMinutes: 480,
                exerciseMinutes: index == 0 ? nil : index,
                sleepStart: "\(shiftDateKey(date, by: -1))T23:00:00+08:00",
                sleepEnd: "\(date)T07:00:00+08:00",
                longAwakenings: 0
            )
        }
        let pairs = HabitHealthAnalyzer.buildPairSets(
            healthRecords: records,
            entries: [],
            startDate: records[0].date,
            endDate: records[27].date
        )["exercise-next-sleep-score"]
        XCTAssertEqual(pairs?.count, 27)
        XCTAssertFalse(pairs?.contains { $0.date == records[0].date } ?? true)
    }

    func testHabitHealthPairSetsUseSameAttributedDateAndDeduplicateCompletionIDs() throws {
        let records = [
            health(date: "2026-07-09", sleepMinutes: 480, exerciseMinutes: 42, sleepStart: "2026-07-09T23:50:00+08:00", sleepEnd: "2026-07-10T07:00:00+08:00", longAwakenings: 0),
            health(date: "2026-07-10", sleepMinutes: 480, exerciseMinutes: 7, sleepStart: "2026-07-11T00:10:00+08:00", sleepEnd: "2026-07-11T07:00:00+08:00", longAwakenings: 0)
        ]
        let entries = [HabitEntry(
            date: "2026-07-09",
            completedHabitIDs: ["walk", "walk", "unknown"],
            activeHabitIDs: ["walk", "read", "walk"]
        )]

        let pairs = HabitHealthAnalyzer.buildPairSets(
            healthRecords: records,
            entries: entries,
            startDate: "2026-07-09",
            endDate: "2026-07-10"
        )
        XCTAssertEqual(pairs["exercise-next-sleep-score"], [
            .init(date: "2026-07-09", x: 42, y: 100),
            .init(date: "2026-07-10", x: 7, y: 100)
        ])
        let bedtime = try XCTUnwrap(pairs["quest-completion-next-bedtime-consistency"]?.first)
        XCTAssertEqual(bedtime.date, "2026-07-09")
        XCTAssertEqual(bedtime.x, 50)
        XCTAssertGreaterThan(bedtime.y, 95)
    }

    func testPairSetsRejectNoncanonicalBoundsAndRecordsWithoutLosingCanonicalLeapDays() {
        let records = [
            health(
                date: "2024-02-29",
                sleepMinutes: 480,
                exerciseMinutes: 0,
                sleepStart: "2024-02-28T23:00:00Z",
                sleepEnd: "2024-02-29T07:00:00Z",
                longAwakenings: 0
            ),
            health(
                date: "2024-2-029",
                sleepMinutes: 480,
                exerciseMinutes: 99,
                sleepStart: "2024-02-28T23:00:00Z",
                sleepEnd: "2024-02-29T07:00:00Z",
                longAwakenings: 0
            ),
            health(
                date: "2024-03-01",
                sleepMinutes: 480,
                exerciseMinutes: 1,
                sleepStart: "2024-02-29T23:00:00Z",
                sleepEnd: "2024-03-01T07:00:00Z",
                longAwakenings: 0
            )
        ]
        let malformedBounds = HabitHealthAnalyzer.buildPairSets(
            healthRecords: records,
            entries: [],
            startDate: "2024-2-029",
            endDate: "2024-03-01"
        )
        XCTAssertTrue(malformedBounds.values.allSatisfy(\.isEmpty))

        let canonicalBounds = HabitHealthAnalyzer.buildPairSets(
            healthRecords: records,
            entries: [],
            startDate: "2024-02-29",
            endDate: "2024-03-01"
        )
        XCTAssertEqual(
            canonicalBounds["exercise-next-sleep-score"]?.map(\.date),
            ["2024-02-29", "2024-03-01"]
        )
    }

    func testObservedZeroSleepRemainsInDurationAndRegularityPairs() throws {
        let records = makeHealthHistory(targetDate: "2026-07-31", count: 8) { index, date in
            let isObservedZero = index == 7
            return HealthSummary(
                date: date,
                sleepMinutes: isObservedZero ? 0 : 480,
                mainSleepMinutes: isObservedZero ? 0 : 480,
                napMinutes: nil,
                inBedMinutes: nil,
                awakeMinutes: 0,
                coreSleepMinutes: isObservedZero ? 1 : nil,
                deepSleepMinutes: nil,
                remSleepMinutes: nil,
                unspecifiedSleepMinutes: nil,
                sleepStart: "\(shiftDateKey(date, by: -1))T23:00:00+08:00",
                sleepEnd: "\(date)T07:00:00+08:00",
                longAwakenings: 0,
                sleepSegments: nil,
                steps: 0,
                exerciseMinutes: 0,
                exerciseMinutesObserved: false,
                activeEnergy: 0,
                activeEnergyObserved: false,
                restingHeartRate: nil,
                averageHeartRate: nil,
                sleepingHeartRate: nil,
                heartRateVariabilitySDNN: nil,
                source: "unit-test"
            )
        }
        let entries = records.map {
            HabitEntry(date: $0.date, completedHabitIDs: ["walk"], activeHabitIDs: ["walk"])
        }
        let pairSets = HabitHealthAnalyzer.buildPairSets(
            healthRecords: records,
            entries: entries,
            startDate: records[0].date,
            endDate: records[7].date
        )
        let zeroDate = records[7].date

        XCTAssertEqual(pairSets["sleep-duration-completion"]?.first { $0.date == zeroDate }?.x, 0)
        XCTAssertNotNil(pairSets["sleep-regularity-completion"]?.first { $0.date == zeroDate })
    }

    func testHabitHealthAnalysisIsDeterministicDescriptiveAndNullable() {
        let target = "2026-07-30"
        let records = makeHealthHistory(targetDate: "2026-07-31", count: 28) { index, date in
            health(date: date, sleepMinutes: 420 + index * 2, exerciseMinutes: index, longAwakenings: 0)
        }
        let activeIDs = (0..<28).map { "habit-\($0)" }
        let entries = records.enumerated().map { index, record in
            HabitEntry(
                date: record.date,
                completedHabitIDs: Array(activeIDs.prefix(index + 1)),
                activeHabitIDs: activeIDs
            )
        }
        let first = HabitHealthAnalyzer.analyze(
            healthRecords: records,
            entries: entries,
            startDate: records[0].date,
            endDate: target
        )
        let second = HabitHealthAnalyzer.analyze(
            healthRecords: records,
            entries: entries,
            startDate: records[0].date,
            endDate: target
        )

        XCTAssertEqual(first, second)
        XCTAssertEqual(first.relationships.count, 5)
        XCTAssertTrue(first.relationships.allSatisfy { !$0.message.lowercased().contains("cause") })
        let duration = first.relationships.first { $0.id == "sleep-duration-completion" }
        XCTAssertEqual(duration?.sampleCount, 28)
        XCTAssertEqual(duration?.rho, 1)
        XCTAssertNotNil(duration?.confidenceInterval)
        XCTAssertTrue(duration?.message.contains("was associated with") == true)

        let constantEntries = records.map {
            HabitEntry(date: $0.date, completedHabitIDs: ["walk"], activeHabitIDs: ["walk"])
        }
        let unavailable = HabitHealthAnalyzer.analyze(
            healthRecords: records,
            entries: constantEntries,
            startDate: records[0].date,
            endDate: target
        )
        XCTAssertTrue(unavailable.relationships.allSatisfy {
            $0.message == "No clear pattern yet." && $0.rho == nil && $0.confidenceInterval == nil
        })
    }

    func testRecoveryResultCodableRoundTripRetainsTypedComponentAndTrendFields() throws {
        let target = "2026-07-30"
        let history = makeHealthHistory(targetDate: target, count: 28) { index, date in
            health(
                date: date,
                exerciseMinutes: 20 + index,
                activeEnergy: 300 + index * 10,
                restingHeartRate: 55 + index,
                averageHeartRate: 68 + index,
                sleepingHeartRate: 49 + index,
                heartRateVariability: 42 + Double(index)
            )
        }
        let result = RecoveryCalculator.compute(
            record: health(
                date: target,
                exerciseMinutes: 33,
                activeEnergy: 430,
                restingHeartRate: 63,
                averageHeartRate: 76,
                sleepingHeartRate: 57,
                heartRateVariability: 55.5 + 1.4826 * 7
            ),
            history: history,
            sleepScore: 82
        )

        let decoded = try JSONDecoder().decode(RecoveryResult.self, from: JSONEncoder().encode(result))
        XCTAssertEqual(decoded, result)
        XCTAssertEqual(decoded.components.sleep.weight, 50)
        XCTAssertEqual(decoded.components.heartRateVariability.baseline?.field, "heartRateVariabilitySDNN")
        XCTAssertEqual(decoded.components.heartRateVariability.robustZ, 1)
        XCTAssertEqual(decoded.components.heartRateVariability.points, 70)
        XCTAssertEqual(decoded.components.restingHeartRate.description.contains("personal baseline"), true)
        XCTAssertEqual(decoded.components.previousDayActivity.metrics.exerciseMinutes.available, true)
        XCTAssertNil(decoded.heartTrends.averageHeartRate.points)
        XCTAssertNil(decoded.heartTrends.sleepingHeartRate.points)
    }

    func testGamificationHandlesBoundariesUnknownIDsDuplicateDatesAndActiveDayStreaks() {
        XCTAssertEqual(Gamification.progress(totalXP: 5_999).rank, "Newcomer")
        XCTAssertEqual(Gamification.progress(totalXP: 6_000).rank, "Steady Pathfinder")
        XCTAssertEqual(Gamification.progress(totalXP: 13_500).rank, "Guild Keeper")
        XCTAssertEqual(Gamification.progress(totalXP: 21_000).rank, "Master of Rhythm")

        let habit = Habit(id: "walk", name: "Walk", category: "Movement", active: false, createdAt: .distantPast, archivedAt: .now)
        let entries = [
            HabitEntry(date: "2024-02-28", completedHabitIDs: ["walk", "walk", "unknown"], activeHabitIDs: ["walk", "walk"]),
            HabitEntry(date: "2024-02-28", completedHabitIDs: ["walk"], activeHabitIDs: ["walk"]),
            HabitEntry(date: "2024-02-29", completedHabitIDs: ["walk"], activeHabitIDs: ["walk"]),
            HabitEntry(date: "2024-03-01", completedHabitIDs: ["walk"], activeHabitIDs: ["walk"]),
            HabitEntry(date: "2024-03-02", completedHabitIDs: ["walk"], activeHabitIDs: []),
            HabitEntry(date: "2024-03-03", completedHabitIDs: ["walk"], activeHabitIDs: ["walk"]),
            HabitEntry(date: "2024-03-04", completedHabitIDs: ["walk"], activeHabitIDs: ["walk"])
        ]

        XCTAssertEqual(Gamification.progress(habits: [habit], entries: entries, through: "2024-02-28").totalXP, 50)
        XCTAssertEqual(Gamification.streak(entries: entries, habitID: "walk", through: "2024-03-03"), .init(current: 1, best: 3))
        XCTAssertEqual(Gamification.streak(entries: entries, habitID: "walk", through: "2024-03-02"), .init(current: 0, best: 3))
        XCTAssertEqual(Gamification.streak(entries: entries, habitID: "walk", through: "2024-02-30"), .init(current: 0, best: 0))
    }

    func testGamificationRejectsNoncanonicalFixedLengthDatesWithoutLosingLeapDays() {
        let habit = Habit(id: "walk", name: "Walk", category: "Movement", active: true, createdAt: .distantPast, archivedAt: nil)
        let malformed = HabitEntry(
            date: "2026-7-011",
            completedHabitIDs: ["walk"],
            activeHabitIDs: ["walk"]
        )
        XCTAssertEqual(
            Gamification.progress(habits: [habit], entries: [malformed], through: malformed.date).totalXP,
            0
        )
        XCTAssertEqual(
            Gamification.streak(entries: [malformed], habitID: "walk", through: malformed.date),
            .init(current: 0, best: 0)
        )

        let leapDay = HabitEntry(
            date: "2024-02-29",
            completedHabitIDs: ["walk"],
            activeHabitIDs: ["walk"]
        )
        XCTAssertEqual(
            Gamification.progress(habits: [habit], entries: [leapDay], through: leapDay.date).totalXP,
            50
        )
        XCTAssertEqual(
            Gamification.streak(entries: [leapDay], habitID: "walk", through: leapDay.date),
            .init(current: 1, best: 1)
        )
    }

    func testDashboardComposerSelectsExactDateAndUsesOrderedFullHistory() {
        let selected = health(date: "2026-07-12", sleepMinutes: 450, restingHeartRate: 61)
        let later = health(date: "2026-07-13", sleepMinutes: 480, restingHeartRate: 60)
        let earlier = health(date: "2026-07-11", sleepMinutes: 420, restingHeartRate: 62)
        let habit = Habit(
            id: "walk",
            name: "Walk",
            category: "Movement",
            active: true,
            createdAt: .distantPast,
            archivedAt: nil
        )
        let entries = [
            HabitEntry(date: "2026-07-12", completedHabitIDs: ["walk"], activeHabitIDs: ["walk"]),
            HabitEntry(date: "2026-07-13", completedHabitIDs: ["walk"], activeHabitIDs: ["walk"])
        ]

        let snapshot = DashboardComposer.compose(
            selectedDate: selected.date,
            health: [later, selected, earlier],
            profile: profile(sleepTargetMinutes: 450),
            habits: [habit],
            entries: entries
        )
        let ordered = [earlier, selected, later]
        let expectedSleep = SleepScoreCalculator.compute(
            record: selected,
            history: ordered,
            sleepTargetMinutes: 450
        )

        XCTAssertEqual(snapshot.selectedDate, selected.date)
        XCTAssertEqual(snapshot.health, selected)
        XCTAssertEqual(snapshot.sleep, expectedSleep)
        XCTAssertEqual(
            snapshot.recovery,
            RecoveryCalculator.compute(record: selected, history: ordered, sleepScore: expectedSleep)
        )
        XCTAssertEqual(snapshot.progress.totalXP, 50)
    }

    func testDashboardComposerKeepsSelectedDateWhenRecordsAreEmptyOrDateIsMissing() {
        for records in [[], [health(date: "2026-07-12", sleepMinutes: 480)]] {
            let snapshot = DashboardComposer.compose(
                selectedDate: "2026-07-13",
                health: records,
                profile: .default,
                habits: [],
                entries: []
            )

            XCTAssertEqual(snapshot.selectedDate, "2026-07-13")
            XCTAssertNil(snapshot.health)
            XCTAssertNil(snapshot.sleep.score)
            XCTAssertNil(snapshot.recovery)
            XCTAssertEqual(snapshot.progress, Gamification.progress(totalXP: 0))
        }
    }

    func testDashboardComposerUsesInputLastWriteWinsForDuplicateDatesEverywhere() {
        let earlierFirst = healthSummary(
            date: "2026-07-11",
            sleepMinutes: 300,
            source: "earlier-first"
        )
        let earlierLast = healthSummary(
            date: "2026-07-11",
            sleepMinutes: 600,
            source: "earlier-last"
        )
        let selectedFirst = healthSummary(
            date: "2026-07-12",
            sleepMinutes: 420,
            source: "selected-first"
        )
        let selectedLast = healthSummary(
            date: "2026-07-12",
            sleepMinutes: 480,
            source: "selected-last"
        )
        let later = healthSummary(date: "2026-07-13", sleepMinutes: 450, source: "later")
        let arrangements = [
            (
                input: [earlierFirst, selectedFirst, later, earlierLast, selectedLast],
                normalized: [earlierLast, selectedLast, later]
            ),
            (
                input: [selectedLast, earlierLast, later, selectedFirst, earlierFirst],
                normalized: [earlierFirst, selectedFirst, later]
            )
        ]

        for arrangement in arrangements {
            let selected = arrangement.normalized[1]
            let expectedSleep = SleepScoreCalculator.compute(
                record: selected,
                history: arrangement.normalized,
                sleepTargetMinutes: 480
            )
            let snapshot = DashboardComposer.compose(
                selectedDate: selected.date,
                health: arrangement.input,
                profile: .default,
                habits: [],
                entries: []
            )

            XCTAssertEqual(snapshot.health, selected)
            XCTAssertEqual(snapshot.sleep, expectedSleep)
            XCTAssertEqual(
                snapshot.recovery,
                RecoveryCalculator.compute(
                    record: selected,
                    history: arrangement.normalized,
                    sleepScore: expectedSleep
                )
            )
        }
    }

    func testMemoryDashboardCacheRoundTripsOnlyDerivedSnapshotAndTimestamp() async throws {
        let record = DashboardCacheRecord(
            snapshot: dashboardSnapshot(date: "2026-07-13"),
            lastSuccessfulAt: Date(timeIntervalSince1970: 123)
        )
        let cache = MemoryDashboardCache(initial: record)

        let loaded = await cache.load()
        XCTAssertEqual(loaded, record)
        let replacement = DashboardCacheRecord(
            snapshot: dashboardSnapshot(date: "2026-07-14"),
            lastSuccessfulAt: Date(timeIntervalSince1970: 456)
        )
        try await cache.save(replacement)
        let reloaded = await cache.load()
        XCTAssertEqual(reloaded, replacement)
    }

    func testPersistentDashboardCacheRejectsMalformedAndUnsupportedVersions() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("dashboard-cache.json")
        let cache = FileDashboardCache(url: url)
        let record = DashboardCacheRecord(
            snapshot: dashboardSnapshot(date: "2026-07-13"),
            lastSuccessfulAt: Date(timeIntervalSince1970: 123)
        )

        try await cache.save(record)
        let loaded = await cache.load()
        XCTAssertEqual(loaded, record)
        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        )
        XCTAssertEqual(Set(object.keys), ["schemaVersion", "snapshot", "lastSuccessfulAt"])
        XCTAssertNil(object["healthHistory"])
        XCTAssertNil(object["profile"])
        XCTAssertNil(object["habits"])
        XCTAssertNil(object["entries"])

        var unsupported = object
        unsupported["schemaVersion"] = 3
        try JSONSerialization.data(withJSONObject: unsupported).write(to: url, options: .atomic)
        let unsupportedRecord = await cache.load()
        XCTAssertNil(unsupportedRecord)

        try Data("not-json".utf8).write(to: url, options: .atomic)
        let malformedRecord = await cache.load()
        XCTAssertNil(malformedRecord)
    }

    func testPersistentDashboardCacheRejectsAmbiguousVersionOneAndRoundTripsCurrentProvenance() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("dashboard-cache.json")
        let cache = FileDashboardCache(url: url)
        let observedZero = health(date: "2026-07-13", steps: 0, exerciseMinutes: 0)
        let record = DashboardCacheRecord(
            snapshot: DashboardComposer.compose(
                selectedDate: observedZero.date,
                health: [observedZero],
                profile: .default,
                habits: [],
                entries: []
            ),
            lastSuccessfulAt: Date(timeIntervalSince1970: 123)
        )

        try await cache.save(record)
        let currentRecord = await cache.load()
        XCTAssertEqual(currentRecord, record)
        XCTAssertTrue(try XCTUnwrap(record.snapshot.health).stepsObserved)
        XCTAssertTrue(try XCTUnwrap(record.snapshot.health).exerciseMinutesObserved)
        XCTAssertFalse(try XCTUnwrap(record.snapshot.health).activeEnergyObserved)

        var versionOne = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        )
        XCTAssertEqual(versionOne["schemaVersion"] as? Int, 2)
        versionOne["schemaVersion"] = 1
        var snapshot = try XCTUnwrap(versionOne["snapshot"] as? [String: Any])
        snapshot.removeValue(forKey: "healthStepsObserved")
        snapshot.removeValue(forKey: "healthExerciseMinutesObserved")
        snapshot.removeValue(forKey: "healthActiveEnergyObserved")
        versionOne["snapshot"] = snapshot
        try JSONSerialization.data(withJSONObject: versionOne).write(to: url, options: .atomic)

        let ambiguousRecord = await cache.load()
        XCTAssertNil(ambiguousRecord)
    }

    func testPersistentDashboardCachePreservesMissingActivityProvenance() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = FileDashboardCache(url: directory.appendingPathComponent("dashboard-cache.json"))
        let sparse = health(date: "2026-07-13", sleepMinutes: 480)
        XCTAssertFalse(sparse.stepsObserved)
        XCTAssertFalse(sparse.exerciseMinutesObserved)
        XCTAssertFalse(sparse.activeEnergyObserved)
        let record = DashboardCacheRecord(
            snapshot: DashboardComposer.compose(
                selectedDate: sparse.date,
                health: [sparse],
                profile: .default,
                habits: [],
                entries: []
            ),
            lastSuccessfulAt: Date(timeIntervalSince1970: 123)
        )

        try await cache.save(record)
        let cachedRecord = await cache.load()
        let loaded = try XCTUnwrap(cachedRecord)

        XCTAssertEqual(loaded, record)
        XCTAssertFalse(try XCTUnwrap(loaded.snapshot.health).stepsObserved)
        XCTAssertFalse(try XCTUnwrap(loaded.snapshot.health).exerciseMinutesObserved)
        XCTAssertFalse(try XCTUnwrap(loaded.snapshot.health).activeEnergyObserved)
    }

    @MainActor
    func testRefreshPublishesCachedDashboardBeforeHealthRequestCompletesAndRequests120Days() async throws {
        let health = ControlledHealthRepository()
        let cachedAt = Date(timeIntervalSince1970: 100)
        let cached = dashboardSnapshot(date: "2026-07-12")
        let coordinator = AppCoordinator(
            health: health,
            store: try SwiftDataAppStore.inMemory(),
            cache: MemoryDashboardCache(initial: .init(snapshot: cached, lastSuccessfulAt: cachedAt)),
            launchArguments: [],
            now: { Date(timeIntervalSince1970: 200) },
            selectedDate: { "2026-07-13" }
        )

        let refresh = Task { await coordinator.refresh() }
        await health.waitUntilRequested(dayCount: 120, occurrence: 1)

        XCTAssertEqual(coordinator.snapshot, cached)
        XCTAssertEqual(coordinator.freshness, .cached)
        let requestedDayCounts = await health.requestedDayCounts
        XCTAssertEqual(requestedDayCounts, [120])
        await health.resumeRequest(occurrence: 1, with: .success([
            healthSummary(date: "2026-07-13", sleepMinutes: 480)
        ]))
        await refresh.value
    }

    @MainActor
    func testOverlappingRefreshesCoalesceIntoOneAuthorizationAndRequest() async throws {
        let health = ControlledHealthRepository()
        let coordinator = AppCoordinator(
            health: health,
            store: try SwiftDataAppStore.inMemory(),
            cache: MemoryDashboardCache(),
            launchArguments: [],
            selectedDate: { "2026-07-13" }
        )

        let first = Task { await coordinator.refresh() }
        await health.waitUntilRequested(dayCount: 120, occurrence: 1)
        let second = Task { await coordinator.refresh() }
        await Task.yield()

        let authorizationRequestCount = await health.authorizationRequestCount
        let requestedDayCounts = await health.requestedDayCounts
        XCTAssertEqual(authorizationRequestCount, 1)
        XCTAssertEqual(requestedDayCounts, [120])
        await health.resumeRequest(occurrence: 1, with: .success([
            healthSummary(date: "2026-07-13", sleepMinutes: 480)
        ]))
        await first.value
        await second.value
    }

    @MainActor
    func testForegroundRefreshIsDeduplicatedAndUsesOneHundredTwentyDays() async throws {
        let health = ControlledHealthRepository()
        let coordinator = AppCoordinator(
            health: health,
            store: try SwiftDataAppStore.inMemory(),
            cache: MemoryDashboardCache(),
            launchArguments: [],
            selectedDate: { "2026-07-13" }
        )

        coordinator.applicationDidEnterForeground()
        coordinator.applicationDidEnterForeground()
        await health.waitUntilRequested(dayCount: 120, occurrence: 1)

        let authorizationRequestCount = await health.authorizationRequestCount
        let requestedDayCounts = await health.requestedDayCounts
        XCTAssertEqual(authorizationRequestCount, 1)
        XCTAssertEqual(requestedDayCounts, [120])
        await health.resumeRequest(occurrence: 1, with: .success([
            healthSummary(date: "2026-07-13", sleepMinutes: 480)
        ]))
    }

    @MainActor
    func testCompletedForegroundRefreshReleasesOwnerForNextForegroundRefresh() async throws {
        let health = ControlledHealthRepository()
        let coordinator = AppCoordinator(
            health: health,
            store: try SwiftDataAppStore.inMemory(),
            cache: MemoryDashboardCache(),
            launchArguments: [],
            selectedDate: { "2026-07-13" }
        )

        coordinator.applicationDidEnterForeground()
        await health.waitUntilRequested(dayCount: 120, occurrence: 1)
        await health.resumeRequest(occurrence: 1, with: .success([
            healthSummary(date: "2026-07-13", sleepMinutes: 420, source: "foreground-1")
        ]))
        await waitUntil { coordinator.snapshot?.health?.source == "foreground-1" }
        await Task.yield()

        coordinator.applicationDidEnterForeground()
        await waitUntilRequested(health, dayCount: 120, occurrence: 2)

        let authorizationRequestCount = await health.authorizationRequestCount
        let requestedDayCounts = await health.requestedDayCounts
        XCTAssertEqual(authorizationRequestCount, 2)
        XCTAssertEqual(requestedDayCounts, [120, 120])
        await health.resumeRequest(occurrence: 2, with: .success([
            healthSummary(date: "2026-07-13", sleepMinutes: 480, source: "foreground-2")
        ]))
        await waitUntil { coordinator.snapshot?.health?.source == "foreground-2" }
    }

    @MainActor
    func testForegroundDuringManualRefreshDoesNotDuplicateHealthRequest() async throws {
        let health = ControlledHealthRepository()
        let coordinator = AppCoordinator(
            health: health,
            store: try SwiftDataAppStore.inMemory(),
            cache: MemoryDashboardCache(),
            launchArguments: [],
            selectedDate: { "2026-07-13" }
        )

        let manual = Task { await coordinator.refresh() }
        await health.waitUntilRequested(dayCount: 120, occurrence: 1)
        coordinator.applicationDidEnterForeground()
        await Task.yield()

        let authorizationRequestCount = await health.authorizationRequestCount
        let requestedDayCounts = await health.requestedDayCounts
        XCTAssertEqual(authorizationRequestCount, 1)
        XCTAssertEqual(requestedDayCounts, [120])
        await health.resumeRequest(occurrence: 1, with: .success([
            healthSummary(date: "2026-07-13", sleepMinutes: 480)
        ]))
        await manual.value
    }

    @MainActor
    func testCancellationAllowsLaterForegroundRefresh() async throws {
        let health = ControlledHealthRepository()
        let coordinator = AppCoordinator(
            health: health,
            store: try SwiftDataAppStore.inMemory(),
            cache: MemoryDashboardCache(),
            launchArguments: [],
            selectedDate: { "2026-07-13" }
        )

        coordinator.applicationDidEnterForeground()
        await health.waitUntilRequested(dayCount: 120, occurrence: 1)
        coordinator.cancelRefresh()
        coordinator.applicationDidEnterForeground()
        await health.waitUntilRequested(dayCount: 120, occurrence: 2)

        let requestedDayCounts = await health.requestedDayCounts
        XCTAssertEqual(requestedDayCounts, [120, 120])
        await health.resumeRequest(occurrence: 2, with: .success([
            healthSummary(date: "2026-07-13", sleepMinutes: 480)
        ]))
    }

    @MainActor
    func testStaleCancelledForegroundCompletionCannotClearNewerOwner() async throws {
        let health = ControlledHealthRepository(honorsCancellation: false)
        let coordinator = AppCoordinator(
            health: health,
            store: try SwiftDataAppStore.inMemory(),
            cache: MemoryDashboardCache(),
            launchArguments: [],
            selectedDate: { "2026-07-13" }
        )

        coordinator.applicationDidEnterForeground()
        await health.waitUntilRequested(dayCount: 120, occurrence: 1)
        coordinator.cancelRefresh()
        coordinator.applicationDidEnterForeground()
        await health.waitUntilRequested(dayCount: 120, occurrence: 2)

        await health.resumeRequest(occurrence: 1, with: .success([
            healthSummary(date: "2026-07-13", sleepMinutes: 420, source: "stale")
        ]))
        for _ in 0..<1_000 { await Task.yield() }
        XCTAssertTrue(hasForegroundRefreshOwner(coordinator))
        coordinator.applicationDidEnterForeground()
        for _ in 0..<100 { await Task.yield() }

        var authorizationRequestCount = await health.authorizationRequestCount
        var requestedDayCounts = await health.requestedDayCounts
        XCTAssertEqual(authorizationRequestCount, 2)
        XCTAssertEqual(requestedDayCounts, [120, 120])

        await health.resumeRequest(occurrence: 2, with: .success([
            healthSummary(date: "2026-07-13", sleepMinutes: 480, source: "foreground-2")
        ]))
        await waitUntil { coordinator.snapshot?.health?.source == "foreground-2" }
        await Task.yield()

        coordinator.applicationDidEnterForeground()
        await waitUntilRequested(health, dayCount: 120, occurrence: 3)
        authorizationRequestCount = await health.authorizationRequestCount
        requestedDayCounts = await health.requestedDayCounts
        XCTAssertEqual(authorizationRequestCount, 3)
        XCTAssertEqual(requestedDayCounts, [120, 120, 120])
        await health.resumeRequest(occurrence: 3, with: .success([
            healthSummary(date: "2026-07-13", sleepMinutes: 510, source: "foreground-3")
        ]))
        await waitUntil { coordinator.snapshot?.health?.source == "foreground-3" }
    }

    @MainActor
    func testFixtureModeForegroundRefreshNeverAuthorizesLiveHealth() async throws {
        let live = ControlledHealthRepository(authorizationError: TestDashboardError.authorization)
        let coordinator = AppCoordinator(
            health: live,
            store: try SwiftDataAppStore.inMemory(),
            cache: MemoryDashboardCache(),
            launchArguments: ["-FixtureDashboard"]
        )

        coordinator.applicationDidEnterForeground()
        for _ in 0..<100 where coordinator.snapshot == nil {
            await Task.yield()
        }

        let authorizationRequestCount = await live.authorizationRequestCount
        let requestedDayCounts = await live.requestedDayCounts
        XCTAssertEqual(authorizationRequestCount, 0)
        XCTAssertTrue(requestedDayCounts.isEmpty)
        XCTAssertEqual(coordinator.snapshot?.health?.source, "fixture")
    }

    @MainActor
    func testCancelledRefreshCleansUpAndAllowsLaterRetry() async throws {
        let health = ControlledHealthRepository()
        let coordinator = AppCoordinator(
            health: health,
            store: try SwiftDataAppStore.inMemory(),
            cache: MemoryDashboardCache(),
            launchArguments: [],
            selectedDate: { "2026-07-13" }
        )

        let first = Task { await coordinator.refresh() }
        await health.waitUntilRequested(dayCount: 120, occurrence: 1)
        first.cancel()
        await first.value

        let retry = Task { await coordinator.refresh() }
        await health.waitUntilRequested(dayCount: 120, occurrence: 2)
        await health.resumeRequest(occurrence: 2, with: .success([
            healthSummary(date: "2026-07-13", sleepMinutes: 480)
        ]))
        await retry.value

        let requestedDayCounts = await health.requestedDayCounts
        XCTAssertEqual(requestedDayCounts, [120, 120])
        guard case .fresh = coordinator.freshness else {
            return XCTFail("Expected a fresh snapshot after retry")
        }
        XCTAssertNil(coordinator.errorMessage)
    }

    @MainActor
    func testAuthorizationFailureLeavesCacheVisibleAndRecordsFailedTimestamp() async throws {
        let cachedAt = Date(timeIntervalSince1970: 100)
        let cached = dashboardSnapshot(date: "2026-07-12")
        let health = ControlledHealthRepository(authorizationError: TestDashboardError.authorization)
        let coordinator = AppCoordinator(
            health: health,
            store: try SwiftDataAppStore.inMemory(),
            cache: MemoryDashboardCache(initial: .init(snapshot: cached, lastSuccessfulAt: cachedAt)),
            launchArguments: [],
            selectedDate: { "2026-07-13" }
        )

        await coordinator.refresh()

        XCTAssertEqual(coordinator.snapshot, cached)
        XCTAssertEqual(coordinator.freshness, .failed(lastSuccessfulAt: cachedAt))
        XCTAssertEqual(coordinator.errorMessage, TestDashboardError.authorization.localizedDescription)
        let requestedDayCounts = await health.requestedDayCounts
        XCTAssertTrue(requestedDayCounts.isEmpty)
    }

    @MainActor
    func testRequestFailureKeepsPriorSnapshotThenSuccessClearsErrorAndUpdatesTimestamps() async throws {
        let secondNow = Date(timeIntervalSince1970: 300)
        let clock = TestClock([secondNow])
        let health = ControlledHealthRepository()
        let cached = dashboardSnapshot(date: "2026-07-12")
        let cache = MemoryDashboardCache(initial: .init(
            snapshot: cached,
            lastSuccessfulAt: Date(timeIntervalSince1970: 100)
        ))
        let coordinator = AppCoordinator(
            health: health,
            store: try SwiftDataAppStore.inMemory(),
            cache: cache,
            launchArguments: [],
            now: { clock.next() },
            selectedDate: { "2026-07-13" }
        )

        let failed = Task { await coordinator.refresh() }
        await health.waitUntilRequested(dayCount: 120, occurrence: 1)
        await health.resumeRequest(occurrence: 1, with: .failure(TestDashboardError.request))
        await failed.value
        XCTAssertEqual(coordinator.snapshot, cached)
        XCTAssertEqual(coordinator.freshness, .failed(lastSuccessfulAt: Date(timeIntervalSince1970: 100)))
        XCTAssertNotNil(coordinator.errorMessage)

        let succeeded = Task { await coordinator.refresh() }
        await health.waitUntilRequested(dayCount: 120, occurrence: 2)
        await health.resumeRequest(occurrence: 2, with: .success([
            healthSummary(date: "2026-07-13", sleepMinutes: 480)
        ]))
        await succeeded.value

        XCTAssertEqual(coordinator.snapshot?.selectedDate, "2026-07-13")
        XCTAssertEqual(coordinator.snapshot?.health?.date, "2026-07-13")
        XCTAssertEqual(coordinator.freshness, .fresh(secondNow))
        XCTAssertNil(coordinator.errorMessage)
        let cachedRecord = await cache.load()
        XCTAssertEqual(cachedRecord?.lastSuccessfulAt, secondNow)
    }

    @MainActor
    func testEmptyAndMissingSelectedDateResponsesPreservePriorStateAndFailActionably() async throws {
        let selectedDate = "2026-07-13"
        let cachedAt = Date(timeIntervalSince1970: 100)
        let priorSnapshot = dashboardSnapshot(date: "2026-07-12")
        let responses = [
            [HealthSummary](),
            [healthSummary(date: "2026-07-12", sleepMinutes: 480)]
        ]

        for response in responses {
            for hasPriorSnapshot in [false, true] {
                let health = ControlledHealthRepository()
                let initialRecord = hasPriorSnapshot
                    ? DashboardCacheRecord(snapshot: priorSnapshot, lastSuccessfulAt: cachedAt)
                    : nil
                let cache = MemoryDashboardCache(initial: initialRecord)
                let coordinator = AppCoordinator(
                    health: health,
                    store: try SwiftDataAppStore.inMemory(),
                    cache: cache,
                    launchArguments: [],
                    now: { Date(timeIntervalSince1970: 200) },
                    selectedDate: { selectedDate }
                )

                let refresh = Task { await coordinator.refresh() }
                await health.waitUntilRequested(dayCount: 120, occurrence: 1)
                await health.resumeRequest(occurrence: 1, with: .success(response))
                await refresh.value

                XCTAssertEqual(coordinator.snapshot, hasPriorSnapshot ? priorSnapshot : nil)
                XCTAssertEqual(
                    coordinator.freshness,
                    .failed(lastSuccessfulAt: hasPriorSnapshot ? cachedAt : nil)
                )
                XCTAssertTrue(coordinator.errorMessage?.contains(selectedDate) == true)
                XCTAssertTrue(coordinator.errorMessage?.localizedCaseInsensitiveContains("refresh") == true)
                let cachedRecord = await cache.load()
                XCTAssertEqual(cachedRecord, initialRecord)
            }
        }
    }

    @MainActor
    func testFixtureLaunchArgumentNeverTouchesLiveHealthKitProvider() async throws {
        let live = ControlledHealthRepository(authorizationError: TestDashboardError.authorization)
        let coordinator = AppCoordinator(
            health: live,
            store: try SwiftDataAppStore.inMemory(),
            cache: MemoryDashboardCache(),
            launchArguments: ["-FixtureDashboard"]
        )

        await coordinator.refresh()

        let authorizationRequestCount = await live.authorizationRequestCount
        let requestedDayCounts = await live.requestedDayCounts
        XCTAssertEqual(authorizationRequestCount, 0)
        XCTAssertTrue(requestedDayCounts.isEmpty)
        XCTAssertEqual(coordinator.snapshot?.selectedDate, FixtureHealthRepository.selectedDate)
        XCTAssertEqual(coordinator.snapshot?.health?.source, "fixture")
        XCTAssertNotNil(coordinator.snapshot?.health)
    }

    @MainActor
    func testNoSleepArgumentAloneUsesDeterministicFixtureWithoutLiveHealth() async throws {
        let live = ControlledHealthRepository(authorizationError: TestDashboardError.authorization)
        let coordinator = AppCoordinator(
            health: live,
            store: try SwiftDataAppStore.inMemory(),
            cache: MemoryDashboardCache(),
            launchArguments: ["-FixtureNoSleep"],
            selectedDate: { "2099-01-01" }
        )

        await coordinator.refresh()
        let firstSnapshot = try XCTUnwrap(coordinator.snapshot)
        await coordinator.refresh()

        let authorizationRequestCount = await live.authorizationRequestCount
        let requestedDayCounts = await live.requestedDayCounts
        XCTAssertEqual(authorizationRequestCount, 0)
        XCTAssertTrue(requestedDayCounts.isEmpty)
        XCTAssertEqual(firstSnapshot.selectedDate, FixtureHealthRepository.selectedDate)
        XCTAssertEqual(firstSnapshot.health?.source, "fixture")
        XCTAssertEqual(coordinator.snapshot, firstSnapshot)
        guard case .fresh = coordinator.freshness else {
            return XCTFail("Expected no-sleep fixture refresh to finish with deterministic data")
        }
    }

    @MainActor
    func testFixtureAppDependenciesSkipLiveHealthAndStartWithIsolatedMemoryState() async throws {
        var liveHealthConstructions = 0
        let first = AppLaunchDependencies.make(
            launchArguments: ["-FixtureDashboard", "-ResetFixtureStore"],
            liveHealth: {
                liveHealthConstructions += 1
                return ControlledHealthRepository()
            }
        )
        let second = AppLaunchDependencies.make(
            launchArguments: ["-FixtureDashboard", "-ResetFixtureStore"],
            liveHealth: {
                liveHealthConstructions += 1
                return ControlledHealthRepository()
            }
        )

        XCTAssertEqual(liveHealthConstructions, 0)
        XCTAssertTrue(first.health is FixtureHealthRepository)
        XCTAssertTrue(first.cache is MemoryDashboardCache)
        let initialCache = await first.cache.load()
        XCTAssertNil(initialCache)
        try first.store.saveProfile(profile(sleepTargetMinutes: 420))
        XCTAssertEqual(try second.store.loadProfile(), .default)
    }

    @MainActor
    func testNoSleepArgumentAloneConstructsOnlyFixtureDependencies() async throws {
        var liveHealthConstructions = 0
        let dependencies = AppLaunchDependencies.make(
            launchArguments: ["-FixtureNoSleep"],
            liveHealth: {
                liveHealthConstructions += 1
                return ControlledHealthRepository()
            }
        )

        XCTAssertEqual(liveHealthConstructions, 0)
        XCTAssertTrue(dependencies.health is FixtureHealthRepository)
        XCTAssertTrue(dependencies.cache is MemoryDashboardCache)
        let initialCache = await dependencies.cache.load()
        XCTAssertNil(initialCache)
    }

    func testMissingActivityFixturePreservesObservedZeroButMarksMissingSelectionUnavailable() async throws {
        let regular = try await FixtureHealthRepository().summariesForRecentDays(1)
        let missing = try await FixtureHealthRepository(mode: .missingActivity).summariesForRecentDays(1)
        let regularSelected = try XCTUnwrap(regular.first)
        let missingSelected = try XCTUnwrap(missing.first)

        XCTAssertTrue(regularSelected.stepsObserved)
        XCTAssertTrue(regularSelected.exerciseMinutesObserved)
        XCTAssertTrue(regularSelected.activeEnergyObserved)
        XCTAssertFalse(missingSelected.stepsObserved)
        XCTAssertFalse(missingSelected.exerciseMinutesObserved)
        XCTAssertTrue(missingSelected.activeEnergyObserved)
        XCTAssertEqual(missingSelected.steps, 0)
        XCTAssertEqual(missingSelected.exerciseMinutes, 0)
    }

    @MainActor
    func testMissingActivityLaunchArgumentUsesFixtureWithoutAuthorizingLiveHealth() async throws {
        let live = ControlledHealthRepository(authorizationError: TestDashboardError.authorization)
        let coordinator = AppCoordinator(
            health: live,
            store: try SwiftDataAppStore.inMemory(),
            cache: MemoryDashboardCache(),
            launchArguments: ["-FixtureDashboard", "-FixtureMissingActivity"]
        )

        await coordinator.refresh()

        let authorizationRequestCount = await live.authorizationRequestCount
        let requestedDayCounts = await live.requestedDayCounts
        XCTAssertEqual(authorizationRequestCount, 0)
        XCTAssertTrue(requestedDayCounts.isEmpty)
        let selected = try XCTUnwrap(coordinator.snapshot?.health)
        XCTAssertFalse(selected.stepsObserved)
        XCTAssertFalse(selected.exerciseMinutesObserved)
        guard case .fresh = coordinator.freshness else {
            return XCTFail("Expected deterministic missing-activity fixture to refresh successfully")
        }
    }

    @MainActor
    func testStoreLoadFailureDoesNotRequestHealthOrReplacePriorSnapshot() async {
        let live = ControlledHealthRepository()
        let cached = dashboardSnapshot(date: "2026-07-12")
        let coordinator = AppCoordinator(
            health: live,
            store: ThrowingAppStore(),
            cache: MemoryDashboardCache(initial: .init(
                snapshot: cached,
                lastSuccessfulAt: Date(timeIntervalSince1970: 100)
            )),
            launchArguments: []
        )

        await coordinator.refresh()

        XCTAssertEqual(coordinator.snapshot, cached)
        XCTAssertEqual(coordinator.freshness, .failed(lastSuccessfulAt: Date(timeIntervalSince1970: 100)))
        let authorizationRequestCount = await live.authorizationRequestCount
        let requestedDayCounts = await live.requestedDayCounts
        XCTAssertEqual(authorizationRequestCount, 0)
        XCTAssertTrue(requestedDayCounts.isEmpty)
    }

    @MainActor
    func testCancelledNoncooperativeRequestCannotOverwriteLaterRefresh() async throws {
        let health = ControlledHealthRepository(honorsCancellation: false)
        let coordinator = AppCoordinator(
            health: health,
            store: try SwiftDataAppStore.inMemory(),
            cache: MemoryDashboardCache(),
            launchArguments: [],
            selectedDate: { "2026-07-13" }
        )

        let stale = Task { await coordinator.refresh() }
        await health.waitUntilRequested(dayCount: 120, occurrence: 1)
        coordinator.cancelRefresh()

        let current = Task { await coordinator.refresh() }
        await health.waitUntilRequested(dayCount: 120, occurrence: 2)
        await health.resumeRequest(occurrence: 2, with: .success([
            healthSummary(date: "2026-07-13", sleepMinutes: 480, source: "new")
        ]))
        await current.value
        await health.resumeRequest(occurrence: 1, with: .success([
            healthSummary(date: "2026-07-13", sleepMinutes: 420, source: "old")
        ]))
        await stale.value

        XCTAssertEqual(coordinator.snapshot?.health?.source, "new")
        XCTAssertEqual(coordinator.snapshot?.health?.sleepMinutes, 480)
        XCTAssertNil(coordinator.errorMessage)
    }

    @MainActor
    func testSuspendedStaleSaveCannotOverwriteCurrentSnapshotOrCache() async throws {
        let health = ControlledHealthRepository(honorsCancellation: false)
        let cache = SuspendedFirstSaveDashboardCache()
        let coordinator = AppCoordinator(
            health: health,
            store: try SwiftDataAppStore.inMemory(),
            cache: cache,
            launchArguments: [],
            selectedDate: { "2026-07-13" }
        )

        let stale = Task { await coordinator.refresh() }
        await health.waitUntilRequested(dayCount: 120, occurrence: 1)
        await health.resumeRequest(occurrence: 1, with: .success([
            healthSummary(date: "2026-07-13", sleepMinutes: 420, source: "generation-1")
        ]))
        await cache.waitUntilFirstSaveSuspends()
        coordinator.cancelRefresh()

        let current = Task { await coordinator.refresh() }
        await health.waitUntilRequested(dayCount: 120, occurrence: 2)
        await health.resumeRequest(occurrence: 2, with: .success([
            healthSummary(date: "2026-07-13", sleepMinutes: 480, source: "generation-2")
        ]))
        await current.value
        await cache.resumeFirstSave()
        await stale.value

        XCTAssertEqual(coordinator.snapshot?.health?.source, "generation-2")
        let cachedRecord = await cache.load()
        XCTAssertEqual(cachedRecord?.snapshot.health?.source, "generation-2")
    }

    func testHealthProvidersAreSendable() {
        assertSendable(HealthKitClient.self)
        assertSendable(FixtureHealthRepository.self)
        assertSendable(ControlledHealthRepository.self)
    }

    @MainActor
    private func waitUntil(
        _ condition: @escaping @MainActor () -> Bool,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async {
        for _ in 0..<1_000 {
            if condition() { return }
            await Task.yield()
        }
        XCTFail("Timed out waiting for coordinator state", file: file, line: line)
    }

    @MainActor
    private func waitUntilRequested(
        _ health: ControlledHealthRepository,
        dayCount: Int,
        occurrence: Int,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async {
        for _ in 0..<1_000 {
            let requestedDayCounts = await health.requestedDayCounts
            if requestedDayCounts.count >= occurrence {
                XCTAssertEqual(requestedDayCounts[occurrence - 1], dayCount, file: file, line: line)
                return
            }
            await Task.yield()
        }
        XCTFail("Timed out waiting for Health request \(occurrence)", file: file, line: line)
    }

    @MainActor
    private func hasForegroundRefreshOwner(_ coordinator: AppCoordinator) -> Bool {
        guard let owner = Mirror(reflecting: coordinator).children.first(where: {
            $0.label == "foregroundRefreshTask"
        })?.value else {
            return false
        }
        return !Mirror(reflecting: owner).children.isEmpty
    }
}

private actor ControlledHealthRepository: HealthDataProviding {
    private struct PendingRequest {
        let id: UUID
        let continuation: CheckedContinuation<[HealthSummary], Error>
    }

    private let authorizationError: Error?
    private let honorsCancellation: Bool
    private(set) var authorizationRequestCount = 0
    private(set) var requestedDayCounts: [Int] = []
    private var pending: [Int: PendingRequest] = [:]
    private var requestWaiters: [Int: [CheckedContinuation<Void, Never>]] = [:]

    init(authorizationError: Error? = nil, honorsCancellation: Bool = true) {
        self.authorizationError = authorizationError
        self.honorsCancellation = honorsCancellation
    }

    func requestAuthorization() async throws {
        authorizationRequestCount += 1
        if let authorizationError { throw authorizationError }
    }

    func summariesForRecentDays(_ count: Int) async throws -> [HealthSummary] {
        try Task.checkCancellation()
        let occurrence = requestedDayCounts.count + 1
        requestedDayCounts.append(count)
        requestWaiters.removeValue(forKey: occurrence)?.forEach { $0.resume() }
        let id = UUID()
        return try await withTaskCancellationHandler(operation: {
            try await withCheckedThrowingContinuation { continuation in
                pending[occurrence] = PendingRequest(id: id, continuation: continuation)
            }
        }, onCancel: {
            Task { await self.cancelRequest(occurrence: occurrence, id: id) }
        })
    }

    func waitUntilRequested(dayCount: Int, occurrence: Int) async {
        if requestedDayCounts.count >= occurrence {
            precondition(requestedDayCounts[occurrence - 1] == dayCount)
            return
        }
        await withCheckedContinuation { continuation in
            requestWaiters[occurrence, default: []].append(continuation)
        }
        precondition(requestedDayCounts[occurrence - 1] == dayCount)
    }

    func resumeRequest(occurrence: Int, with result: Result<[HealthSummary], Error>) {
        guard let request = pending.removeValue(forKey: occurrence) else {
            preconditionFailure("Health request \(occurrence) was already resumed or was never pending")
        }
        request.continuation.resume(with: result)
    }

    private func cancelRequest(occurrence: Int, id: UUID) {
        guard honorsCancellation, let request = pending[occurrence], request.id == id else { return }
        pending.removeValue(forKey: occurrence)
        request.continuation.resume(throwing: CancellationError())
    }
}

private actor SuspendedFirstSaveDashboardCache: DashboardCaching {
    private var record: DashboardCacheRecord?
    private var saveCount = 0
    private var latestGeneration: UInt64 = 0
    private var firstSaveContinuation: CheckedContinuation<Void, Never>?
    private var suspensionWaiters: [CheckedContinuation<Void, Never>] = []

    func load() -> DashboardCacheRecord? {
        record
    }

    func save(_ record: DashboardCacheRecord, generation: UInt64) async throws {
        latestGeneration = max(latestGeneration, generation)
        saveCount += 1
        if saveCount == 1 {
            suspensionWaiters.forEach { $0.resume() }
            suspensionWaiters.removeAll()
            await withCheckedContinuation { continuation in
                firstSaveContinuation = continuation
            }
        }
        guard generation == latestGeneration else { return }
        self.record = record
    }

    func waitUntilFirstSaveSuspends() async {
        if firstSaveContinuation != nil { return }
        await withCheckedContinuation { continuation in
            suspensionWaiters.append(continuation)
        }
    }

    func resumeFirstSave() {
        firstSaveContinuation?.resume()
        firstSaveContinuation = nil
    }
}

@MainActor
private final class ThrowingAppStore: AppStoring {
    func loadProfile() throws -> AppProfile { throw TestDashboardError.store }
    func saveProfile(_ profile: AppProfile) throws {}
    func loadHabits() throws -> [Habit] { throw TestDashboardError.store }
    func saveHabit(_ habit: Habit) throws {}
    func loadEntries() throws -> [HabitEntry] { throw TestDashboardError.store }
    func saveEntry(_ entry: HabitEntry) throws {}
    func setCompletion(habitID: String, date: String, completed: Bool) throws {}
}

private final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [Date]

    init(_ values: [Date]) {
        self.values = values
    }

    func next() -> Date {
        lock.lock()
        defer { lock.unlock() }
        return values.isEmpty ? .distantFuture : values.removeFirst()
    }
}

private enum TestDashboardError: LocalizedError {
    case authorization
    case request
    case store

    var errorDescription: String? {
        switch self {
        case .authorization: return "Authorization failed."
        case .request: return "Request failed."
        case .store: return "Store failed."
        }
    }
}

private func assertSendable<T: Sendable>(_ type: T.Type) {}

private func dashboardSnapshot(date: String) -> DashboardSnapshot {
    DashboardComposer.compose(
        selectedDate: date,
        health: [healthSummary(date: date, sleepMinutes: 480)],
        profile: .default,
        habits: [],
        entries: []
    )
}

private func healthSummary(
    date: String,
    sleepMinutes: Int,
    source: String = "unit-test"
) -> HealthSummary {
    HealthSummary(
        date: date,
        sleepMinutes: sleepMinutes,
        mainSleepMinutes: sleepMinutes,
        napMinutes: 0,
        inBedMinutes: sleepMinutes,
        awakeMinutes: 0,
        coreSleepMinutes: nil,
        deepSleepMinutes: nil,
        remSleepMinutes: nil,
        unspecifiedSleepMinutes: nil,
        sleepStart: "\(shiftDateKey(date, by: -1))T23:00:00+08:00",
        sleepEnd: "\(date)T07:00:00+08:00",
        longAwakenings: 0,
        sleepSegments: nil,
        steps: 6_000,
        exerciseMinutes: 30,
        activeEnergy: 400,
        restingHeartRate: 60,
        averageHeartRate: 70,
        sleepingHeartRate: 54,
        heartRateVariabilitySDNN: 48,
        source: source
    )
}

private func profile(
    sleepTargetMinutes: Int = 480,
    dailyCalorieGoal: Int? = nil,
    birthYear: Int = 2003
) -> AppProfile {
    AppProfile(
        sleepTargetMinutes: sleepTargetMinutes,
        dailyCalorieGoal: dailyCalorieGoal,
        birthYear: birthYear,
        scheduleType: .regularDaytime,
        heartContext: .personalBaselineOnly,
        updatedAt: Date(timeIntervalSince1970: 1)
    )
}

private func directActivityHealth(
    date: String,
    exerciseMinutes: Int,
    activeEnergy: Int
) -> HealthSummary {
    HealthSummary(
        date: date,
        sleepMinutes: 480,
        mainSleepMinutes: 480,
        napMinutes: 0,
        inBedMinutes: 480,
        awakeMinutes: 0,
        coreSleepMinutes: 240,
        deepSleepMinutes: 120,
        remSleepMinutes: 120,
        unspecifiedSleepMinutes: 0,
        sleepStart: "\(shiftDateKey(date, by: -1))T23:00:00+08:00",
        sleepEnd: "\(date)T07:00:00+08:00",
        longAwakenings: 0,
        sleepSegments: [],
        steps: 6_000,
        exerciseMinutes: exerciseMinutes,
        activeEnergy: activeEnergy,
        restingHeartRate: 62,
        averageHeartRate: 72,
        sleepingHeartRate: 55,
        heartRateVariabilitySDNN: 48.5,
        source: "unit-test"
    )
}

private func assertOptionalDouble(
    _ actual: Double?,
    _ expected: Double?,
    _ message: String,
    file: StaticString = #filePath,
    line: UInt = #line
) {
    switch (actual, expected) {
    case let (.some(actual), .some(expected)):
        XCTAssertEqual(actual, expected, accuracy: 1e-10, message, file: file, line: line)
    case (nil, nil):
        break
    default:
        XCTFail("Optional mismatch: actual=\(String(describing: actual)), expected=\(String(describing: expected))", file: file, line: line)
    }
}

private func makeHealthHistory(
    targetDate: String,
    count: Int,
    make: (Int, String) -> HealthSummary
) -> [HealthSummary] {
    let calendar = Calendar(identifier: .gregorian)
    let formatter = DateFormatter()
    formatter.calendar = calendar
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(secondsFromGMT: 0)
    formatter.dateFormat = "yyyy-MM-dd"
    let target = formatter.date(from: targetDate)!
    return (0..<count).map { index in
        let date = calendar.date(byAdding: .day, value: index - count, to: target)!
        return make(index, formatter.string(from: date))
    }
}

private func shiftDateKey(_ value: String, by days: Int) -> String {
    let formatter = DateFormatter()
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(secondsFromGMT: 0)
    formatter.dateFormat = "yyyy-MM-dd"
    let date = formatter.date(from: value)!
    return formatter.string(from: formatter.calendar.date(byAdding: .day, value: days, to: date)!)
}

private func health(
    date: String,
    sleepMinutes: Int? = nil,
    steps: Int? = nil,
    exerciseMinutes: Int? = nil,
    activeEnergy: Int? = nil,
    restingHeartRate: Int? = nil,
    averageHeartRate: Int? = nil,
    sleepingHeartRate: Int? = nil,
    heartRateVariability: Double? = nil,
    sleepStart: String? = nil,
    sleepEnd: String? = nil,
    longAwakenings: Int? = nil
) -> HealthSummary {
    HealthSummary(
        date: date,
        sleepMinutes: sleepMinutes ?? 0,
        mainSleepMinutes: sleepMinutes,
        napMinutes: nil,
        inBedMinutes: nil,
        awakeMinutes: sleepMinutes == nil ? nil : 0,
        coreSleepMinutes: nil,
        deepSleepMinutes: nil,
        remSleepMinutes: nil,
        unspecifiedSleepMinutes: nil,
        sleepStart: sleepStart,
        sleepEnd: sleepEnd,
        longAwakenings: longAwakenings,
        sleepSegments: nil,
        steps: steps ?? 0,
        stepsObserved: steps != nil,
        exerciseMinutes: exerciseMinutes ?? 0,
        exerciseMinutesObserved: exerciseMinutes != nil,
        activeEnergy: activeEnergy ?? 0,
        activeEnergyObserved: activeEnergy != nil,
        restingHeartRate: restingHeartRate,
        averageHeartRate: averageHeartRate,
        sleepingHeartRate: sleepingHeartRate,
        heartRateVariabilitySDNN: heartRateVariability,
        source: "unit-test"
    )
}

private struct ParityFixture: Decodable {
    struct StatisticsCase: Decodable {
        struct ExpectedRecord: Decodable {
            let date: String
            let sleepMinutes: Int?
            let mainSleepMinutes: Int?
            let napMinutes: Int?
            let sleepStart: String?
            let sleepEnd: String?
            let longAwakenings: Int?
        }

        let id: String
        let records: [FixtureHealthSummary]
        let expected: [ExpectedRecord]
    }

    struct SleepCase: Decodable {
        let id: String
        let record: FixtureHealthSummary?
        let history: [FixtureHealthSummary]
        let expected: SleepExpected
    }

    struct SleepExpected: Decodable {
        struct Duration: Decodable {
            let totalMinutes: Double?
            let nightlyPoints: Double?
            let rollingValidDays: Int
            let rollingPoints: Double?
            let points: Double?
        }

        struct Continuity: Decodable {
            let method: String?
            let asleepMinutes: Double?
            let segmentCoverage: Double?
            let awakePoints: Double?
        }

        struct Regularity: Decodable {
            let sri: Double
            let validPairs: Int
            let points: Double
        }

        struct Confidence: Decodable {
            let score: Double
            let label: String
        }

        struct Driver: Decodable {
            let message: String?
            let lostPoints: Double?
        }

        let score: Double?
        let duration: Duration?
        let continuity: Continuity?
        let regularity: Regularity?
        let rawSegmentCoverage: Double?
        let confidence: Confidence?
        let regularityDriver: Driver?
    }

    struct RecoveryCase: Decodable {
        struct SparseSleepScore: Decodable {
            let score: Double?
        }

        struct Expected: Decodable {
            struct Confidence: Decodable {
                let score: Double?
                let label: String?
            }

            let status: String
            let daysCollected: Int
            let daysRequired: Int
            let score: Double?
            let availableWeight: Double
            let baselineMaturity: Double
            let confidence: Confidence
        }

        let id: String
        let record: FixtureHealthSummary
        let history: [FixtureHealthSummary]
        let sleepScore: SparseSleepScore
        let expected: Expected
    }

    struct GamificationCase: Decodable {
        struct Streak: Decodable {
            let current: Int
            let best: Int
        }

        let id: String
        let habits: [Habit]
        let entries: [HabitEntry]
        let date: String
        let habitId: String?
        let expectedProgress: DashboardProgress
        let expectedStreak: Streak?
    }

    let schemaVersion: Int
    let statistics: [StatisticsCase]
    let sleepScores: [SleepCase]
    let recovery: [RecoveryCase]
    let gamification: [GamificationCase]

    static func load(file: StaticString = #filePath) throws -> ParityFixture {
        guard let url = Bundle(for: DashboardDomainTests.self)
            .url(forResource: "dashboard-parity", withExtension: "json") else {
            throw FixtureError.missingResource
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let value = try decoder.singleValueContainer().decode(String.self)
            let fractional = ISO8601DateFormatter()
            fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            let basic = ISO8601DateFormatter()
            basic.formatOptions = [.withInternetDateTime]
            guard let date = fractional.date(from: value) ?? basic.date(from: value) else {
                throw DecodingError.dataCorruptedError(
                    in: try decoder.singleValueContainer(),
                    debugDescription: "Invalid ISO 8601 date"
                )
            }
            return date
        }
        let fixture = try decoder.decode(ParityFixture.self, from: Data(contentsOf: url))
        guard fixture.schemaVersion == 1 else { throw FixtureError.unsupportedVersion }
        return fixture
    }
}

private struct FixtureHealthSummary: Decodable {
    let date: String
    let sleepMinutes: Int?
    let mainSleepMinutes: Int?
    let napMinutes: Int?
    let inBedMinutes: Int?
    let awakeMinutes: Int?
    let coreSleepMinutes: Int?
    let deepSleepMinutes: Int?
    let remSleepMinutes: Int?
    let unspecifiedSleepMinutes: Int?
    let sleepStart: String?
    let sleepEnd: String?
    let longAwakenings: Int?
    let sleepSegments: [SleepSegment]?
    let steps: Int?
    let exerciseMinutes: Int?
    let activeEnergy: Int?
    let restingHeartRate: Int?
    let averageHeartRate: Int?
    let sleepingHeartRate: Int?
    let heartRateVariabilitySDNN: Double?
    let source: String?

    var healthSummary: HealthSummary {
        HealthSummary(
            date: date,
            sleepMinutes: sleepMinutes ?? 0,
            mainSleepMinutes: mainSleepMinutes,
            napMinutes: napMinutes,
            inBedMinutes: inBedMinutes,
            awakeMinutes: awakeMinutes,
            coreSleepMinutes: coreSleepMinutes,
            deepSleepMinutes: deepSleepMinutes,
            remSleepMinutes: remSleepMinutes,
            unspecifiedSleepMinutes: unspecifiedSleepMinutes,
            sleepStart: sleepStart,
            sleepEnd: sleepEnd,
            longAwakenings: longAwakenings,
            sleepSegments: sleepSegments,
            steps: steps ?? 0,
            stepsObserved: steps != nil,
            exerciseMinutes: exerciseMinutes ?? 0,
            exerciseMinutesObserved: exerciseMinutes != nil,
            activeEnergy: activeEnergy ?? 0,
            activeEnergyObserved: activeEnergy != nil,
            restingHeartRate: restingHeartRate,
            averageHeartRate: averageHeartRate,
            sleepingHeartRate: sleepingHeartRate,
            heartRateVariabilitySDNN: heartRateVariabilitySDNN,
            source: source ?? "parity-fixture"
        )
    }
}

private enum FixtureError: Error { case missingResource, unsupportedVersion }

private extension HealthSummary {
    static func fixture(core: Int, deep: Int, rem: Int) -> HealthSummary {
        HealthSummary(
            date: "2026-07-10", sleepMinutes: core + deep + rem,
            mainSleepMinutes: core + deep + rem, napMinutes: 0,
            inBedMinutes: nil, awakeMinutes: nil,
            coreSleepMinutes: core, deepSleepMinutes: deep, remSleepMinutes: rem,
            unspecifiedSleepMinutes: 0, sleepStart: nil, sleepEnd: nil,
            longAwakenings: nil, sleepSegments: nil,
            steps: 0, exerciseMinutes: 0, exerciseMinutesObserved: false,
            activeEnergy: 0, activeEnergyObserved: false,
            restingHeartRate: nil, averageHeartRate: nil,
            sleepingHeartRate: nil, heartRateVariabilitySDNN: nil,
            source: "unit-test"
        )
    }

    static func scoredFixture(
        sleepMinutes: Int = 480,
        sleepStart: String = "2026-07-13T23:00:00+08:00",
        sleepEnd: String = "2026-07-14T07:00:00+08:00"
    ) -> HealthSummary {
        HealthSummary(
            date: "2026-07-14", sleepMinutes: sleepMinutes,
            mainSleepMinutes: sleepMinutes, napMinutes: 0,
            inBedMinutes: nil, awakeMinutes: 0,
            coreSleepMinutes: nil, deepSleepMinutes: nil, remSleepMinutes: nil,
            unspecifiedSleepMinutes: nil,
            sleepStart: sleepStart,
            sleepEnd: sleepEnd,
            longAwakenings: 0, sleepSegments: nil,
            steps: 0, exerciseMinutes: 0, exerciseMinutesObserved: false,
            activeEnergy: 0, activeEnergyObserved: false,
            restingHeartRate: nil, averageHeartRate: nil,
            sleepingHeartRate: nil, heartRateVariabilitySDNN: nil,
            source: "unit-test"
        )
    }

    static func durationFixture(date: String, minutes: Int) -> HealthSummary {
        HealthSummary(
            date: date, sleepMinutes: 0,
            mainSleepMinutes: minutes, napMinutes: nil,
            inBedMinutes: nil, awakeMinutes: nil,
            coreSleepMinutes: nil, deepSleepMinutes: nil, remSleepMinutes: nil,
            unspecifiedSleepMinutes: nil, sleepStart: nil, sleepEnd: nil,
            longAwakenings: nil, sleepSegments: nil,
            steps: 0, exerciseMinutes: 0, exerciseMinutesObserved: false,
            activeEnergy: 0, activeEnergyObserved: false,
            restingHeartRate: nil, averageHeartRate: nil,
            sleepingHeartRate: nil, heartRateVariabilitySDNN: nil,
            source: "unit-test"
        )
    }
}
