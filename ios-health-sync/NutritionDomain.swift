import Foundation

enum MealSource: String, Codable, Sendable { case manual, aiPhoto }
enum MealStatus: String, Codable, Sendable { case pending, confirmed, healthKitFailed, deleted }
enum NutritionProvenance: String, Codable, Sendable { case healthKit, healthKitPlusPending, appMeals }

struct NutritionValues: Codable, Equatable, Sendable {
    var caloriesBest: Int
    var caloriesLower: Int
    var caloriesUpper: Int
    var proteinGrams: Double
    var carbohydrateGrams: Double
    var fatGrams: Double
    var fibreGrams: Double

    static let zero = NutritionValues(
        caloriesBest: 0, caloriesLower: 0, caloriesUpper: 0,
        proteinGrams: 0, carbohydrateGrams: 0, fatGrams: 0, fibreGrams: 0
    )
}

struct MealItem: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    var name: String
    var amount: Double
    var unit: String
    var nutrition: NutritionValues
    var uncertaintyNote: String?
}

struct Meal: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    var capturedAt: Date
    var mealDate: String
    var name: String
    var note: String?
    var source: MealSource
    var status: MealStatus
    var nutrition: NutritionValues
    var confidence: String?
    var assumptions: [String]
    var clarificationAnswer: String?
    var items: [MealItem]
    var revision: Int
    var lastReconciledRevision: Int?
    var healthKitSampleIDs: [UUID]
    var lastHealthKitError: String?
    var updatedAt: Date
    var deletedAt: Date?
}

extension ReviewedMealEstimate {
    func reviewedMeal(
        id: UUID,
        capturedAt: Date,
        mealDate: String,
        note: String?,
        clarificationAnswer: String?,
        updatedAt: Date
    ) -> Meal {
        Meal(
            id: id,
            capturedAt: capturedAt,
            mealDate: mealDate,
            name: estimate.mealName,
            note: note,
            source: .aiPhoto,
            status: .confirmed,
            nutrition: effectiveNutrition,
            confidence: estimate.confidence.rawValue,
            assumptions: estimate.assumptions
                + estimate.confidenceReasons.map { "Confidence reason: \($0)" }
                + estimate.warnings.map { "Estimate warning: \($0)" },
            clarificationAnswer: clarificationAnswer,
            items: estimate.items.map { item in
                MealItem(
                    id: item.id,
                    name: item.name,
                    amount: 1,
                    unit: item.portionDescription,
                    nutrition: item.nutrition,
                    uncertaintyNote: item.assumptions.isEmpty
                        ? nil
                        : item.assumptions.joined(separator: "; ")
                )
            },
            revision: 1,
            lastReconciledRevision: nil,
            healthKitSampleIDs: [],
            lastHealthKitError: nil,
            updatedAt: updatedAt,
            deletedAt: nil
        )
    }
}

struct DailyNutrition: Equatable, Sendable {
    let values: NutritionValues
    let provenance: NutritionProvenance
    let goal: Int?
}

enum MealValidationError: Error, Equatable {
    case invalidMealName
    case invalidMealDate
    case invalidCalories
    case invalidMacros
    case invalidRevision
    case invalidItemCount
    case invalidItemName
}

extension Meal {
    func validate() throws {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw MealValidationError.invalidMealName
        }
        guard Self.isCanonicalLocalDate(mealDate) else {
            throw MealValidationError.invalidMealDate
        }
        guard Self.hasValidCalorieRange(nutrition),
              status != .confirmed || (1...10_000).contains(nutrition.caloriesBest) else {
            throw MealValidationError.invalidCalories
        }
        guard Self.hasValidMacros(nutrition) else {
            throw MealValidationError.invalidMacros
        }
        guard revision >= 1 else {
            throw MealValidationError.invalidRevision
        }
        guard (1...30).contains(items.count) else {
            throw MealValidationError.invalidItemCount
        }
        for item in items {
            guard !item.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw MealValidationError.invalidItemName
            }
            guard Self.hasValidCalorieRange(item.nutrition) else {
                throw MealValidationError.invalidCalories
            }
            guard Self.hasValidMacros(item.nutrition) else {
                throw MealValidationError.invalidMacros
            }
        }
    }

    private static func hasValidCalorieRange(_ values: NutritionValues) -> Bool {
        values.caloriesLower >= 0
            && values.caloriesBest >= 0
            && values.caloriesUpper >= 0
            && values.caloriesLower <= values.caloriesBest
            && values.caloriesBest <= values.caloriesUpper
    }

    private static func hasValidMacros(_ values: NutritionValues) -> Bool {
        [
            values.proteinGrams,
            values.carbohydrateGrams,
            values.fatGrams,
            values.fibreGrams
        ].allSatisfy { $0.isFinite && (0...1_000).contains($0) }
    }

    private static func isCanonicalLocalDate(_ value: String) -> Bool {
        let parts = value.split(separator: "-", omittingEmptySubsequences: false)
        guard
            value.count == 10,
            parts.count == 3,
            parts[0].count == 4,
            parts[1].count == 2,
            parts[2].count == 2,
            let year = Int(parts[0]),
            let month = Int(parts[1]),
            let day = Int(parts[2])
        else {
            return false
        }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        guard let date = calendar.date(from: DateComponents(year: year, month: month, day: day)) else {
            return false
        }
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        return components.year == year && components.month == month && components.day == day
    }
}

enum NutritionAggregator {
    static func local(meals: [Meal], goal: Int?) -> DailyNutrition {
        DailyNutrition(values: total(meals), provenance: .appMeals, goal: goal)
    }

    static func daily(
        meals: [Meal],
        health: DietaryHealthSnapshot?,
        goal: Int?,
        tombstoneIDs: Set<UUID> = [],
        pendingTombstoneIDs: Set<UUID> = []
    ) -> DailyNutrition {
        guard let health, health.hasAnySamples else {
            return local(meals: meals, goal: goal)
        }

        let includedMeals = meals.filter(isIncluded)
        let suppressedTombstoneIDs = tombstoneIDs.union(pendingTombstoneIDs)
        let relevantMealIDs = Set(includedMeals.map(\.id)).union(suppressedTombstoneIDs)
        let relevantContributions = health.ownedContributions.filter {
            relevantMealIDs.contains($0.mealID)
        }
        var values = health.totals
        for contribution in relevantContributions {
            subtract(contribution.values, from: &values)
        }

        var hasPendingRevision = !pendingTombstoneIDs.isEmpty
            || relevantContributions.contains { suppressedTombstoneIDs.contains($0.mealID) }
        for meal in includedMeals {
            let contributions = relevantContributions.filter { $0.mealID == meal.id }
            let matching = contributions.first { $0.revision == meal.revision }
            if contributions.contains(where: { $0.revision != meal.revision }) {
                hasPendingRevision = true
            }

            if let matching {
                let expectedNutrients = DietarySampleReference.expectedNutrients(for: meal)
                if health.currentOwnedRevisions[meal.id] != meal.revision
                    || matching.observedNutrients != expectedNutrients
                    || expectedNutrients.contains(where: { matching.sampleCounts[$0] != 1 }) {
                    hasPendingRevision = true
                }
                add(
                    mergedValues(
                        for: meal,
                        contribution: matching,
                        expectedNutrients: expectedNutrients
                    ),
                    to: &values
                )
            } else {
                add(meal.nutrition, to: &values)
                hasPendingRevision = true
            }
        }

        return DailyNutrition(
            values: values,
            provenance: hasPendingRevision ? .healthKitPlusPending : .healthKit,
            goal: goal
        )
    }

    private static func mergedValues(
        for meal: Meal,
        contribution: DietaryOwnedContribution,
        expectedNutrients: Set<DietaryNutrient>
    ) -> NutritionValues {
        var values = meal.nutrition
        if usesHealthValue(.energy, from: contribution, expectedNutrients: expectedNutrients) {
            let healthBest = contribution.values.caloriesBest
            values.caloriesBest = healthBest
            values.caloriesLower = offset(
                healthBest,
                localBound: meal.nutrition.caloriesLower,
                localBest: meal.nutrition.caloriesBest
            )
            values.caloriesUpper = offset(
                healthBest,
                localBound: meal.nutrition.caloriesUpper,
                localBest: meal.nutrition.caloriesBest
            )
        }
        if usesHealthValue(.protein, from: contribution, expectedNutrients: expectedNutrients) {
            values.proteinGrams = contribution.values.proteinGrams
        }
        if usesHealthValue(.carbohydrate, from: contribution, expectedNutrients: expectedNutrients) {
            values.carbohydrateGrams = contribution.values.carbohydrateGrams
        }
        if usesHealthValue(.fat, from: contribution, expectedNutrients: expectedNutrients) {
            values.fatGrams = contribution.values.fatGrams
        }
        if usesHealthValue(.fibre, from: contribution, expectedNutrients: expectedNutrients) {
            values.fibreGrams = contribution.values.fibreGrams
        }
        return values
    }

    private static func usesHealthValue(
        _ nutrient: DietaryNutrient,
        from contribution: DietaryOwnedContribution,
        expectedNutrients: Set<DietaryNutrient>
    ) -> Bool {
        expectedNutrients.contains(nutrient) && contribution.sampleCounts[nutrient] == 1
    }

    private static func offset(_ value: Int, localBound: Int, localBest: Int) -> Int {
        clampedAdd(value, clampedSubtract(localBound, localBest))
    }

    private static func total(_ meals: [Meal]) -> NutritionValues {
        meals
            .filter(isIncluded)
            .reduce(into: NutritionValues.zero) { total, meal in
                add(meal.nutrition, to: &total)
            }
    }

    private static func isIncluded(_ meal: Meal) -> Bool {
        meal.status == .confirmed || meal.status == .healthKitFailed
    }

    private static func add(_ value: NutritionValues, to total: inout NutritionValues) {
        total.caloriesBest = clampedAdd(total.caloriesBest, value.caloriesBest)
        total.caloriesLower = clampedAdd(total.caloriesLower, value.caloriesLower)
        total.caloriesUpper = clampedAdd(total.caloriesUpper, value.caloriesUpper)
        total.proteinGrams += value.proteinGrams
        total.carbohydrateGrams += value.carbohydrateGrams
        total.fatGrams += value.fatGrams
        total.fibreGrams += value.fibreGrams
    }

    private static func subtract(_ value: NutritionValues, from total: inout NutritionValues) {
        total.caloriesBest = clampedSubtract(total.caloriesBest, value.caloriesBest)
        total.caloriesLower = clampedSubtract(total.caloriesLower, value.caloriesLower)
        total.caloriesUpper = clampedSubtract(total.caloriesUpper, value.caloriesUpper)
        total.proteinGrams -= value.proteinGrams
        total.carbohydrateGrams -= value.carbohydrateGrams
        total.fatGrams -= value.fatGrams
        total.fibreGrams -= value.fibreGrams
    }

    private static func clampedAdd(_ lhs: Int, _ rhs: Int) -> Int {
        let (value, overflow) = lhs.addingReportingOverflow(rhs)
        guard overflow else { return value }
        return rhs >= 0 ? Int.max : Int.min
    }

    private static func clampedSubtract(_ lhs: Int, _ rhs: Int) -> Int {
        let (value, overflow) = lhs.subtractingReportingOverflow(rhs)
        guard overflow else { return value }
        return rhs >= 0 ? Int.min : Int.max
    }
}
