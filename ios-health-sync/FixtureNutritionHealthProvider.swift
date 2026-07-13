import Foundation

actor FixtureNutritionHealthProvider: NutritionHealthProviding {
    enum Mode: Sendable {
        case standard
        case failFirstMealQuery
    }

    private var references: [DietarySampleReference] = []
    private var remainingQueryFailures: Int

    init(mode: Mode = .standard) {
        remainingQueryFailures = mode == .failFirstMealQuery ? 1 : 0
    }

    func dietarySnapshot(for date: Date) async throws -> DietaryHealthSnapshot {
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

    var errorDescription: String? {
        "Fixture Health sync failed. Retry."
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
