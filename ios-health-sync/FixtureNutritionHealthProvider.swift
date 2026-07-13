import Foundation

actor FixtureNutritionHealthProvider: NutritionHealthProviding {
    enum Mode: Sendable {
        case standard
        case failFirstMealQuery
        case failDeleteCall(Int)
    }

    private var references: [DietarySampleReference] = []
    private var remainingQueryFailures: Int
    private let failingDeleteCall: Int?
    private var deleteCalls = 0

    init(mode: Mode = .standard) {
        switch mode {
        case .standard:
            remainingQueryFailures = 0
            failingDeleteCall = nil
        case .failFirstMealQuery:
            remainingQueryFailures = 1
            failingDeleteCall = nil
        case let .failDeleteCall(call):
            precondition(call >= 1)
            remainingQueryFailures = 0
            failingDeleteCall = call
        }
    }

    func dietarySnapshot(in interval: DateInterval) async throws -> DietaryHealthSnapshot {
        try DietarySnapshotAggregator.snapshot(from: references)
    }

    func samplesForMeal(id: UUID) async throws -> [DietarySampleReference] {
        if remainingQueryFailures > 0 {
            remainingQueryFailures -= 1
            throw FixtureNutritionHealthError.query
        }
        return references.filter { $0.mealID == id }
    }

    func saveDietarySamples(for meal: Meal) async throws -> [DietarySampleReference] {
        let saved = Self.references(for: meal)
        references.append(contentsOf: saved)
        return saved
    }

    func deleteDietarySamples(_ references: [DietarySampleReference]) async throws {
        deleteCalls += 1
        if deleteCalls == failingDeleteCall {
            throw FixtureNutritionHealthError.delete
        }
        let sampleIDs = Set(references.map(\.sampleID))
        self.references.removeAll { sampleIDs.contains($0.sampleID) }
    }

    private static func references(for meal: Meal) -> [DietarySampleReference] {
        let values: [(DietaryNutrient, Double)] = [
            (.energy, Double(meal.nutrition.caloriesBest)),
            (.protein, meal.nutrition.proteinGrams),
            (.carbohydrate, meal.nutrition.carbohydrateGrams),
            (.fat, meal.nutrition.fatGrams),
            (.fibre, meal.nutrition.fibreGrams)
        ]
        return values.compactMap { nutrient, value in
            if nutrient != .energy, value == 0 { return nil }
            return DietarySampleReference(
                sampleID: UUID(),
                nutrient: nutrient,
                value: value,
                mealID: meal.id,
                revision: meal.revision
            )
        }
    }
}

private enum FixtureNutritionHealthError: LocalizedError {
    case query
    case delete

    var errorDescription: String? {
        switch self {
        case .query: "Fixture Health query failed. Retry."
        case .delete: "Fixture Health deletion failed. Retry."
        }
    }
}

enum FixtureNutritionMeal {
    static func visualQA() -> Meal {
        let nutrition = NutritionValues(
            caloriesBest: 640,
            caloriesLower: 580,
            caloriesUpper: 720,
            proteinGrams: 35,
            carbohydrateGrams: 70,
            fatGrams: 20,
            fibreGrams: 8
        )
        let timestamp = Date(timeIntervalSinceReferenceDate: 805_291_200)
        return Meal(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000501")!,
            capturedAt: timestamp,
            mealDate: FixtureHealthRepository.selectedDate,
            name: "Long lunch name that wraps cleanly across multiple lines",
            note: "Deterministic visual QA fixture",
            source: .manual,
            status: .confirmed,
            nutrition: nutrition,
            confidence: nil,
            assumptions: [],
            clarificationAnswer: nil,
            items: [MealItem(
                id: UUID(uuidString: "00000000-0000-0000-0000-000000000502")!,
                name: "Long lunch name that wraps cleanly across multiple lines",
                amount: 1,
                unit: "serving",
                nutrition: nutrition,
                uncertaintyNote: nil
            )],
            revision: 1,
            lastReconciledRevision: nil,
            healthKitSampleIDs: [],
            lastHealthKitError: nil,
            updatedAt: timestamp,
            deletedAt: nil
        )
    }
}
