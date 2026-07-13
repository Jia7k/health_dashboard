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
    let ownedContributions: [DietaryOwnedContribution]

    init(
        totals: NutritionValues,
        hasAnySamples: Bool,
        currentOwnedRevisions: [UUID: Int],
        ownedContributions: [DietaryOwnedContribution] = []
    ) {
        self.totals = totals
        self.hasAnySamples = hasAnySamples
        self.currentOwnedRevisions = currentOwnedRevisions
        self.ownedContributions = ownedContributions
    }
}

struct DietaryOwnedContribution: Equatable, Sendable {
    let mealID: UUID
    let revision: Int
    let values: NutritionValues
    let observedNutrients: Set<DietaryNutrient>
    let sampleCounts: [DietaryNutrient: Int]
}

protocol NutritionHealthProviding: Sendable {
    func dietarySnapshot(in interval: DateInterval) async throws -> DietaryHealthSnapshot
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
    private struct GateWaiter {
        let token: UUID
        let continuation: CheckedContinuation<Void, Error>
    }

    private enum AttemptError: Error {
        case stateChanged
    }

    private let health: any NutritionHealthProviding
    private let store: any MealStoring
    private var activeMealIDs: Set<UUID> = []
    private var queuedWaiters: [UUID: [GateWaiter]] = [:]

    init(health: any NutritionHealthProviding, store: any MealStoring) {
        self.health = health
        self.store = store
    }

    func reconcile(mealID: UUID) async throws {
        try await serializeAndReconcile(mealID: mealID)
    }

    func reconcile(meal: Meal) async throws {
        try await serializeAndReconcile(mealID: meal.id)
    }

    func delete(meal: Meal) async throws {
        try await serializeAndReconcile(mealID: meal.id)
    }

    private func serializeAndReconcile(mealID: UUID) async throws {
        let token = UUID()
        try await acquireGate(mealID: mealID, token: token)
        defer { releaseGate(mealID: mealID) }
        try Task.checkCancellation()
        try await reconcileLatest(mealID: mealID)
    }

    private func acquireGate(mealID: UUID, token: UUID) async throws {
        if activeMealIDs.insert(mealID).inserted {
            return
        }

        try await withTaskCancellationHandler(operation: {
            try await withCheckedThrowingContinuation { continuation in
                queuedWaiters[mealID, default: []].append(GateWaiter(
                    token: token,
                    continuation: continuation
                ))
                if Task.isCancelled {
                    cancelWaiter(mealID: mealID, token: token)
                }
            }
        }, onCancel: {
            Task { @MainActor [weak self] in
                self?.cancelWaiter(mealID: mealID, token: token)
            }
        })
    }

    private func cancelWaiter(mealID: UUID, token: UUID) {
        guard var waiters = queuedWaiters[mealID],
              let index = waiters.firstIndex(where: { $0.token == token }) else {
            return
        }
        let waiter = waiters.remove(at: index)
        if waiters.isEmpty {
            queuedWaiters.removeValue(forKey: mealID)
        } else {
            queuedWaiters[mealID] = waiters
        }
        waiter.continuation.resume(throwing: CancellationError())
    }

    private func releaseGate(mealID: UUID) {
        guard var waiters = queuedWaiters[mealID], !waiters.isEmpty else {
            queuedWaiters.removeValue(forKey: mealID)
            activeMealIDs.remove(mealID)
            return
        }

        let next = waiters.removeFirst()
        if waiters.isEmpty {
            queuedWaiters.removeValue(forKey: mealID)
        } else {
            queuedWaiters[mealID] = waiters
        }
        next.continuation.resume()
    }

    private func reconcileLatest(mealID: UUID) async throws {
        while true {
            try Task.checkCancellation()
            guard let meal = try store.meal(id: mealID) else {
                throw MealHealthKitReconciliationError.mealNotFound
            }
            guard meal.status == .confirmed
                    || meal.status == .healthKitFailed
                    || meal.status == .deleted else {
                throw MealHealthKitReconciliationError.mealNotEligible
            }

            do {
                try await reconcileAttempt(meal: meal)
                return
            } catch AttemptError.stateChanged {
                continue
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                guard try isCurrent(meal) else { continue }
                try? store.markHealthKitFailed(
                    mealID: meal.id,
                    revision: meal.revision,
                    message: error.localizedDescription
                )
                throw error
            }
        }
    }

    private func reconcileAttempt(meal: Meal) async throws {
        let existing = try await health.samplesForMeal(id: meal.id)
            .filter { $0.mealID == meal.id }
        try requireCurrent(meal)

        if meal.status == .deleted {
            let deletable = existing.filter { reference in
                guard let revision = reference.revision else { return false }
                return revision <= meal.revision
            }
            if !deletable.isEmpty {
                try requireCurrent(meal)
                try await health.deleteDietarySamples(deletable)
                try requireCurrent(meal)
            }
            try store.markHealthKitSynced(
                mealID: meal.id,
                revision: meal.revision,
                references: []
            )
            return
        }

        let current = existing.filter { $0.revision == meal.revision }
        let expected = DietarySampleReference.expectedNutrients(for: meal)
        if current.count == expected.count, Set(current.map(\.nutrient)) == expected {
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
        if !obsolete.isEmpty {
            try requireCurrent(meal)
            try await health.deleteDietarySamples(obsolete)
            try requireCurrent(meal)
        }

        try requireCurrent(meal)
        let saved = try await health.saveDietarySamples(for: meal)
        try requireCurrent(meal)
        try store.markHealthKitSynced(
            mealID: meal.id,
            revision: meal.revision,
            references: saved
        )
    }

    private func requireCurrent(_ meal: Meal) throws {
        guard try isCurrent(meal) else {
            throw AttemptError.stateChanged
        }
    }

    private func isCurrent(_ meal: Meal) throws -> Bool {
        guard let current = try store.meal(id: meal.id) else {
            throw MealHealthKitReconciliationError.mealNotFound
        }
        return current.revision == meal.revision && current.status == meal.status
    }
}

enum DietarySnapshotAggregationError: Error, Equatable, Sendable {
    case nonFiniteSample
    case nonFiniteTotal
    case energyOutOfRange
}

enum DietarySnapshotAggregator {
    private struct OwnedRevision: Hashable {
        let mealID: UUID
        let revision: Int
    }

    static func snapshot(from references: [DietarySampleReference]) throws -> DietaryHealthSnapshot {
        var energy = 0.0
        var totals = NutritionValues.zero
        var revisions: [UUID: Int] = [:]
        var ownedEnergy: [OwnedRevision: Double] = [:]
        var ownedValues: [OwnedRevision: NutritionValues] = [:]
        var observedNutrients: [OwnedRevision: Set<DietaryNutrient>] = [:]
        var sampleCounts: [OwnedRevision: [DietaryNutrient: Int]] = [:]

        for reference in references {
            guard reference.value.isFinite else {
                throw DietarySnapshotAggregationError.nonFiniteSample
            }

            let ownedRevision = ownedRevision(for: reference)
            if let ownedRevision {
                observedNutrients[ownedRevision, default: []].insert(reference.nutrient)
                sampleCounts[ownedRevision, default: [:]][reference.nutrient, default: 0] += 1
            }

            switch reference.nutrient {
            case .energy:
                energy = try adding(reference.value, to: energy)
                if let mealID = reference.mealID, let revision = reference.revision, revision >= 1 {
                    revisions[mealID] = max(revisions[mealID] ?? revision, revision)
                }
                if let ownedRevision {
                    ownedEnergy[ownedRevision] = try adding(
                        reference.value,
                        to: ownedEnergy[ownedRevision] ?? 0
                    )
                }
            case .protein:
                totals.proteinGrams = try adding(reference.value, to: totals.proteinGrams)
                try add(reference.value, nutrient: .protein, for: ownedRevision, to: &ownedValues)
            case .carbohydrate:
                totals.carbohydrateGrams = try adding(reference.value, to: totals.carbohydrateGrams)
                try add(reference.value, nutrient: .carbohydrate, for: ownedRevision, to: &ownedValues)
            case .fat:
                totals.fatGrams = try adding(reference.value, to: totals.fatGrams)
                try add(reference.value, nutrient: .fat, for: ownedRevision, to: &ownedValues)
            case .fibre:
                totals.fibreGrams = try adding(reference.value, to: totals.fibreGrams)
                try add(reference.value, nutrient: .fibre, for: ownedRevision, to: &ownedValues)
            }
        }

        let rawCalories = try calories(from: energy)
        totals.caloriesBest = rawCalories
        totals.caloriesLower = rawCalories
        totals.caloriesUpper = rawCalories
        let contributions = try observedNutrients.keys.sorted {
            if $0.mealID != $1.mealID { return $0.mealID.uuidString < $1.mealID.uuidString }
            return $0.revision < $1.revision
        }.map { ownedRevision in
            var values = ownedValues[ownedRevision] ?? .zero
            if observedNutrients[ownedRevision, default: []].contains(.energy) {
                let ownedCalories = try calories(from: ownedEnergy[ownedRevision] ?? 0)
                values.caloriesBest = ownedCalories
                values.caloriesLower = ownedCalories
                values.caloriesUpper = ownedCalories
            }
            return DietaryOwnedContribution(
                mealID: ownedRevision.mealID,
                revision: ownedRevision.revision,
                values: values,
                observedNutrients: observedNutrients[ownedRevision, default: []],
                sampleCounts: sampleCounts[ownedRevision, default: [:]]
            )
        }
        return DietaryHealthSnapshot(
            totals: totals,
            hasAnySamples: !references.isEmpty,
            currentOwnedRevisions: revisions,
            ownedContributions: contributions
        )
    }

    private static func ownedRevision(for reference: DietarySampleReference) -> OwnedRevision? {
        guard let mealID = reference.mealID,
              let revision = reference.revision,
              revision >= 1 else {
            return nil
        }
        return OwnedRevision(mealID: mealID, revision: revision)
    }

    private static func add(
        _ value: Double,
        nutrient: DietaryNutrient,
        for ownedRevision: OwnedRevision?,
        to values: inout [OwnedRevision: NutritionValues]
    ) throws {
        guard let ownedRevision else { return }
        var contribution = values[ownedRevision] ?? .zero
        switch nutrient {
        case .energy:
            break
        case .protein:
            contribution.proteinGrams = try adding(value, to: contribution.proteinGrams)
        case .carbohydrate:
            contribution.carbohydrateGrams = try adding(value, to: contribution.carbohydrateGrams)
        case .fat:
            contribution.fatGrams = try adding(value, to: contribution.fatGrams)
        case .fibre:
            contribution.fibreGrams = try adding(value, to: contribution.fibreGrams)
        }
        values[ownedRevision] = contribution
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
        case "f", "d":
            // HealthKit round-trips integer metadata as an integral double on device.
            let rawValue = number.doubleValue
            guard rawValue.isFinite,
                  rawValue >= 1,
                  rawValue.rounded(.towardZero) == rawValue else {
                return nil
            }
            return Int(exactly: rawValue)
        default:
            return nil
        }
    }
}
