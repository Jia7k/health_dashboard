import Foundation

enum DietaryNutrient: String, Codable, CaseIterable, Hashable, Sendable {
    case energy, protein, carbohydrate, fat, fibre
}

struct DietarySampleReference: Codable, Equatable, Sendable {
    let sampleID: UUID
    let nutrient: DietaryNutrient
    let value: Double
    let mealID: UUID?
    let revision: Int?

    static func expectedNutrients(for meal: Meal) -> Set<DietaryNutrient> {
        var nutrients: Set<DietaryNutrient> = [.energy]
        if meal.nutrition.proteinGrams != 0 { nutrients.insert(.protein) }
        if meal.nutrition.carbohydrateGrams != 0 { nutrients.insert(.carbohydrate) }
        if meal.nutrition.fatGrams != 0 { nutrients.insert(.fat) }
        if meal.nutrition.fibreGrams != 0 { nutrients.insert(.fibre) }
        return nutrients
    }
}

struct DietaryHealthSnapshot: Equatable, Sendable {
    let totals: NutritionValues
    let hasAnySamples: Bool
    let currentOwnedRevisions: [UUID: Int]
}

protocol NutritionHealthProviding: Sendable {
    func dietarySnapshot(for date: Date) async throws -> DietaryHealthSnapshot
    func samplesForMeal(id: UUID) async throws -> [DietarySampleReference]
    func saveDietarySamples(for meal: Meal) async throws -> [DietarySampleReference]
    func deleteDietarySamples(_ references: [DietarySampleReference]) async throws
}

enum MealHealthKitReconciliationError: LocalizedError, Equatable {
    case mealNotFound
    case mealNotEligible

    var errorDescription: String? {
        switch self {
        case .mealNotFound:
            return "The meal could not be found."
        case .mealNotEligible:
            return "Only confirmed, failed, or deleted meals can be reconciled."
        }
    }
}

@MainActor
final class MealHealthKitReconciler {
    private let health: any NutritionHealthProviding
    private let store: any MealStoring

    init(health: any NutritionHealthProviding, store: any MealStoring) {
        self.health = health
        self.store = store
    }

    func reconcile(mealID: UUID) async throws {
        guard let meal = try store.meal(id: mealID) else {
            throw MealHealthKitReconciliationError.mealNotFound
        }
        try await reconcile(meal: meal)
    }

    func reconcile(meal: Meal) async throws {
        if meal.status == .deleted {
            try await delete(meal: meal)
            return
        }
        guard meal.status == .confirmed || meal.status == .healthKitFailed else {
            throw MealHealthKitReconciliationError.mealNotEligible
        }

        let existing = try await health.samplesForMeal(id: meal.id)
            .filter { $0.mealID == meal.id }
        let current = existing.filter { $0.revision == meal.revision }
        let expected = DietarySampleReference.expectedNutrients(for: meal)
        let currentNutrients = Set(current.map(\.nutrient))

        if current.count == expected.count, currentNutrients == expected {
            try store.markHealthKitSynced(
                mealID: meal.id,
                revision: meal.revision,
                references: current
            )
            return
        }

        let obsolete = existing.filter { reference in
            guard let revision = reference.revision else { return false }
            return revision <= meal.revision
        }

        do {
            if !obsolete.isEmpty {
                try await health.deleteDietarySamples(obsolete)
            }
            let saved = try await health.saveDietarySamples(for: meal)
            try store.markHealthKitSynced(
                mealID: meal.id,
                revision: meal.revision,
                references: saved
            )
        } catch {
            try? store.markHealthKitFailed(
                mealID: meal.id,
                revision: meal.revision,
                message: error.localizedDescription
            )
            throw error
        }
    }

    func delete(meal: Meal) async throws {
        guard meal.status == .deleted else {
            throw MealHealthKitReconciliationError.mealNotEligible
        }

        do {
            let existing = try await health.samplesForMeal(id: meal.id)
                .filter { $0.mealID == meal.id }
            let deletable = existing.filter { reference in
                guard let revision = reference.revision else { return false }
                return revision <= meal.revision
            }
            if !deletable.isEmpty {
                try await health.deleteDietarySamples(deletable)
            }
            try store.markHealthKitSynced(
                mealID: meal.id,
                revision: meal.revision,
                references: []
            )
        } catch {
            try? store.markHealthKitFailed(
                mealID: meal.id,
                revision: meal.revision,
                message: error.localizedDescription
            )
            throw error
        }
    }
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
