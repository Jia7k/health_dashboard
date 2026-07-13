import XCTest
import SwiftData
@testable import HabitHealthSync

final class NutritionTests: XCTestCase {
    func testHealthSnapshotTracksOwnedMealRevisions() async throws {
        let mealID = UUID(uuidString: "00000000-0000-4000-8000-000000000010")!
        let provider = FakeNutritionHealthProvider(samples: [
            .fixture(type: .energy, value: 500, mealID: mealID, revision: 2),
            .fixture(type: .protein, value: 35, mealID: mealID, revision: 2)
        ])

        let snapshot = try await provider.dietarySnapshot(for: Date(timeIntervalSince1970: 0))

        XCTAssertTrue(snapshot.hasAnySamples)
        XCTAssertEqual(snapshot.currentOwnedRevisions[mealID], 2)
        XCTAssertEqual(snapshot.totals.caloriesBest, 500)
    }

    func testHealthSnapshotTotalsEveryNutrientAsPointEstimates() async throws {
        let meal = Meal.fixture()
        let provider = FakeNutritionHealthProvider(
            samples: DietarySampleReference.completeSet(for: meal, revision: 3) + [
                DietarySampleReference(
                    sampleID: UUID(), nutrient: .energy, value: 125,
                    mealID: nil, revision: nil
                ),
                DietarySampleReference(
                    sampleID: UUID(), nutrient: .protein, value: 4.5,
                    mealID: nil, revision: nil
                )
            ]
        )

        let snapshot = try await provider.dietarySnapshot(for: Date(timeIntervalSince1970: 0))

        XCTAssertEqual(snapshot.totals.caloriesBest, 725)
        XCTAssertEqual(snapshot.totals.caloriesLower, 725)
        XCTAssertEqual(snapshot.totals.caloriesUpper, 725)
        XCTAssertEqual(snapshot.totals.proteinGrams, 34.5)
        XCTAssertEqual(snapshot.totals.carbohydrateGrams, 70)
        XCTAssertEqual(snapshot.totals.fatGrams, 20)
        XCTAssertEqual(snapshot.totals.fibreGrams, 8)
    }

    func testHealthSnapshotDoesNotInferOwnedRevisionFromMacroMetadata() async throws {
        let mealID = UUID(uuidString: "00000000-0000-4000-8000-000000000011")!
        let provider = FakeNutritionHealthProvider(samples: [
            DietarySampleReference(
                sampleID: UUID(), nutrient: .energy, value: 500,
                mealID: nil, revision: nil
            ),
            .fixture(type: .protein, value: 35, mealID: mealID, revision: 2),
            .fixture(type: .fibre, value: 8, mealID: mealID, revision: 2)
        ])

        let snapshot = try await provider.dietarySnapshot(for: Date(timeIntervalSince1970: 0))

        XCTAssertTrue(snapshot.hasAnySamples)
        XCTAssertTrue(snapshot.currentOwnedRevisions.isEmpty)
    }

    func testHealthSnapshotTreatsEmptyReadAsNoSamples() async throws {
        let provider = FakeNutritionHealthProvider(samples: [])

        let snapshot = try await provider.dietarySnapshot(for: Date(timeIntervalSince1970: 0))

        XCTAssertFalse(snapshot.hasAnySamples)
        XCTAssertEqual(snapshot.totals, .zero)
        XCTAssertTrue(snapshot.currentOwnedRevisions.isEmpty)
    }

    func testNutritionMetadataAcceptsOnlyPositiveIntegerRevisions() {
        XCTAssertEqual(NutritionMetadata.revisionValue(from: NSNumber(value: 2)), 2)
        XCTAssertNil(NutritionMetadata.revisionValue(from: NSNumber(value: true)))
        XCTAssertNil(NutritionMetadata.revisionValue(from: NSNumber(value: 2.5)))
        XCTAssertNil(NutritionMetadata.revisionValue(from: NSNumber(value: 0)))
    }

    func testNutritionMetadataPreservesLargeIntegerRevisions() {
        let largeRevision: Int64 = 9_007_199_254_740_993

        if MemoryLayout<Int>.size == 8 {
            XCTAssertEqual(
                NutritionMetadata.revisionValue(from: NSNumber(value: largeRevision)),
                Int(largeRevision)
            )
        }
    }

    func testNutritionMetadataRejectsFloatingAndOutOfRangeRevisions() {
        XCTAssertNil(NutritionMetadata.revisionValue(from: NSNumber(value: 2.0)))
        XCTAssertNil(NutritionMetadata.revisionValue(from: NSNumber(value: 2.5)))
        XCTAssertNil(
            NutritionMetadata.revisionValue(
                from: NSNumber(value: UInt64(Int.max) + 1)
            )
        )
    }

    func testDietarySnapshotAggregationRejectsEnergyOverflow() {
        let samples = [
            DietarySampleReference(
                sampleID: UUID(), nutrient: .energy, value: .greatestFiniteMagnitude,
                mealID: nil, revision: nil
            ),
            DietarySampleReference(
                sampleID: UUID(), nutrient: .energy, value: .greatestFiniteMagnitude,
                mealID: nil, revision: nil
            )
        ]

        XCTAssertThrowsError(try DietarySnapshotAggregator.snapshot(from: samples)) { error in
            XCTAssertEqual(error as? DietarySnapshotAggregationError, .nonFiniteTotal)
        }
    }

    func testDietarySnapshotAggregationRejectsEnergyOutsideIntBounds() {
        let samples = [
            DietarySampleReference(
                sampleID: UUID(), nutrient: .energy, value: Double(Int.max),
                mealID: nil, revision: nil
            )
        ]

        XCTAssertThrowsError(try DietarySnapshotAggregator.snapshot(from: samples)) { error in
            XCTAssertEqual(error as? DietarySnapshotAggregationError, .energyOutOfRange)
        }
    }

    func testDietarySnapshotAggregationRejectsMacroOverflow() {
        let samples = [
            DietarySampleReference(
                sampleID: UUID(), nutrient: .protein, value: .greatestFiniteMagnitude,
                mealID: nil, revision: nil
            ),
            DietarySampleReference(
                sampleID: UUID(), nutrient: .protein, value: .greatestFiniteMagnitude,
                mealID: nil, revision: nil
            )
        ]

        XCTAssertThrowsError(try DietarySnapshotAggregator.snapshot(from: samples)) { error in
            XCTAssertEqual(error as? DietarySnapshotAggregationError, .nonFiniteTotal)
        }
    }

    func testDailyAggregateUsesConfirmedMealsAndSumsRanges() {
        let meals = [
            Meal.fixture(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, status: .confirmed, best: 500, lower: 420, upper: 620),
            Meal.fixture(id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!, status: .healthKitFailed, best: 300, lower: 250, upper: 380),
            Meal.fixture(id: UUID(uuidString: "00000000-0000-0000-0000-000000000003")!, status: .pending, best: 900, lower: 800, upper: 1000)
        ]
        let result = NutritionAggregator.local(meals: meals, goal: 2_250)
        XCTAssertEqual(result.values.caloriesBest, 800)
        XCTAssertEqual(result.values.caloriesLower, 670)
        XCTAssertEqual(result.values.caloriesUpper, 1_000)
        XCTAssertEqual(result.provenance, .appMeals)
        XCTAssertEqual(result.goal, 2_250)
    }

    func testDailyAggregateExcludesDeletedMealsAndPreservesMacroPrecision() {
        var included = Meal.fixture(status: .confirmed, best: 100, lower: 90, upper: 110)
        included.nutrition.proteinGrams = 12.34
        included.nutrition.carbohydrateGrams = 56.78
        included.nutrition.fatGrams = 9.87
        included.nutrition.fibreGrams = 6.54

        var deleted = Meal.fixture(id: UUID(uuidString: "00000000-0000-0000-0000-000000000004")!, status: .deleted, best: 900, lower: 800, upper: 1_000)
        deleted.nutrition.proteinGrams = 100

        let result = NutritionAggregator.local(meals: [included, deleted], goal: nil)
        XCTAssertEqual(result.values.caloriesBest, 100)
        XCTAssertEqual(result.values.proteinGrams, 12.34)
        XCTAssertEqual(result.values.carbohydrateGrams, 56.78)
        XCTAssertEqual(result.values.fatGrams, 9.87)
        XCTAssertEqual(result.values.fibreGrams, 6.54)
        XCTAssertNil(result.goal)
    }

    func testProfileUsesOnlyItsUserEnteredCalorieGoalForLocalNutrition() {
        var profile = AppProfile.default
        profile.dailyCalorieGoal = 2_250

        XCTAssertEqual(profile.dailyNutrition(meals: [Meal.fixture()]).goal, 2_250)
    }

    func testMealValidationEnforcesRequiredNutritionBoundaries() {
        var valid = Meal.fixture()
        XCTAssertNoThrow(try valid.validate())

        valid.name = " \n "
        XCTAssertThrowsError(try valid.validate())

        valid = Meal.fixture()
        valid.nutrition.caloriesBest = 0
        XCTAssertThrowsError(try valid.validate())

        valid = Meal.fixture()
        valid.nutrition.caloriesLower = valid.nutrition.caloriesBest + 1
        XCTAssertThrowsError(try valid.validate())

        valid = Meal.fixture()
        valid.nutrition.proteinGrams = .nan
        XCTAssertThrowsError(try valid.validate())

        valid = Meal.fixture()
        valid.revision = 0
        XCTAssertThrowsError(try valid.validate())

        valid = Meal.fixture()
        valid.items = []
        XCTAssertThrowsError(try valid.validate())

        valid = Meal.fixture()
        valid.mealDate = "2026-07-32"
        XCTAssertThrowsError(try valid.validate())

        valid = Meal.fixture()
        valid.items[0].name = " \t "
        XCTAssertThrowsError(try valid.validate())

        valid = Meal.fixture()
        valid.items = Array(repeating: valid.items[0], count: 31)
        XCTAssertThrowsError(try valid.validate())
    }

    @MainActor
    func testMealEditIncrementsRevisionAndDeletionKeepsTombstone() throws {
        let store = try SwiftDataMealStore.inMemory()
        var meal = Meal.fixture(status: .confirmed, best: 600, lower: 500, upper: 750)
        try store.save(meal)

        meal.name = "Edited lunch"
        meal.revision = 2
        try store.save(meal)
        XCTAssertEqual(try store.meal(id: meal.id)?.revision, 2)

        let deletedAt = Date(timeIntervalSince1970: 200)
        try store.markDeleted(id: meal.id, at: deletedAt)
        let tombstone = try XCTUnwrap(store.meal(id: meal.id))
        XCTAssertEqual(tombstone.status, .deleted)
        XCTAssertEqual(tombstone.deletedAt, deletedAt)
        XCTAssertEqual(tombstone.revision, 3)
    }

    @MainActor
    func testDailyMealsSortByCapturedAtAndExcludeTombstones() throws {
        var later = Meal.fixture(
            id: UUID(uuidString: "00000000-0000-4000-8000-000000000010")!,
            itemID: UUID(uuidString: "00000000-0000-4000-8000-000000000110")!
        )
        later.capturedAt = Date(timeIntervalSince1970: 300)
        var earlier = Meal.fixture(
            id: UUID(uuidString: "00000000-0000-4000-8000-000000000011")!,
            itemID: UUID(uuidString: "00000000-0000-4000-8000-000000000111")!
        )
        earlier.capturedAt = Date(timeIntervalSince1970: 100)
        var deleted = Meal.fixture(
            id: UUID(uuidString: "00000000-0000-4000-8000-000000000012")!,
            itemID: UUID(uuidString: "00000000-0000-4000-8000-000000000112")!
        )
        deleted.capturedAt = Date(timeIntervalSince1970: 200)

        let store = try SwiftDataMealStore.inMemory(seed: [later, earlier, deleted])
        try store.markDeleted(id: deleted.id, at: Date(timeIntervalSince1970: 400))

        XCTAssertEqual(try store.meals(on: "2026-07-10").map(\.id), [earlier.id, later.id])
        XCTAssertEqual(try store.meal(id: deleted.id)?.status, .deleted)
    }

    @MainActor
    func testPendingHealthKitMealsUseStatusAndRevisionMismatch() throws {
        var confirmed = Meal.fixture(
            id: UUID(uuidString: "00000000-0000-4000-8000-000000000020")!,
            itemID: UUID(uuidString: "00000000-0000-4000-8000-000000000120")!,
            status: .confirmed,
            revision: 2
        )
        confirmed.lastReconciledRevision = 1
        var failed = Meal.fixture(
            id: UUID(uuidString: "00000000-0000-4000-8000-000000000021")!,
            itemID: UUID(uuidString: "00000000-0000-4000-8000-000000000121")!,
            status: .healthKitFailed,
            revision: 2
        )
        failed.lastHealthKitError = "Write unavailable"
        var deleted = Meal.fixture(
            id: UUID(uuidString: "00000000-0000-4000-8000-000000000022")!,
            itemID: UUID(uuidString: "00000000-0000-4000-8000-000000000122")!,
            status: .deleted,
            revision: 3
        )
        deleted.lastReconciledRevision = 2
        deleted.deletedAt = Date(timeIntervalSince1970: 300)
        var synced = Meal.fixture(
            id: UUID(uuidString: "00000000-0000-4000-8000-000000000023")!,
            itemID: UUID(uuidString: "00000000-0000-4000-8000-000000000123")!,
            status: .confirmed
        )
        synced.lastReconciledRevision = synced.revision
        let pending = Meal.fixture(
            id: UUID(uuidString: "00000000-0000-4000-8000-000000000024")!,
            itemID: UUID(uuidString: "00000000-0000-4000-8000-000000000124")!,
            status: .pending
        )
        let store = try SwiftDataMealStore.inMemory(seed: [confirmed, failed, deleted, synced, pending])

        XCTAssertEqual(
            Set(try store.pendingHealthKitMeals().map(\.id)),
            Set([confirmed.id, failed.id, deleted.id])
        )
    }

    @MainActor
    func testV1MigrationPreservesProfileHabitsAndEntriesWithNoMeals() throws {
        let locations = try temporaryStoreLocations()
        defer { try? FileManager.default.removeItem(at: locations.directory) }
        var profile = AppProfile.default
        profile.dailyCalorieGoal = 2_350
        profile.updatedAt = Date(timeIntervalSince1970: 500)
        let habit = Habit(
            id: "walk",
            name: "Walk",
            category: "Movement",
            active: true,
            createdAt: Date(timeIntervalSince1970: 100),
            archivedAt: nil
        )
        let entry = HabitEntry(
            date: "2026-07-10",
            completedHabitIDs: [habit.id],
            activeHabitIDs: [habit.id]
        )
        try writeV1Store(profile: profile, habit: habit, entry: entry, at: locations.store)

        let migratedContainer = try makeV2Container(url: locations.store)
        let appStore = SwiftDataAppStore(container: migratedContainer)
        let mealStore = SwiftDataMealStore(container: migratedContainer)

        XCTAssertEqual(try appStore.loadProfile(), profile)
        XCTAssertEqual(try appStore.loadHabits(), [habit])
        XCTAssertEqual(try appStore.loadEntries(), [entry])
        XCTAssertTrue(try mealStore.meals(on: entry.date).isEmpty)
        XCTAssertTrue(try mealStore.pendingHealthKitMeals().isEmpty)
    }

    @MainActor
    func testV2RelaunchRoundTripsMealItemsAndHealthKitSampleIDs() throws {
        let locations = try temporaryStoreLocations()
        defer { try? FileManager.default.removeItem(at: locations.directory) }
        var meal = Meal.fixture(
            id: UUID(uuidString: "00000000-0000-4000-8000-000000000030")!,
            itemID: UUID(uuidString: "00000000-0000-4000-8000-000000000130")!,
            revision: 4
        )
        meal.name = "Relaunch lunch"
        meal.note = "Synthetic persistence fixture"
        meal.source = .aiPhoto
        meal.confidence = "medium"
        meal.assumptions = ["fried with one teaspoon oil", "portion estimated"]
        meal.clarificationAnswer = "One bowl"
        meal.lastReconciledRevision = 3
        meal.healthKitSampleIDs = [
            UUID(uuidString: "00000000-0000-4000-8000-000000000230")!,
            UUID(uuidString: "00000000-0000-4000-8000-000000000231")!
        ]
        meal.lastHealthKitError = "Synthetic prior error"
        meal.items.append(MealItem(
            id: UUID(uuidString: "00000000-0000-4000-8000-000000000131")!,
            name: "Fruit",
            amount: 125.5,
            unit: "g",
            nutrition: NutritionValues(
                caloriesBest: 80,
                caloriesLower: 70,
                caloriesUpper: 90,
                proteinGrams: 0.5,
                carbohydrateGrams: 20.25,
                fatGrams: 0.2,
                fibreGrams: 3.75
            ),
            uncertaintyNote: "Synthetic estimate"
        ))

        try writeV2Meal(meal, at: locations.store)
        let reopenedMeal = try readV2Meal(id: meal.id, at: locations.store)

        XCTAssertEqual(reopenedMeal, meal)
        XCTAssertEqual(reopenedMeal?.items.map(\.id), meal.items.map(\.id))
        XCTAssertEqual(reopenedMeal?.healthKitSampleIDs, meal.healthKitSampleIDs)
    }
}

private struct FakeNutritionHealthProvider: NutritionHealthProviding {
    let samples: [DietarySampleReference]

    func dietarySnapshot(for date: Date) async throws -> DietaryHealthSnapshot {
        try DietarySnapshotAggregator.snapshot(from: samples)
    }
}

private extension DietarySampleReference {
    static func fixture(
        type: DietaryNutrient = .energy,
        value: Double = 500,
        mealID: UUID,
        revision: Int = 1
    ) -> DietarySampleReference {
        DietarySampleReference(
            sampleID: UUID(),
            nutrient: type,
            value: value,
            mealID: mealID,
            revision: revision
        )
    }

    static func completeSet(for meal: Meal, revision: Int) -> [DietarySampleReference] {
        var references = [fixture(
            value: Double(meal.nutrition.caloriesBest),
            mealID: meal.id,
            revision: revision
        )]
        let nutrients: [(DietaryNutrient, Double)] = [
            (.protein, meal.nutrition.proteinGrams),
            (.carbohydrate, meal.nutrition.carbohydrateGrams),
            (.fat, meal.nutrition.fatGrams),
            (.fibre, meal.nutrition.fibreGrams)
        ]
        references.append(contentsOf: nutrients.compactMap { nutrient, value in
            value == 0 ? nil : fixture(
                type: nutrient,
                value: value,
                mealID: meal.id,
                revision: revision
            )
        })
        return references
    }
}

private extension Meal {
    static func fixture(
        id: UUID = UUID(uuidString: "00000000-0000-4000-8000-000000000001")!,
        itemID: UUID = UUID(uuidString: "00000000-0000-4000-8000-000000000002")!,
        status: MealStatus = .confirmed,
        revision: Int = 1,
        best: Int = 600,
        lower: Int = 500,
        upper: Int = 750
    ) -> Meal {
        let values = NutritionValues(
            caloriesBest: best, caloriesLower: lower, caloriesUpper: upper,
            proteinGrams: 30, carbohydrateGrams: 70, fatGrams: 20, fibreGrams: 8
        )
        return Meal(
            id: id, capturedAt: Date(timeIntervalSince1970: 100), mealDate: "2026-07-10",
            name: "Fixture meal", note: nil, source: .manual, status: status,
            nutrition: values, confidence: nil, assumptions: [], clarificationAnswer: nil,
            items: [MealItem(id: itemID, name: "Fixture item", amount: 1, unit: "serving", nutrition: values, uncertaintyNote: nil)],
            revision: revision, lastReconciledRevision: nil,
            healthKitSampleIDs: [], lastHealthKitError: nil,
            updatedAt: Date(timeIntervalSince1970: 100), deletedAt: nil
        )
    }
}

@MainActor
private extension SwiftDataMealStore {
    static func inMemory(seed: [Meal] = []) throws -> SwiftDataMealStore {
        let schema = Schema(versionedSchema: AppSchemaV2.self)
        let configuration = ModelConfiguration(
            "HabitHealthSyncLocal",
            schema: schema,
            isStoredInMemoryOnly: true,
            groupContainer: .none,
            cloudKitDatabase: .none
        )
        let container = try ModelContainer(
            for: schema,
            migrationPlan: AppMigrationPlan.self,
            configurations: [configuration]
        )
        let store = SwiftDataMealStore(container: container)
        for meal in seed {
            try store.save(meal)
        }
        return store
    }
}

private func temporaryStoreLocations() throws -> (directory: URL, store: URL) {
    let directory = FileManager.default.temporaryDirectory
        .appending(path: "HabitHealthSyncMealTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return (directory, directory.appending(path: "HabitHealthSyncLocal.store"))
}

@MainActor
private func writeV1Store(profile: AppProfile, habit: Habit, entry: HabitEntry, at url: URL) throws {
    let schema = Schema(versionedSchema: AppSchemaV1.self)
    let configuration = ModelConfiguration(
        "HabitHealthSyncLocal",
        schema: schema,
        url: url,
        cloudKitDatabase: .none
    )
    let container = try ModelContainer(for: schema, configurations: [configuration])
    let store = SwiftDataAppStore(container: container)
    try store.saveProfile(profile)
    try store.saveHabit(habit)
    try store.saveEntry(entry)
}

@MainActor
private func makeV2Container(url: URL) throws -> ModelContainer {
    let schema = Schema(versionedSchema: AppSchemaV2.self)
    let configuration = ModelConfiguration(
        "HabitHealthSyncLocal",
        schema: schema,
        url: url,
        cloudKitDatabase: .none
    )
    return try ModelContainer(
        for: schema,
        migrationPlan: AppMigrationPlan.self,
        configurations: [configuration]
    )
}

@MainActor
private func writeV2Meal(_ meal: Meal, at url: URL) throws {
    let store = SwiftDataMealStore(container: try makeV2Container(url: url))
    try store.save(meal)
}

@MainActor
private func readV2Meal(id: UUID, at url: URL) throws -> Meal? {
    let store = SwiftDataMealStore(container: try makeV2Container(url: url))
    return try store.meal(id: id)
}
