import Foundation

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
            let version = try integerSchemaVersion(from: envelope["schemaVersion"])
            guard version == Self.schemaVersion else {
                throw MealAnalysisError.updateRequired
            }
            try preflight(envelope)

            let dto = try JSONDecoder().decode(EstimateDTO.self, from: data)
            return try validatedEstimate(dto, expectedRequestId: expectedRequestId)
        } catch let error as MealAnalysisError {
            throw error
        } catch {
            throw MealAnalysisError.invalidResponse
        }
    }

    private func integerSchemaVersion(from value: Any?) throws -> Int {
        guard let number = value as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID(),
              number.doubleValue.isFinite,
              number.doubleValue.rounded(.towardZero) == number.doubleValue,
              let version = Int(exactly: number.int64Value) else {
            throw MealAnalysisError.invalidResponse
        }
        return version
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

        let nutrition = recalculateNutrition(items)
        guard validTotals(nutrition) else {
            throw MealAnalysisError.invalidResponse
        }
        var warnings = dto.warnings
        if hasMacroEnergyMismatch(nutrition), !warnings.contains("macroEnergyMismatch") {
            warnings.append("macroEnergyMismatch")
        }

        return MealEstimate(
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

    private func validTotals(_ value: NutritionValues) -> Bool {
        value.caloriesLower >= 0
            && value.caloriesLower <= 10_000
            && value.caloriesBest >= 1
            && value.caloriesBest <= 10_000
            && value.caloriesUpper >= 1
            && value.caloriesUpper <= 10_000
            && value.caloriesLower <= value.caloriesBest
            && value.caloriesBest <= value.caloriesUpper
            && validMacro(value.proteinGrams)
            && validMacro(value.carbohydrateGrams)
            && validMacro(value.fatGrams)
            && validMacro(value.fibreGrams)
    }

    private func recalculateNutrition(_ items: [EstimatedMealItem]) -> NutritionValues {
        items.reduce(
            into: NutritionValues(
                caloriesBest: 0,
                caloriesLower: 0,
                caloriesUpper: 0,
                proteinGrams: 0,
                carbohydrateGrams: 0,
                fatGrams: 0,
                fibreGrams: 0
            )
        ) { totals, item in
            totals = NutritionValues(
                caloriesBest: totals.caloriesBest + item.nutrition.caloriesBest,
                caloriesLower: totals.caloriesLower + item.nutrition.caloriesLower,
                caloriesUpper: totals.caloriesUpper + item.nutrition.caloriesUpper,
                proteinGrams: totals.proteinGrams + item.nutrition.proteinGrams,
                carbohydrateGrams: totals.carbohydrateGrams + item.nutrition.carbohydrateGrams,
                fatGrams: totals.fatGrams + item.nutrition.fatGrams,
                fibreGrams: totals.fibreGrams + item.nutrition.fibreGrams
            )
        }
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
