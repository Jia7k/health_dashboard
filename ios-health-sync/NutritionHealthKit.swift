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

enum DietarySnapshotAggregationError: Error, Equatable, Sendable {
    case nonFiniteSample
    case nonFiniteTotal
    case energyOutOfRange
}

enum DietarySnapshotAggregator {
    static func snapshot(from references: [DietarySampleReference]) throws -> DietaryHealthSnapshot {
        var energy = 0.0
        var totals = NutritionValues.zero
        var revisions: [UUID: Int] = [:]

        for reference in references {
            guard reference.value.isFinite else {
                throw DietarySnapshotAggregationError.nonFiniteSample
            }

            switch reference.nutrient {
            case .energy:
                energy = try adding(reference.value, to: energy)
                if let mealID = reference.mealID, let revision = reference.revision, revision >= 1 {
                    revisions[mealID] = max(revisions[mealID] ?? revision, revision)
                }
            case .protein:
                totals.proteinGrams = try adding(reference.value, to: totals.proteinGrams)
            case .carbohydrate:
                totals.carbohydrateGrams = try adding(reference.value, to: totals.carbohydrateGrams)
            case .fat:
                totals.fatGrams = try adding(reference.value, to: totals.fatGrams)
            case .fibre:
                totals.fibreGrams = try adding(reference.value, to: totals.fibreGrams)
            }
        }

        let calories = try calories(from: energy)
        totals.caloriesBest = calories
        totals.caloriesLower = calories
        totals.caloriesUpper = calories
        return DietaryHealthSnapshot(
            totals: totals,
            hasAnySamples: !references.isEmpty,
            currentOwnedRevisions: revisions
        )
    }

    private static func adding(_ value: Double, to total: Double) throws -> Double {
        let sum = total + value
        guard sum.isFinite else {
            throw DietarySnapshotAggregationError.nonFiniteTotal
        }
        return sum
    }

    private static func calories(from energy: Double) throws -> Int {
        let roundedEnergy = energy.rounded()
        guard roundedEnergy.isFinite else {
            throw DietarySnapshotAggregationError.nonFiniteTotal
        }
        guard let calories = Int(exactly: roundedEnergy) else {
            throw DietarySnapshotAggregationError.energyOutOfRange
        }
        return calories
    }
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

        switch String(cString: number.objCType) {
        case "c", "s", "i", "l", "q":
            let rawValue = number.int64Value
            guard rawValue >= 1 else { return nil }
            return Int(exactly: rawValue)
        case "C", "S", "I", "L", "Q":
            let rawValue = number.uint64Value
            guard rawValue >= 1 else { return nil }
            return Int(exactly: rawValue)
        default:
            return nil
        }
    }
}
