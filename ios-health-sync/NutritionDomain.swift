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
        guard nutrition.caloriesLower <= nutrition.caloriesBest,
              nutrition.caloriesBest <= nutrition.caloriesUpper,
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
            guard Self.hasValidMacros(item.nutrition) else {
                throw MealValidationError.invalidMacros
            }
        }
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
        let values = meals
            .filter { $0.status == .confirmed || $0.status == .healthKitFailed }
            .reduce(into: NutritionValues.zero) { total, meal in
                total.caloriesBest += meal.nutrition.caloriesBest
                total.caloriesLower += meal.nutrition.caloriesLower
                total.caloriesUpper += meal.nutrition.caloriesUpper
                total.proteinGrams += meal.nutrition.proteinGrams
                total.carbohydrateGrams += meal.nutrition.carbohydrateGrams
                total.fatGrams += meal.nutrition.fatGrams
                total.fibreGrams += meal.nutrition.fibreGrams
            }
        return DailyNutrition(values: values, provenance: .appMeals, goal: goal)
    }
}
