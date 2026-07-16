import XCTest
import SwiftData
import CoreGraphics
@testable import HabitHealthSync

private let dietaryFixtureInterval = DateInterval(
    start: Date(timeIntervalSince1970: 0),
    duration: 24 * 60 * 60
)

final class NutritionTests: XCTestCase {
    func testHealthSnapshotTracksOwnedMealRevisions() async throws {
        let mealID = UUID(uuidString: "00000000-0000-4000-8000-000000000010")!
        let provider = FakeNutritionHealthProvider(samples: [
            .fixture(type: .energy, value: 500, mealID: mealID, revision: 2),
            .fixture(type: .protein, value: 35, mealID: mealID, revision: 2)
        ])

        let snapshot = try await provider.dietarySnapshot(in: dietaryFixtureInterval)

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

        let snapshot = try await provider.dietarySnapshot(in: dietaryFixtureInterval)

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

        let snapshot = try await provider.dietarySnapshot(in: dietaryFixtureInterval)

        XCTAssertTrue(snapshot.hasAnySamples)
        XCTAssertTrue(snapshot.currentOwnedRevisions.isEmpty)
    }

    func testHealthSnapshotKeepsRawTotalsAndGroupsOwnedContributionsByRevision() throws {
        let mealID = UUID(uuidString: "00000000-0000-4000-8000-000000000012")!
        let references: [DietarySampleReference] = [
            .fixture(value: 400, mealID: mealID, revision: 1),
            .fixture(type: .protein, value: 20, mealID: mealID, revision: 1),
            .fixture(value: 500, mealID: mealID, revision: 2),
            .fixture(type: .protein, value: 30, mealID: mealID, revision: 2),
            .foreign(type: .energy, value: 125),
            .foreign(type: .protein, value: 5)
        ]

        let snapshot = try DietarySnapshotAggregator.snapshot(from: references)

        XCTAssertEqual(snapshot.totals.caloriesBest, 1_025)
        XCTAssertEqual(snapshot.totals.proteinGrams, 55)
        XCTAssertEqual(snapshot.currentOwnedRevisions, [mealID: 2])
        XCTAssertEqual(snapshot.ownedContributions.count, 2)
        let revisionOne = try XCTUnwrap(snapshot.ownedContributions.first {
            $0.mealID == mealID && $0.revision == 1
        })
        XCTAssertEqual(revisionOne.values.caloriesBest, 400)
        XCTAssertEqual(revisionOne.values.proteinGrams, 20)
        XCTAssertEqual(revisionOne.observedNutrients, [.energy, .protein])
        let revisionTwo = try XCTUnwrap(snapshot.ownedContributions.first {
            $0.mealID == mealID && $0.revision == 2
        })
        XCTAssertEqual(revisionTwo.values.caloriesBest, 500)
        XCTAssertEqual(revisionTwo.values.proteinGrams, 30)
        XCTAssertEqual(revisionTwo.observedNutrients, [.energy, .protein])
    }

    func testHealthSnapshotTracksPartialOwnedMacroWithoutChangingEnergyAnchoring() throws {
        let mealID = UUID(uuidString: "00000000-0000-4000-8000-000000000013")!
        let snapshot = try DietarySnapshotAggregator.snapshot(from: [
            .fixture(type: .protein, value: 30, mealID: mealID, revision: 2),
            .foreign(type: .energy, value: 100),
            .foreign(type: .protein, value: 5)
        ])

        XCTAssertEqual(snapshot.totals.caloriesBest, 100)
        XCTAssertEqual(snapshot.totals.proteinGrams, 35)
        XCTAssertTrue(snapshot.currentOwnedRevisions.isEmpty)
        let contribution = try XCTUnwrap(snapshot.ownedContributions.first)
        XCTAssertEqual(contribution.mealID, mealID)
        XCTAssertEqual(contribution.revision, 2)
        XCTAssertEqual(contribution.values.proteinGrams, 30)
        XCTAssertEqual(contribution.observedNutrients, [.protein])
    }

    func testHealthSnapshotTreatsEmptyReadAsNoSamples() async throws {
        let provider = FakeNutritionHealthProvider(samples: [])

        let snapshot = try await provider.dietarySnapshot(in: dietaryFixtureInterval)

        XCTAssertFalse(snapshot.hasAnySamples)
        XCTAssertEqual(snapshot.totals, .zero)
        XCTAssertTrue(snapshot.currentOwnedRevisions.isEmpty)
    }

    func testFixtureNutritionProviderFailsOnlyTheConfiguredDeleteCall() async throws {
        let provider = FixtureNutritionHealthProvider(mode: .failDeleteCall(2))
        let revisionOne = Meal.fixture(revision: 1)
        let revisionOneReferences = try await provider.saveDietarySamples(for: revisionOne)
        try await provider.deleteDietarySamples(revisionOneReferences)

        var revisionTwo = revisionOne
        revisionTwo.revision = 2
        let revisionTwoReferences = try await provider.saveDietarySamples(for: revisionTwo)
        do {
            try await provider.deleteDietarySamples(revisionTwoReferences)
            XCTFail("Expected the configured delete call to fail")
        } catch {
            XCTAssertEqual(error.localizedDescription, "Fixture Health deletion failed. Retry.")
        }

        let retained = try await provider.samplesForMeal(id: revisionTwo.id)
        XCTAssertEqual(Set(retained.map(\.sampleID)), Set(revisionTwoReferences.map(\.sampleID)))
    }

    func testNutritionMetadataAcceptsOnlyPositiveIntegerRevisions() {
        XCTAssertEqual(NutritionMetadata.revisionValue(from: NSNumber(value: 2)), 2)
        XCTAssertEqual(NutritionMetadata.revisionValue(from: NSNumber(value: 2.0)), 2)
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

    func testNutritionMetadataRejectsNonIntegralNonFiniteAndOutOfRangeRevisions() {
        XCTAssertNil(NutritionMetadata.revisionValue(from: NSNumber(value: 2.5)))
        XCTAssertNil(NutritionMetadata.revisionValue(from: NSNumber(value: Double.nan)))
        XCTAssertNil(NutritionMetadata.revisionValue(from: NSNumber(value: Double.infinity)))
        XCTAssertNil(NutritionMetadata.revisionValue(from: NSNumber(value: -1.0)))
        XCTAssertNil(
            NutritionMetadata.revisionValue(
                from: NSNumber(value: UInt64(Int.max) + 1)
            )
        )
    }

    func testExpectedNutrientsIncludesEnergyAndOnlyNonzeroMacros() {
        var meal = Meal.fixture()
        meal.nutrition.proteinGrams = 0
        meal.nutrition.fatGrams = 0

        XCTAssertEqual(
            DietarySampleReference.expectedNutrients(for: meal),
            Set([.energy, .carbohydrate, .fibre])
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

    func testDailyAggregateClampsExtremeUpperRangeWithForeignHealth() throws {
        let meal = Meal.fixture(
            status: .confirmed,
            best: 10_000,
            lower: 10_000,
            upper: Int.max
        )
        let health = try DietarySnapshotAggregator.snapshot(from: [
            .foreign(type: .energy, value: 125)
        ])

        let result = NutritionAggregator.daily(meals: [meal], health: health, goal: nil)

        XCTAssertEqual(result.values.caloriesBest, 10_125)
        XCTAssertEqual(result.values.caloriesLower, 10_125)
        XCTAssertEqual(result.values.caloriesUpper, Int.max)
        XCTAssertEqual(result.provenance, .healthKitPlusPending)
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

    func testDailyAggregateUsesHealthPreservesOwnedRangesAndAddsMissingLocalRevisions() throws {
        let owned = Meal.fixture(
            id: UUID(uuidString: "00000000-0000-4000-8000-000000000101")!,
            status: .confirmed,
            revision: 2,
            best: 500,
            lower: 450,
            upper: 550
        )
        var pending = Meal.fixture(
            id: UUID(uuidString: "00000000-0000-4000-8000-000000000102")!,
            status: .healthKitFailed,
            revision: 3,
            best: 300,
            lower: 250,
            upper: 380
        )
        pending.nutrition.proteinGrams = 12.5
        let health = try DietarySnapshotAggregator.snapshot(from:
            DietarySampleReference.completeSet(for: owned, revision: owned.revision)
            + [.foreign(type: .energy, value: 200)]
        )

        let result = NutritionAggregator.daily(
            meals: [owned, pending],
            health: health,
            goal: nil
        )

        XCTAssertEqual(result.values.caloriesBest, 1_000)
        XCTAssertEqual(result.values.caloriesLower, 900)
        XCTAssertEqual(result.values.caloriesUpper, 1_130)
        XCTAssertEqual(result.values.proteinGrams, 42.5)
        XCTAssertEqual(result.provenance, .healthKitPlusPending)
    }

    func testDailyAggregateDoesNotDoubleCountAnOwnedCurrentRevision() throws {
        let meal = Meal.fixture(status: .confirmed, revision: 4)
        let health = try DietarySnapshotAggregator.snapshot(from:
            DietarySampleReference.completeSet(for: meal, revision: meal.revision)
        )

        let result = NutritionAggregator.daily(meals: [meal], health: health, goal: 2_000)

        XCTAssertEqual(result.values, meal.nutrition)
        XCTAssertEqual(result.provenance, .healthKit)
        XCTAssertEqual(result.goal, 2_000)
    }

    func testDailyAggregateReplacesStaleOwnedRevisionWithLatestLocalRevision() throws {
        let meal = Meal.fixture(status: .confirmed, revision: 2, best: 700, lower: 650, upper: 800)
        let health = try DietarySnapshotAggregator.snapshot(from:
            DietarySampleReference.completeSet(for: Meal.fixture(id: meal.id, revision: 1), revision: 1)
            + [.foreign(type: .energy, value: 100)]
        )

        let result = NutritionAggregator.daily(meals: [meal], health: health, goal: nil)

        XCTAssertEqual(result.values.caloriesBest, 800)
        XCTAssertEqual(result.values.caloriesLower, 750)
        XCTAssertEqual(result.values.caloriesUpper, 900)
        XCTAssertEqual(result.values.proteinGrams, 30)
        XCTAssertEqual(result.provenance, .healthKitPlusPending)
    }

    func testDailyAggregateRemovesStaleAndCurrentOwnedRevisionsWhileKeepingForeignSamples() throws {
        let meal = Meal.fixture(status: .confirmed, revision: 2, best: 500, lower: 450, upper: 560)
        let revisionOne = Meal.fixture(id: meal.id, revision: 1, best: 400, lower: 400, upper: 400)
        let health = try DietarySnapshotAggregator.snapshot(from:
            DietarySampleReference.completeSet(for: revisionOne, revision: 1)
            + DietarySampleReference.completeSet(for: meal, revision: 2)
            + [
                .foreign(type: .energy, value: 125),
                .foreign(type: .protein, value: 5)
            ]
        )

        let result = NutritionAggregator.daily(meals: [meal], health: health, goal: nil)

        XCTAssertEqual(result.values.caloriesBest, 625)
        XCTAssertEqual(result.values.caloriesLower, 575)
        XCTAssertEqual(result.values.caloriesUpper, 685)
        XCTAssertEqual(result.values.proteinGrams, 35)
        XCTAssertEqual(result.values.carbohydrateGrams, 70)
        XCTAssertEqual(result.provenance, .healthKitPlusPending)
    }

    func testDailyAggregateMergesPartialOwnedMacroWithoutDoubleCountingIt() throws {
        var meal = Meal.fixture(status: .confirmed, revision: 2, best: 500, lower: 450, upper: 600)
        meal.nutrition.proteinGrams = 30
        meal.nutrition.carbohydrateGrams = 50
        let health = try DietarySnapshotAggregator.snapshot(from: [
            .fixture(type: .protein, value: 30, mealID: meal.id, revision: 2),
            .foreign(type: .energy, value: 100),
            .foreign(type: .protein, value: 5)
        ])

        let result = NutritionAggregator.daily(meals: [meal], health: health, goal: nil)

        XCTAssertEqual(result.values.caloriesBest, 600)
        XCTAssertEqual(result.values.caloriesLower, 550)
        XCTAssertEqual(result.values.caloriesUpper, 700)
        XCTAssertEqual(result.values.proteinGrams, 35)
        XCTAssertEqual(result.values.carbohydrateGrams, 50)
        XCTAssertEqual(result.provenance, .healthKitPlusPending)
    }

    func testDailyAggregateMarksEnergyAnchoredIncompleteOwnedNutrientsPending() throws {
        var meal = Meal.fixture(status: .confirmed, revision: 2, best: 500, lower: 450, upper: 600)
        meal.nutrition.proteinGrams = 30
        meal.nutrition.carbohydrateGrams = 50
        let health = try DietarySnapshotAggregator.snapshot(from: [
            .fixture(value: 500, mealID: meal.id, revision: 2),
            .fixture(type: .protein, value: 30, mealID: meal.id, revision: 2),
            .foreign(type: .energy, value: 100)
        ])

        let result = NutritionAggregator.daily(meals: [meal], health: health, goal: nil)

        XCTAssertEqual(health.currentOwnedRevisions[meal.id], meal.revision)
        XCTAssertEqual(result.values.caloriesBest, 600)
        XCTAssertEqual(result.values.proteinGrams, 30)
        XCTAssertEqual(result.values.carbohydrateGrams, 50)
        XCTAssertEqual(result.provenance, .healthKitPlusPending)
    }

    func testDailyAggregateUsesLocalValueForDuplicateCurrentOwnedEnergy() throws {
        let meal = Meal.fixture(status: .confirmed, revision: 2, best: 600, lower: 550, upper: 700)
        let health = try DietarySnapshotAggregator.snapshot(from:
            DietarySampleReference.completeSet(for: meal, revision: 2)
            + [
                .fixture(value: 600, mealID: meal.id, revision: 2),
                .foreign(type: .energy, value: 125)
            ]
        )

        XCTAssertEqual(health.totals.caloriesBest, 1_325)
        let contribution = try XCTUnwrap(health.ownedContributions.first)
        XCTAssertEqual(contribution.sampleCounts[.energy], 2)

        let result = NutritionAggregator.daily(meals: [meal], health: health, goal: nil)

        XCTAssertEqual(result.values.caloriesBest, 725)
        XCTAssertEqual(result.values.caloriesLower, 675)
        XCTAssertEqual(result.values.caloriesUpper, 825)
        XCTAssertEqual(result.provenance, .healthKitPlusPending)
    }

    func testDailyAggregateSubtractsPendingTombstoneOwnedSamplesButKeepsForeignSamples() throws {
        let deleted = Meal.fixture(status: .deleted, revision: 2, best: 500, lower: 450, upper: 600)
        let health = try DietarySnapshotAggregator.snapshot(from:
            DietarySampleReference.completeSet(for: deleted, revision: 1)
            + [
                .foreign(type: .energy, value: 125),
                .foreign(type: .protein, value: 5)
            ]
        )

        let result = NutritionAggregator.daily(
            meals: [],
            health: health,
            goal: nil,
            pendingTombstoneIDs: [deleted.id]
        )

        XCTAssertEqual(result.values.caloriesBest, 125)
        XCTAssertEqual(result.values.caloriesLower, 125)
        XCTAssertEqual(result.values.caloriesUpper, 125)
        XCTAssertEqual(result.values.proteinGrams, 5)
        XCTAssertEqual(result.provenance, .healthKitPlusPending)
    }

    func testHistoricalTombstoneWithoutSelectedDayContributionDoesNotMarkHealthPending() throws {
        let tombstoneID = UUID(uuidString: "00000000-0000-4000-8000-000000000109")!
        let health = try DietarySnapshotAggregator.snapshot(from: [
            .foreign(type: .energy, value: 125)
        ])

        let result = NutritionAggregator.daily(
            meals: [],
            health: health,
            goal: nil,
            tombstoneIDs: [tombstoneID]
        )

        XCTAssertEqual(result.values.caloriesBest, 125)
        XCTAssertEqual(result.provenance, .healthKit)
    }

    @MainActor
    func testCoordinatorPublishesLocalMealBeforeHealthReconciliationCompletes() async throws {
        let container = try AppModelContainer.makeInMemory()
        let mealStore = SwiftDataMealStore(container: container)
        let meal = Meal.fixture(
            id: UUID(uuidString: "00000000-0000-4000-8000-000000000103")!,
            status: .confirmed,
            best: 650,
            lower: 550,
            upper: 780
        )
        let nutritionHealth = SuspendingNutritionHealthProvider(suspendingFirstQueryFor: meal.id)
        let coordinator = AppCoordinator(
            health: FixtureHealthRepository(),
            store: SwiftDataAppStore(container: container),
            cache: MemoryDashboardCache(),
            mealStore: mealStore,
            nutritionHealth: nutritionHealth,
            reconciler: MealHealthKitReconciler(health: nutritionHealth, store: mealStore),
            launchArguments: [],
            selectedDate: { meal.mealDate }
        )

        try coordinator.saveMeal(meal)

        XCTAssertEqual(try mealStore.meal(id: meal.id)?.nutrition.caloriesBest, 650)
        XCTAssertEqual(coordinator.dailyNutrition.values.caloriesBest, 650)
        XCTAssertEqual(coordinator.meals.map(\.id), [meal.id])
        await nutritionHealth.waitUntilFirstQueryIsSuspended()
        XCTAssertNil(try mealStore.meal(id: meal.id)?.lastReconciledRevision)

        nutritionHealth.releaseFirstQuery()
        await waitUntilNutrition { coordinator.meals.first?.lastReconciledRevision == 1 }
    }

    @MainActor
    func testCoordinatorDeleteRemovesFuelBeforeHealthDeletionCompletes() async throws {
        let container = try AppModelContainer.makeInMemory()
        let mealStore = SwiftDataMealStore(container: container)
        var meal = Meal.fixture(
            id: UUID(uuidString: "00000000-0000-4000-8000-000000000104")!,
            status: .confirmed,
            best: 500,
            lower: 450,
            upper: 600
        )
        meal.lastReconciledRevision = 1
        let foreign = DietarySampleReference.foreign(type: .energy, value: 100)
        let nutritionHealth = SuspendingNutritionHealthProvider(
            suspendingFirstQueryFor: meal.id,
            existing: DietarySampleReference.completeSet(for: meal, revision: 1) + [foreign]
        )
        try mealStore.save(meal)
        let coordinator = AppCoordinator(
            health: FixtureHealthRepository(),
            store: SwiftDataAppStore(container: container),
            cache: MemoryDashboardCache(),
            mealStore: mealStore,
            nutritionHealth: nutritionHealth,
            reconciler: MealHealthKitReconciler(health: nutritionHealth, store: mealStore),
            launchArguments: [],
            selectedDate: { meal.mealDate }
        )
        await coordinator.refresh()
        await waitUntilNutrition { coordinator.dailyNutrition.values.caloriesBest == 600 }

        nutritionHealth.suspendNextDietarySnapshot()
        coordinator.refreshNutrition()
        await nutritionHealth.waitUntilDietarySnapshotIsSuspended()

        try coordinator.deleteMeal(id: meal.id)

        XCTAssertEqual(coordinator.dailyNutrition.values.caloriesBest, 100)
        XCTAssertTrue(coordinator.meals.isEmpty)
        XCTAssertEqual(try mealStore.meal(id: meal.id)?.status, .deleted)
        await nutritionHealth.waitUntilFirstQueryIsSuspended()
        XCTAssertNil(try mealStore.meal(id: meal.id)?.lastHealthKitError)

        nutritionHealth.releaseDietarySnapshot()
        await Task.yield()
        XCTAssertEqual(coordinator.dailyNutrition.values.caloriesBest, 100)

        nutritionHealth.suspendNextDietarySnapshot()
        nutritionHealth.releaseFirstQuery()
        await nutritionHealth.waitUntilDietarySnapshotIsSuspended()
        coordinator.reloadLocalNutrition()
        XCTAssertEqual(coordinator.dailyNutrition.values.caloriesBest, 100)
        nutritionHealth.releaseDietarySnapshot()
        await waitUntilNutrition {
            (try? mealStore.meal(id: meal.id)?.lastReconciledRevision) == 2
                && coordinator.dailyNutrition.values.caloriesBest == 100
        }
    }

    @MainActor
    func testCoordinatorPublishesEditedRevisionImmediatelyAndAfterReconciliationFailure() async throws {
        let container = try AppModelContainer.makeInMemory()
        let mealStore = SwiftDataMealStore(container: container)
        var original = Meal.fixture(
            id: UUID(uuidString: "00000000-0000-4000-8000-000000000105")!,
            status: .confirmed,
            revision: 1,
            best: 500,
            lower: 450,
            upper: 600
        )
        original.lastReconciledRevision = 1
        try mealStore.save(original)
        let nutritionHealth = ControlledDietaryReadProvider(
            existing: DietarySampleReference.completeSet(for: original, revision: 1),
            suspendedDietaryCalls: [2],
            queryFailures: 1
        )
        let coordinator = AppCoordinator(
            health: FixtureHealthRepository(),
            store: SwiftDataAppStore(container: container),
            cache: MemoryDashboardCache(),
            mealStore: mealStore,
            nutritionHealth: nutritionHealth,
            reconciler: MealHealthKitReconciler(health: nutritionHealth, store: mealStore),
            launchArguments: [],
            selectedDate: { original.mealDate }
        )
        await coordinator.refresh()
        await waitUntilNutrition { coordinator.dailyNutrition.values.caloriesBest == 500 }

        var edited = original
        edited.nutrition.caloriesBest = 700
        edited.nutrition.caloriesLower = 650
        edited.nutrition.caloriesUpper = 820
        edited.items[0].nutrition = edited.nutrition
        edited.revision = 2
        edited.updatedAt = Date(timeIntervalSince1970: 200)
        try coordinator.saveMeal(edited)

        XCTAssertEqual(coordinator.dailyNutrition.values.caloriesBest, 700)
        XCTAssertEqual(coordinator.dailyNutrition.values.caloriesLower, 650)
        XCTAssertEqual(coordinator.dailyNutrition.values.caloriesUpper, 820)
        await waitUntilNutrition { nutritionHealth.isDietaryCallSuspended(2) }
        XCTAssertEqual(try mealStore.meal(id: edited.id)?.status, .healthKitFailed)
        XCTAssertEqual(coordinator.meals.first?.status, .healthKitFailed)
        XCTAssertEqual(coordinator.dailyNutrition.values.caloriesBest, 700)
        XCTAssertEqual(coordinator.dailyNutrition.values.caloriesLower, 650)
        XCTAssertEqual(coordinator.dailyNutrition.values.caloriesUpper, 820)

        nutritionHealth.resumeDietaryCall(2)
    }

    @MainActor
    func testFailedTombstoneIsVisibleAndRelaunchRefreshRetriesItWithoutDroppingForeignHealth() async throws {
        let container = try AppModelContainer.makeInMemory()
        let mealStore = SwiftDataMealStore(container: container)
        var meal = Meal.fixture(
            id: UUID(uuidString: "00000000-0000-4000-8000-000000000106")!,
            status: .confirmed,
            revision: 1,
            best: 500,
            lower: 450,
            upper: 600
        )
        meal.name = "Delete retry lunch"
        meal.lastReconciledRevision = 1
        try mealStore.save(meal)
        let nutritionHealth = ControlledDietaryReadProvider(
            existing: DietarySampleReference.completeSet(for: meal, revision: 1) + [
                .foreign(type: .energy, value: 125),
                .foreign(type: .protein, value: 5)
            ],
            deleteFailures: 1
        )
        let appStore = SwiftDataAppStore(container: container)
        let firstCoordinator = AppCoordinator(
            health: FixtureHealthRepository(),
            store: appStore,
            cache: MemoryDashboardCache(),
            mealStore: mealStore,
            nutritionHealth: nutritionHealth,
            reconciler: MealHealthKitReconciler(health: nutritionHealth, store: mealStore),
            launchArguments: [],
            selectedDate: { meal.mealDate }
        )
        await firstCoordinator.refresh()
        await waitUntilNutrition { firstCoordinator.dailyNutrition.values.caloriesBest == 625 }

        try firstCoordinator.deleteMeal(id: meal.id)
        await waitUntilNutrition {
            (try? mealStore.meal(id: meal.id)?.lastHealthKitError) == "Synthetic dietary delete failure"
        }

        XCTAssertEqual(firstCoordinator.pendingMealDeletions.map(\.id), [meal.id])
        XCTAssertEqual(firstCoordinator.pendingMealDeletions.first?.lastHealthKitError, "Synthetic dietary delete failure")
        XCTAssertEqual(firstCoordinator.dailyNutrition.values.caloriesBest, 125)
        XCTAssertEqual(firstCoordinator.dailyNutrition.values.proteinGrams, 5)

        let relaunchedCoordinator = AppCoordinator(
            health: FixtureHealthRepository(),
            store: appStore,
            cache: MemoryDashboardCache(),
            mealStore: mealStore,
            nutritionHealth: nutritionHealth,
            reconciler: MealHealthKitReconciler(health: nutritionHealth, store: mealStore),
            launchArguments: [],
            selectedDate: { meal.mealDate }
        )
        await relaunchedCoordinator.refresh()
        await waitUntilNutrition {
            (try? mealStore.meal(id: meal.id)?.lastReconciledRevision) == 2
                && relaunchedCoordinator.pendingMealDeletions.isEmpty
        }

        XCTAssertEqual(nutritionHealth.deleteCalls, 2)
        XCTAssertEqual(relaunchedCoordinator.dailyNutrition.values.caloriesBest, 125)
        XCTAssertEqual(relaunchedCoordinator.dailyNutrition.values.proteinGrams, 5)
    }

    @MainActor
    func testHistoricalFailedTombstoneIsVisibleAndRetryableWhileTodayIsSelected() async throws {
        let container = try AppModelContainer.makeInMemory()
        let mealStore = SwiftDataMealStore(container: container)
        var meal = Meal.fixture(
            id: UUID(uuidString: "00000000-0000-4000-8000-000000000107")!,
            status: .confirmed,
            revision: 1
        )
        meal.name = "Yesterday lunch"
        meal.mealDate = "2026-07-12"
        meal.lastReconciledRevision = 1
        try mealStore.save(meal)
        try mealStore.markDeleted(id: meal.id, at: Date(timeIntervalSince1970: 300))
        let tombstone = try XCTUnwrap(mealStore.meal(id: meal.id))
        try mealStore.markHealthKitFailed(
            mealID: meal.id,
            revision: tombstone.revision,
            message: "Historical deletion failed"
        )
        let nutritionHealth = RecordingNutritionHealthProvider(
            existing: DietarySampleReference.completeSet(for: meal, revision: 1)
        )
        let coordinator = AppCoordinator(
            health: FixtureHealthRepository(),
            store: SwiftDataAppStore(container: container),
            cache: MemoryDashboardCache(),
            mealStore: mealStore,
            nutritionHealth: nutritionHealth,
            reconciler: MealHealthKitReconciler(health: nutritionHealth, store: mealStore),
            launchArguments: [],
            selectedDate: { "2026-07-13" }
        )

        coordinator.reloadLocalNutrition()

        XCTAssertEqual(coordinator.pendingMealDeletions.map(\.id), [meal.id])
        XCTAssertEqual(coordinator.pendingMealDeletions.first?.mealDate, "2026-07-12")
        XCTAssertEqual(coordinator.pendingMealDeletions.first?.lastHealthKitError, "Historical deletion failed")

        coordinator.retryHealthSync(mealID: meal.id)
        await waitUntilNutrition {
            (try? mealStore.meal(id: meal.id)?.lastReconciledRevision) == tombstone.revision
                && coordinator.pendingMealDeletions.isEmpty
        }

        XCTAssertEqual(nutritionHealth.deleteCalls, 1)
    }

    @MainActor
    func testReconciledTombstoneSuppressesNewerOwnedHealthRevisionAndKeepsForeignValues() async throws {
        let container = try AppModelContainer.makeInMemory()
        let mealStore = SwiftDataMealStore(container: container)
        var meal = Meal.fixture(
            id: UUID(uuidString: "00000000-0000-4000-8000-000000000108")!,
            status: .confirmed,
            revision: 1,
            best: 600,
            lower: 550,
            upper: 700
        )
        meal.lastReconciledRevision = 1
        try mealStore.save(meal)
        try mealStore.markDeleted(id: meal.id, at: Date(timeIntervalSince1970: 300))
        let tombstone = try XCTUnwrap(mealStore.meal(id: meal.id))
        try mealStore.markHealthKitSynced(
            mealID: tombstone.id,
            revision: tombstone.revision,
            references: []
        )
        let nutritionHealth = FakeNutritionHealthProvider(samples:
            DietarySampleReference.completeSet(for: tombstone, revision: tombstone.revision + 1)
            + [
                .foreign(type: .energy, value: 125),
                .foreign(type: .protein, value: 5)
            ]
        )
        let coordinator = AppCoordinator(
            health: FixtureHealthRepository(),
            store: SwiftDataAppStore(container: container),
            cache: MemoryDashboardCache(),
            mealStore: mealStore,
            nutritionHealth: nutritionHealth,
            launchArguments: [],
            selectedDate: { tombstone.mealDate }
        )

        coordinator.refreshNutrition()
        await waitUntilNutrition { coordinator.dailyNutrition.values.caloriesBest != 0 }

        XCTAssertTrue(coordinator.meals.isEmpty)
        XCTAssertEqual(coordinator.dailyNutrition.values.caloriesBest, 125)
        XCTAssertEqual(coordinator.dailyNutrition.values.proteinGrams, 5)
        XCTAssertEqual(coordinator.dailyNutrition.provenance, .healthKitPlusPending)
    }

    @MainActor
    func testOutOfOrderDietaryReadsCannotOverwriteNewerSnapshot() async throws {
        let container = try AppModelContainer.makeInMemory()
        let nutritionHealth = ControlledDietaryReadProvider(
            existing: [.foreign(type: .energy, value: 100)],
            suspendedDietaryCalls: [1, 2]
        )
        let coordinator = AppCoordinator(
            health: FixtureHealthRepository(),
            store: SwiftDataAppStore(container: container),
            cache: MemoryDashboardCache(),
            mealStore: SwiftDataMealStore(container: container),
            nutritionHealth: nutritionHealth,
            launchArguments: [],
            selectedDate: { "2026-07-10" }
        )

        coordinator.refreshNutrition()
        await waitUntilNutrition { nutritionHealth.isDietaryCallSuspended(1) }
        nutritionHealth.replaceExisting(with: [.foreign(type: .energy, value: 200)])
        coordinator.refreshNutrition()
        await waitUntilNutrition { nutritionHealth.isDietaryCallSuspended(2) }

        nutritionHealth.resumeDietaryCall(2)
        await waitUntilNutrition { coordinator.dailyNutrition.values.caloriesBest == 200 }
        nutritionHealth.resumeDietaryCall(1)
        for _ in 0..<20 { await Task.yield() }

        XCTAssertEqual(coordinator.dailyNutrition.values.caloriesBest, 200)
    }

    @MainActor
    func testDietarySnapshotDoesNotCrossSelectedLocalDayWhenReplacementReadFails() async throws {
        let container = try AppModelContainer.makeInMemory()
        let mealStore = SwiftDataMealStore(container: container)
        var selectedDate = "2026-07-10"
        let timeZone = TimeZone(secondsFromGMT: 0)!
        var nextDayMeal = Meal.fixture(
            id: UUID(uuidString: "00000000-0000-4000-8000-00000000010a")!,
            status: .confirmed,
            best: 300,
            lower: 250,
            upper: 350
        )
        nextDayMeal.mealDate = "2026-07-11"
        nextDayMeal.items[0].nutrition = nextDayMeal.nutrition
        try mealStore.save(nextDayMeal)
        let nutritionHealth = ControlledDietaryReadProvider(
            existing: [.foreign(type: .energy, value: 100)],
            failedDietaryCalls: [2]
        )
        let coordinator = AppCoordinator(
            health: FixtureHealthRepository(),
            store: SwiftDataAppStore(container: container),
            cache: MemoryDashboardCache(),
            mealStore: mealStore,
            nutritionHealth: nutritionHealth,
            launchArguments: [],
            selectedDate: { selectedDate },
            nutritionTimeZone: { timeZone }
        )

        coordinator.refreshNutrition()
        await waitUntilNutrition { nutritionHealth.dietaryCalls == 1 }
        await waitUntilNutrition { coordinator.dailyNutrition.values.caloriesBest == 100 }
        XCTAssertEqual(coordinator.dailyNutrition.values.caloriesLower, 100)
        XCTAssertEqual(coordinator.dailyNutrition.values.caloriesUpper, 100)
        XCTAssertEqual(coordinator.dailyNutrition.provenance, .healthKit)

        selectedDate = nextDayMeal.mealDate
        coordinator.reloadLocalNutrition()
        XCTAssertEqual(coordinator.dailyNutrition.values.caloriesLower, 250)
        XCTAssertEqual(coordinator.dailyNutrition.values.caloriesBest, 300)
        XCTAssertEqual(coordinator.dailyNutrition.values.caloriesUpper, 350)
        XCTAssertEqual(coordinator.dailyNutrition.provenance, .appMeals)

        coordinator.refreshNutrition()
        await waitUntilNutrition {
            nutritionHealth.dietaryCalls == 2 && coordinator.nutritionErrorMessage != nil
        }
        XCTAssertEqual(coordinator.dailyNutrition.values.caloriesLower, 250)
        XCTAssertEqual(coordinator.dailyNutrition.values.caloriesBest, 300)
        XCTAssertEqual(coordinator.dailyNutrition.values.caloriesUpper, 350)
        XCTAssertEqual(coordinator.dailyNutrition.provenance, .appMeals)
        XCTAssertEqual(coordinator.nutritionErrorMessage, "Synthetic dietary query failure")
    }

    @MainActor
    func testDietarySnapshotRequiresMatchingLocalTimeZoneContext() async throws {
        let container = try AppModelContainer.makeInMemory()
        let mealStore = SwiftDataMealStore(container: container)
        var timeZone = TimeZone(secondsFromGMT: 0)!
        var meal = Meal.fixture(
            id: UUID(uuidString: "00000000-0000-4000-8000-00000000010b")!,
            status: .confirmed,
            best: 300,
            lower: 250,
            upper: 350
        )
        meal.mealDate = "2026-07-10"
        meal.items[0].nutrition = meal.nutrition
        try mealStore.save(meal)
        let nutritionHealth = ControlledDietaryReadProvider(
            existing: [.foreign(type: .energy, value: 100)]
        )
        let coordinator = AppCoordinator(
            health: FixtureHealthRepository(),
            store: SwiftDataAppStore(container: container),
            cache: MemoryDashboardCache(),
            mealStore: mealStore,
            nutritionHealth: nutritionHealth,
            launchArguments: [],
            selectedDate: { meal.mealDate },
            nutritionTimeZone: { timeZone }
        )

        coordinator.refreshNutrition()
        await waitUntilNutrition { coordinator.dailyNutrition.values.caloriesBest == 400 }
        XCTAssertEqual(coordinator.dailyNutrition.values.caloriesLower, 350)
        XCTAssertEqual(coordinator.dailyNutrition.values.caloriesUpper, 450)
        XCTAssertEqual(coordinator.dailyNutrition.provenance, .healthKitPlusPending)

        timeZone = TimeZone(secondsFromGMT: 8 * 60 * 60)!
        coordinator.reloadLocalNutrition()
        XCTAssertEqual(coordinator.dailyNutrition.values.caloriesLower, 250)
        XCTAssertEqual(coordinator.dailyNutrition.values.caloriesBest, 300)
        XCTAssertEqual(coordinator.dailyNutrition.values.caloriesUpper, 350)
        XCTAssertEqual(coordinator.dailyNutrition.provenance, .appMeals)

        nutritionHealth.replaceExisting(with: [.foreign(type: .energy, value: 200)])
        coordinator.refreshNutrition()
        await waitUntilNutrition { coordinator.dailyNutrition.values.caloriesBest == 500 }
        XCTAssertEqual(coordinator.dailyNutrition.values.caloriesLower, 450)
        XCTAssertEqual(coordinator.dailyNutrition.values.caloriesUpper, 550)
        XCTAssertEqual(coordinator.dailyNutrition.provenance, .healthKitPlusPending)
        XCTAssertEqual(
            nutritionHealth.dietaryQueryIntervals,
            [
                DateInterval(
                    start: Date(timeIntervalSince1970: 1_783_641_600),
                    duration: 24 * 60 * 60
                ),
                DateInterval(
                    start: Date(timeIntervalSince1970: 1_783_612_800),
                    duration: 24 * 60 * 60
                )
            ]
        )
    }

    @MainActor
    func testCoordinatorPassesCapturedLocalDayIntervalAcrossTimeZones() async throws {
        let container = try AppModelContainer.makeInMemory()
        var timeZone = TimeZone(identifier: "America/New_York")!
        let nutritionHealth = IntervalRecordingNutritionHealthProvider(
            existing: [.foreign(type: .energy, value: 100)]
        )
        let coordinator = AppCoordinator(
            health: FixtureHealthRepository(),
            store: SwiftDataAppStore(container: container),
            cache: MemoryDashboardCache(),
            mealStore: SwiftDataMealStore(container: container),
            nutritionHealth: nutritionHealth,
            launchArguments: [],
            selectedDate: { "2026-03-08" },
            nutritionTimeZone: { timeZone }
        )

        coordinator.refreshNutrition()
        await waitUntilNutrition { coordinator.dailyNutrition.values.caloriesBest == 100 }

        timeZone = TimeZone(identifier: "Asia/Tokyo")!
        coordinator.reloadLocalNutrition()
        XCTAssertEqual(coordinator.dailyNutrition.values.caloriesBest, 0)
        await nutritionHealth.replaceExisting(with: [.foreign(type: .energy, value: 200)])
        coordinator.refreshNutrition()
        await waitUntilNutrition { coordinator.dailyNutrition.values.caloriesBest == 200 }

        let intervals = await nutritionHealth.capturedIntervals()
        let newYorkInterval = DateInterval(
            start: Date(timeIntervalSince1970: 1_772_946_000),
            end: Date(timeIntervalSince1970: 1_773_028_800)
        )
        let tokyoInterval = DateInterval(
            start: Date(timeIntervalSince1970: 1_772_895_600),
            end: Date(timeIntervalSince1970: 1_772_982_000)
        )
        XCTAssertEqual(intervals, [newYorkInterval, tokyoInterval])
        XCTAssertEqual(newYorkInterval.duration, 23 * 60 * 60)
        XCTAssertEqual(tokyoInterval.duration, 24 * 60 * 60)
    }

    @MainActor
    func testCoordinatorPassesSantiagoDayIntervalWhenLocalMidnightDoesNotExist() async throws {
        let container = try AppModelContainer.makeInMemory()
        let timeZone = try XCTUnwrap(TimeZone(identifier: "America/Santiago"))
        let nutritionHealth = IntervalRecordingNutritionHealthProvider(
            existing: [.foreign(type: .energy, value: 100)]
        )
        let coordinator = AppCoordinator(
            health: FixtureHealthRepository(),
            store: SwiftDataAppStore(container: container),
            cache: MemoryDashboardCache(),
            mealStore: SwiftDataMealStore(container: container),
            nutritionHealth: nutritionHealth,
            launchArguments: [],
            selectedDate: { "2026-09-06" },
            nutritionTimeZone: { timeZone }
        )

        coordinator.refreshNutrition()
        await waitUntilNutrition {
            coordinator.dailyNutrition.values.caloriesBest == 100
                || coordinator.nutritionErrorMessage != nil
        }

        XCTAssertNil(coordinator.nutritionErrorMessage)
        XCTAssertEqual(coordinator.dailyNutrition.values.caloriesBest, 100)
        let intervals = await nutritionHealth.capturedIntervals()
        let interval = try XCTUnwrap(intervals.first)
        XCTAssertEqual(interval.duration, 82_800)

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let components: Set<Calendar.Component> = [.year, .month, .day, .hour, .minute]
        XCTAssertEqual(
            calendar.dateComponents(components, from: interval.start),
            DateComponents(year: 2026, month: 9, day: 6, hour: 1, minute: 0)
        )
        XCTAssertEqual(
            calendar.dateComponents(components, from: interval.end),
            DateComponents(year: 2026, month: 9, day: 7, hour: 0, minute: 0)
        )
    }

    @MainActor
    func testCoordinatorRejectsImpossibleAndNoncanonicalNutritionDates() async throws {
        let container = try AppModelContainer.makeInMemory()
        var selectedDate = "2026-09-31"
        let nutritionHealth = IntervalRecordingNutritionHealthProvider(existing: [])
        let coordinator = AppCoordinator(
            health: FixtureHealthRepository(),
            store: SwiftDataAppStore(container: container),
            cache: MemoryDashboardCache(),
            mealStore: SwiftDataMealStore(container: container),
            nutritionHealth: nutritionHealth,
            launchArguments: [],
            selectedDate: { selectedDate },
            nutritionTimeZone: { TimeZone(identifier: "America/Santiago")! }
        )

        coordinator.refreshNutrition()
        XCTAssertEqual(
            coordinator.nutritionErrorMessage,
            "Nutrition data cannot be loaded for invalid date 2026-09-31."
        )

        selectedDate = "2026-9-06"
        coordinator.refreshNutrition()
        XCTAssertEqual(
            coordinator.nutritionErrorMessage,
            "Nutrition data cannot be loaded for invalid date 2026-9-06."
        )
        let intervals = await nutritionHealth.capturedIntervals()
        XCTAssertTrue(intervals.isEmpty)
    }

    @MainActor
    func testDashboardRefreshCompletesWhileDietaryReadIsSuspended() async throws {
        let container = try AppModelContainer.makeInMemory()
        let nutritionHealth = ControlledDietaryReadProvider(
            existing: [.foreign(type: .energy, value: 100)],
            suspendedDietaryCalls: [1]
        )
        let coordinator = AppCoordinator(
            health: FixtureHealthRepository(),
            store: SwiftDataAppStore(container: container),
            cache: MemoryDashboardCache(),
            mealStore: SwiftDataMealStore(container: container),
            nutritionHealth: nutritionHealth,
            launchArguments: [],
            selectedDate: { FixtureHealthRepository.selectedDate }
        )
        let completed = expectation(description: "Dashboard refresh completed")
        let refresh = Task {
            await coordinator.refresh()
            completed.fulfill()
        }
        await waitUntilNutrition { nutritionHealth.isDietaryCallSuspended(1) }

        await fulfillment(of: [completed], timeout: 0.5)
        XCTAssertNotNil(coordinator.snapshot)

        nutritionHealth.resumeDietaryCall(1)
        await refresh.value
    }

    @MainActor
    func testCancelRefreshCompletesAndRejectsSuspendedDietaryResult() async throws {
        let container = try AppModelContainer.makeInMemory()
        let nutritionHealth = ControlledDietaryReadProvider(
            existing: [.foreign(type: .energy, value: 500)],
            suspendedDietaryCalls: [1]
        )
        let coordinator = AppCoordinator(
            health: FixtureHealthRepository(),
            store: SwiftDataAppStore(container: container),
            cache: MemoryDashboardCache(),
            mealStore: SwiftDataMealStore(container: container),
            nutritionHealth: nutritionHealth,
            launchArguments: [],
            selectedDate: { FixtureHealthRepository.selectedDate }
        )
        let completed = expectation(description: "Cancelled dashboard refresh completed")
        let refresh = Task {
            await coordinator.refresh()
            completed.fulfill()
        }
        await waitUntilNutrition { nutritionHealth.isDietaryCallSuspended(1) }

        coordinator.cancelRefresh()
        await fulfillment(of: [completed], timeout: 0.5)
        nutritionHealth.resumeDietaryCall(1)
        await refresh.value
        for _ in 0..<20 { await Task.yield() }

        XCTAssertEqual(coordinator.dailyNutrition.values.caloriesBest, 0)
    }

    @MainActor
    func testRepeatedRefreshKeepsOneCoordinatorReconciliationTaskPerPendingMeal() async throws {
        let container = try AppModelContainer.makeInMemory()
        let mealStore = SwiftDataMealStore(container: container)
        let meal = Meal.fixture(
            id: UUID(uuidString: "00000000-0000-4000-8000-000000000107")!,
            status: .confirmed,
            revision: 1
        )
        try mealStore.save(meal)
        let nutritionHealth = SuspendingNutritionHealthProvider(suspendingFirstQueryFor: meal.id)
        let coordinator = AppCoordinator(
            health: FixtureHealthRepository(),
            store: SwiftDataAppStore(container: container),
            cache: MemoryDashboardCache(),
            mealStore: mealStore,
            nutritionHealth: nutritionHealth,
            reconciler: MealHealthKitReconciler(health: nutritionHealth, store: mealStore),
            launchArguments: [],
            selectedDate: { meal.mealDate }
        )

        async let first: Void = coordinator.refresh()
        async let second: Void = coordinator.refresh()
        await waitUntilNutrition { nutritionHealth.queryCalls == 1 }

        XCTAssertEqual(nutritionHealth.queryCalls, 1)
        nutritionHealth.releaseFirstQuery()
        _ = await (first, second)
        await waitUntilNutrition { (try? mealStore.meal(id: meal.id)?.lastReconciledRevision) == 1 }
    }

    func testProfileUsesOnlyItsUserEnteredCalorieGoalForLocalNutrition() {
        var profile = AppProfile.default
        profile.dailyCalorieGoal = 2_250

        XCTAssertEqual(profile.dailyNutrition(meals: [Meal.fixture()]).goal, 2_250)
    }

    func testCalorieGoalInputAcceptsBlankAndInclusiveWholeNumberBounds() {
        XCTAssertEqual(CalorieGoalInput.parse(""), .success(nil))
        XCTAssertEqual(CalorieGoalInput.parse(" \n\t "), .success(nil))
        XCTAssertEqual(CalorieGoalInput.parse(" 2250 \n"), .success(2_250))
        XCTAssertEqual(CalorieGoalInput.parse("500"), .success(500))
        XCTAssertEqual(CalorieGoalInput.parse("10000"), .success(10_000))
    }

    func testCalorieGoalInputRejectsOutOfRangeAndNonWholeValues() {
        for value in [
            "499",
            "10001",
            "2250.5",
            "+2250",
            "-2250",
            "٢٢٥٠",
            "999999999999999999999999999999999999999999",
            "two thousand"
        ] {
            XCTAssertEqual(
                CalorieGoalInput.parse(value),
                .failure(.invalid),
                "Expected \(value) to be invalid"
            )
        }
    }

    @MainActor
    func testCalorieGoalSettingsClearsPriorSuccessWhenClearPersistenceFails() {
        let store = CalorieGoalSettingsTestStore()
        var settings = CalorieGoalSettings()
        let savedAt = Date(timeIntervalSince1970: 900)

        XCTAssertTrue(settings.persist(goal: 2_250, store: store, now: { savedAt }))
        XCTAssertEqual(settings.status, "Fuel target saved")
        XCTAssertNil(settings.errorMessage)
        XCTAssertEqual(store.profile.dailyCalorieGoal, 2_250)

        store.saveError = CalorieGoalSettingsTestError.save
        XCTAssertFalse(settings.persist(goal: nil, store: store, now: { savedAt.addingTimeInterval(1) }))

        XCTAssertNil(settings.status)
        XCTAssertEqual(settings.errorMessage, "Synthetic calorie goal save failure")
        XCTAssertEqual(store.profile.dailyCalorieGoal, 2_250)

        settings.dismissError()
        XCTAssertNil(settings.errorMessage)
    }

    @MainActor
    func testCalorieGoalSetAndClearSurviveReopenWithoutChangingOtherProfileValues() throws {
        let locations = try temporaryStoreLocations()
        defer { try? FileManager.default.removeItem(at: locations.directory) }
        var expected = AppProfile.default
        expected.sleepTargetMinutes = 495
        expected.birthYear = 1995
        expected.updatedAt = Date(timeIntervalSince1970: 600)

        do {
            var profile = expected
            profile.dailyCalorieGoal = 2_250
            try SwiftDataAppStore(container: makeV2Container(url: locations.store)).saveProfile(profile)
        }

        do {
            let reopened = try SwiftDataAppStore(container: makeV2Container(url: locations.store)).loadProfile()
            XCTAssertEqual(reopened.dailyCalorieGoal, 2_250)
            XCTAssertEqual(reopened.sleepTargetMinutes, expected.sleepTargetMinutes)
            XCTAssertEqual(reopened.birthYear, expected.birthYear)

            var cleared = reopened
            cleared.dailyCalorieGoal = nil
            try SwiftDataAppStore(container: makeV2Container(url: locations.store)).saveProfile(cleared)
        }

        let cleared = try SwiftDataAppStore(container: makeV2Container(url: locations.store)).loadProfile()
        XCTAssertNil(cleared.dailyCalorieGoal)
        XCTAssertEqual(cleared.sleepTargetMinutes, expected.sleepTargetMinutes)
        XCTAssertEqual(cleared.birthYear, expected.birthYear)
        XCTAssertEqual(cleared.scheduleType, expected.scheduleType)
        XCTAssertEqual(cleared.heartContext, expected.heartContext)
    }

    @MainActor
    func testDefaultProfileKeepsCalorieGoalNilWithoutInference() throws {
        let profile = try SwiftDataAppStore.inMemory().loadProfile()

        XCTAssertNil(profile.dailyCalorieGoal)
        XCTAssertNil(profile.dailyNutrition(meals: [Meal.fixture()]).goal)
    }

    func testFuelGoalPresentationOmitsNilGoalAndCapsOverGoalProgress() throws {
        let noGoal = DailyNutrition(values: .zero, provenance: .appMeals, goal: nil)
        XCTAssertNil(FuelGoalPresentation(nutrition: noGoal))

        let withGoal = DailyNutrition(
            values: NutritionValues(
                caloriesBest: 2_400,
                caloriesLower: 2_200,
                caloriesUpper: 2_500,
                proteinGrams: 0,
                carbohydrateGrams: 0,
                fatGrams: 0,
                fibreGrams: 0
            ),
            provenance: .appMeals,
            goal: 2_250
        )
        let presentation = try XCTUnwrap(FuelGoalPresentation(nutrition: withGoal))

        XCTAssertEqual(presentation.progress, 1)
        XCTAssertEqual(presentation.overage, 150)
        XCTAssertEqual(presentation.text, "2,400 of 2,250 kcal - 150 kcal over")
        XCTAssertEqual(
            presentation.accessibilityValue,
            "2,400 of 2,250 kilocalories, 150 kilocalories over goal"
        )
    }

    func testFuelGoalPresentationDoesNotOverflowForExtremeNegativeCurrentCalories() throws {
        let nutrition = DailyNutrition(
            values: NutritionValues(
                caloriesBest: .min,
                caloriesLower: .min,
                caloriesUpper: .min,
                proteinGrams: 0,
                carbohydrateGrams: 0,
                fatGrams: 0,
                fibreGrams: 0
            ),
            provenance: .healthKit,
            goal: 500
        )
        let presentation = try XCTUnwrap(FuelGoalPresentation(nutrition: nutrition))

        XCTAssertEqual(presentation.overage, 0)
        XCTAssertEqual(presentation.progress, 0)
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

    func testMealValidationRejectsNegativeAggregateCalories() {
        var meal = Meal.fixture()
        meal.nutrition.caloriesLower = -1

        XCTAssertThrowsError(try meal.validate()) { error in
            XCTAssertEqual(error as? MealValidationError, .invalidCalories)
        }
    }

    func testMealValidationRejectsMalformedItemCalorieRanges() {
        var negative = Meal.fixture()
        negative.items[0].nutrition.caloriesLower = -1

        var reversedLower = Meal.fixture()
        reversedLower.items[0].nutrition.caloriesLower = 700
        reversedLower.items[0].nutrition.caloriesBest = 600

        var reversedUpper = Meal.fixture()
        reversedUpper.items[0].nutrition.caloriesBest = 600
        reversedUpper.items[0].nutrition.caloriesUpper = 500

        for meal in [negative, reversedLower, reversedUpper] {
            XCTAssertThrowsError(try meal.validate()) { error in
                XCTAssertEqual(error as? MealValidationError, .invalidCalories)
            }
        }
    }

    func testMealValidationAllowsConfirmedBestTenThousandAndManualUpperTwelveThousand() {
        var meal = Meal.fixture()
        meal.nutrition.caloriesBest = 10_000
        meal.nutrition.caloriesLower = 9_000
        meal.nutrition.caloriesUpper = 12_000
        meal.items[0].nutrition = meal.nutrition

        XCTAssertNoThrow(try meal.validate())
    }

    func testVirtualCalorieRangeFocusWithoutTypingKeepsFollowingBest() {
        var field = CalorieRangeFieldState()

        field.beginEditing(virtualValue: "650")

        XCTAssertNil(field.overrideValue)
        field.update("650", virtualValue: "650")
        field.endEditing()
        XCTAssertNil(field.overrideValue)
        XCTAssertEqual(field.overrideValue ?? "700", "700")
    }

    func testVirtualCalorieRangeFirstEditHandlesEitherCallbackOrder() {
        XCTAssertNil(
            CalorieRangeInput.firstEditOverrideValue("650", virtualValue: "650")
        )
        XCTAssertEqual(
            CalorieRangeInput.firstEditValue("550650", replacingVirtualValue: "650"),
            "550"
        )
        XCTAssertEqual(
            CalorieRangeInput.firstEditValue("650780", replacingVirtualValue: "650"),
            "780"
        )
        XCTAssertEqual(
            CalorieRangeInput.firstEditValue("6550", replacingVirtualValue: "650"),
            "5"
        )
        XCTAssertEqual(
            CalorieRangeInput.firstEditValue("550", replacingVirtualValue: "650"),
            "550"
        )

        var focusFirst = CalorieRangeFieldState()
        focusFirst.beginEditing(virtualValue: "650")
        focusFirst.update("550650", virtualValue: "650")
        XCTAssertEqual(focusFirst.overrideValue, "550")

        var writeFirst = CalorieRangeFieldState()
        writeFirst.update("650780", virtualValue: "650")
        writeFirst.beginEditing(virtualValue: "650")
        XCTAssertEqual(writeFirst.overrideValue, "780")
    }

    func testVirtualCalorieRangeStripsVirtualTextAcrossRapidSequentialWrites() {
        var focusFirst = CalorieRangeFieldState()
        focusFirst.beginEditing(virtualValue: "650")
        for value in ["5650", "55650", "550650"] {
            focusFirst.update(value, virtualValue: "650")
        }
        XCTAssertEqual(focusFirst.overrideValue, "550")

        var writeFirst = CalorieRangeFieldState()
        for value in ["5650", "55650", "550650"] {
            writeFirst.update(value, virtualValue: "650")
        }
        XCTAssertEqual(writeFirst.overrideValue, "550")
    }

    func testVirtualCalorieRangeDeletionIsExplicitAndExplicitValueSurvivesBestChange() {
        var deleted = CalorieRangeFieldState()
        deleted.beginEditing(virtualValue: "650")
        deleted.update("", virtualValue: "650")
        XCTAssertEqual(deleted.overrideValue, "")

        var explicit = CalorieRangeFieldState()
        explicit.beginEditing(virtualValue: "650")
        explicit.update("550650", virtualValue: "650")
        explicit.beginEditing(virtualValue: "700")
        XCTAssertEqual(explicit.overrideValue ?? "700", "550")
    }

    @MainActor
    func testMealEditIncrementsRevisionAndDeletionKeepsTombstone() throws {
        let store = try SwiftDataMealStore.inMemory()
        var meal = Meal.fixture(status: .confirmed, best: 600, lower: 500, upper: 750)
        let originalMealID = meal.id
        let originalItemIDs = meal.items.map(\.id)
        try store.save(meal)

        meal.name = "Edited lunch"
        meal.nutrition.caloriesLower = 450
        meal.nutrition.caloriesUpper = 900
        meal.items[0].nutrition = meal.nutrition
        meal.revision = 2
        try store.save(meal)
        let edited = try XCTUnwrap(store.meal(id: meal.id))
        XCTAssertEqual(edited.id, originalMealID)
        XCTAssertEqual(edited.items.map(\.id), originalItemIDs)
        XCTAssertEqual(edited.revision, 2)
        XCTAssertEqual(edited.nutrition.caloriesLower, 450)
        XCTAssertEqual(edited.nutrition.caloriesUpper, 900)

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
    func testRetryDoesNotDuplicateCurrentRevision() async throws {
        var meal = Meal.fixture(status: .healthKitFailed, revision: 3)
        meal.lastHealthKitError = "Prior write failed"
        let current = DietarySampleReference.completeSet(for: meal, revision: 3)
        let health = RecordingNutritionHealthProvider(existing: current)
        let store = try SwiftDataMealStore.inMemory(seed: [meal])
        let reconciler = MealHealthKitReconciler(health: health, store: store)

        try await reconciler.reconcile(mealID: meal.id)

        let stored = try XCTUnwrap(store.meal(id: meal.id))
        XCTAssertEqual(health.saveCalls, 0)
        XCTAssertEqual(health.deleteCalls, 0)
        XCTAssertEqual(stored.status, .confirmed)
        XCTAssertEqual(stored.revision, 3)
        XCTAssertEqual(stored.lastReconciledRevision, 3)
        XCTAssertEqual(Set(stored.healthKitSampleIDs), Set(current.map(\.sampleID)))
        XCTAssertNil(stored.lastHealthKitError)
    }

    @MainActor
    func testCompleteCurrentRevisionDoesNotDeleteOlderOrNewerRevisions() async throws {
        let meal = Meal.fixture(status: .confirmed, revision: 2)
        let current = DietarySampleReference.completeSet(for: meal, revision: 2)
        let existing = DietarySampleReference.completeSet(for: meal, revision: 1)
            + current
            + DietarySampleReference.completeSet(for: meal, revision: 3)
        let health = RecordingNutritionHealthProvider(existing: existing)
        let store = try SwiftDataMealStore.inMemory(seed: [meal])

        try await MealHealthKitReconciler(health: health, store: store)
            .reconcile(mealID: meal.id)

        XCTAssertEqual(health.saveCalls, 0)
        XCTAssertEqual(health.deleteCalls, 0)
        XCTAssertEqual(health.existing.count, existing.count)
        XCTAssertEqual(
            Set(try XCTUnwrap(store.meal(id: meal.id)).healthKitSampleIDs),
            Set(current.map(\.sampleID))
        )
    }

    @MainActor
    func testEditDeletesOnlyOlderAppOwnedRevisionThenWritesCurrent() async throws {
        var original = Meal.fixture(status: .confirmed, revision: 1)
        let older = DietarySampleReference.completeSet(for: original, revision: 1)
        original.lastReconciledRevision = 1
        original.healthKitSampleIDs = older.map(\.sampleID)
        let store = try SwiftDataMealStore.inMemory(seed: [original])
        var edited = original
        edited.name = "Edited fixture meal"
        edited.revision = 2
        try store.save(edited)
        let newer = DietarySampleReference.completeSet(for: edited, revision: 3)
        let health = RecordingNutritionHealthProvider(existing: older + newer)

        try await MealHealthKitReconciler(health: health, store: store)
            .reconcile(mealID: edited.id)

        let stored = try XCTUnwrap(store.meal(id: edited.id))
        XCTAssertEqual(health.deletedRevisions, [1])
        XCTAssertEqual(health.savedRevisions, [2])
        XCTAssertTrue(health.existing.contains { $0.revision == 3 })
        XCTAssertEqual(stored.revision, 2)
        XCTAssertEqual(stored.lastReconciledRevision, 2)
    }

    @MainActor
    func testPartialCurrentRevisionIsDeletedThenRewrittenAsCompleteSet() async throws {
        let meal = Meal.fixture(status: .confirmed, revision: 4)
        let complete = DietarySampleReference.completeSet(for: meal, revision: 4)
        let partial = complete.filter { $0.nutrient != .fibre }
        let health = RecordingNutritionHealthProvider(existing: partial)
        let store = try SwiftDataMealStore.inMemory(seed: [meal])

        try await MealHealthKitReconciler(health: health, store: store)
            .reconcile(mealID: meal.id)

        let current = health.existing.filter { $0.revision == meal.revision }
        XCTAssertEqual(health.deletedRevisions, [4])
        XCTAssertEqual(health.savedRevisions, [4])
        XCTAssertEqual(current.count, complete.count)
        XCTAssertEqual(Set(current.map(\.nutrient)), DietarySampleReference.expectedNutrients(for: meal))
    }

    @MainActor
    func testDuplicateCurrentRevisionIsRewrittenAsOneCompleteSet() async throws {
        let meal = Meal.fixture(status: .confirmed, revision: 5)
        let complete = DietarySampleReference.completeSet(for: meal, revision: 5)
        let duplicateEnergy = DietarySampleReference.fixture(
            value: Double(meal.nutrition.caloriesBest),
            mealID: meal.id,
            revision: 5
        )
        let health = RecordingNutritionHealthProvider(existing: complete + [duplicateEnergy])
        let store = try SwiftDataMealStore.inMemory(seed: [meal])

        try await MealHealthKitReconciler(health: health, store: store)
            .reconcile(mealID: meal.id)

        let current = health.existing.filter { $0.revision == meal.revision }
        XCTAssertEqual(health.deleteCalls, 1)
        XCTAssertEqual(health.saveCalls, 1)
        XCTAssertEqual(current.count, complete.count)
        XCTAssertEqual(Set(current.map(\.nutrient)), DietarySampleReference.expectedNutrients(for: meal))
    }

    @MainActor
    func testWriteFailureLeavesVisibleRetryableMealWithoutAdvancingRevision() async throws {
        var meal = Meal.fixture(status: .confirmed, revision: 2)
        meal.lastReconciledRevision = 1
        let older = DietarySampleReference.completeSet(for: meal, revision: 1)
        let health = RecordingNutritionHealthProvider(
            existing: older,
            saveFailuresBeforePersisting: 1
        )
        let store = try SwiftDataMealStore.inMemory(seed: [meal])

        do {
            try await MealHealthKitReconciler(health: health, store: store)
                .reconcile(mealID: meal.id)
            XCTFail("Expected the synthetic HealthKit write failure")
        } catch {
            XCTAssertEqual(error.localizedDescription, "Synthetic dietary write failure")
        }

        let stored = try XCTUnwrap(store.meal(id: meal.id))
        XCTAssertEqual(stored.status, .healthKitFailed)
        XCTAssertEqual(stored.revision, 2)
        XCTAssertEqual(stored.lastReconciledRevision, 1)
        XCTAssertEqual(stored.lastHealthKitError, "Synthetic dietary write failure")
        XCTAssertEqual(try store.meals(on: meal.mealDate).map(\.id), [meal.id])
        XCTAssertEqual(health.deletedRevisions, [1])
        XCTAssertEqual(health.saveCalls, 1)
    }

    @MainActor
    func testRetryAfterWriteFailureCreatesOnlyOneCurrentSet() async throws {
        let meal = Meal.fixture(status: .confirmed, revision: 2)
        let health = RecordingNutritionHealthProvider(
            existing: [],
            saveFailuresBeforePersisting: 1
        )
        let store = try SwiftDataMealStore.inMemory(seed: [meal])
        let reconciler = MealHealthKitReconciler(health: health, store: store)

        do {
            try await reconciler.reconcile(mealID: meal.id)
            XCTFail("Expected the first write to fail")
        } catch {
            XCTAssertEqual(error.localizedDescription, "Synthetic dietary write failure")
        }
        try await reconciler.reconcile(mealID: meal.id)
        try await reconciler.reconcile(mealID: meal.id)

        let current = health.existing.filter { $0.revision == meal.revision }
        let stored = try XCTUnwrap(store.meal(id: meal.id))
        XCTAssertEqual(health.saveCalls, 2)
        XCTAssertEqual(health.savedRevisions, [2])
        XCTAssertEqual(current.count, DietarySampleReference.expectedNutrients(for: meal).count)
        XCTAssertEqual(stored.status, .confirmed)
        XCTAssertEqual(stored.revision, 2)
        XCTAssertEqual(stored.lastReconciledRevision, 2)
        XCTAssertNil(stored.lastHealthKitError)
    }

    @MainActor
    func testRetryAfterAmbiguousWriteSuccessDoesNotDuplicateCurrentRevision() async throws {
        let meal = Meal.fixture(status: .confirmed, revision: 6)
        let health = RecordingNutritionHealthProvider(
            existing: [],
            saveFailuresAfterPersisting: 1
        )
        let store = try SwiftDataMealStore.inMemory(seed: [meal])
        let reconciler = MealHealthKitReconciler(health: health, store: store)

        do {
            try await reconciler.reconcile(mealID: meal.id)
            XCTFail("Expected the synthetic ambiguous write result")
        } catch {
            XCTAssertEqual(error.localizedDescription, "Synthetic ambiguous dietary write result")
        }
        try await reconciler.reconcile(mealID: meal.id)

        let current = health.existing.filter { $0.revision == meal.revision }
        XCTAssertEqual(health.saveCalls, 1)
        XCTAssertEqual(health.deleteCalls, 0)
        XCTAssertEqual(current.count, DietarySampleReference.expectedNutrients(for: meal).count)
        XCTAssertEqual(try store.meal(id: meal.id)?.lastReconciledRevision, 6)
    }

    @MainActor
    func testTombstoneDeletesOnlyExactOlderMealSamplesAndMarksDeletionCurrent() async throws {
        var meal = Meal.fixture(status: .confirmed, revision: 2)
        let owned = DietarySampleReference.completeSet(for: meal, revision: 2)
        meal.lastReconciledRevision = 2
        meal.healthKitSampleIDs = owned.map(\.sampleID)
        let store = try SwiftDataMealStore.inMemory(seed: [meal])
        try store.markDeleted(id: meal.id, at: Date(timeIntervalSince1970: 300))
        let tombstone = try XCTUnwrap(store.meal(id: meal.id))
        let newer = DietarySampleReference.completeSet(for: tombstone, revision: 4)
        let otherMeal = Meal.fixture(
            id: UUID(uuidString: "00000000-0000-4000-8000-000000000099")!,
            itemID: UUID(uuidString: "00000000-0000-4000-8000-000000000199")!,
            revision: 2
        )
        let unrelated = DietarySampleReference.completeSet(for: otherMeal, revision: 2)
        let health = RecordingNutritionHealthProvider(existing: owned + newer + unrelated)

        try await MealHealthKitReconciler(health: health, store: store)
            .delete(meal: tombstone)

        let stored = try XCTUnwrap(store.meal(id: meal.id))
        XCTAssertEqual(health.queriedMealIDs, [meal.id])
        XCTAssertEqual(Set(health.deletedSampleIDs), Set(owned.map(\.sampleID)))
        XCTAssertTrue(health.existing.contains { $0.mealID == meal.id && $0.revision == 4 })
        XCTAssertTrue(health.existing.contains { $0.mealID == otherMeal.id })
        XCTAssertEqual(health.saveCalls, 0)
        XCTAssertEqual(stored.status, .deleted)
        XCTAssertEqual(stored.revision, 3)
        XCTAssertEqual(stored.lastReconciledRevision, 3)
        XCTAssertTrue(stored.healthKitSampleIDs.isEmpty)
        XCTAssertNil(stored.lastHealthKitError)
        XCTAssertNotNil(try store.meal(id: meal.id))
    }

    @MainActor
    func testDeleteFailureRemainsPendingUntilRetryThenBecomesIdempotent() async throws {
        var meal = Meal.fixture(status: .confirmed, revision: 2)
        let owned = DietarySampleReference.completeSet(for: meal, revision: 2)
        meal.lastReconciledRevision = 2
        meal.healthKitSampleIDs = owned.map(\.sampleID)
        let store = try SwiftDataMealStore.inMemory(seed: [meal])
        try store.markDeleted(id: meal.id, at: Date(timeIntervalSince1970: 300))
        let health = RecordingNutritionHealthProvider(existing: owned, deleteFailures: 1)
        let reconciler = MealHealthKitReconciler(health: health, store: store)

        do {
            try await reconciler.reconcile(mealID: meal.id)
            XCTFail("Expected the first deletion to fail")
        } catch {
            XCTAssertEqual(error.localizedDescription, "Synthetic dietary delete failure")
        }
        var stored = try XCTUnwrap(store.meal(id: meal.id))
        XCTAssertEqual(stored.status, .deleted)
        XCTAssertEqual(stored.revision, 3)
        XCTAssertEqual(stored.lastReconciledRevision, 2)
        XCTAssertEqual(stored.lastHealthKitError, "Synthetic dietary delete failure")

        try await reconciler.reconcile(mealID: meal.id)
        try await reconciler.reconcile(mealID: meal.id)

        stored = try XCTUnwrap(store.meal(id: meal.id))
        XCTAssertEqual(health.deleteCalls, 2)
        XCTAssertEqual(health.deletedRevisions, [2])
        XCTAssertEqual(stored.status, .deleted)
        XCTAssertEqual(stored.revision, 3)
        XCTAssertEqual(stored.lastReconciledRevision, 3)
        XCTAssertNil(stored.lastHealthKitError)
    }

    @MainActor
    func testConcurrentSameRevisionAcrossPublicEntriesWritesOneCompleteSet() async throws {
        let meal = Meal.fixture(status: .confirmed, revision: 3)
        let health = SuspendingNutritionHealthProvider(suspendingFirstQueryFor: meal.id)
        let store = try SwiftDataMealStore.inMemory(seed: [meal])
        let reconciler = MealHealthKitReconciler(health: health, store: store)
        let first = Task { @MainActor in
            try await reconciler.reconcile(mealID: meal.id)
        }
        await health.waitUntilFirstQueryIsSuspended()

        let secondStarted = expectation(description: "Second public entry started")
        let second = Task { @MainActor in
            secondStarted.fulfill()
            try await reconciler.reconcile(meal: meal)
        }
        await fulfillment(of: [secondStarted], timeout: 1)
        await Task.yield()
        health.releaseFirstQuery()

        try await first.value
        try await second.value

        let current = health.existing.filter { $0.mealID == meal.id && $0.revision == meal.revision }
        XCTAssertEqual(health.saveCalls, 1)
        XCTAssertEqual(current.count, DietarySampleReference.expectedNutrients(for: meal).count)
        XCTAssertEqual(Set(current.map(\.nutrient)), DietarySampleReference.expectedNutrients(for: meal))
        XCTAssertEqual(try store.meal(id: meal.id)?.lastReconciledRevision, meal.revision)
    }

    @MainActor
    func testStaleReconcileCannotWriteAfterNewerTombstoneBecomesCurrent() async throws {
        var meal = Meal.fixture(status: .confirmed, revision: 1)
        meal.lastReconciledRevision = nil
        let health = SuspendingNutritionHealthProvider(suspendingFirstQueryFor: meal.id)
        let store = try SwiftDataMealStore.inMemory(seed: [meal])
        let reconciler = MealHealthKitReconciler(health: health, store: store)
        let staleReconcile = Task { @MainActor in
            try await reconciler.reconcile(meal: meal)
        }
        await health.waitUntilFirstQueryIsSuspended()

        try store.markDeleted(id: meal.id, at: Date(timeIntervalSince1970: 400))
        let tombstone = try XCTUnwrap(store.meal(id: meal.id))
        let deleteStarted = expectation(description: "Delete public entry started")
        let delete = Task { @MainActor in
            deleteStarted.fulfill()
            try await reconciler.delete(meal: tombstone)
        }
        await fulfillment(of: [deleteStarted], timeout: 1)
        await Task.yield()
        health.releaseFirstQuery()

        try await staleReconcile.value
        try await delete.value

        let stored = try XCTUnwrap(store.meal(id: meal.id))
        XCTAssertEqual(health.saveCalls, 0)
        XCTAssertTrue(health.existing.filter { $0.mealID == meal.id }.isEmpty)
        XCTAssertEqual(stored.status, .deleted)
        XCTAssertEqual(stored.revision, 2)
        XCTAssertEqual(stored.lastReconciledRevision, 2)
        XCTAssertTrue(try store.pendingHealthKitMeals().filter { $0.id == meal.id }.isEmpty)
    }

    @MainActor
    func testSuspendedMealDoesNotBlockDifferentMealID() async throws {
        let firstMeal = Meal.fixture(
            id: UUID(uuidString: "00000000-0000-4000-8000-000000000071")!,
            itemID: UUID(uuidString: "00000000-0000-4000-8000-000000000171")!
        )
        let secondMeal = Meal.fixture(
            id: UUID(uuidString: "00000000-0000-4000-8000-000000000072")!,
            itemID: UUID(uuidString: "00000000-0000-4000-8000-000000000172")!
        )
        let health = SuspendingNutritionHealthProvider(suspendingFirstQueryFor: firstMeal.id)
        let store = try SwiftDataMealStore.inMemory(seed: [firstMeal, secondMeal])
        let reconciler = MealHealthKitReconciler(health: health, store: store)
        let first = Task { @MainActor in
            try await reconciler.reconcile(mealID: firstMeal.id)
        }
        await health.waitUntilFirstQueryIsSuspended()

        try await reconciler.reconcile(mealID: secondMeal.id)

        XCTAssertEqual(
            health.existing.filter { $0.mealID == secondMeal.id }.count,
            DietarySampleReference.expectedNutrients(for: secondMeal).count
        )
        health.releaseFirstQuery()
        try await first.value
    }

    @MainActor
    func testCancelledQueuedRequestReleasesPerMealGate() async throws {
        let meal = Meal.fixture(status: .confirmed, revision: 2)
        let health = SuspendingNutritionHealthProvider(suspendingFirstQueryFor: meal.id)
        let store = try SwiftDataMealStore.inMemory(seed: [meal])
        let reconciler = MealHealthKitReconciler(health: health, store: store)
        let first = Task { @MainActor in
            try await reconciler.reconcile(mealID: meal.id)
        }
        await health.waitUntilFirstQueryIsSuspended()

        let queuedStarted = expectation(description: "Queued request started")
        let queued = Task { @MainActor in
            queuedStarted.fulfill()
            try await reconciler.reconcile(meal: meal)
        }
        await fulfillment(of: [queuedStarted], timeout: 1)
        await Task.yield()
        queued.cancel()
        health.releaseFirstQuery()

        try await first.value
        do {
            try await queued.value
            XCTFail("Expected the queued reconciliation to be cancelled")
        } catch is CancellationError {}

        try await reconciler.reconcile(mealID: meal.id)
        XCTAssertEqual(health.saveCalls, 1)
    }

    @MainActor
    func testQueryFailureMarksMealVisibleAndRetryableThenReleasesGate() async throws {
        var meal = Meal.fixture(status: .confirmed, revision: 2)
        meal.lastReconciledRevision = 1
        let health = RecordingNutritionHealthProvider(existing: [], queryFailures: 1)
        let store = try SwiftDataMealStore.inMemory(seed: [meal])
        let reconciler = MealHealthKitReconciler(health: health, store: store)

        do {
            try await reconciler.reconcile(mealID: meal.id)
            XCTFail("Expected the dietary query to fail")
        } catch {
            XCTAssertEqual(error.localizedDescription, "Synthetic dietary query failure")
        }

        var stored = try XCTUnwrap(store.meal(id: meal.id))
        XCTAssertEqual(stored.status, .healthKitFailed)
        XCTAssertEqual(stored.revision, 2)
        XCTAssertEqual(stored.lastReconciledRevision, 1)
        XCTAssertEqual(stored.lastHealthKitError, "Synthetic dietary query failure")
        XCTAssertEqual(try store.meals(on: meal.mealDate).map(\.id), [meal.id])

        try await reconciler.reconcile(mealID: meal.id)

        stored = try XCTUnwrap(store.meal(id: meal.id))
        XCTAssertEqual(health.saveCalls, 1)
        XCTAssertEqual(stored.status, .confirmed)
        XCTAssertEqual(stored.lastReconciledRevision, 2)
        XCTAssertNil(stored.lastHealthKitError)
    }

    @MainActor
    func testPersistenceOutcomeFailureRetriesWithoutDuplicateSave() async throws {
        let meal = Meal.fixture(status: .confirmed, revision: 4)
        let baseStore = try SwiftDataMealStore.inMemory(seed: [meal])
        let store = FailingOutcomeMealStore(base: baseStore, syncedFailures: 1)
        let health = RecordingNutritionHealthProvider(existing: [])
        let reconciler = MealHealthKitReconciler(health: health, store: store)

        do {
            try await reconciler.reconcile(mealID: meal.id)
            XCTFail("Expected the first persistence outcome update to fail")
        } catch {
            XCTAssertEqual(error.localizedDescription, "Synthetic persistence outcome failure")
        }

        var stored = try XCTUnwrap(store.meal(id: meal.id))
        XCTAssertEqual(health.saveCalls, 1)
        XCTAssertEqual(stored.status, .healthKitFailed)
        XCTAssertEqual(stored.revision, 4)
        XCTAssertNil(stored.lastReconciledRevision)
        XCTAssertEqual(stored.lastHealthKitError, "Synthetic persistence outcome failure")

        try await reconciler.reconcile(mealID: meal.id)

        stored = try XCTUnwrap(store.meal(id: meal.id))
        XCTAssertEqual(health.saveCalls, 1)
        XCTAssertEqual(stored.status, .confirmed)
        XCTAssertEqual(stored.lastReconciledRevision, 4)
        XCTAssertNil(stored.lastHealthKitError)
    }

    @MainActor
    func testDeleteSuccessSaveFailureThenRetryQueriesBeforeSavingWithoutSecondDelete() async throws {
        var meal = Meal.fixture(status: .confirmed, revision: 2)
        meal.lastReconciledRevision = 1
        let older = DietarySampleReference.completeSet(for: meal, revision: 1)
        let health = RecordingNutritionHealthProvider(
            existing: older,
            saveFailuresBeforePersisting: 1
        )
        let store = try SwiftDataMealStore.inMemory(seed: [meal])
        let reconciler = MealHealthKitReconciler(health: health, store: store)

        do {
            try await reconciler.reconcile(mealID: meal.id)
            XCTFail("Expected the first save to fail after deletion")
        } catch {
            XCTAssertEqual(error.localizedDescription, "Synthetic dietary write failure")
        }
        try await reconciler.reconcile(mealID: meal.id)

        XCTAssertEqual(health.deleteCalls, 1)
        XCTAssertEqual(health.saveCalls, 2)
        XCTAssertEqual(health.operations, [
            .query(meal.id), .delete([1]), .save(2),
            .query(meal.id), .save(2)
        ])
        XCTAssertEqual(
            health.existing.filter { $0.mealID == meal.id && $0.revision == 2 }.count,
            DietarySampleReference.expectedNutrients(for: meal).count
        )
        XCTAssertEqual(try store.meal(id: meal.id)?.lastReconciledRevision, 2)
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

    @MainActor
    func testV2ToV3MigrationPreservesEveryConfirmedMealValueAndStartsWithoutDraft() throws {
        let locations = try temporaryStoreLocations()
        defer { try? FileManager.default.removeItem(at: locations.directory) }
        var meal = Meal.fixture(
            id: UUID(uuidString: "00000000-0000-4000-8000-000000000032")!,
            itemID: UUID(uuidString: "00000000-0000-4000-8000-000000000132")!,
            revision: 7,
            best: 777,
            lower: 650,
            upper: 920
        )
        meal.capturedAt = Date(timeIntervalSince1970: 1_783_999_999)
        meal.mealDate = "2026-07-09"
        meal.name = "Exact V2 migration fixture"
        meal.note = "Every persisted field must survive"
        meal.source = .aiPhoto
        meal.status = .healthKitFailed
        meal.confidence = "low"
        meal.assumptions = ["portion estimated", "sauce not fully visible"]
        meal.clarificationAnswer = "Large bowl"
        meal.lastReconciledRevision = 6
        meal.healthKitSampleIDs = [
            UUID(uuidString: "00000000-0000-4000-8000-000000000232")!
        ]
        meal.lastHealthKitError = "Synthetic retryable HealthKit failure"
        meal.updatedAt = Date(timeIntervalSince1970: 1_784_000_100)
        meal.items[0].amount = 1.25
        meal.items[0].unit = "estimated bowls"
        meal.items[0].uncertaintyNote = "Synthetic visual estimate"

        try writeV2Meal(meal, at: locations.store)
        let migratedContainer = try makeV3Container(url: locations.store)

        XCTAssertEqual(try SwiftDataMealStore(container: migratedContainer).meal(id: meal.id), meal)
        XCTAssertNil(try SwiftDataPendingMealDraftStore(container: migratedContainer).load())
    }

    @MainActor
    func testDraftConfirmationCommitsBeforeHealthKitAndFailureCannotRestoreDraft() async throws {
        let container = try AppModelContainer.makeInMemory()
        let mealStore = SwiftDataMealStore(container: container)
        let draftStore = SwiftDataPendingMealDraftStore(container: container)
        var draft = nutritionPendingDraftFixture()
        let nutritionOverride = NutritionValues(
            caloriesBest: 620,
            caloriesLower: 500,
            caloriesUpper: 760,
            proteinGrams: 31,
            carbohydrateGrams: 72,
            fatGrams: 18,
            fibreGrams: 8
        )
        draft.nutritionOverride = nutritionOverride
        draft.note = "Extra sauce"
        try draftStore.save(draft)
        let health = RecordingNutritionHealthProvider(
            existing: [],
            saveFailuresBeforePersisting: 1
        )
        let coordinator = AppCoordinator(
            health: FixtureHealthRepository(),
            store: SwiftDataAppStore(container: container),
            cache: MemoryDashboardCache(),
            mealStore: mealStore,
            nutritionHealth: health,
            reconciler: MealHealthKitReconciler(health: health, store: mealStore),
            pendingDraftStore: draftStore,
            mealDraftConfirmation: MealDraftConfirmationService(container: container),
            launchArguments: [],
            now: { Date(timeIntervalSince1970: 1_784_020_000) },
            selectedDate: { "2026-07-14" },
            nutritionTimeZone: { TimeZone(identifier: "Asia/Singapore")! }
        )

        let confirmed = try coordinator.confirmMealDraft(
            reviewedEstimate: ReviewedMealEstimate(
                estimate: try XCTUnwrap(draft.estimate),
                nutritionOverride: nutritionOverride
            ),
            mealTimestamp: draft.mealTimestamp,
            note: draft.note
        )

        XCTAssertNil(try draftStore.load())
        XCTAssertEqual(try mealStore.meal(id: draft.id)?.status, .confirmed)
        XCTAssertEqual(confirmed.nutrition, nutritionOverride)
        XCTAssertEqual(confirmed.note, "Extra sauce")
        XCTAssertEqual(coordinator.dailyNutrition.values, nutritionOverride)
        await waitUntilNutrition {
            (try? mealStore.meal(id: draft.id)?.status) == .healthKitFailed
        }
        XCTAssertEqual(confirmed.id, draft.id)
        XCTAssertEqual(try mealStore.meal(id: draft.id)?.status, .healthKitFailed)
        XCTAssertEqual(try mealStore.meal(id: draft.id)?.lastHealthKitError, "Synthetic dietary write failure")
        XCTAssertNil(try draftStore.load())
        XCTAssertEqual(coordinator.dailyNutrition.values, nutritionOverride)
    }

    @MainActor
    func testConfirmedOverrideReconcilesEffectiveNutritionSamples() async throws {
        let container = try AppModelContainer.makeInMemory()
        let mealStore = SwiftDataMealStore(container: container)
        let draftStore = SwiftDataPendingMealDraftStore(container: container)
        let draft = nutritionPendingDraftFixture()
        try draftStore.save(draft)
        let override = NutritionValues(
            caloriesBest: 620,
            caloriesLower: 500,
            caloriesUpper: 760,
            proteinGrams: 31,
            carbohydrateGrams: 72,
            fatGrams: 18,
            fibreGrams: 8
        )
        let health = RecordingNutritionHealthProvider(existing: [])
        let coordinator = AppCoordinator(
            health: FixtureHealthRepository(),
            store: SwiftDataAppStore(container: container),
            cache: MemoryDashboardCache(),
            mealStore: mealStore,
            nutritionHealth: health,
            reconciler: MealHealthKitReconciler(health: health, store: mealStore),
            pendingDraftStore: draftStore,
            mealDraftConfirmation: MealDraftConfirmationService(container: container),
            launchArguments: [],
            now: { Date(timeIntervalSince1970: 1_784_020_000) },
            selectedDate: { "2026-07-14" },
            nutritionTimeZone: { TimeZone(identifier: "Asia/Singapore")! }
        )

        let confirmed = try coordinator.confirmMealDraft(
            reviewedEstimate: ReviewedMealEstimate(
                estimate: try XCTUnwrap(draft.estimate),
                nutritionOverride: override
            ),
            mealTimestamp: draft.mealTimestamp,
            note: "Extra sauce"
        )
        await waitUntilNutrition {
            (try? mealStore.meal(id: confirmed.id)?.lastReconciledRevision) == confirmed.revision
        }

        let samples = health.existing.filter { $0.mealID == confirmed.id }
        let expectedNutrients = Set(DietaryNutrient.allCases)
        XCTAssertEqual(health.saveCalls, 1)
        XCTAssertEqual(samples.count, expectedNutrients.count)
        XCTAssertEqual(Set(samples.map(\.nutrient)), expectedNutrients)
        for nutrient in expectedNutrients {
            XCTAssertEqual(
                samples.filter { $0.nutrient == nutrient }.count,
                1,
                "Expected exactly one \(nutrient.rawValue) sample"
            )
        }
        let values: [DietaryNutrient: Double] = Dictionary(uniqueKeysWithValues: samples.map {
            ($0.nutrient, $0.value)
        })
        XCTAssertEqual(values.count, 5)
        XCTAssertEqual(values[.energy], 620)
        XCTAssertEqual(values[.protein], 31)
        XCTAssertEqual(values[.carbohydrate], 72)
        XCTAssertEqual(values[.fat], 18)
        XCTAssertEqual(values[.fibre], 8)
    }
}

private struct FakeNutritionHealthProvider: NutritionHealthProviding {
    let samples: [DietarySampleReference]

    func dietarySnapshot(in interval: DateInterval) async throws -> DietaryHealthSnapshot {
        try DietarySnapshotAggregator.snapshot(from: samples)
    }

    func samplesForMeal(id: UUID) async throws -> [DietarySampleReference] {
        samples.filter { $0.mealID == id }
    }

    func saveDietarySamples(for meal: Meal) async throws -> [DietarySampleReference] {
        DietarySampleReference.completeSet(for: meal, revision: meal.revision)
    }

    func deleteDietarySamples(_ references: [DietarySampleReference]) async throws {}
}

private actor IntervalRecordingNutritionHealthProvider: NutritionHealthProviding {
    private var existing: [DietarySampleReference]
    private var intervals: [DateInterval] = []

    init(existing: [DietarySampleReference]) {
        self.existing = existing
    }

    func dietarySnapshot(in interval: DateInterval) async throws -> DietaryHealthSnapshot {
        intervals.append(interval)
        return try DietarySnapshotAggregator.snapshot(from: existing)
    }

    func samplesForMeal(id: UUID) async throws -> [DietarySampleReference] {
        existing.filter { $0.mealID == id }
    }

    func saveDietarySamples(for meal: Meal) async throws -> [DietarySampleReference] {
        let saved = DietarySampleReference.completeSet(for: meal, revision: meal.revision)
        existing.append(contentsOf: saved)
        return saved
    }

    func deleteDietarySamples(_ references: [DietarySampleReference]) async throws {
        let sampleIDs = Set(references.map(\.sampleID))
        existing.removeAll { sampleIDs.contains($0.sampleID) }
    }

    func replaceExisting(with references: [DietarySampleReference]) {
        existing = references
    }

    func capturedIntervals() -> [DateInterval] {
        intervals
    }
}

private enum RecordingNutritionHealthError: LocalizedError {
    case query
    case write
    case delete
    case ambiguousWrite

    var errorDescription: String? {
        switch self {
        case .query:
            return "Synthetic dietary query failure"
        case .write:
            return "Synthetic dietary write failure"
        case .delete:
            return "Synthetic dietary delete failure"
        case .ambiguousWrite:
            return "Synthetic ambiguous dietary write result"
        }
    }
}

private enum RecordingNutritionHealthOperation: Equatable {
    case query(UUID)
    case save(Int)
    case delete([Int])
}

private final class RecordingNutritionHealthProvider: NutritionHealthProviding, @unchecked Sendable {
    private(set) var existing: [DietarySampleReference]
    private(set) var queriedMealIDs: [UUID] = []
    private(set) var saveCalls = 0
    private(set) var deleteCalls = 0
    private(set) var savedRevisions: [Int] = []
    private(set) var deletedRevisions: [Int] = []
    private(set) var deletedSampleIDs: [UUID] = []
    private(set) var operations: [RecordingNutritionHealthOperation] = []
    private var queryFailures: Int
    private var saveFailuresBeforePersisting: Int
    private var saveFailuresAfterPersisting: Int
    private var deleteFailures: Int

    init(
        existing: [DietarySampleReference],
        queryFailures: Int = 0,
        saveFailuresBeforePersisting: Int = 0,
        saveFailuresAfterPersisting: Int = 0,
        deleteFailures: Int = 0
    ) {
        self.existing = existing
        self.queryFailures = queryFailures
        self.saveFailuresBeforePersisting = saveFailuresBeforePersisting
        self.saveFailuresAfterPersisting = saveFailuresAfterPersisting
        self.deleteFailures = deleteFailures
    }

    func dietarySnapshot(in interval: DateInterval) async throws -> DietaryHealthSnapshot {
        try DietarySnapshotAggregator.snapshot(from: existing)
    }

    func samplesForMeal(id: UUID) async throws -> [DietarySampleReference] {
        queriedMealIDs.append(id)
        operations.append(.query(id))
        if queryFailures > 0 {
            queryFailures -= 1
            throw RecordingNutritionHealthError.query
        }
        return existing.filter { $0.mealID == id }
    }

    func saveDietarySamples(for meal: Meal) async throws -> [DietarySampleReference] {
        saveCalls += 1
        operations.append(.save(meal.revision))
        if saveFailuresBeforePersisting > 0 {
            saveFailuresBeforePersisting -= 1
            throw RecordingNutritionHealthError.write
        }

        let saved = DietarySampleReference.completeSet(for: meal, revision: meal.revision)
        existing.append(contentsOf: saved)
        savedRevisions = Array(Set(savedRevisions + [meal.revision])).sorted()

        if saveFailuresAfterPersisting > 0 {
            saveFailuresAfterPersisting -= 1
            throw RecordingNutritionHealthError.ambiguousWrite
        }
        return saved
    }

    func deleteDietarySamples(_ references: [DietarySampleReference]) async throws {
        deleteCalls += 1
        operations.append(.delete(Array(Set(references.compactMap(\.revision))).sorted()))
        if deleteFailures > 0 {
            deleteFailures -= 1
            throw RecordingNutritionHealthError.delete
        }

        let sampleIDs = Set(references.map(\.sampleID))
        existing.removeAll { sampleIDs.contains($0.sampleID) }
        deletedSampleIDs.append(contentsOf: references.map(\.sampleID))
        deletedRevisions = Array(Set(deletedRevisions + references.compactMap(\.revision))).sorted()
    }
}

private final class SuspendingNutritionHealthProvider: NutritionHealthProviding, @unchecked Sendable {
    private let lock = NSLock()
    private let suspendedMealID: UUID
    private var storedExisting: [DietarySampleReference]
    private var storedSaveCalls = 0
    private var storedQueryCalls = 0
    private var didSuspendFirstQuery = false
    private var firstQueryIsSuspended = false
    private var suspendedQuery: CheckedContinuation<[DietarySampleReference], Never>?
    private var suspendedSnapshot: [DietarySampleReference] = []
    private var suspensionWaiters: [CheckedContinuation<Void, Never>] = []
    private var shouldSuspendNextDietarySnapshot = false
    private var dietarySnapshotIsSuspended = false
    private var suspendedDietarySnapshot: CheckedContinuation<DietaryHealthSnapshot, Never>?
    private var suspendedDietarySnapshotValue: DietaryHealthSnapshot?
    private var dietarySnapshotWaiters: [CheckedContinuation<Void, Never>] = []

    init(
        suspendingFirstQueryFor mealID: UUID,
        existing: [DietarySampleReference] = []
    ) {
        suspendedMealID = mealID
        storedExisting = existing
    }

    var existing: [DietarySampleReference] {
        lock.withLock { storedExisting }
    }

    var saveCalls: Int {
        lock.withLock { storedSaveCalls }
    }

    var queryCalls: Int {
        lock.withLock { storedQueryCalls }
    }

    func dietarySnapshot(in interval: DateInterval) async throws -> DietaryHealthSnapshot {
        let snapshot = try DietarySnapshotAggregator.snapshot(from: existing)
        let shouldSuspend = lock.withLock {
            defer { shouldSuspendNextDietarySnapshot = false }
            return shouldSuspendNextDietarySnapshot
        }
        guard shouldSuspend else { return snapshot }

        return await withCheckedContinuation { continuation in
            let waiters = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
                suspendedDietarySnapshot = continuation
                suspendedDietarySnapshotValue = snapshot
                dietarySnapshotIsSuspended = true
                let waiters = dietarySnapshotWaiters
                dietarySnapshotWaiters.removeAll()
                return waiters
            }
            waiters.forEach { $0.resume() }
        }
    }

    func samplesForMeal(id: UUID) async throws -> [DietarySampleReference] {
        let decision = lock.withLock { () -> (suspend: Bool, snapshot: [DietarySampleReference]) in
            storedQueryCalls += 1
            let snapshot = storedExisting.filter { $0.mealID == id }
            if id == suspendedMealID, !didSuspendFirstQuery {
                didSuspendFirstQuery = true
                return (true, snapshot)
            }
            return (false, snapshot)
        }
        guard decision.suspend else { return decision.snapshot }

        return await withCheckedContinuation { continuation in
            let waiters = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
                suspendedQuery = continuation
                suspendedSnapshot = decision.snapshot
                firstQueryIsSuspended = true
                let waiters = suspensionWaiters
                suspensionWaiters.removeAll()
                return waiters
            }
            waiters.forEach { $0.resume() }
        }
    }

    func saveDietarySamples(for meal: Meal) async throws -> [DietarySampleReference] {
        let saved = DietarySampleReference.completeSet(for: meal, revision: meal.revision)
        lock.withLock {
            storedSaveCalls += 1
            storedExisting.append(contentsOf: saved)
        }
        return saved
    }

    func deleteDietarySamples(_ references: [DietarySampleReference]) async throws {
        let sampleIDs = Set(references.map(\.sampleID))
        lock.withLock {
            storedExisting.removeAll { sampleIDs.contains($0.sampleID) }
        }
    }

    func waitUntilFirstQueryIsSuspended() async {
        await withCheckedContinuation { continuation in
            let resumeImmediately = lock.withLock { () -> Bool in
                if firstQueryIsSuspended { return true }
                suspensionWaiters.append(continuation)
                return false
            }
            if resumeImmediately {
                continuation.resume()
            }
        }
    }

    func releaseFirstQuery() {
        let release = lock.withLock {
            () -> (CheckedContinuation<[DietarySampleReference], Never>?, [DietarySampleReference]) in
            firstQueryIsSuspended = false
            defer {
                suspendedQuery = nil
                suspendedSnapshot = []
            }
            return (suspendedQuery, suspendedSnapshot)
        }
        release.0?.resume(returning: release.1)
    }

    func suspendNextDietarySnapshot() {
        lock.withLock {
            shouldSuspendNextDietarySnapshot = true
        }
    }

    func waitUntilDietarySnapshotIsSuspended() async {
        await withCheckedContinuation { continuation in
            let resumeImmediately = lock.withLock { () -> Bool in
                if dietarySnapshotIsSuspended { return true }
                dietarySnapshotWaiters.append(continuation)
                return false
            }
            if resumeImmediately {
                continuation.resume()
            }
        }
    }

    func releaseDietarySnapshot() {
        let release = lock.withLock {
            () -> (CheckedContinuation<DietaryHealthSnapshot, Never>?, DietaryHealthSnapshot?) in
            dietarySnapshotIsSuspended = false
            defer {
                suspendedDietarySnapshot = nil
                suspendedDietarySnapshotValue = nil
            }
            return (suspendedDietarySnapshot, suspendedDietarySnapshotValue)
        }
        if let snapshot = release.1 {
            release.0?.resume(returning: snapshot)
        }
    }
}

private final class ControlledDietaryReadProvider: NutritionHealthProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var existing: [DietarySampleReference]
    private let suspendedDietaryCalls: Set<Int>
    private var dietaryCallCount = 0
    private var suspendedCalls: Set<Int> = []
    private var dietaryContinuations: [Int: CheckedContinuation<DietaryHealthSnapshot, Never>] = [:]
    private var dietarySnapshots: [Int: DietaryHealthSnapshot] = [:]
    private let failedDietaryCalls: Set<Int>
    private var recordedDietaryQueryIntervals: [DateInterval] = []
    private var remainingQueryFailures: Int
    private var remainingDeleteFailures: Int
    private(set) var deleteCalls = 0

    init(
        existing: [DietarySampleReference],
        suspendedDietaryCalls: Set<Int> = [],
        failedDietaryCalls: Set<Int> = [],
        queryFailures: Int = 0,
        deleteFailures: Int = 0
    ) {
        self.existing = existing
        self.suspendedDietaryCalls = suspendedDietaryCalls
        self.failedDietaryCalls = failedDietaryCalls
        remainingQueryFailures = queryFailures
        remainingDeleteFailures = deleteFailures
    }

    func dietarySnapshot(in interval: DateInterval) async throws -> DietaryHealthSnapshot {
        let decision = try lock.withLock { () -> (call: Int, snapshot: DietaryHealthSnapshot, suspend: Bool) in
            dietaryCallCount += 1
            let call = dietaryCallCount
            recordedDietaryQueryIntervals.append(interval)
            if failedDietaryCalls.contains(call) {
                throw RecordingNutritionHealthError.query
            }
            return (
                call,
                try DietarySnapshotAggregator.snapshot(from: existing),
                suspendedDietaryCalls.contains(call)
            )
        }
        guard decision.suspend else { return decision.snapshot }

        return await withCheckedContinuation { continuation in
            lock.withLock {
                suspendedCalls.insert(decision.call)
                dietaryContinuations[decision.call] = continuation
                dietarySnapshots[decision.call] = decision.snapshot
            }
        }
    }

    func samplesForMeal(id: UUID) async throws -> [DietarySampleReference] {
        try lock.withLock {
            if remainingQueryFailures > 0 {
                remainingQueryFailures -= 1
                throw RecordingNutritionHealthError.query
            }
            return existing.filter { $0.mealID == id }
        }
    }

    func saveDietarySamples(for meal: Meal) async throws -> [DietarySampleReference] {
        let saved = DietarySampleReference.completeSet(for: meal, revision: meal.revision)
        lock.withLock { existing.append(contentsOf: saved) }
        return saved
    }

    func deleteDietarySamples(_ references: [DietarySampleReference]) async throws {
        try lock.withLock {
            deleteCalls += 1
            if remainingDeleteFailures > 0 {
                remainingDeleteFailures -= 1
                throw RecordingNutritionHealthError.delete
            }
            let IDs = Set(references.map(\.sampleID))
            existing.removeAll { IDs.contains($0.sampleID) }
        }
    }

    func replaceExisting(with references: [DietarySampleReference]) {
        lock.withLock { existing = references }
    }

    var dietaryCalls: Int {
        lock.withLock { dietaryCallCount }
    }

    var dietaryQueryIntervals: [DateInterval] {
        lock.withLock { recordedDietaryQueryIntervals }
    }

    func isDietaryCallSuspended(_ call: Int) -> Bool {
        lock.withLock { suspendedCalls.contains(call) }
    }

    func resumeDietaryCall(_ call: Int) {
        let result = lock.withLock { () -> (CheckedContinuation<DietaryHealthSnapshot, Never>?, DietaryHealthSnapshot?) in
            suspendedCalls.remove(call)
            return (dietaryContinuations.removeValue(forKey: call), dietarySnapshots.removeValue(forKey: call))
        }
        if let snapshot = result.1 {
            result.0?.resume(returning: snapshot)
        }
    }
}

private enum CalorieGoalSettingsTestError: LocalizedError {
    case save

    var errorDescription: String? {
        "Synthetic calorie goal save failure"
    }
}

@MainActor
private final class CalorieGoalSettingsTestStore: AppStoring {
    private(set) var profile = AppProfile.default
    var saveError: Error?

    func loadProfile() throws -> AppProfile {
        profile
    }

    func saveProfile(_ profile: AppProfile) throws {
        if let saveError { throw saveError }
        self.profile = profile
    }

    func loadHabits() throws -> [Habit] { [] }
    func saveHabit(_ habit: Habit) throws {}
    func loadEntries() throws -> [HabitEntry] { [] }
    func saveEntry(_ entry: HabitEntry) throws {}
    func setCompletion(habitID: String, date: String, completed: Bool) throws {}
}

private enum FailingOutcomeMealStoreError: LocalizedError {
    case sync

    var errorDescription: String? {
        "Synthetic persistence outcome failure"
    }
}

@MainActor
private final class FailingOutcomeMealStore: MealStoring {
    private let base: SwiftDataMealStore
    private var syncedFailures: Int

    init(base: SwiftDataMealStore, syncedFailures: Int) {
        self.base = base
        self.syncedFailures = syncedFailures
    }

    func allMeals() throws -> [Meal] {
        try base.allMeals()
    }

    func meals(on date: String) throws -> [Meal] {
        try base.meals(on: date)
    }

    func meal(id: UUID) throws -> Meal? {
        try base.meal(id: id)
    }

    func save(_ meal: Meal) throws {
        try base.save(meal)
    }

    func markDeleted(id: UUID, at date: Date) throws {
        try base.markDeleted(id: id, at: date)
    }

    func pendingHealthKitMeals() throws -> [Meal] {
        try base.pendingHealthKitMeals()
    }

    func tombstones() throws -> [Meal] {
        try base.tombstones()
    }

    func markHealthKitSynced(
        mealID: UUID,
        revision: Int,
        references: [DietarySampleReference]
    ) throws {
        if syncedFailures > 0 {
            syncedFailures -= 1
            throw FailingOutcomeMealStoreError.sync
        }
        try base.markHealthKitSynced(mealID: mealID, revision: revision, references: references)
    }

    func markHealthKitFailed(mealID: UUID, revision: Int, message: String) throws {
        try base.markHealthKitFailed(mealID: mealID, revision: revision, message: message)
    }
}

private extension DietarySampleReference {
    static func foreign(
        type: DietaryNutrient,
        value: Double
    ) -> DietarySampleReference {
        DietarySampleReference(
            sampleID: UUID(),
            nutrient: type,
            value: value,
            mealID: nil,
            revision: nil
        )
    }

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

private func nutritionPendingDraftFixture() -> PendingMealDraft {
    let requestID = UUID(uuidString: "30000000-0000-4000-8000-000000000001")!
    let first = EstimatedMealItem(
        id: UUID(uuidString: "30000000-0000-4000-8000-000000000101")!,
        name: "Rice and chicken",
        portionDescription: "one estimated plate",
        nutrition: NutritionValues(
            caloriesBest: 350, caloriesLower: 300, caloriesUpper: 400,
            proteinGrams: 20, carbohydrateGrams: 45, fatGrams: 10, fibreGrams: 4
        ),
        assumptions: ["Skin partly eaten"]
    )
    let second = EstimatedMealItem(
        id: UUID(uuidString: "30000000-0000-4000-8000-000000000102")!,
        name: "Cucumber",
        portionDescription: "one estimated side",
        nutrition: NutritionValues(
            caloriesBest: 150, caloriesLower: 100, caloriesUpper: 200,
            proteinGrams: 5, carbohydrateGrams: 20, fatGrams: 3, fibreGrams: 2
        ),
        assumptions: []
    )
    let estimate = MealEstimate(
        schemaVersion: 1,
        requestId: requestID,
        mealName: "Chicken rice",
        items: [first, second],
        nutrition: NutritionValues(
            caloriesBest: 500, caloriesLower: 400, caloriesUpper: 600,
            proteinGrams: 25, carbohydrateGrams: 65, fatGrams: 13, fibreGrams: 6
        ),
        confidence: .medium,
        confidenceReasons: ["Portion is visible"],
        assumptions: ["Standard preparation"],
        clarification: MealClarification(
            question: "How much rice?",
            impactDescription: "Rice changes calories most.",
            options: ["Half plate", "Standard plate"],
            selectedAnswer: "Standard plate"
        ),
        warnings: ["Estimated from a single image"]
    )
    return PendingMealDraft(
        id: UUID(uuidString: "30000000-0000-4000-8000-000000000002")!,
        requestId: requestID,
        mealTimestamp: Date(timeIntervalSince1970: 1_784_000_000),
        note: "Less rice",
        sanitizedJPEG: nutritionPendingDraftJPEG,
        estimate: estimate,
        nutritionOverride: nil,
        state: .needsReview,
        lastPublicErrorCode: nil,
        createdAt: Date(timeIntervalSince1970: 1_783_999_900),
        updatedAt: Date(timeIntervalSince1970: 1_784_000_000)
    )
}

private let nutritionPendingDraftJPEG: Data = {
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let pixels = Data([0x20, 0x60, 0xa0, 0xff])
    let provider = CGDataProvider(data: pixels as CFData)!
    let image = CGImage(
        width: 1,
        height: 1,
        bitsPerComponent: 8,
        bitsPerPixel: 32,
        bytesPerRow: 4,
        space: colorSpace,
        bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
        provider: provider,
        decode: nil,
        shouldInterpolate: false,
        intent: .defaultIntent
    )!
    return ImageIOJPEGEncoder().encode(image, quality: 0.8)!
}()

@MainActor
private extension SwiftDataMealStore {
    static func inMemory(seed: [Meal] = []) throws -> SwiftDataMealStore {
        let schema = Schema(versionedSchema: AppSchemaV3.self)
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

@MainActor
private func waitUntilNutrition(
    timeoutNanoseconds: UInt64 = 2_000_000_000,
    condition: @escaping @MainActor () -> Bool
) async {
    let start = ContinuousClock.now
    while !condition() && ContinuousClock.now - start < .nanoseconds(timeoutNanoseconds) {
        await Task.yield()
    }
    XCTAssertTrue(condition())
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
private func makeV3Container(url: URL) throws -> ModelContainer {
    let schema = Schema(versionedSchema: AppSchemaV3.self)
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
