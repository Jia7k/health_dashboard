import Foundation

enum DietaryNutrient: String, Codable, CaseIterable, Sendable {
    case energy, protein, carbohydrate, fat, fibre
}

struct DietarySampleReference: Codable, Equatable, Sendable {
    let sampleID: UUID
    let nutrient: DietaryNutrient
    let value: Double
    let mealID: UUID?
    let revision: Int?
}

struct DietaryHealthSnapshot: Equatable, Sendable {
    let totals: NutritionValues
    let hasAnySamples: Bool
    let currentOwnedRevisions: [UUID: Int]
}

protocol NutritionHealthProviding: Sendable {
    func dietarySnapshot(for date: Date) async throws -> DietaryHealthSnapshot
}

enum NutritionMetadata {
    static let mealID = "com.local.HabitHealthSync.mealID"
    static let revision = "com.local.HabitHealthSync.mealRevision"
    static let source = "com.local.HabitHealthSync.source"

    static func revisionValue(from value: Any?) -> Int? {
        guard let number = value as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID() else {
            return nil
        }
        let rawValue = number.doubleValue
        guard rawValue.isFinite,
              rawValue.rounded(.towardZero) == rawValue,
              rawValue >= 1,
              rawValue < Double(Int.max) else {
            return nil
        }
        return Int(rawValue)
    }
}
