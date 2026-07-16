import Foundation
import ImageIO
import UniformTypeIdentifiers

enum MealAnalysisError: Error, Equatable, Sendable {
    case invalidEndpoint
    case accessTokenMissing
    case invalidRequest
    case authenticationRequired
    case requestTooLarge
    case rateLimited(retryAfterSeconds: Int?)
    case analysisRefused
    case timedOut
    case unavailable
    case invalidResponse
    case updateRequired
    case analysisAlreadyRunning
}

extension MealAnalysisError: LocalizedError {
    var errorDescription: String? {
        switch self {
        case .invalidEndpoint:
            return "Meal analysis requires a secure connection."
        case .accessTokenMissing:
            return "Meal analysis is not configured."
        case .invalidRequest:
            return "The meal request could not be processed."
        case .authenticationRequired:
            return "Authentication is required."
        case .requestTooLarge:
            return "The meal request is too large."
        case .rateLimited:
            return "Meal analysis is temporarily rate limited."
        case .analysisRefused:
            return "The meal image could not be analyzed."
        case .timedOut:
            return "The meal analysis service timed out."
        case .unavailable:
            return "The meal analysis service is unavailable."
        case .invalidResponse:
            return "The meal analysis result could not be processed."
        case .updateRequired:
            return "Update the app to read this meal analysis result."
        case .analysisAlreadyRunning:
            return "A meal analysis is already running."
        }
    }
}

struct MealAnalysisRequest: Equatable, Sendable {
    let requestId: UUID
    let jpegData: Data
    let note: String?
    let locale: String
    let timeZone: String
    let mealTimestamp: Date
}

enum EstimateConfidence: String, Codable, Sendable {
    case high
    case medium
    case low
}

struct EstimatedMealItem: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    var name: String
    var portionDescription: String
    var nutrition: NutritionValues
    var assumptions: [String]
}

struct MealClarification: Codable, Equatable, Sendable {
    let question: String
    let impactDescription: String
    let options: [String]
    var selectedAnswer: String?
}

struct MealEstimate: Codable, Equatable, Sendable {
    let schemaVersion: Int
    let requestId: UUID
    var mealName: String
    var items: [EstimatedMealItem]
    var nutrition: NutritionValues
    var confidence: EstimateConfidence
    var confidenceReasons: [String]
    var assumptions: [String]
    var clarification: MealClarification?
    var warnings: [String]
}

struct ReviewedMealEstimate: Equatable, Sendable {
    var estimate: MealEstimate
    var nutritionOverride: NutritionValues?

    var effectiveNutrition: NutritionValues {
        nutritionOverride ?? estimate.nutrition
    }

    var usesItemSum: Bool {
        nutritionOverride == nil
    }

    mutating func useItemSum() {
        nutritionOverride = nil
    }
}

enum ReviewedMealEstimateValidationError: Error, Equatable, Sendable {
    case invalidCalories
    case invalidMacros
}

enum ReviewedMealEstimateValidator {
    static func validated(
        _ reviewed: ReviewedMealEstimate
    ) throws -> ReviewedMealEstimate {
        var reviewed = reviewed
        try MealEstimateValidator.validate(reviewed.estimate)
        if let override = reviewed.nutritionOverride {
            try validateOverride(override)
            if override == reviewed.estimate.nutrition {
                reviewed.nutritionOverride = nil
            }
        }
        return reviewed
    }

    static func recalculated(
        _ reviewed: ReviewedMealEstimate
    ) throws -> ReviewedMealEstimate {
        var reviewed = reviewed
        reviewed.estimate = try MealEstimateValidator.recalculated(reviewed.estimate)
        return try validated(reviewed)
    }

    private static func validateOverride(_ value: NutritionValues) throws {
        guard value.caloriesLower >= 0,
              (1...10_000).contains(value.caloriesBest),
              value.caloriesUpper >= 1,
              value.caloriesUpper <= 12_000,
              value.caloriesLower <= value.caloriesBest,
              value.caloriesBest <= value.caloriesUpper else {
            throw ReviewedMealEstimateValidationError.invalidCalories
        }
        guard [
            value.proteinGrams,
            value.carbohydrateGrams,
            value.fatGrams,
            value.fibreGrams
        ].allSatisfy({ $0.isFinite && (0...1_000).contains($0) }) else {
            throw ReviewedMealEstimateValidationError.invalidMacros
        }
    }
}

enum MealAnalysisPublicErrorCode: String, Codable, CaseIterable, Sendable {
    case consentRequired = "consent_required"
    case configurationRequired = "configuration_required"
    case authenticationRequired = "authentication_required"
    case requestTooLarge = "request_too_large"
    case rateLimited = "rate_limited"
    case analysisRefused = "analysis_refused"
    case timedOut = "timed_out"
    case unavailable
    case invalidResponse = "invalid_response"
    case updateRequired = "update_required"
}

enum PendingMealDraftState: String, Codable, CaseIterable, Sendable {
    case captured
    case uploading
    case needsReview
    case failed
}

struct PendingMealDraft: Codable, Equatable, Sendable {
    let id: UUID
    let requestId: UUID
    var mealTimestamp: Date
    var note: String?
    var sanitizedJPEG: Data
    var estimate: MealEstimate?
    var nutritionOverride: NutritionValues? = nil
    var state: PendingMealDraftState
    var lastPublicErrorCode: String?
    let createdAt: Date
    var updatedAt: Date
}

enum MealEstimateValidationError: Error, Equatable, Sendable {
    case invalidSchemaVersion
    case invalidMealName
    case invalidItemCount
    case duplicateItemID
    case invalidItemName(Int)
    case invalidPortion(Int)
    case invalidCalories(Int)
    case invalidMacro(Int)
    case invalidItemAssumptions(Int)
    case invalidTotals
    case invalidConfidenceReasons
    case invalidAssumptions
    case invalidWarnings
    case invalidClarification
}

enum MealEstimateValidator {
    static func validate(_ estimate: MealEstimate) throws {
        guard estimate.schemaVersion == 1 else {
            throw MealEstimateValidationError.invalidSchemaVersion
        }
        guard bounded(estimate.mealName, maximum: 200) else {
            throw MealEstimateValidationError.invalidMealName
        }
        guard (1...30).contains(estimate.items.count) else {
            throw MealEstimateValidationError.invalidItemCount
        }
        guard Set(estimate.items.map(\.id)).count == estimate.items.count else {
            throw MealEstimateValidationError.duplicateItemID
        }

        for (index, item) in estimate.items.enumerated() {
            guard bounded(item.name, maximum: 200) else {
                throw MealEstimateValidationError.invalidItemName(index)
            }
            guard bounded(item.portionDescription, maximum: 500) else {
                throw MealEstimateValidationError.invalidPortion(index)
            }
            guard validCalories(item.nutrition, maximum: 5_000) else {
                throw MealEstimateValidationError.invalidCalories(index)
            }
            guard validMacros(item.nutrition) else {
                throw MealEstimateValidationError.invalidMacro(index)
            }
            guard bounded(item.assumptions, maximumItems: 20, maximumLength: 500) else {
                throw MealEstimateValidationError.invalidItemAssumptions(index)
            }
        }

        guard bounded(
            estimate.confidenceReasons,
            minimumItems: 1,
            maximumItems: 20,
            maximumLength: 500
        ) else {
            throw MealEstimateValidationError.invalidConfidenceReasons
        }
        guard bounded(estimate.assumptions, maximumItems: 20, maximumLength: 500) else {
            throw MealEstimateValidationError.invalidAssumptions
        }
        guard bounded(estimate.warnings, maximumItems: 20, maximumLength: 100) else {
            throw MealEstimateValidationError.invalidWarnings
        }
        guard validClarification(estimate.clarification) else {
            throw MealEstimateValidationError.invalidClarification
        }

        let totals = try totals(for: estimate.items)
        guard totals == estimate.nutrition else {
            throw MealEstimateValidationError.invalidTotals
        }
    }

    static func recalculated(_ estimate: MealEstimate) throws -> MealEstimate {
        var estimate = estimate
        estimate.nutrition = try totals(for: estimate.items)
        try validate(estimate)
        return estimate
    }

    static func totals(for items: [EstimatedMealItem]) throws -> NutritionValues {
        guard (1...30).contains(items.count) else {
            throw MealEstimateValidationError.invalidItemCount
        }
        var totals = NutritionValues.zero
        for (index, item) in items.enumerated() {
            let (best, bestOverflow) = totals.caloriesBest.addingReportingOverflow(
                item.nutrition.caloriesBest
            )
            let (lower, lowerOverflow) = totals.caloriesLower.addingReportingOverflow(
                item.nutrition.caloriesLower
            )
            let (upper, upperOverflow) = totals.caloriesUpper.addingReportingOverflow(
                item.nutrition.caloriesUpper
            )
            guard !bestOverflow, !lowerOverflow, !upperOverflow else {
                throw MealEstimateValidationError.invalidCalories(index)
            }
            totals = NutritionValues(
                caloriesBest: best,
                caloriesLower: lower,
                caloriesUpper: upper,
                proteinGrams: totals.proteinGrams + item.nutrition.proteinGrams,
                carbohydrateGrams: totals.carbohydrateGrams + item.nutrition.carbohydrateGrams,
                fatGrams: totals.fatGrams + item.nutrition.fatGrams,
                fibreGrams: totals.fibreGrams + item.nutrition.fibreGrams
            )
        }
        guard validCalories(totals, maximum: 10_000), validMacros(totals) else {
            throw MealEstimateValidationError.invalidTotals
        }
        return totals
    }

    private static func bounded(_ value: String, maximum: Int) -> Bool {
        let count = value.unicodeScalars.count
        return count >= 1
            && count <= maximum
            && !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private static func bounded(
        _ values: [String],
        minimumItems: Int = 0,
        maximumItems: Int,
        maximumLength: Int
    ) -> Bool {
        (minimumItems...maximumItems).contains(values.count)
            && values.allSatisfy { bounded($0, maximum: maximumLength) }
    }

    private static func validCalories(_ value: NutritionValues, maximum: Int) -> Bool {
        value.caloriesLower >= 0
            && value.caloriesBest >= 1
            && value.caloriesUpper >= 1
            && value.caloriesUpper <= maximum
            && value.caloriesLower <= value.caloriesBest
            && value.caloriesBest <= value.caloriesUpper
    }

    private static func validMacros(_ value: NutritionValues) -> Bool {
        [
            value.proteinGrams,
            value.carbohydrateGrams,
            value.fatGrams,
            value.fibreGrams
        ].allSatisfy { $0.isFinite && (0...1_000).contains($0) }
    }

    private static func validClarification(_ clarification: MealClarification?) -> Bool {
        guard let clarification else { return true }
        guard bounded(clarification.question, maximum: 500),
              bounded(clarification.impactDescription, maximum: 500),
              (2...4).contains(clarification.options.count),
              Set(clarification.options).count == clarification.options.count,
              clarification.options.allSatisfy({ bounded($0, maximum: 200) }) else {
            return false
        }
        guard let selectedAnswer = clarification.selectedAnswer else { return true }
        return clarification.options.contains(selectedAnswer)
    }
}

enum PendingMealDraftValidationError: Error, Equatable, Sendable {
    case invalidTimestamp
    case invalidNote
    case invalidJPEG
    case invalidEstimate
    case invalidState
    case invalidPublicErrorCode
}

enum PendingMealDraftValidator {
    static let maximumJPEGBytes = 2 * 1_024 * 1_024

    static func validate(_ draft: PendingMealDraft) throws {
        _ = try validated(draft)
    }

    static func validated(_ draft: PendingMealDraft) throws -> PendingMealDraft {
        var draft = draft
        let mealTime = draft.mealTimestamp.timeIntervalSinceReferenceDate
        let created = draft.createdAt.timeIntervalSinceReferenceDate
        let updated = draft.updatedAt.timeIntervalSinceReferenceDate
        guard mealTime.isFinite, created.isFinite, updated.isFinite, draft.createdAt <= draft.updatedAt else {
            throw PendingMealDraftValidationError.invalidTimestamp
        }
        if let note = draft.note {
            guard (1...MealCaptureNote.maximumUnicodeScalars).contains(note.unicodeScalars.count),
                  !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw PendingMealDraftValidationError.invalidNote
            }
        }
        guard !draft.sanitizedJPEG.isEmpty,
              draft.sanitizedJPEG.count <= maximumJPEGBytes,
              draft.sanitizedJPEG.starts(with: [0xff, 0xd8, 0xff]),
              draft.sanitizedJPEG.suffix(2) == Data([0xff, 0xd9]),
              isStructurallyValidSanitizedJPEG(draft.sanitizedJPEG) else {
            throw PendingMealDraftValidationError.invalidJPEG
        }

        if let estimate = draft.estimate {
            do {
                let reviewed = try ReviewedMealEstimateValidator.validated(
                    ReviewedMealEstimate(
                        estimate: estimate,
                        nutritionOverride: draft.nutritionOverride
                    )
                )
                draft.estimate = reviewed.estimate
                draft.nutritionOverride = reviewed.nutritionOverride
            } catch {
                throw PendingMealDraftValidationError.invalidEstimate
            }
            guard estimate.requestId == draft.requestId else {
                throw PendingMealDraftValidationError.invalidEstimate
            }
        } else if draft.nutritionOverride != nil {
            throw PendingMealDraftValidationError.invalidEstimate
        }

        switch draft.state {
        case .captured, .uploading:
            guard draft.estimate == nil,
                  draft.nutritionOverride == nil,
                  draft.lastPublicErrorCode == nil else {
                throw PendingMealDraftValidationError.invalidState
            }
        case .needsReview:
            guard draft.estimate != nil, draft.lastPublicErrorCode == nil else {
                throw PendingMealDraftValidationError.invalidState
            }
        case .failed:
            guard draft.estimate == nil,
                  draft.nutritionOverride == nil,
                  let code = draft.lastPublicErrorCode,
                  MealAnalysisPublicErrorCode(rawValue: code) != nil else {
                throw PendingMealDraftValidationError.invalidPublicErrorCode
            }
        }
        return draft
    }

    private static func isStructurallyValidSanitizedJPEG(_ data: Data) -> Bool {
        guard let source = CGImageSourceCreateWithData(
            data as CFData,
            [kCGImageSourceShouldCache: false] as CFDictionary
        ),
        CGImageSourceGetCount(source) == 1,
        CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete,
        let type = CGImageSourceGetType(source),
        UTType(type as String)?.conforms(to: .jpeg) == true,
        let properties = CGImageSourceCopyPropertiesAtIndex(
            source,
            0,
            [kCGImageSourceShouldCache: false] as CFDictionary
        ) as? [CFString: Any],
        let width = pixelDimension(properties[kCGImagePropertyPixelWidth]),
        let height = pixelDimension(properties[kCGImagePropertyPixelHeight]),
        width <= 1_600,
        height <= 1_600,
        width <= 2_560_000 / height else {
            return false
        }
        return true
    }

    private static func pixelDimension(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID() else {
            return nil
        }
        let dimension = Int(truncating: number)
        return dimension > 0 && number.compare(NSNumber(value: dimension)) == .orderedSame
            ? dimension
            : nil
    }
}

@MainActor
protocol PendingMealDraftStoring: AnyObject {
    func load() throws -> PendingMealDraft?
    func save(_ draft: PendingMealDraft) throws
    func delete() throws
}

struct StrictMealResponseDecoder {
    private static let schemaVersion = 1
    private static let envelopeKeys: Set<String> = [
        "schemaVersion", "requestId", "mealName", "items", "totals", "confidence",
        "confidenceReasons", "assumptions", "clarification", "warnings"
    ]
    private static let itemKeys: Set<String> = [
        "name", "portionDescription", "calories", "proteinGrams", "carbohydrateGrams",
        "fatGrams", "fibreGrams", "assumptions"
    ]
    private static let totalsKeys: Set<String> = [
        "calories", "proteinGrams", "carbohydrateGrams", "fatGrams", "fibreGrams"
    ]
    private static let calorieKeys: Set<String> = ["lower", "best", "upper"]
    private static let clarificationKeys: Set<String> = ["question", "impactDescription", "options"]
    private static let requestIDExpression = try! NSRegularExpression(
        pattern: "^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$"
    )

    func decode(_ data: Data, expectedRequestId: UUID) throws -> MealEstimate {
        do {
            let object = try JSONSerialization.jsonObject(with: data)
            guard let envelope = object as? [String: Any] else {
                throw MealAnalysisError.invalidResponse
            }
            try preflight(envelope)

            let version = try JSONDecoder()
                .decode(SchemaVersionEnvelope.self, from: data)
                .schemaVersion
            guard version == Self.schemaVersion else {
                throw MealAnalysisError.updateRequired
            }

            let dto = try JSONDecoder().decode(EstimateDTO.self, from: data)
            return try validatedEstimate(dto, expectedRequestId: expectedRequestId)
        } catch let error as MealAnalysisError {
            throw error
        } catch {
            throw MealAnalysisError.invalidResponse
        }
    }

    private struct SchemaVersionEnvelope: Decodable {
        let schemaVersion: Int
    }

    private func preflight(_ envelope: [String: Any]) throws {
        try requireExactKeys(envelope, allowed: Self.envelopeKeys)
        guard let rawItems = envelope["items"] as? [Any] else {
            throw MealAnalysisError.invalidResponse
        }
        for rawItem in rawItems {
            guard let item = rawItem as? [String: Any] else {
                throw MealAnalysisError.invalidResponse
            }
            try requireExactKeys(item, allowed: Self.itemKeys)
            try preflightCalories(item["calories"])
        }

        guard let totals = envelope["totals"] as? [String: Any] else {
            throw MealAnalysisError.invalidResponse
        }
        try requireExactKeys(totals, allowed: Self.totalsKeys)
        try preflightCalories(totals["calories"])

        if !(envelope["clarification"] is NSNull) {
            guard let clarification = envelope["clarification"] as? [String: Any] else {
                throw MealAnalysisError.invalidResponse
            }
            try requireExactKeys(clarification, allowed: Self.clarificationKeys)
        }
    }

    private func preflightCalories(_ rawValue: Any?) throws {
        guard let calories = rawValue as? [String: Any] else {
            throw MealAnalysisError.invalidResponse
        }
        try requireExactKeys(calories, allowed: Self.calorieKeys)
    }

    private func requireExactKeys(_ object: [String: Any], allowed: Set<String>) throws {
        guard Set(object.keys) == allowed else {
            throw MealAnalysisError.invalidResponse
        }
    }

    private func validatedEstimate(_ dto: EstimateDTO, expectedRequestId: UUID) throws -> MealEstimate {
        guard dto.schemaVersion == Self.schemaVersion,
              isValidRequestID(dto.requestId),
              dto.requestId == expectedRequestId.uuidString.lowercased(),
              bounded(dto.mealName, maximum: 200),
              (1...30).contains(dto.items.count),
              let confidence = EstimateConfidence(rawValue: dto.confidence),
              bounded(dto.confidenceReasons, maximumItems: 20, maximumLength: 500),
              bounded(dto.assumptions, maximumItems: 20, maximumLength: 500),
              bounded(dto.warnings, maximumItems: 20, maximumLength: 100),
              validTotals(dto.totals, maximumCalories: 10_000),
              validClarification(dto.clarification) else {
            throw MealAnalysisError.invalidResponse
        }

        var items: [EstimatedMealItem] = []
        items.reserveCapacity(dto.items.count)
        for item in dto.items {
            guard bounded(item.name, maximum: 200),
                  bounded(item.portionDescription, maximum: 500),
                  validCalories(item.calories, maximum: 5_000),
                  validMacro(item.proteinGrams),
                  validMacro(item.carbohydrateGrams),
                  validMacro(item.fatGrams),
                  validMacro(item.fibreGrams),
                  bounded(item.assumptions, maximumItems: 20, maximumLength: 500) else {
                throw MealAnalysisError.invalidResponse
            }
            items.append(EstimatedMealItem(
                id: UUID(),
                name: item.name,
                portionDescription: item.portionDescription,
                nutrition: NutritionValues(
                    caloriesBest: item.calories.best,
                    caloriesLower: item.calories.lower,
                    caloriesUpper: item.calories.upper,
                    proteinGrams: item.proteinGrams,
                    carbohydrateGrams: item.carbohydrateGrams,
                    fatGrams: item.fatGrams,
                    fibreGrams: item.fibreGrams
                ),
                assumptions: item.assumptions
            ))
        }

        let nutrition = try MealEstimateValidator.totals(for: items)
        var warnings = dto.warnings
        if hasMacroEnergyMismatch(nutrition), !warnings.contains("macroEnergyMismatch") {
            warnings.append("macroEnergyMismatch")
        }

        let estimate = MealEstimate(
            schemaVersion: dto.schemaVersion,
            requestId: expectedRequestId,
            mealName: dto.mealName,
            items: items,
            nutrition: nutrition,
            confidence: confidence,
            confidenceReasons: dto.confidenceReasons,
            assumptions: dto.assumptions,
            clarification: dto.clarification.map {
                MealClarification(
                    question: $0.question,
                    impactDescription: $0.impactDescription,
                    options: $0.options,
                    selectedAnswer: nil
                )
            },
            warnings: warnings
        )
        do {
            try MealEstimateValidator.validate(estimate)
            return estimate
        } catch {
            throw MealAnalysisError.invalidResponse
        }
    }

    private func isValidRequestID(_ value: String) -> Bool {
        let range = NSRange(value.startIndex..., in: value)
        return Self.requestIDExpression.firstMatch(in: value, range: range)?.range == range
            && UUID(uuidString: value) != nil
    }

    private func bounded(_ value: String, maximum: Int) -> Bool {
        let count = value.unicodeScalars.count
        return count >= 1 && count <= maximum
    }

    private func bounded(_ values: [String], maximumItems: Int, maximumLength: Int) -> Bool {
        values.count <= maximumItems && values.allSatisfy { bounded($0, maximum: maximumLength) }
    }

    private func validClarification(_ value: ClarificationDTO?) -> Bool {
        guard let value else { return true }
        return bounded(value.question, maximum: 500)
            && bounded(value.impactDescription, maximum: 500)
            && (2...4).contains(value.options.count)
            && value.options.allSatisfy { bounded($0, maximum: 200) }
    }

    private func validCalories(_ value: CaloriesDTO, maximum: Int) -> Bool {
        value.lower >= 0
            && value.lower <= maximum
            && value.best >= 1
            && value.best <= maximum
            && value.upper >= 1
            && value.upper <= maximum
            && value.lower <= value.best
            && value.best <= value.upper
    }

    private func validMacro(_ value: Double) -> Bool {
        value.isFinite && (0...1_000).contains(value)
    }

    private func validTotals(_ value: TotalsDTO, maximumCalories: Int) -> Bool {
        validCalories(value.calories, maximum: maximumCalories)
            && validMacro(value.proteinGrams)
            && validMacro(value.carbohydrateGrams)
            && validMacro(value.fatGrams)
            && validMacro(value.fibreGrams)
    }

    private func hasMacroEnergyMismatch(_ totals: NutritionValues) -> Bool {
        let macroEnergy = (4 * totals.proteinGrams)
            + (4 * totals.carbohydrateGrams)
            + (9 * totals.fatGrams)
        return abs(Double(totals.caloriesBest) - macroEnergy) / Double(totals.caloriesBest) > 0.35
    }
}

private struct EstimateDTO: Decodable {
    let schemaVersion: Int
    let requestId: String
    let mealName: String
    let items: [ItemDTO]
    let totals: TotalsDTO
    let confidence: String
    let confidenceReasons: [String]
    let assumptions: [String]
    let clarification: ClarificationDTO?
    let warnings: [String]
}

private struct ItemDTO: Decodable {
    let name: String
    let portionDescription: String
    let calories: CaloriesDTO
    let proteinGrams: Double
    let carbohydrateGrams: Double
    let fatGrams: Double
    let fibreGrams: Double
    let assumptions: [String]
}

private struct TotalsDTO: Decodable {
    let calories: CaloriesDTO
    let proteinGrams: Double
    let carbohydrateGrams: Double
    let fatGrams: Double
    let fibreGrams: Double
}

private struct CaloriesDTO: Decodable {
    let lower: Int
    let best: Int
    let upper: Int
}

private struct ClarificationDTO: Decodable {
    let question: String
    let impactDescription: String
    let options: [String]
}
