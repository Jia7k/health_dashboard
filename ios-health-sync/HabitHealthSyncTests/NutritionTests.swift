import XCTest
@testable import HabitHealthSync

final class NutritionTests: XCTestCase {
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
}

private extension Meal {
    static func fixture(
        id: UUID = UUID(uuidString: "00000000-0000-4000-8000-000000000001")!,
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
            items: [MealItem(id: UUID(uuidString: "00000000-0000-4000-8000-000000000002")!, name: "Fixture item", amount: 1, unit: "serving", nutrition: values, uncertaintyNote: nil)],
            revision: revision, lastReconciledRevision: nil,
            healthKitSampleIDs: [], lastHealthKitError: nil,
            updatedAt: Date(timeIntervalSince1970: 100), deletedAt: nil
        )
    }
}
