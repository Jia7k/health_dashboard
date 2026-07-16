import Foundation
import SwiftData

@Model
final class PendingMealDraftEntity {
    @Attribute(.unique) var draftID: String
    var requestID: String
    var mealTimestamp: Date
    var note: String?
    @Attribute(.externalStorage) var sanitizedJPEG: Data
    var estimateData: Data?
    var stateRawValue: String
    var lastPublicErrorCode: String?
    var createdAt: Date
    var updatedAt: Date

    init(draft: PendingMealDraft, estimateData: Data?) {
        draftID = draft.id.uuidString.lowercased()
        requestID = draft.requestId.uuidString.lowercased()
        mealTimestamp = draft.mealTimestamp
        note = draft.note
        sanitizedJPEG = draft.sanitizedJPEG
        self.estimateData = estimateData
        stateRawValue = draft.state.rawValue
        lastPublicErrorCode = draft.lastPublicErrorCode
        createdAt = draft.createdAt
        updatedAt = draft.updatedAt
    }

    func update(draft: PendingMealDraft, estimateData: Data?) {
        draftID = draft.id.uuidString.lowercased()
        requestID = draft.requestId.uuidString.lowercased()
        mealTimestamp = draft.mealTimestamp
        note = draft.note
        sanitizedJPEG = draft.sanitizedJPEG
        self.estimateData = estimateData
        stateRawValue = draft.state.rawValue
        lastPublicErrorCode = draft.lastPublicErrorCode
        createdAt = draft.createdAt
        updatedAt = draft.updatedAt
    }
}

@Model
final class StoredMealItem {
    var id: String
    var position: Int
    var name: String
    var amount: Double
    var unit: String
    var nutrition: NutritionValues
    var uncertaintyNote: String?
    var meal: StoredMeal?

    init(_ item: MealItem, position: Int) {
        id = item.id.uuidString
        self.position = position
        name = item.name
        amount = item.amount
        unit = item.unit
        nutrition = item.nutrition
        uncertaintyNote = item.uncertaintyNote
        meal = nil
    }

    func update(with item: MealItem, position: Int) {
        id = item.id.uuidString
        self.position = position
        name = item.name
        amount = item.amount
        unit = item.unit
        nutrition = item.nutrition
        uncertaintyNote = item.uncertaintyNote
    }

    func domainItem() throws -> MealItem {
        guard let id = UUID(uuidString: id) else {
            throw MealStoreError.invalidStoredMeal
        }
        return MealItem(
            id: id,
            name: name,
            amount: amount,
            unit: unit,
            nutrition: nutrition,
            uncertaintyNote: uncertaintyNote
        )
    }
}

@Model
final class StoredMeal {
    @Attribute(.unique) var id: String
    var capturedAt: Date
    var mealDate: String
    var name: String
    var note: String?
    var source: String
    var status: String
    var nutrition: NutritionValues
    var confidence: String?
    var assumptions: [String]
    var clarificationAnswer: String?
    @Relationship(deleteRule: .cascade, inverse: \StoredMealItem.meal)
    var items: [StoredMealItem]
    var revision: Int
    var lastReconciledRevision: Int?
    var healthKitSampleIDs: [String]
    var lastHealthKitError: String?
    var updatedAt: Date
    var deletedAt: Date?

    init(_ meal: Meal) {
        id = meal.id.uuidString
        capturedAt = meal.capturedAt
        mealDate = meal.mealDate
        name = meal.name
        note = meal.note
        source = meal.source.rawValue
        status = meal.status.rawValue
        nutrition = meal.nutrition
        confidence = meal.confidence
        assumptions = meal.assumptions
        clarificationAnswer = meal.clarificationAnswer
        items = meal.items.enumerated().map { StoredMealItem($0.element, position: $0.offset) }
        revision = meal.revision
        lastReconciledRevision = meal.lastReconciledRevision
        healthKitSampleIDs = meal.healthKitSampleIDs.map(\.uuidString)
        lastHealthKitError = meal.lastHealthKitError
        updatedAt = meal.updatedAt
        deletedAt = meal.deletedAt
        for item in items {
            item.meal = self
        }
    }

    func update(with meal: Meal, revision: Int, context: ModelContext) {
        capturedAt = meal.capturedAt
        mealDate = meal.mealDate
        name = meal.name
        note = meal.note
        source = meal.source.rawValue
        status = meal.status.rawValue
        nutrition = meal.nutrition
        confidence = meal.confidence
        assumptions = meal.assumptions
        clarificationAnswer = meal.clarificationAnswer
        self.revision = revision
        lastReconciledRevision = meal.lastReconciledRevision
        healthKitSampleIDs = meal.healthKitSampleIDs.map(\.uuidString)
        lastHealthKitError = meal.lastHealthKitError
        updatedAt = meal.updatedAt
        deletedAt = meal.deletedAt

        var availableItems = Dictionary(grouping: items, by: \.id)
        let updatedItems = meal.items.enumerated().map { position, item in
            let itemID = item.id.uuidString
            let storedItem: StoredMealItem
            if var matches = availableItems[itemID], let existing = matches.first {
                matches.removeFirst()
                availableItems[itemID] = matches
                existing.update(with: item, position: position)
                storedItem = existing
            } else {
                storedItem = StoredMealItem(item, position: position)
            }
            storedItem.meal = self
            return storedItem
        }
        let removedItems = availableItems.values.flatMap { $0 }
        items = updatedItems
        for item in removedItems {
            context.delete(item)
        }
    }

    func domainMeal() throws -> Meal {
        guard
            let id = UUID(uuidString: id),
            let source = MealSource(rawValue: source),
            let status = MealStatus(rawValue: status)
        else {
            throw MealStoreError.invalidStoredMeal
        }
        let sampleIDs = try healthKitSampleIDs.map { value in
            guard let id = UUID(uuidString: value) else {
                throw MealStoreError.invalidStoredMeal
            }
            return id
        }
        let items = try items
            .sorted {
                if $0.position != $1.position { return $0.position < $1.position }
                return $0.id < $1.id
            }
            .map { try $0.domainItem() }
        return Meal(
            id: id,
            capturedAt: capturedAt,
            mealDate: mealDate,
            name: name,
            note: note,
            source: source,
            status: status,
            nutrition: nutrition,
            confidence: confidence,
            assumptions: assumptions,
            clarificationAnswer: clarificationAnswer,
            items: items,
            revision: revision,
            lastReconciledRevision: lastReconciledRevision,
            healthKitSampleIDs: sampleIDs,
            lastHealthKitError: lastHealthKitError,
            updatedAt: updatedAt,
            deletedAt: deletedAt
        )
    }
}

enum MealStoreError: Error, Equatable {
    case mealNotFound
    case invalidStoredMeal
    case revisionChanged
}

protocol ModelContextSaving: AnyObject {
    @MainActor
    func save(_ context: ModelContext) throws
}

final class SwiftDataModelContextSaver: ModelContextSaving {
    @MainActor
    func save(_ context: ModelContext) throws {
        try context.save()
    }
}

enum PendingMealDraftStoreError: Error, Equatable {
    case multipleDrafts
    case invalidIdentifier
    case invalidState
    case invalidTimestamp
    case invalidNote
    case invalidJPEG
    case invalidEstimate
    case invalidPublicErrorCode

    var isStoredDataCorruption: Bool { true }
}

private struct PersistedMealReview: Codable {
    static let currentVersion = 1

    let version: Int
    let estimate: MealEstimate
    let nutritionOverride: NutritionValues?

    init(estimate: MealEstimate, nutritionOverride: NutritionValues?) {
        version = Self.currentVersion
        self.estimate = estimate
        self.nutritionOverride = nutritionOverride
    }
}

private struct PersistedMealReviewVersionProbe: Decodable {
    let containsVersion: Bool

    private enum CodingKeys: String, CodingKey {
        case version
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        containsVersion = container.contains(.version)
    }
}

@MainActor
final class SwiftDataPendingMealDraftStore: PendingMealDraftStoring {
    private let container: ModelContainer
    private let context: ModelContext
    private let saver: any ModelContextSaving
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    init(
        container: ModelContainer,
        saver: any ModelContextSaving = SwiftDataModelContextSaver()
    ) {
        self.container = container
        context = container.mainContext
        self.saver = saver
        encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        decoder = JSONDecoder()
    }

    func load() throws -> PendingMealDraft? {
        let entities = try context.fetch(FetchDescriptor<PendingMealDraftEntity>())
        guard entities.count <= 1 else { throw PendingMealDraftStoreError.multipleDrafts }
        guard let entity = entities.first else { return nil }
        var draft = try decoded(entity)
        if draft.state == .uploading {
            draft.state = .captured
            draft.lastPublicErrorCode = nil
            entity.stateRawValue = PendingMealDraftState.captured.rawValue
            entity.lastPublicErrorCode = nil
            try saveContext()
        }
        return draft
    }

    func save(_ draft: PendingMealDraft) throws {
        do {
            try PendingMealDraftValidator.validate(draft)
        } catch {
            throw mappedValidationError(error)
        }
        let estimateData: Data?
        do {
            if let estimate = draft.estimate {
                estimateData = try encoder.encode(PersistedMealReview(
                    estimate: estimate,
                    nutritionOverride: draft.nutritionOverride
                ))
            } else {
                estimateData = nil
            }
        } catch {
            throw PendingMealDraftStoreError.invalidEstimate
        }

        let entities = try context.fetch(FetchDescriptor<PendingMealDraftEntity>())
        guard entities.count <= 1 else { throw PendingMealDraftStoreError.multipleDrafts }
        if let entity = entities.first {
            entity.update(draft: draft, estimateData: estimateData)
        } else {
            context.insert(PendingMealDraftEntity(draft: draft, estimateData: estimateData))
        }
        try saveContext()
    }

    func delete() throws {
        let entities = try context.fetch(FetchDescriptor<PendingMealDraftEntity>())
        guard !entities.isEmpty else { return }
        for entity in entities {
            entity.sanitizedJPEG.removeAll(keepingCapacity: false)
            entity.estimateData = nil
            context.delete(entity)
        }
        try saveContext()
    }

    private func decoded(_ entity: PendingMealDraftEntity) throws -> PendingMealDraft {
        guard let id = canonicalUUID(entity.draftID),
              let requestID = canonicalUUID(entity.requestID) else {
            throw PendingMealDraftStoreError.invalidIdentifier
        }
        guard let state = PendingMealDraftState(rawValue: entity.stateRawValue) else {
            throw PendingMealDraftStoreError.invalidState
        }

        let review: (estimate: MealEstimate, nutritionOverride: NutritionValues?)?
        do {
            review = try entity.estimateData.map(decodeReview)
        } catch {
            throw PendingMealDraftStoreError.invalidEstimate
        }
        let draft = PendingMealDraft(
            id: id,
            requestId: requestID,
            mealTimestamp: entity.mealTimestamp,
            note: entity.note,
            sanitizedJPEG: entity.sanitizedJPEG,
            estimate: review?.estimate,
            nutritionOverride: review?.nutritionOverride,
            state: state,
            lastPublicErrorCode: entity.lastPublicErrorCode,
            createdAt: entity.createdAt,
            updatedAt: entity.updatedAt
        )
        do {
            try PendingMealDraftValidator.validate(draft)
            return draft
        } catch {
            throw mappedValidationError(error)
        }
    }

    private func decodeReview(
        _ data: Data
    ) throws -> (estimate: MealEstimate, nutritionOverride: NutritionValues?) {
        let probe: PersistedMealReviewVersionProbe
        do {
            probe = try decoder.decode(PersistedMealReviewVersionProbe.self, from: data)
        } catch {
            throw PendingMealDraftStoreError.invalidEstimate
        }
        if probe.containsVersion {
            guard let persisted = try? decoder.decode(PersistedMealReview.self, from: data),
                  persisted.version == PersistedMealReview.currentVersion else {
                throw PendingMealDraftStoreError.invalidEstimate
            }
            return (persisted.estimate, persisted.nutritionOverride)
        }
        do {
            return (try decoder.decode(MealEstimate.self, from: data), nil)
        } catch {
            throw PendingMealDraftStoreError.invalidEstimate
        }
    }

    private func canonicalUUID(_ value: String) -> UUID? {
        guard let id = UUID(uuidString: value), value == id.uuidString.lowercased() else {
            return nil
        }
        return id
    }

    private func mappedValidationError(_ error: Error) -> PendingMealDraftStoreError {
        switch error as? PendingMealDraftValidationError {
        case .invalidTimestamp: .invalidTimestamp
        case .invalidNote: .invalidNote
        case .invalidJPEG: .invalidJPEG
        case .invalidEstimate: .invalidEstimate
        case .invalidState: .invalidState
        case .invalidPublicErrorCode: .invalidPublicErrorCode
        case nil: .invalidEstimate
        }
    }

    private func saveContext() throws {
        do {
            try saver.save(context)
        } catch {
            context.rollback()
            throw error
        }
    }
}

enum MealDraftConfirmationError: Error, Equatable {
    case draftNotFound
    case invalidDraftState
    case invalidMealTimestamp
    case storedStateConflict
}

@MainActor
final class MealDraftConfirmationService {
    private let container: ModelContainer
    private let context: ModelContext
    private let saver: any ModelContextSaving
    private let now: () -> Date
    private let timeZone: () -> TimeZone

    init(
        container: ModelContainer,
        saver: any ModelContextSaving = SwiftDataModelContextSaver(),
        now: @escaping () -> Date = { Date() },
        timeZone: @escaping () -> TimeZone = { .current }
    ) {
        self.container = container
        context = container.mainContext
        self.saver = saver
        self.now = now
        self.timeZone = timeZone
    }

    func confirm(
        draftID: UUID,
        reviewedEstimate: ReviewedMealEstimate,
        mealTimestamp: Date,
        note: String?
    ) throws -> Meal {
        try confirm(
            draftID: draftID,
            mealTimestamp: mealTimestamp
        ) { _ in
            (reviewedEstimate, note)
        }
    }

    func confirm(
        draftID: UUID,
        reviewedEstimate: MealEstimate,
        mealTimestamp: Date
    ) throws -> Meal {
        try confirm(
            draftID: draftID,
            mealTimestamp: mealTimestamp
        ) { draft in
            (
                ReviewedMealEstimate(
                    estimate: reviewedEstimate,
                    nutritionOverride: draft.nutritionOverride
                ),
                draft.note
            )
        }
    }

    private func confirm(
        draftID: UUID,
        mealTimestamp: Date,
        review: (PendingMealDraft) -> (
            reviewedEstimate: ReviewedMealEstimate,
            note: String?
        )
    ) throws -> Meal {
        let mealID = draftID.uuidString
        let storedMeals = try context.fetch(FetchDescriptor<StoredMeal>())
        if let existing = storedMeals.first(where: { $0.id == mealID }) {
            return try existing.domainMeal()
        }

        let draftIDString = draftID.uuidString.lowercased()
        let matchingDrafts = try context.fetch(FetchDescriptor<PendingMealDraftEntity>())
            .filter { $0.draftID == draftIDString }
        guard matchingDrafts.count <= 1 else {
            throw MealDraftConfirmationError.storedStateConflict
        }
        guard let entity = matchingDrafts.first else {
            throw MealDraftConfirmationError.draftNotFound
        }
        let store = SwiftDataPendingMealDraftStore(container: container)
        guard let draft = try store.load(), draft.id == draftID else {
            throw MealDraftConfirmationError.draftNotFound
        }
        guard draft.state == .needsReview else {
            throw MealDraftConfirmationError.invalidDraftState
        }
        let timestamp = mealTimestamp.timeIntervalSinceReferenceDate
        guard timestamp.isFinite else {
            throw MealDraftConfirmationError.invalidMealTimestamp
        }

        let input = review(draft)
        let reviewed = try ReviewedMealEstimateValidator.recalculated(
            input.reviewedEstimate
        )
        guard reviewed.estimate.requestId == draft.requestId else {
            throw PendingMealDraftStoreError.invalidEstimate
        }
        let normalizedNote: String?
        if let note = input.note {
            guard note.unicodeScalars.count <= MealCaptureNote.maximumUnicodeScalars else {
                throw PendingMealDraftStoreError.invalidNote
            }
            let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
            normalizedNote = trimmed.isEmpty ? nil : trimmed
        } else {
            normalizedNote = nil
        }
        let confirmedAt = now()
        let meal = reviewed.reviewedMeal(
            id: draft.id,
            capturedAt: mealTimestamp,
            mealDate: Self.localDate(mealTimestamp, timeZone: timeZone()),
            note: normalizedNote,
            clarificationAnswer: reviewed.estimate.clarification?.selectedAnswer,
            updatedAt: confirmedAt
        )
        try meal.validate()

        context.insert(StoredMeal(meal))
        entity.sanitizedJPEG.removeAll(keepingCapacity: false)
        entity.estimateData = nil
        context.delete(entity)
        do {
            try saver.save(context)
        } catch {
            context.rollback()
            throw error
        }
        return meal
    }

    private static func localDate(_ date: Date, timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        return String(
            format: "%04d-%02d-%02d",
            components.year ?? 0,
            components.month ?? 0,
            components.day ?? 0
        )
    }
}

@MainActor
protocol MealStoring: AnyObject {
    func allMeals() throws -> [Meal]
    func meals(on date: String) throws -> [Meal]
    func meal(id: UUID) throws -> Meal?
    func save(_ meal: Meal) throws
    func markDeleted(id: UUID, at date: Date) throws
    func tombstones() throws -> [Meal]
    func pendingHealthKitMeals() throws -> [Meal]
    func markHealthKitSynced(
        mealID: UUID,
        revision: Int,
        references: [DietarySampleReference]
    ) throws
    func markHealthKitFailed(mealID: UUID, revision: Int, message: String) throws
}

@MainActor
final class SwiftDataMealStore: MealStoring {
    private let container: ModelContainer
    private let context: ModelContext

    init(container: ModelContainer) {
        self.container = container
        context = container.mainContext
    }

    func allMeals() throws -> [Meal] {
        try context.fetch(FetchDescriptor<StoredMeal>())
            .filter { $0.status != MealStatus.deleted.rawValue }
            .map { try $0.domainMeal() }
            .sorted {
                if $0.capturedAt != $1.capturedAt { return $0.capturedAt > $1.capturedAt }
                return $0.id.uuidString < $1.id.uuidString
            }
    }

    func meals(on date: String) throws -> [Meal] {
        try context.fetch(FetchDescriptor<StoredMeal>())
            .filter { $0.mealDate == date && $0.status != MealStatus.deleted.rawValue }
            .map { try $0.domainMeal() }
            .sorted {
                if $0.capturedAt != $1.capturedAt { return $0.capturedAt < $1.capturedAt }
                return $0.id.uuidString < $1.id.uuidString
            }
    }

    func meal(id: UUID) throws -> Meal? {
        try storedMeal(id: id)?.domainMeal()
    }

    func save(_ meal: Meal) throws {
        try meal.validate()
        if let stored = try storedMeal(id: meal.id) {
            let nextRevision = max(meal.revision, stored.revision + 1)
            stored.update(with: meal, revision: nextRevision, context: context)
        } else {
            context.insert(StoredMeal(meal))
        }
        try saveContext()
    }

    func markDeleted(id: UUID, at date: Date) throws {
        guard let stored = try storedMeal(id: id) else {
            throw MealStoreError.mealNotFound
        }
        stored.status = MealStatus.deleted.rawValue
        stored.deletedAt = date
        stored.updatedAt = date
        stored.revision += 1
        try saveContext()
    }

    func tombstones() throws -> [Meal] {
        try context.fetch(FetchDescriptor<StoredMeal>())
            .filter { $0.status == MealStatus.deleted.rawValue }
            .map { try $0.domainMeal() }
            .sorted {
                if $0.mealDate != $1.mealDate { return $0.mealDate > $1.mealDate }
                if $0.capturedAt != $1.capturedAt { return $0.capturedAt > $1.capturedAt }
                return $0.id.uuidString < $1.id.uuidString
            }
    }

    func pendingHealthKitMeals() throws -> [Meal] {
        try context.fetch(FetchDescriptor<StoredMeal>())
            .map { try $0.domainMeal() }
            .filter {
                ($0.status == .confirmed || $0.status == .healthKitFailed || $0.status == .deleted)
                    && $0.lastReconciledRevision != $0.revision
            }
            .sorted {
                if $0.capturedAt != $1.capturedAt { return $0.capturedAt < $1.capturedAt }
                return $0.id.uuidString < $1.id.uuidString
            }
    }

    func markHealthKitSynced(
        mealID: UUID,
        revision: Int,
        references: [DietarySampleReference]
    ) throws {
        guard let stored = try storedMeal(id: mealID) else {
            throw MealStoreError.mealNotFound
        }
        guard stored.revision == revision else {
            throw MealStoreError.revisionChanged
        }

        stored.lastReconciledRevision = revision
        stored.healthKitSampleIDs = references.map { $0.sampleID.uuidString }
        stored.lastHealthKitError = nil
        if stored.status != MealStatus.deleted.rawValue {
            stored.status = MealStatus.confirmed.rawValue
        }
        try saveContext()
    }

    func markHealthKitFailed(mealID: UUID, revision: Int, message: String) throws {
        guard let stored = try storedMeal(id: mealID) else {
            throw MealStoreError.mealNotFound
        }
        guard stored.revision == revision else {
            throw MealStoreError.revisionChanged
        }

        stored.lastHealthKitError = message
        if stored.status != MealStatus.deleted.rawValue {
            stored.status = MealStatus.healthKitFailed.rawValue
        }
        try saveContext()
    }

    private func storedMeal(id: UUID) throws -> StoredMeal? {
        let mealID = id.uuidString
        return try context.fetch(FetchDescriptor<StoredMeal>()).first { $0.id == mealID }
    }

    private func saveContext() throws {
        do {
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }
}
