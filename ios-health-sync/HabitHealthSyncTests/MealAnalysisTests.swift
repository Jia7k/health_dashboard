import CoreGraphics
import Darwin
import ImageIO
import SwiftData
import UniformTypeIdentifiers
import XCTest
@testable import HabitHealthSync

final class MealAnalysisTests: XCTestCase {
    override func tearDown() {
        MealAnalysisURLProtocol.reset()
        super.tearDown()
    }

    @MainActor
    func testNativeFocusControllerCyclesAvailableFlashAndSwitchesCamera() {
        var flashChanges: [MealCameraOverlayController.FlashMode] = []
        var cameraChanges: [MealCameraOverlayController.CameraPosition] = []
        let controller = MealCameraOverlayController(
            isFlashAvailable: true,
            canSwitchCamera: true,
            onClose: {},
            onChoosePhoto: {},
            onFlashModeChanged: { flashChanges.append($0) },
            onCameraPositionChanged: { cameraChanges.append($0) },
            onCapture: {}
        )

        controller.cycleFlash()
        controller.cycleFlash()
        controller.cycleFlash()
        controller.switchCamera()
        controller.switchCamera()

        XCTAssertEqual(flashChanges, [.auto, .on, .off])
        XCTAssertEqual(controller.flashMode, .off)
        XCTAssertEqual(cameraChanges, [.front, .rear])
        XCTAssertEqual(controller.cameraPosition, .rear)
    }

    @MainActor
    func testNativeFocusControllerSuppressesSecondCaptureAndUnavailableControls() {
        var captureCount = 0
        var flashCount = 0
        var switchCount = 0
        let controller = MealCameraOverlayController(
            isFlashAvailable: false,
            canSwitchCamera: false,
            onClose: {},
            onChoosePhoto: {},
            onFlashModeChanged: { _ in flashCount += 1 },
            onCameraPositionChanged: { _ in switchCount += 1 },
            onCapture: { captureCount += 1 }
        )

        controller.cycleFlash()
        controller.switchCamera()
        controller.capture()
        controller.capture()

        XCTAssertEqual(flashCount, 0)
        XCTAssertEqual(switchCount, 0)
        XCTAssertEqual(captureCount, 1)
        XCTAssertTrue(controller.isCapturing)
    }

    func testSchemaVersionOneDecodesUnknownVersionRequiresUpdateAndRequestIDMustMatch() throws {
        let decoder = StrictMealResponseDecoder()
        let estimate = try decoder.decode(validEstimateData(), expectedRequestId: requestId)

        XCTAssertEqual(estimate.schemaVersion, 1)
        XCTAssertEqual(estimate.requestId, requestId)
        XCTAssertEqual(estimate.mealName, "Chicken rice")
        XCTAssertEqual(estimate.confidence, .medium)
        XCTAssertEqual(estimate.items.count, 2)
        XCTAssertEqual(Set(estimate.items.map(\.id)).count, 2)

        XCTAssertEqual(
            captureError {
                try decoder.decode(
                    estimateData { $0["schemaVersion"] = 2 },
                    expectedRequestId: requestId
                )
            } as? MealAnalysisError,
            .updateRequired
        )
        XCTAssertEqual(
            captureError {
                try decoder.decode(validEstimateData(), expectedRequestId: UUID())
            } as? MealAnalysisError,
            .invalidResponse
        )
    }

    func testOversizedRawSuccessSchemaVersionFailsClosed() {
        let data = replacingRawJSONInteger(
            in: validEstimateData(),
            field: "schemaVersion",
            existingValue: "1",
            rawValue: "18446744073709551617"
        )

        XCTAssertEqual(
            captureError {
                try StrictMealResponseDecoder().decode(data, expectedRequestId: requestId)
            } as? MealAnalysisError,
            .invalidResponse
        )
    }

    func testTotalsAreRecomputedFromItemsAndMacroMismatchWarningIsDerived() throws {
        let decoder = StrictMealResponseDecoder()
        let estimate = try decoder.decode(validEstimateData(), expectedRequestId: requestId)

        XCTAssertEqual(estimate.nutrition.caloriesLower, 400)
        XCTAssertEqual(estimate.nutrition.caloriesBest, 500)
        XCTAssertEqual(estimate.nutrition.caloriesUpper, 600)
        XCTAssertEqual(estimate.nutrition.proteinGrams, 25)
        XCTAssertEqual(estimate.nutrition.carbohydrateGrams, 65)
        XCTAssertEqual(estimate.nutrition.fatGrams, 13)
        XCTAssertEqual(estimate.nutrition.fibreGrams, 6)
        XCTAssertFalse(estimate.warnings.contains("macroEnergyMismatch"))

        let mismatch = try decoder.decode(
            estimateData { object in
                var items = object["items"] as! [[String: Any]]
                items[0]["calories"] = ["lower": 900, "best": 1_000, "upper": 1_100]
                items[0]["proteinGrams"] = 1.0
                items[0]["carbohydrateGrams"] = 1.0
                items[0]["fatGrams"] = 1.0
                object["items"] = [items[0]]
            },
            expectedRequestId: requestId
        )
        XCTAssertEqual(mismatch.warnings, ["macroEnergyMismatch"])
    }

    func testReviewedEstimateSelectsOverrideWithoutChangingStrictBaseEstimate() throws {
        let estimate = try StrictMealResponseDecoder().decode(
            validEstimateData(),
            expectedRequestId: requestId
        )
        let override = NutritionValues(
            caloriesBest: 620,
            caloriesLower: 500,
            caloriesUpper: 760,
            proteinGrams: 31,
            carbohydrateGrams: 72,
            fatGrams: 18,
            fibreGrams: 8
        )

        let reviewed = try ReviewedMealEstimateValidator.validated(
            ReviewedMealEstimate(estimate: estimate, nutritionOverride: override)
        )

        XCTAssertEqual(reviewed.effectiveNutrition, override)
        XCTAssertEqual(reviewed.estimate.nutrition.caloriesBest, 500)
        XCTAssertNoThrow(try MealEstimateValidator.validate(reviewed.estimate))
    }

    func testReviewedEstimateCanonicalizesItemSumAndRetainsOverrideAfterItemEdit() throws {
        let estimate = try StrictMealResponseDecoder().decode(
            validEstimateData(),
            expectedRequestId: requestId
        )
        let canonical = try ReviewedMealEstimateValidator.validated(
            ReviewedMealEstimate(
                estimate: estimate,
                nutritionOverride: estimate.nutrition
            )
        )
        XCTAssertNil(canonical.nutritionOverride)

        let override = NutritionValues(
            caloriesBest: 620,
            caloriesLower: 500,
            caloriesUpper: 760,
            proteinGrams: 31,
            carbohydrateGrams: 72,
            fatGrams: 18,
            fibreGrams: 8
        )
        var edited = ReviewedMealEstimate(estimate: estimate, nutritionOverride: override)
        edited.estimate.items[0].nutrition.caloriesBest = 400
        edited = try ReviewedMealEstimateValidator.recalculated(edited)

        XCTAssertEqual(edited.estimate.nutrition.caloriesBest, 550)
        XCTAssertEqual(edited.effectiveNutrition, override)
        XCTAssertEqual(edited.nutritionOverride, override)
    }

    func testReviewedEstimateRejectsInvalidOverrideFields() throws {
        let estimate = try StrictMealResponseDecoder().decode(
            validEstimateData(),
            expectedRequestId: requestId
        )
        let invalidValues = [
            NutritionValues(
                caloriesBest: 500, caloriesLower: -1, caloriesUpper: 600,
                proteinGrams: 1, carbohydrateGrams: 1, fatGrams: 1, fibreGrams: 1
            ),
            NutritionValues(
                caloriesBest: 10_001, caloriesLower: 500, caloriesUpper: 10_001,
                proteinGrams: 1, carbohydrateGrams: 1, fatGrams: 1, fibreGrams: 1
            ),
            NutritionValues(
                caloriesBest: 500, caloriesLower: 600, caloriesUpper: 700,
                proteinGrams: 1, carbohydrateGrams: 1, fatGrams: 1, fibreGrams: 1
            ),
            NutritionValues(
                caloriesBest: 500, caloriesLower: 400, caloriesUpper: 12_001,
                proteinGrams: 1, carbohydrateGrams: 1, fatGrams: 1, fibreGrams: 1
            ),
            NutritionValues(
                caloriesBest: 500, caloriesLower: 400, caloriesUpper: 600,
                proteinGrams: .infinity, carbohydrateGrams: 1, fatGrams: 1, fibreGrams: 1
            )
        ]

        for value in invalidValues {
            XCTAssertThrowsError(try ReviewedMealEstimateValidator.validated(
                ReviewedMealEstimate(estimate: estimate, nutritionOverride: value)
            ))
        }
    }

    func testStrictDecoderMatchesSharedProxyParityFixtures() throws {
        let fixtureURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("../../tests/fixtures/meal-analysis-parity.json")
            .standardizedFileURL
        let fixture = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: Data(contentsOf: fixtureURL))
                as? [String: Any]
        )
        XCTAssertEqual(fixture["schemaVersion"] as? Int, 1)
        let cases = try XCTUnwrap(fixture["cases"] as? [[String: Any]])

        for parityCase in cases {
            let identifier = try XCTUnwrap(parityCase["id"] as? String)
            let mutation = try XCTUnwrap(parityCase["mutation"] as? String)
            let expectedValid = try XCTUnwrap(parityCase["expectedValid"] as? Bool)
            var object = try XCTUnwrap(
                JSONSerialization.jsonObject(with: validEstimateData()) as? [String: Any]
            )
            applyParityMutation(mutation, to: &object)
            let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])

            let result = Result {
                try StrictMealResponseDecoder().decode(data, expectedRequestId: requestId)
            }
            XCTAssertEqual((try? result.get()) != nil, expectedValid, identifier)
            if case let .success(estimate) = result,
               let expectedWarningCount = parityCase["expectedWarningCount"] as? Int {
                XCTAssertEqual(estimate.warnings.count, expectedWarningCount, identifier)
            }
        }
    }

    func testSemanticValidationRejectsInvalidBoundsCountsMacrosConfidenceAndClarification() {
        typealias Mutation = (inout [String: Any]) -> Void
        let cases: [Mutation] = [
            { object in
                var items = object["items"] as! [[String: Any]]
                items[0]["calories"] = ["lower": 351, "best": 350, "upper": 400]
                object["items"] = items
            },
            { object in
                var items = object["items"] as! [[String: Any]]
                items[0]["calories"] = ["lower": 0, "best": 0, "upper": 1]
                object["items"] = items
            },
            { object in
                var items = object["items"] as! [[String: Any]]
                items[0]["calories"] = ["lower": 0, "best": 1, "upper": 5_001]
                object["items"] = items
            },
            { $0["items"] = [] },
            { object in
                let item = (object["items"] as! [[String: Any]])[0]
                object["items"] = Array(repeating: item, count: 31)
            },
            { object in
                var items = object["items"] as! [[String: Any]]
                items[0]["proteinGrams"] = 1_000.1
                object["items"] = items
            },
            { object in
                var items = object["items"] as! [[String: Any]]
                items[0]["proteinGrams"] = 600.0
                items[1]["proteinGrams"] = 600.0
                object["items"] = items
            },
            { $0["confidence"] = "certain" },
            { object in
                var clarification = object["clarification"] as! [String: Any]
                clarification["options"] = ["Only one"]
                object["clarification"] = clarification
            },
            { object in
                var clarification = object["clarification"] as! [String: Any]
                clarification["options"] = ["1", "2", "3", "4", "5"]
                object["clarification"] = clarification
            },
            { object in
                var totals = object["totals"] as! [String: Any]
                totals["calories"] = ["lower": 0, "best": 10_001, "upper": 10_001]
                object["totals"] = totals
            },
            { $0["mealName"] = "" }
        ]

        for (index, mutation) in cases.enumerated() {
            let error = captureError {
                try StrictMealResponseDecoder().decode(
                    estimateData(mutation),
                    expectedRequestId: requestId
                )
            }
            XCTAssertEqual(error as? MealAnalysisError, .invalidResponse, "case \(index)")
        }
    }

    func testSemanticValidationAcceptsDocumentedUpperBoundaries() throws {
        let thirtyItems = try StrictMealResponseDecoder().decode(
            estimateData { object in
                var item = (object["items"] as! [[String: Any]])[0]
                item["calories"] = ["lower": 0, "best": 1, "upper": 1]
                item["proteinGrams"] = 0.0
                item["carbohydrateGrams"] = 0.0
                item["fatGrams"] = 0.0
                item["fibreGrams"] = 0.0
                object["items"] = Array(repeating: item, count: 30)
            },
            expectedRequestId: requestId
        )
        XCTAssertEqual(thirtyItems.items.count, 30)
        XCTAssertEqual(Set(thirtyItems.items.map(\.id)).count, 30)

        let maximumCalories = try StrictMealResponseDecoder().decode(
            estimateData { object in
                var item = (object["items"] as! [[String: Any]])[0]
                item["calories"] = ["lower": 5_000, "best": 5_000, "upper": 5_000]
                object["items"] = [item]
            },
            expectedRequestId: requestId
        )
        XCTAssertEqual(maximumCalories.nutrition.caloriesBest, 5_000)

        let maximumMacro = try StrictMealResponseDecoder().decode(
            estimateData { object in
                var item = (object["items"] as! [[String: Any]])[0]
                item["proteinGrams"] = 1_000.0
                item["carbohydrateGrams"] = 0.0
                item["fatGrams"] = 0.0
                item["fibreGrams"] = 0.0
                object["items"] = [item]
            },
            expectedRequestId: requestId
        )
        XCTAssertEqual(maximumMacro.nutrition.proteinGrams, 1_000)
    }

    func testUnknownKeysAreRejectedAtEveryObjectLevelBeforeDecoding() {
        typealias Mutation = (inout [String: Any]) -> Void
        let cases: [Mutation] = [
            { $0["extraEnvelope"] = true },
            { object in
                var items = object["items"] as! [[String: Any]]
                items[0]["extraItem"] = true
                object["items"] = items
            },
            { object in
                var items = object["items"] as! [[String: Any]]
                var calories = items[0]["calories"] as! [String: Any]
                calories["extraRange"] = 1
                items[0]["calories"] = calories
                object["items"] = items
            },
            { object in
                var totals = object["totals"] as! [String: Any]
                totals["extraTotals"] = true
                object["totals"] = totals
            },
            { object in
                var totals = object["totals"] as! [String: Any]
                var calories = totals["calories"] as! [String: Any]
                calories["extraTotalsRange"] = 1
                totals["calories"] = calories
                object["totals"] = totals
            },
            { object in
                var clarification = object["clarification"] as! [String: Any]
                clarification["extraClarification"] = true
                object["clarification"] = clarification
            }
        ]

        for (index, mutation) in cases.enumerated() {
            let error = captureError {
                try StrictMealResponseDecoder().decode(
                    estimateData(mutation),
                    expectedRequestId: requestId
                )
            }
            XCTAssertEqual(error as? MealAnalysisError, .invalidResponse, "case \(index)")
        }
    }

    func testReviewedMealConversionPreservesLocalItemIDsAndScalarNutrition() throws {
        let estimate = try StrictMealResponseDecoder().decode(
            validEstimateData(),
            expectedRequestId: requestId
        )
        let reviewed = ReviewedMealEstimate(
            estimate: estimate,
            nutritionOverride: nil
        )
        let capturedAt = Date(timeIntervalSince1970: 1_784_000_000)
        let mealID = UUID()

        let meal = reviewed.reviewedMeal(
            id: mealID,
            capturedAt: capturedAt,
            mealDate: "2026-07-10",
            note: "Less rice",
            clarificationAnswer: "Standard plate",
            updatedAt: capturedAt
        )

        XCTAssertEqual(meal.id, mealID)
        XCTAssertEqual(meal.source, .aiPhoto)
        XCTAssertEqual(meal.status, .confirmed)
        XCTAssertEqual(meal.nutrition.caloriesBest, 500)
        XCTAssertEqual(meal.items.map(\.id), estimate.items.map(\.id))
        XCTAssertEqual(meal.items.map(\.name), estimate.items.map(\.name))
        XCTAssertEqual(
            meal.items.map(\.uncertaintyNote),
            estimate.items.map { item in
                item.assumptions.isEmpty ? nil : item.assumptions.joined(separator: "; ")
            }
        )
        XCTAssertEqual(meal.items[0].nutrition.proteinGrams, estimate.items[0].nutrition.proteinGrams)
        XCTAssertEqual(meal.items[0].unit, estimate.items[0].portionDescription)
    }

    func testEstimateTypesAreCodableForPendingDraftPersistence() throws {
        let estimate = try StrictMealResponseDecoder().decode(
            validEstimateData(),
            expectedRequestId: requestId
        )

        let confidence: EstimateConfidence = estimate.confidence
        let firstItem: EstimatedMealItem = estimate.items[0]
        let clarification: MealClarification? = estimate.clarification
        let encoded = try JSONEncoder().encode(estimate)
        let decoded = try JSONDecoder().decode(MealEstimate.self, from: encoded)

        XCTAssertEqual(confidence, .medium)
        XCTAssertEqual(firstItem.id, estimate.items[0].id)
        XCTAssertNil(clarification?.selectedAnswer)
        XCTAssertEqual(decoded, estimate)
    }

    func testConfigurationUsesFixedKeychainCoordinatesAndUTF8TokenWrapper() throws {
        let keychain = RecordingKeychainStore()
        let configuration = MealAnalysisConfiguration(
            endpoint: URL(string: "https://example.test/api/meal-estimate")!,
            keychain: keychain
        )
        let token = UUID().uuidString

        try configuration.saveToken(token)
        XCTAssertEqual(try configuration.token(), token)
        XCTAssertEqual(keychain.lastService, "com.local.HabitHealthSync")
        XCTAssertEqual(keychain.lastAccount, "meal-proxy-token")

        try configuration.deleteToken()
        XCTAssertEqual(captureError { try configuration.token() } as? MealAnalysisError, .accessTokenMissing)
    }

    func testProductionEndpointRequiresHTTPSButInjectedURLProtocolAllowsHTTP() {
        let keychain = RecordingKeychainStore(token: UUID().uuidString)
        let insecure = MealAnalysisConfiguration(
            endpoint: URL(string: "http://example.test/api/meal-estimate")!,
            keychain: keychain
        )

        XCTAssertEqual(
            captureError { try URLSessionMealAnalysisClient(configuration: insecure) } as? MealAnalysisError,
            .invalidEndpoint
        )
        XCTAssertNoThrow(
            try URLSessionMealAnalysisClient(
                configuration: insecure,
                urlProtocolClass: MealAnalysisURLProtocol.self
            )
        )
    }

    func testTokenLoadsOnlyForRequestAndMultipartContainsOneJPEGAndFiveTextFields() async throws {
        let token = UUID().uuidString
        let keychain = RecordingKeychainStore(token: token)
        let capturedRequest = LockedBox<URLRequest?>(nil)
        MealAnalysisURLProtocol.install { request in
            capturedRequest.withValue { $0 = request }
            return successStub()
        }
        let client = try testClient(keychain: keychain)
        XCTAssertEqual(keychain.readCount, 0)

        _ = try await client.analyze(validRequest(note: nil))

        XCTAssertEqual(keychain.readCount, 1)
        let request = try XCTUnwrap(capturedRequest.value)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer \(token)")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Cache-Control"), "no-store")
        XCTAssertEqual(request.cachePolicy, .reloadIgnoringLocalAndRemoteCacheData)
        XCTAssertEqual(request.timeoutInterval, 60)
        XCTAssertFalse(UserDefaults.standard.dictionaryRepresentation().values.contains {
            ($0 as? String) == token
        })

        let body = try request.bodyData()
        let bodyText = String(decoding: body, as: UTF8.self)
        let names = multipartNames(in: bodyText)
        XCTAssertEqual(names.filter { $0 == "image" }.count, 1)
        XCTAssertEqual(Set(names.filter { $0 != "image" }), Set([
            "note", "locale", "timeZone", "mealTimestamp", "requestId"
        ]))
        XCTAssertEqual(names.count, 6)
        XCTAssertEqual(body.occurrenceCount(of: jpegData), 1)
        XCTAssertEqual(bodyText.components(separatedBy: "Content-Type: image/jpeg").count - 1, 1)
        XCTAssertTrue(bodyText.contains("name=\"note\"\r\n\r\n\r\n--"))
        XCTAssertTrue(bodyText.contains("2026-07-10T12:30:00.000+08:00"))
    }

    func testJPEGSizeLimitAcceptsExactlyTwoMiBAndRejectsOneByteMore() async throws {
        var maximumJPEG = Data(repeating: 0x5a, count: 2 * 1_024 * 1_024)
        maximumJPEG.replaceSubrange(0..<3, with: [0xff, 0xd8, 0xff])
        var oversizedJPEG = maximumJPEG
        oversizedJPEG.append(0x00)
        let requestCount = LockedBox(0)
        MealAnalysisURLProtocol.install { _ in
            requestCount.withValue { $0 += 1 }
            return successStub()
        }
        let keychain = RecordingKeychainStore(token: UUID().uuidString)
        let client = try testClient(keychain: keychain)

        _ = try await client.analyze(validRequest(jpegData: maximumJPEG))
        let error = await captureAsyncError {
            try await client.analyze(validRequest(jpegData: oversizedJPEG))
        }

        XCTAssertEqual(error as? MealAnalysisError, .requestTooLarge)
        XCTAssertEqual(requestCount.value, 1)
        XCTAssertEqual(keychain.readCount, 1)
    }

    func testAllDocumentedProxyErrorsRequireMatchingStatusAndCode() async throws {
        let keychain = RecordingKeychainStore(token: UUID().uuidString)
        let client = try testClient(keychain: keychain)
        let statusCases: [(Int, String, MealAnalysisError)] = [
            (401, "AUTH_REQUIRED", .authenticationRequired),
            (405, "METHOD_NOT_ALLOWED", .invalidRequest),
            (415, "INVALID_CONTENT_TYPE", .invalidRequest),
            (400, "INVALID_REQUEST", .invalidRequest),
            (413, "REQUEST_TOO_LARGE", .requestTooLarge),
            (429, "RATE_LIMITED", .rateLimited(retryAfterSeconds: 17)),
            (422, "ANALYSIS_REFUSED", .analysisRefused),
            (504, "UPSTREAM_TIMEOUT", .timedOut),
            (503, "UPSTREAM_UNAVAILABLE", .unavailable),
            (502, "INVALID_MODEL_OUTPUT", .invalidResponse),
            (500, "INTERNAL_ERROR", .unavailable)
        ]

        for (status, code, expected) in statusCases {
            MealAnalysisURLProtocol.install { _ in
                errorStub(
                    status: status,
                    code: code,
                    headers: code == "RATE_LIMITED" ? ["Retry-After": "17"] : [:],
                    retryAfterSeconds: code == "RATE_LIMITED" ? 29 : nil
                )
            }
            let error = await captureAsyncError { try await client.analyze(validRequest()) }
            XCTAssertEqual(error as? MealAnalysisError, expected, "status \(status), code \(code)")
        }
    }

    func testProxyErrorEnvelopeFailsClosedAndUnknownVersionRequiresUpdate() async throws {
        let client = try testClient(keychain: RecordingKeychainStore(token: UUID().uuidString))
        let invalidCases: [(Int, Data)] = [
            (401, proxyErrorData(code: "AUTH_REQUIRED") { $0["extraEnvelope"] = true }),
            (401, proxyErrorData(code: "AUTH_REQUIRED") { object in
                var error = object["error"] as! [String: Any]
                error["extraError"] = true
                object["error"] = error
            }),
            (401, proxyErrorData(code: "UNKNOWN_ERROR")),
            (413, proxyErrorData(code: "AUTH_REQUIRED")),
            (401, proxyErrorData(code: "AUTH_REQUIRED", retryAfterSeconds: 5)),
            (429, proxyErrorData(code: "RATE_LIMITED", retryAfterSeconds: 0)),
            (429, proxyErrorData(code: "RATE_LIMITED", retryAfterSeconds: 3_601)),
            (429, proxyErrorData(code: "RATE_LIMITED", retryAfterSeconds: 1.5)),
            (401, Data("not-json".utf8))
        ]

        for (index, value) in invalidCases.enumerated() {
            MealAnalysisURLProtocol.install { _ in
                proxyErrorStub(status: value.0, data: value.1)
            }
            let error = await captureAsyncError { try await client.analyze(validRequest()) }
            XCTAssertEqual(error as? MealAnalysisError, .invalidResponse, "case \(index)")
        }

        MealAnalysisURLProtocol.install { _ in
            proxyErrorStub(status: 401, data: proxyErrorData(schemaVersion: 2, code: "AUTH_REQUIRED"))
        }
        let versionError = await captureAsyncError { try await client.analyze(validRequest()) }
        XCTAssertEqual(versionError as? MealAnalysisError, .updateRequired)
    }

    func testOversizedRawErrorSchemaVersionFailsClosed() async throws {
        let data = replacingRawJSONInteger(
            in: proxyErrorData(code: "AUTH_REQUIRED"),
            field: "schemaVersion",
            existingValue: "1",
            rawValue: "18446744073709551617"
        )
        MealAnalysisURLProtocol.install { _ in
            proxyErrorStub(status: 401, data: data)
        }
        let client = try testClient(keychain: RecordingKeychainStore(token: UUID().uuidString))

        let error = await captureAsyncError { try await client.analyze(validRequest()) }

        XCTAssertEqual(error as? MealAnalysisError, .invalidResponse)
    }

    func testOversizedRawRetryAfterSecondsFailsClosed() async throws {
        let data = replacingRawJSONInteger(
            in: proxyErrorData(code: "RATE_LIMITED", retryAfterSeconds: 29),
            field: "retryAfterSeconds",
            existingValue: "29",
            rawValue: "18446744073709551617"
        )
        MealAnalysisURLProtocol.install { _ in
            proxyErrorStub(status: 429, data: data)
        }
        let client = try testClient(keychain: RecordingKeychainStore(token: UUID().uuidString))

        let error = await captureAsyncError { try await client.analyze(validRequest()) }

        XCTAssertEqual(error as? MealAnalysisError, .invalidResponse)
    }

    func testRateLimitUsesValidHeaderOtherwiseValidatedBodyMetadata() async throws {
        let client = try testClient(keychain: RecordingKeychainStore(token: UUID().uuidString))

        MealAnalysisURLProtocol.install { _ in
            errorStub(
                status: 429,
                code: "RATE_LIMITED",
                headers: ["Retry-After": "17"],
                retryAfterSeconds: 29
            )
        }
        let headerError = await captureAsyncError { try await client.analyze(validRequest()) }
        XCTAssertEqual(headerError as? MealAnalysisError, .rateLimited(retryAfterSeconds: 17))

        MealAnalysisURLProtocol.install { _ in
            errorStub(
                status: 429,
                code: "RATE_LIMITED",
                headers: ["Retry-After": "not-bounded-seconds"],
                retryAfterSeconds: 29
            )
        }
        let bodyError = await captureAsyncError { try await client.analyze(validRequest()) }
        XCTAssertEqual(bodyError as? MealAnalysisError, .rateLimited(retryAfterSeconds: 29))

        MealAnalysisURLProtocol.install { _ in
            errorStub(
                status: 429,
                code: "RATE_LIMITED",
                headers: ["Retry-After": "17"],
                retryAfterSeconds: 0
            )
        }
        let invalidBodyError = await captureAsyncError { try await client.analyze(validRequest()) }
        XCTAssertEqual(invalidBodyError as? MealAnalysisError, .invalidResponse)
    }

    func testEdgeRateLimitWithoutProxyEnvelopeStillMapsToRateLimited() async throws {
        MealAnalysisURLProtocol.install { _ in
            MealAnalysisURLProtocol.Stub(
                response: HTTPURLResponse(
                    url: URL(string: "http://example.test/api/meal-estimate")!,
                    statusCode: 429,
                    httpVersion: nil,
                    headerFields: [
                        "Content-Type": "text/plain; charset=utf-8",
                        "Retry-After": "17"
                    ]
                )!,
                data: Data("Too many requests".utf8)
            )
        }
        let client = try testClient(keychain: RecordingKeychainStore(token: UUID().uuidString))

        let error = await captureAsyncError { try await client.analyze(validRequest()) }

        XCTAssertEqual(error as? MealAnalysisError, .rateLimited(retryAfterSeconds: 17))
    }

    func testTransportFailuresMapToTypedUserFacingErrors() async throws {
        let client = try testClient(keychain: RecordingKeychainStore(token: UUID().uuidString))

        for (transport, expected) in [
            (URLError.Code.timedOut, MealAnalysisError.timedOut),
            (.notConnectedToInternet, .unavailable)
        ] {
            MealAnalysisURLProtocol.install { _ in throw URLError(transport) }
            let error = await captureAsyncError { try await client.analyze(validRequest()) }
            XCTAssertEqual(error as? MealAnalysisError, expected, "transport \(transport)")
        }
    }

    func testAnalysisRejectsCrossOriginRedirectWithoutForwardingAuthenticatedPOST() async throws {
        let originalURL = URL(string: "https://example.test/api/meal-estimate")!
        let redirectURL = URL(string: "https://redirected.example.test/api/meal-estimate")!
        let requests = LockedBox<[URLRequest]>([])
        MealAnalysisURLProtocol.install { request in
            requests.withValue { $0.append(request) }
            if request.url == redirectURL {
                return MealAnalysisURLProtocol.Stub(
                    response: HTTPURLResponse(
                        url: redirectURL,
                        statusCode: 200,
                        httpVersion: nil,
                        headerFields: ["Content-Type": "application/json"]
                    )!,
                    data: validEstimateData()
                )
            }

            var redirectedRequest = request
            redirectedRequest.url = redirectURL
            return MealAnalysisURLProtocol.Stub(
                response: HTTPURLResponse(
                    url: originalURL,
                    statusCode: 307,
                    httpVersion: nil,
                    headerFields: ["Location": redirectURL.absoluteString]
                )!,
                data: Data(),
                redirectRequest: redirectedRequest
            )
        }
        let client = try URLSessionMealAnalysisClient(
            configuration: MealAnalysisConfiguration(
                endpoint: originalURL,
                keychain: RecordingKeychainStore(token: UUID().uuidString)
            ),
            urlProtocolClass: MealAnalysisURLProtocol.self
        )

        let error = await captureAsyncError {
            try await client.analyze(validRequest())
        }

        XCTAssertEqual(error as? MealAnalysisError, .invalidResponse)
        XCTAssertEqual(requests.value.count, 1)
        XCTAssertEqual(requests.value.first?.url, originalURL)
    }

    func testAnalysisAcceptsStructurallyMaximalEscapedV1ResponseBelowFourMiB() async throws {
        let data = maximalEscapedV1EstimateData()
        let decoded = try StrictMealResponseDecoder().decode(
            data,
            expectedRequestId: requestId
        )
        MealAnalysisURLProtocol.install { request in
            MealAnalysisURLProtocol.Stub(
                response: HTTPURLResponse(
                    url: try XCTUnwrap(request.url),
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: ["Content-Type": "application/json"]
                )!,
                data: data
            )
        }
        let client = try testClient(
            keychain: RecordingKeychainStore(token: UUID().uuidString)
        )

        XCTAssertGreaterThan(data.count, 256 * 1_024)
        XCTAssertLessThan(data.count, MealAnalysisV1ResponseLimit.maximumBytes)
        XCTAssertFalse(data.contains(0x01))
        XCTAssertNotNil(data.range(of: Data(#"\u0001"#.utf8)))
        XCTAssertEqual(decoded.items.count, 30)
        XCTAssertEqual(decoded.items.allSatisfy { $0.assumptions.count == 20 }, true)

        let estimate = try await client.analyze(validRequest())

        XCTAssertEqual(estimate.schemaVersion, decoded.schemaVersion)
        XCTAssertEqual(estimate.requestId, decoded.requestId)
        XCTAssertEqual(estimate.mealName, decoded.mealName)
        XCTAssertEqual(estimate.nutrition, decoded.nutrition)
        XCTAssertEqual(estimate.confidence, decoded.confidence)
        XCTAssertEqual(estimate.confidenceReasons, decoded.confidenceReasons)
        XCTAssertEqual(estimate.assumptions, decoded.assumptions)
        XCTAssertEqual(estimate.clarification, decoded.clarification)
        XCTAssertEqual(estimate.warnings, decoded.warnings)
        XCTAssertEqual(estimate.items.map(\.name), decoded.items.map(\.name))
        XCTAssertEqual(
            estimate.items.map(\.portionDescription),
            decoded.items.map(\.portionDescription)
        )
        XCTAssertEqual(estimate.items.map(\.nutrition), decoded.items.map(\.nutrition))
        XCTAssertEqual(estimate.items.map(\.assumptions), decoded.items.map(\.assumptions))
    }

    func testAnalysisCancelsOversizedChunkedResponseWithoutContentLength() async throws {
        MealAnalysisURLProtocol.install { request in
            MealAnalysisURLProtocol.Stub(
                response: HTTPURLResponse(
                    url: try XCTUnwrap(request.url),
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: ["Content-Type": "application/json"]
                )!,
                data: Data(),
                streamedChunks: [
                    Data(repeating: 0x20, count: MealAnalysisV1ResponseLimit.maximumBytes),
                    Data([0x20]),
                    Data("trailing chunk must not be delivered".utf8)
                ],
                streamDelay: 0.2
            )
        }
        let client = try testClient(
            keychain: RecordingKeychainStore(token: UUID().uuidString)
        )

        let error = await captureAsyncError {
            try await client.analyze(validRequest())
        }
        try await waitUntil {
            MealAnalysisURLProtocol.stopLoadingCount >= 1
        }

        XCTAssertEqual(error as? MealAnalysisError, .invalidResponse)
        XCTAssertEqual(MealAnalysisURLProtocol.deliveredStreamChunkCount, 2)
        XCTAssertGreaterThanOrEqual(MealAnalysisURLProtocol.stopLoadingCount, 1)
    }

    func testMalformedOrNonJSONSuccessResponseIsInvalid() async throws {
        let client = try testClient(keychain: RecordingKeychainStore(token: UUID().uuidString))
        let cases: [(Data, String)] = [
            (Data("{not-json".utf8), "application/json"),
            (validEstimateData(), "text/plain")
        ]

        for (data, contentType) in cases {
            MealAnalysisURLProtocol.install { request in
                MealAnalysisURLProtocol.Stub(
                    response: HTTPURLResponse(
                        url: request.url!,
                        statusCode: 200,
                        httpVersion: nil,
                        headerFields: ["Content-Type": contentType]
                    )!,
                    data: data
                )
            }
            let error = await captureAsyncError { try await client.analyze(validRequest()) }
            XCTAssertEqual(error as? MealAnalysisError, .invalidResponse)
        }
    }

    func testActorRejectsSecondCallWhileFirstIsInFlightAndReleasesBoundaryAfterward() async throws {
        let started = expectation(description: "first request started")
        let release = DispatchSemaphore(value: 0)
        MealAnalysisURLProtocol.install { _ in
            started.fulfill()
            guard release.wait(timeout: .now() + 5) == .success else {
                throw URLError(.timedOut)
            }
            return successStub()
        }
        let keychain = RecordingKeychainStore(token: UUID().uuidString)
        let client = try testClient(keychain: keychain)
        let first = Task { try await client.analyze(validRequest()) }
        await fulfillment(of: [started], timeout: 2)

        let secondError = await captureAsyncError { try await client.analyze(validRequest()) }
        XCTAssertEqual(secondError as? MealAnalysisError, .analysisAlreadyRunning)
        XCTAssertEqual(keychain.readCount, 1)

        release.signal()
        _ = try await first.value

        MealAnalysisURLProtocol.install { _ in successStub() }
        _ = try await client.analyze(validRequest())
        XCTAssertEqual(keychain.readCount, 2)
    }

    func testCancellationReleasesActorBoundaryForSubsequentRequest() async throws {
        let started = expectation(description: "request started")
        let release = DispatchSemaphore(value: 0)
        MealAnalysisURLProtocol.install { _ in
            started.fulfill()
            guard release.wait(timeout: .now() + 5) == .success else {
                throw URLError(.timedOut)
            }
            return successStub()
        }
        let client = try testClient(keychain: RecordingKeychainStore(token: UUID().uuidString))
        let first = Task { try await client.analyze(validRequest()) }
        await fulfillment(of: [started], timeout: 2)

        first.cancel()
        release.signal()
        let cancellation = await captureAsyncError { try await first.value }
        XCTAssertTrue(cancellation is CancellationError)

        MealAnalysisURLProtocol.install { _ in successStub() }
        _ = try await client.analyze(validRequest())
    }

    func testMealClientSourcesContainNoUserDefaultsPersistence() throws {
        let iosDirectory = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        for filename in ["KeychainStore.swift", "MealAnalysisClient.swift"] {
            let source = try String(contentsOf: iosDirectory.appendingPathComponent(filename), encoding: .utf8)
            XCTAssertFalse(source.contains("UserDefaults"), filename)
        }
    }

    func testContractIntegerParsingUsesNoLossyNSNumberConversions() throws {
        let iosDirectory = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        for filename in ["MealAnalysisDomain.swift", "MealAnalysisClient.swift"] {
            let source = try String(contentsOf: iosDirectory.appendingPathComponent(filename), encoding: .utf8)
            XCTAssertFalse(source.contains(".doubleValue"), filename)
            XCTAssertFalse(source.contains(".int64Value"), filename)
        }
    }

    func testPhotoPreprocessorNormalizesOrientationStripsMetadataAndBoundsJPEG() throws {
        let input = try metadataRichJPEG(width: 2_400, height: 1_200)
        let originalInput = Data(input)
        let sourceProperties = try imageProperties(input)
        XCTAssertNotNil(sourceProperties[kCGImagePropertyExifDictionary])
        XCTAssertNotNil(sourceProperties[kCGImagePropertyGPSDictionary])
        XCTAssertNotNil(sourceProperties[kCGImagePropertyTIFFDictionary])
        XCTAssertNotNil(sourceProperties[kCGImagePropertyIPTCDictionary])

        let photo = try PhotoPreprocessor().sanitize(input)

        XCTAssertEqual(input, originalInput)
        XCTAssertEqual(photo.mimeType, "image/jpeg")
        XCTAssertEqual(Array(photo.jpegData.prefix(3)), [0xff, 0xd8, 0xff])
        XCTAssertLessThan(photo.jpegData.count, 2_000_000)
        XCTAssertLessThanOrEqual(max(photo.pixelWidth, photo.pixelHeight), 1_600)
        XCTAssertLessThan(photo.pixelWidth, photo.pixelHeight)

        let outputSource = try XCTUnwrap(CGImageSourceCreateWithData(photo.jpegData as CFData, nil))
        XCTAssertEqual(CGImageSourceGetType(outputSource) as String?, UTType.jpeg.identifier)
        let outputProperties = try imageProperties(photo.jpegData)
        XCTAssertNil(outputProperties[kCGImagePropertyExifDictionary])
        XCTAssertNil(outputProperties[kCGImagePropertyGPSDictionary])
        XCTAssertNil(outputProperties[kCGImagePropertyTIFFDictionary])
        XCTAssertNil(outputProperties[kCGImagePropertyIPTCDictionary])
        let outputOrientation = outputProperties[kCGImagePropertyOrientation] as? Int
        XCTAssertTrue(outputOrientation == nil || outputOrientation == 1)
    }

    func testPhotoPreprocessorStopsAfterBoundedCompressionAttempts() throws {
        let input = try metadataRichJPEG(width: 2_400, height: 1_200)
        let encoder = OversizedJPEGEncoder(byteCount: 2_000_000)
        let preprocessor = PhotoPreprocessor(
            maximumPayloadBytes: 2_000_000,
            encoder: encoder
        )

        XCTAssertEqual(
            captureError { try preprocessor.sanitize(input) } as? PhotoPreprocessingError,
            .imageTooComplex
        )
        XCTAssertEqual(encoder.attempts.map(\.longestEdge), [
            1_600, 1_600, 1_600,
            1_280, 1_280, 1_280,
            1_024, 1_024, 1_024
        ])
        XCTAssertEqual(encoder.attempts.map(\.quality), [
            0.82, 0.72, 0.62,
            0.82, 0.72, 0.62,
            0.82, 0.72, 0.62
        ])
    }

    func testPhotoPreprocessorRejectsOversizedMalformedAndHugeDeclaredSourcesBeforeDecode() throws {
        let oversizedInput = Data(repeating: 0x41, count: 17)
        XCTAssertEqual(
            captureError {
                try PhotoPreprocessor(maximumEncodedInputBytes: 16).sanitize(oversizedInput)
            } as? PhotoPreprocessingError,
            .encodedInputTooLarge
        )
        XCTAssertEqual(
            captureError {
                try PhotoPreprocessor().sanitize(Data("not an image".utf8))
            } as? PhotoPreprocessingError,
            .invalidImage
        )

        let hugeDimension = try jpegDeclaringDimensions(width: 65_535, height: 8)
        XCTAssertEqual(
            captureError {
                try PhotoPreprocessor(maximumSourceDimension: 16_384).sanitize(hugeDimension)
            } as? PhotoPreprocessingError,
            .imageDimensionsTooLarge
        )

        let hugePixelCount = try jpegDeclaringDimensions(width: 10_000, height: 10_000)
        XCTAssertEqual(
            captureError {
                try PhotoPreprocessor(
                    maximumSourceDimension: 16_384,
                    maximumSourcePixelCount: 64_000_000
                ).sanitize(hugePixelCount)
            } as? PhotoPreprocessingError,
            .imageDimensionsTooLarge
        )
    }

    func testTemporaryPhotoCopyIsBoundedAndCleanedAfterUseAndFailure() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("task5-photo-copy-\(UUID().uuidString)", isDirectory: true)
        let sourceDirectory = root.appendingPathComponent("source", isDirectory: true)
        let destinationDirectory = root.appendingPathComponent("destination", isDirectory: true)
        try FileManager.default.createDirectory(at: sourceDirectory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: destinationDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let sourceURL = sourceDirectory.appendingPathComponent("photo.jpg")
        let sourceData = try metadataRichJPEG(width: 80, height: 40)
        try sourceData.write(to: sourceURL)
        let temporary = try TemporaryMealPhotoFile.copying(
            sourceURL,
            into: destinationDirectory,
            maximumEncodedBytes: sourceData.count
        )
        let stagedURL = temporary.url
        XCTAssertTrue(FileManager.default.fileExists(atPath: stagedURL.path))

        let photo = try PhotoPreprocessor().sanitize(.temporaryFile(temporary))
        XCTAssertGreaterThan(photo.jpegData.count, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: stagedURL.path))

        let filesBeforeFailure = try FileManager.default.contentsOfDirectory(
            at: destinationDirectory,
            includingPropertiesForKeys: nil
        )
        XCTAssertEqual(
            captureError {
                try TemporaryMealPhotoFile.copying(
                    sourceURL,
                    into: destinationDirectory,
                    maximumEncodedBytes: sourceData.count - 1
                )
            } as? PhotoPreprocessingError,
            .encodedInputTooLarge
        )
        XCTAssertEqual(
            try FileManager.default.contentsOfDirectory(
                at: destinationDirectory,
                includingPropertiesForKeys: nil
            ),
            filesBeforeFailure
        )
    }

    func testTemporaryPhotoCopyRejectsSymlinkFIFOEmptyAndMissingSourcesWithoutHanging() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("task5-secure-source-\(UUID().uuidString)", isDirectory: true)
        let sourceDirectory = root.appendingPathComponent("source", isDirectory: true)
        let stagingDirectory = root.appendingPathComponent("staging", isDirectory: true)
        try FileManager.default.createDirectory(at: sourceDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let regularURL = sourceDirectory.appendingPathComponent("regular.jpg")
        try Data("synthetic-source".utf8).write(to: regularURL)
        let symlinkURL = sourceDirectory.appendingPathComponent("linked.jpg")
        try FileManager.default.createSymbolicLink(at: symlinkURL, withDestinationURL: regularURL)
        XCTAssertEqual(
            captureError {
                try TemporaryMealPhotoFile.copying(symlinkURL, into: stagingDirectory)
            } as? PhotoPreprocessingError,
            .invalidImage
        )

        let fifoURL = sourceDirectory.appendingPathComponent("pipe.jpg")
        XCTAssertEqual(mkfifo(fifoURL.path, mode_t(0o600)), 0)
        let fifoKeeper = Darwin.open(fifoURL.path, O_RDWR | O_NONBLOCK | O_CLOEXEC)
        XCTAssertGreaterThanOrEqual(fifoKeeper, 0)
        defer { if fifoKeeper >= 0 { _ = Darwin.close(fifoKeeper) } }
        XCTAssertEqual(
            captureError {
                try TemporaryMealPhotoFile.copying(fifoURL, into: stagingDirectory)
            } as? PhotoPreprocessingError,
            .invalidImage
        )

        let emptyURL = sourceDirectory.appendingPathComponent("empty.jpg")
        XCTAssertTrue(FileManager.default.createFile(atPath: emptyURL.path, contents: nil))
        XCTAssertEqual(
            captureError {
                try TemporaryMealPhotoFile.copying(emptyURL, into: stagingDirectory)
            } as? PhotoPreprocessingError,
            .invalidImage
        )
        XCTAssertEqual(
            captureError {
                try TemporaryMealPhotoFile.copying(
                    sourceDirectory.appendingPathComponent("missing.jpg"),
                    into: stagingDirectory
                )
            } as? PhotoPreprocessingError,
            .invalidImage
        )
        XCTAssertEqual(
            (try? FileManager.default.contentsOfDirectory(
                at: stagingDirectory,
                includingPropertiesForKeys: nil
            )) ?? [],
            []
        )
    }

    func testTemporaryPhotoCopyReadsOpenedDescriptorAfterSourcePathIsSwapped() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("task5-descriptor-identity-\(UUID().uuidString)", isDirectory: true)
        let stagingDirectory = root.appendingPathComponent("staging", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let sourceURL = root.appendingPathComponent("source.jpg")
        let openedURL = root.appendingPathComponent("opened.jpg")
        let openedBytes = Data("opened-descriptor-bytes".utf8)
        let replacementBytes = Data("replacement-path-bytes".utf8)
        try openedBytes.write(to: sourceURL)

        let temporary = try TemporaryMealPhotoFile.copying(
            sourceURL,
            into: stagingDirectory,
            maximumEncodedBytes: 1_024,
            onSourceDescriptorValidated: {
                try FileManager.default.moveItem(at: sourceURL, to: openedURL)
                try replacementBytes.write(to: sourceURL)
            }
        )
        defer { temporary.cleanup() }

        XCTAssertEqual(try Data(contentsOf: temporary.url), openedBytes)
        var status = stat()
        XCTAssertEqual(Darwin.lstat(temporary.url.path, &status), 0)
        XCTAssertEqual(status.st_mode & mode_t(0o777), mode_t(0o600))
    }

    func testTemporaryPhotoCopyEnforcesStreamCeilingWhenOpenedFileGrows() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("task5-growing-source-\(UUID().uuidString)", isDirectory: true)
        let stagingDirectory = root.appendingPathComponent("staging", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let sourceURL = root.appendingPathComponent("source.jpg")
        try Data(repeating: 0x41, count: 8).write(to: sourceURL)
        XCTAssertEqual(
            captureError {
                try TemporaryMealPhotoFile.copying(
                    sourceURL,
                    into: stagingDirectory,
                    maximumEncodedBytes: 12,
                    onSourceDescriptorValidated: {
                        let handle = try FileHandle(forWritingTo: sourceURL)
                        defer { try? handle.close() }
                        try handle.seekToEnd()
                        try handle.write(contentsOf: Data(repeating: 0x42, count: 8))
                    }
                )
            } as? PhotoPreprocessingError,
            .encodedInputTooLarge
        )
        XCTAssertEqual(
            try FileManager.default.contentsOfDirectory(
                at: stagingDirectory,
                includingPropertiesForKeys: nil
            ),
            []
        )
    }

    func testTemporaryPhotoCleanupRetriesFailureAndBecomesIdempotentAfterSuccess() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("task5-cleanup-retry-\(UUID().uuidString)", isDirectory: true)
        let stagingDirectory = root.appendingPathComponent("staging", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let sourceURL = root.appendingPathComponent("source.jpg")
        try Data("cleanup-retry".utf8).write(to: sourceURL)
        let operations = FailingOnceMealPhotoStagingFileOperations()
        let temporary = try TemporaryMealPhotoFile.copying(
            sourceURL,
            into: stagingDirectory,
            fileOperations: operations
        )

        temporary.cleanup()
        XCTAssertTrue(FileManager.default.fileExists(atPath: temporary.url.path))
        XCTAssertEqual(operations.removeAttempts, 1)

        temporary.cleanup()
        XCTAssertFalse(FileManager.default.fileExists(atPath: temporary.url.path))
        XCTAssertEqual(operations.removeAttempts, 2)

        temporary.cleanup()
        XCTAssertEqual(operations.removeAttempts, 2)
    }

    func testLaunchScavengerRemovesOnlyRegularExactStagedNamesAndIsIdempotent() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("task5-launch-scavenger-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let staleURL = root.appendingPathComponent("meal-photo-\(UUID().uuidString).source")
        let unrelatedURL = root.appendingPathComponent("notes.source")
        let similarURL = root.appendingPathComponent("meal-photo-not-a-uuid.source")
        let directoryURL = root.appendingPathComponent("meal-photo-\(UUID().uuidString).source")
        let symlinkURL = root.appendingPathComponent("meal-photo-\(UUID().uuidString).source")
        let symlinkTargetURL = root.appendingPathComponent("keep-target.txt")
        try Data("stale".utf8).write(to: staleURL)
        try Data("unrelated".utf8).write(to: unrelatedURL)
        try Data("similar".utf8).write(to: similarURL)
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: false)
        try Data("target".utf8).write(to: symlinkTargetURL)
        try FileManager.default.createSymbolicLink(at: symlinkURL, withDestinationURL: symlinkTargetURL)

        TemporaryMealPhotoFile.scavengeStaleFiles(in: root)
        TemporaryMealPhotoFile.scavengeStaleFiles(in: root)

        XCTAssertFalse(FileManager.default.fileExists(atPath: staleURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: unrelatedURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: similarURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: directoryURL.path))
        XCTAssertNotNil(try FileManager.default.destinationOfSymbolicLink(atPath: symlinkURL.path))
        XCTAssertEqual(try Data(contentsOf: symlinkTargetURL), Data("target".utf8))
    }

    func testLaunchScavengerDoesNotFollowStagingDirectorySymlink() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("task5-scavenger-directory-link-\(UUID().uuidString)", isDirectory: true)
        let targetDirectory = root.appendingPathComponent("target", isDirectory: true)
        let stagingLink = root.appendingPathComponent("MealPhotoStaging", isDirectory: true)
        try FileManager.default.createDirectory(at: targetDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let targetFile = targetDirectory
            .appendingPathComponent("meal-photo-\(UUID().uuidString).source")
        try Data("must-remain".utf8).write(to: targetFile)
        try FileManager.default.createSymbolicLink(
            at: stagingLink,
            withDestinationURL: targetDirectory
        )

        TemporaryMealPhotoFile.scavengeStaleFiles(in: stagingLink)

        XCTAssertEqual(try Data(contentsOf: targetFile), Data("must-remain".utf8))
    }

    func testAppLaunchInvokesPhotoStagingScavengerBeforeFixturePhotoCreation() throws {
        let iosDirectory = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: iosDirectory.appendingPathComponent("HabitHealthSyncApp.swift"),
            encoding: .utf8
        )
        let scavenger = try XCTUnwrap(source.range(of: "TemporaryMealPhotoFile.scavengeStaleFiles()"))
        let fixturePhoto = try XCTUnwrap(source.range(of: "FixtureMealPhoto.makeJPEG()"))

        XCTAssertLessThan(scavenger.lowerBound, fixturePhoto.lowerBound)
    }

    func testPhotoPreprocessorObservesCancellationAfterAnActiveEncodeAttempt() async throws {
        let input = try metadataRichJPEG(width: 640, height: 480)
        let encoder = BlockingJPEGEncoder()
        let preprocessor = PhotoPreprocessor(encoder: encoder)
        let task = Task.detached {
            try preprocessor.sanitize(input)
        }

        XCTAssertEqual(encoder.started.wait(timeout: .now() + 3), .success)
        task.cancel()
        encoder.release.signal()

        let error = await captureAsyncError { try await task.value }
        XCTAssertTrue(error is CancellationError)
        XCTAssertEqual(encoder.attemptCount, 1)
    }

    @MainActor
    func testConsentPersistsVersionTimestampAndRevisionAndCanBeRevoked() throws {
        let preferences = MemoryAISettingsPreferences()
        let acceptedAt = Date(timeIntervalSince1970: 1_800_000_000)
        let firstStore = AIConsentStore(preferences: preferences, now: { acceptedAt })

        XCTAssertFalse(firstStore.hasCurrentConsent)
        firstStore.accept()

        XCTAssertEqual(firstStore.state?.version, 1)
        XCTAssertEqual(firstStore.state?.acceptedAt, acceptedAt)
        XCTAssertEqual(
            firstStore.state?.disclosureRevision,
            AIConsentState.currentDisclosureRevision
        )

        let relaunchedStore = AIConsentStore(preferences: preferences, now: { acceptedAt })
        XCTAssertTrue(relaunchedStore.hasCurrentConsent)
        XCTAssertEqual(relaunchedStore.state, firstStore.state)

        relaunchedStore.revoke()
        XCTAssertFalse(relaunchedStore.hasCurrentConsent)
        XCTAssertNil(AIConsentStore(preferences: preferences, now: { acceptedAt }).state)
    }

    @MainActor
    func testConsentFailsClosedAndClearsEveryMalformedOrPartialRecord() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let validVersion = NSNumber(value: AIConsentState.currentVersion)
        let validTimestamp = NSNumber(value: now.timeIntervalSince1970)
        let validRevision = AIConsentState.currentDisclosureRevision
        let corruptRecords: [(version: Any?, timestamp: Any?, revision: Any?)] = [
            (nil, validTimestamp, validRevision),
            (validVersion, nil, validRevision),
            (validVersion, validTimestamp, nil),
            (NSNumber(value: true), validTimestamp, validRevision),
            (NSNumber(value: 1.0), validTimestamp, validRevision),
            (NSNumber(value: 1.5), validTimestamp, validRevision),
            (NSNumber(value: 2), validTimestamp, validRevision),
            ("1", validTimestamp, validRevision),
            (validVersion, NSNumber(value: true), validRevision),
            (validVersion, "1800000000", validRevision),
            (validVersion, NSNumber(value: Double.nan), validRevision),
            (validVersion, NSNumber(value: Double.infinity), validRevision),
            (validVersion, NSNumber(value: -Double.infinity), validRevision),
            (validVersion, NSNumber(value: 0), validRevision),
            (validVersion, NSNumber(value: -1), validRevision),
            (validVersion, NSNumber(value: now.addingTimeInterval(301).timeIntervalSince1970), validRevision),
            (validVersion, validTimestamp, "obsolete-disclosure"),
            (validVersion, validTimestamp, NSNumber(value: 1))
        ]

        for record in corruptRecords {
            let preferences = MemoryAISettingsPreferences()
            setConsentRecord(record, in: preferences)

            let store = AIConsentStore(preferences: preferences, now: { now })

            XCTAssertNil(store.state, "Record should fail closed: \(record)")
            XCTAssertFalse(store.hasCurrentConsent)
            for key in consentPreferenceKeys {
                XCTAssertNil(preferences.object(forKey: key), "Malformed record was not cleared: \(record)")
            }
        }
    }

    @MainActor
    func testConsentCurrentEvaluationRejectsAStateThatBecomesFutureDated() {
        let preferences = MemoryAISettingsPreferences()
        var now = Date(timeIntervalSince1970: 1_800_000_000)
        let store = AIConsentStore(preferences: preferences, now: { now })
        store.accept()
        XCTAssertTrue(store.hasCurrentConsent)

        now = now.addingTimeInterval(-301)

        XCTAssertFalse(store.hasCurrentConsent)
    }

    func testConsentDisclosureNamesTheCompleteNarrowRequestAllowlist() {
        XCTAssertEqual(AIConsentDisclosure.statements, [
            "Your food photo and optional note are sent through your Vercel endpoint to OpenAI.",
            "The narrow request also includes your locale and language, time zone, local meal time, and a random request ID.",
            "No HealthKit records, profile details, diagnoses, habit data, or prior meals are attached.",
            "This app and its proxy do not retain the photo on a server.",
            "Under default controls, OpenAI may retain API content in abuse-monitoring logs for up to 30 days, with documented legal or safety exceptions.",
            "OpenAI does not use API data to train or improve models unless the account explicitly opts in.",
            "The analysis is an estimate. Review and edit it before confirming a meal."
        ])
    }

    func testMealCaptureNoteLimitsUnicodeScalarsAndProducesValidRequestValue() {
        let overLimit = String(repeating: "a", count: 499) + "😀b"

        let limited = MealCaptureNote.limit(overLimit)

        XCTAssertTrue(limited.didTruncate)
        XCTAssertEqual(limited.text.unicodeScalars.count, 500)
        XCTAssertTrue(limited.text.hasSuffix("😀"))
        XCTAssertNil(MealCaptureNote.requestValue(overLimit))
        XCTAssertEqual(MealCaptureNote.requestValue("  rice bowl  "), "rice bowl")
        XCTAssertNil(MealCaptureNote.requestValue("   \n"))
    }

    @MainActor
    func testNewerPhotoPreparationWinsAndCancellationClearsImageState() async throws {
        let preprocessor = CancellationTrackingPhotoPreprocessor()
        let preparation = MealPhotoPreparation(preprocessor: preprocessor)
        let oldInput = Data([0x01])
        let newInput = Data([0x02])

        preparation.prepare(oldInput)
        XCTAssertEqual(preprocessor.started.wait(timeout: .now() + 3), .success)
        preparation.prepare(newInput)
        try await waitUntil { preparation.photo?.jpegData == newInput }

        XCTAssertEqual(preparation.photo?.jpegData, newInput)
        XCTAssertEqual(preprocessor.cancellationCount, 1)
        XCTAssertEqual(preprocessor.maximumConcurrentCalls, 1)

        preparation.prepare(oldInput)
        XCTAssertEqual(preprocessor.started.wait(timeout: .now() + 3), .success)
        preparation.cancelAndClear()
        try await waitUntil { preprocessor.cancellationCount == 2 }

        XCTAssertNil(preparation.photo)
        XCTAssertFalse(preparation.isProcessing)
        XCTAssertEqual(preprocessor.maximumConcurrentCalls, 1)
    }

    func testPreparedPhotoExitIntentDismissalClearsPendingDestination() {
        var intent = MealPreparedPhotoExitIntent()
        intent.request(.close)
        XCTAssertTrue(intent.isPresented)

        intent.isPresented = false

        XCTAssertFalse(intent.isPresented)
        XCTAssertNil(intent.consumeDestination())
    }

    func testPreparedPhotoExitIntentDiscardConsumesRequestedDestinationOnce() {
        var intent = MealPreparedPhotoExitIntent()
        intent.request(.manualEntry)

        XCTAssertEqual(intent.consumeDestination(), .manualEntry)
        XCTAssertNil(intent.consumeDestination())
    }

    @MainActor
    func testFailedPhotoReplacementKeepsPreviouslyPreparedPhoto() async throws {
        let preprocessor = SequencedPhotoPreprocessor(results: [
            .success(SanitizedMealPhoto(
                jpegData: Data([0x01]),
                pixelWidth: 1,
                pixelHeight: 1,
                mimeType: "image/jpeg"
            )),
            .failure(PhotoPreprocessingError.invalidImage)
        ])
        let preparation = MealPhotoPreparation(preprocessor: preprocessor)
        preparation.prepare(Data([0x01]))
        try await waitUntil { preparation.photo?.jpegData == Data([0x01]) }

        preparation.prepare(
            Data([0x02]),
            preservesCurrentPhoto: true
        )
        try await waitUntil { !preparation.isProcessing }

        XCTAssertEqual(preparation.photo?.jpegData, Data([0x01]))
    }

    @MainActor
    func testPreparedPhotoReadinessPausesDuringReplacementAndRestoresAfterFailureAndSuccess() async throws {
        let originalPhoto = SanitizedMealPhoto(
            jpegData: Data([0x01]),
            pixelWidth: 1,
            pixelHeight: 1,
            mimeType: "image/jpeg"
        )
        let replacementPhoto = SanitizedMealPhoto(
            jpegData: Data([0x03]),
            pixelWidth: 1,
            pixelHeight: 1,
            mimeType: "image/jpeg"
        )
        let preprocessor = ControlledPhotoPreprocessor(results: [
            .success(originalPhoto),
            .failure(PhotoPreprocessingError.invalidImage),
            .success(replacementPhoto)
        ])
        let preparation = MealPhotoPreparation(preprocessor: preprocessor)

        preparation.prepare(Data([0x01]))
        XCTAssertTrue(preprocessor.waitUntilStarted(at: 0))
        preprocessor.release(at: 0)
        try await waitUntil { preparation.photo == originalPhoto }
        XCTAssertTrue(preparation.isReadyForAnalysis)

        preparation.prepare(Data([0x02]), preservesCurrentPhoto: true)
        XCTAssertTrue(preprocessor.waitUntilStarted(at: 1))
        XCTAssertTrue(preparation.isProcessing)
        XCTAssertEqual(preparation.photo, originalPhoto)
        XCTAssertFalse(preparation.isReadyForAnalysis)
        preprocessor.release(at: 1)
        try await waitUntil { !preparation.isProcessing }
        XCTAssertEqual(preparation.photo, originalPhoto)
        XCTAssertTrue(preparation.isReadyForAnalysis)

        preparation.prepare(Data([0x03]), preservesCurrentPhoto: true)
        XCTAssertTrue(preprocessor.waitUntilStarted(at: 2))
        XCTAssertTrue(preparation.isProcessing)
        XCTAssertEqual(preparation.photo, originalPhoto)
        XCTAssertFalse(preparation.isReadyForAnalysis)
        preprocessor.release(at: 2)
        try await waitUntil {
            preparation.photo == replacementPhoto && !preparation.isProcessing
        }
        XCTAssertTrue(preparation.isReadyForAnalysis)
    }

    @MainActor
    func testAISettingsValidateHTTPSAndKeepTokenAtTaskFourCoordinates() throws {
        let preferences = MemoryAISettingsPreferences()
        let keychain = RecordingKeychainStore()
        let settings = AISettingsStore(preferences: preferences, keychain: keychain)
        let token = UUID().uuidString

        XCTAssertNotNil(settings.endpointValidationMessage("http://example.test/api/meal-estimate"))
        XCTAssertTrue(settings.saveEndpoint("https://example.test/api/meal-estimate"))
        XCTAssertEqual(settings.endpoint?.absoluteString, "https://example.test/api/meal-estimate")
        XCTAssertTrue(settings.replaceToken(token))
        XCTAssertTrue(settings.hasStoredToken)
        XCTAssertEqual(keychain.lastService, MealAnalysisConfiguration.service)
        XCTAssertEqual(keychain.lastAccount, MealAnalysisConfiguration.account)
        XCTAssertEqual(keychain.storedString, token)

        let relaunchedSettings = AISettingsStore(preferences: preferences, keychain: keychain)
        XCTAssertEqual(relaunchedSettings.endpoint, settings.endpoint)
        XCTAssertTrue(relaunchedSettings.hasStoredToken)

        relaunchedSettings.deleteToken()
        XCTAssertFalse(relaunchedSettings.hasStoredToken)
        XCTAssertNil(keychain.storedString)
    }

    @MainActor
    func testAISettingsTokenFailuresNeverExposeRawStoreErrors() {
        let replaceStore = AISettingsStore(
            preferences: MemoryAISettingsPreferences(),
            keychain: FailingAISettingsKeychain(failure: .set)
        )

        XCTAssertFalse(replaceStore.replaceToken("replacement-token"))
        XCTAssertEqual(
            replaceStore.errorMessage,
            "The replacement token could not be saved. Try again."
        )
        XCTAssertFalse(replaceStore.errorMessage?.contains(SentinelAISettingsError.text) == true)

        let deleteStore = AISettingsStore(
            preferences: MemoryAISettingsPreferences(),
            keychain: FailingAISettingsKeychain(token: "stored-token", failure: .delete)
        )
        XCTAssertTrue(deleteStore.hasStoredToken)

        deleteStore.deleteToken()

        XCTAssertTrue(deleteStore.hasStoredToken)
        XCTAssertEqual(
            deleteStore.errorMessage,
            "The stored token could not be deleted. Try again."
        )
        XCTAssertFalse(deleteStore.errorMessage?.contains(SentinelAISettingsError.text) == true)
    }

    @MainActor
    func testAISettingsConnectionFailuresUseOnlyCuratedPublicMessages() async {
        let cases: [(AISettingsConnectionFailure, String)] = [
            (
                .raw,
                "The connection could not be tested. Try again."
            ),
            (
                .rejected,
                "The endpoint rejected the stored token. Replace the token and try again."
            ),
            (
                .unavailable,
                "The endpoint could not be reached. Check the URL and try again."
            )
        ]

        for (failure, expectedMessage) in cases {
            let settings = AISettingsStore(
                preferences: MemoryAISettingsPreferences(),
                keychain: RecordingKeychainStore(token: "stored-token"),
                connectionTester: FailingAISettingsConnectionTester(failure: failure)
            )
            XCTAssertTrue(settings.saveEndpoint("https://example.test/api/meal-estimate"))

            await settings.testConnection()

            XCTAssertEqual(settings.errorMessage, expectedMessage, "Failure: \(failure)")
            XCTAssertFalse(settings.errorMessage?.contains(SentinelAISettingsError.text) == true)
            XCTAssertNil(settings.statusMessage)
            XCTAssertFalse(settings.isTestingConnection)
        }
    }

    func testConnectionProbeUsesAuthenticatedJSONPostWithoutPhotoOrMultipart() async throws {
        let token = UUID().uuidString
        let keychain = RecordingKeychainStore(token: token)
        let capturedRequest = LockedBox<URLRequest?>(nil)
        MealAnalysisURLProtocol.install { request in
            capturedRequest.withValue { $0 = request }
            return MealAnalysisURLProtocol.Stub(
                response: HTTPURLResponse(
                    url: try XCTUnwrap(request.url),
                    statusCode: 415,
                    httpVersion: nil,
                    headerFields: ["Content-Type": "application/json; charset=utf-8"]
                )!,
                data: connectionProbeErrorData()
            )
        }
        let configuration = MealAnalysisConfiguration(
            endpoint: URL(string: "https://example.test/api/meal-estimate")!,
            keychain: keychain
        )
        let tester = URLSessionMealConnectionTester(urlProtocolClass: MealAnalysisURLProtocol.self)

        try await tester.test(configuration: configuration)

        let request = try XCTUnwrap(capturedRequest.value)
        XCTAssertEqual(request.httpMethod, "POST")
        let body = try request.bodyData()
        XCTAssertEqual(body, Data("{}".utf8))
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "application/json")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Cache-Control"), "no-store")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer \(token)")
        XCTAssertFalse(body.starts(with: [0xff, 0xd8, 0xff]))
        XCTAssertFalse(
            request.value(forHTTPHeaderField: "Content-Type")?.contains("multipart/form-data") == true
        )
    }

    func testConnectionProbeRejectsUnauthorizedToken() async throws {
        MealAnalysisURLProtocol.install { request in
            MealAnalysisURLProtocol.Stub(
                response: HTTPURLResponse(
                    url: try XCTUnwrap(request.url),
                    statusCode: 401,
                    httpVersion: nil,
                    headerFields: ["Content-Type": "application/json"]
                )!,
                data: connectionProbeErrorData(code: "AUTH_REQUIRED")
            )
        }
        let tester = URLSessionMealConnectionTester(urlProtocolClass: MealAnalysisURLProtocol.self)

        let error = await captureAsyncError {
            try await tester.test(configuration: connectionProbeConfiguration())
        }

        XCTAssertEqual(error as? AISettingsError, .connectionRejected)
    }

    func testConnectionProbeRejectsMalformedOrMismatched415() async throws {
        let invalidResponses: [(Data, [String: String])] = [
            (Data("{".utf8), ["Content-Type": "application/json"]),
            (connectionProbeErrorData(schemaVersion: 2), ["Content-Type": "application/json"]),
            (connectionProbeErrorData(code: "INVALID_REQUEST"), ["Content-Type": "application/json"]),
            (connectionProbeErrorData(message: "The content type is unsupported."), ["Content-Type": "application/json"]),
            (connectionProbeErrorData { $0["extra"] = true }, ["Content-Type": "application/json"]),
            (connectionProbeErrorData {
                var error = $0["error"] as! [String: Any]
                error["extra"] = true
                $0["error"] = error
            }, ["Content-Type": "application/json"]),
            (connectionProbeErrorData {
                var error = $0["error"] as! [String: Any]
                error.removeValue(forKey: "message")
                $0["error"] = error
            }, ["Content-Type": "application/json"]),
            (connectionProbeErrorData(), ["Content-Type": "text/plain"])
        ]
        let tester = URLSessionMealConnectionTester(urlProtocolClass: MealAnalysisURLProtocol.self)

        for (data, headers) in invalidResponses {
            MealAnalysisURLProtocol.install { request in
                MealAnalysisURLProtocol.Stub(
                    response: HTTPURLResponse(
                        url: try XCTUnwrap(request.url),
                        statusCode: 415,
                        httpVersion: nil,
                        headerFields: headers
                    )!,
                    data: data
                )
            }

            let error = await captureAsyncError {
                try await tester.test(configuration: connectionProbeConfiguration())
            }

            XCTAssertEqual(error as? AISettingsError, .connectionUnavailable)
        }
    }

    func testConnectionProbeRejectsUnexpectedStatusAndCodePair() async throws {
        MealAnalysisURLProtocol.install { request in
            MealAnalysisURLProtocol.Stub(
                response: HTTPURLResponse(
                    url: try XCTUnwrap(request.url),
                    statusCode: 500,
                    httpVersion: nil,
                    headerFields: ["Content-Type": "application/json"]
                )!,
                data: connectionProbeErrorData()
            )
        }
        let tester = URLSessionMealConnectionTester(urlProtocolClass: MealAnalysisURLProtocol.self)

        let error = await captureAsyncError {
            try await tester.test(configuration: connectionProbeConfiguration())
        }

        XCTAssertEqual(error as? AISettingsError, .connectionUnavailable)
    }

    func testConnectionProbeMapsTransportFailureWithoutRetryingAnalysis() async throws {
        let requestCount = LockedBox(0)
        MealAnalysisURLProtocol.install { _ in
            requestCount.withValue { $0 += 1 }
            throw URLError(.notConnectedToInternet)
        }
        let tester = URLSessionMealConnectionTester(urlProtocolClass: MealAnalysisURLProtocol.self)

        let error = await captureAsyncError {
            try await tester.test(configuration: connectionProbeConfiguration())
        }

        XCTAssertEqual(error as? AISettingsError, .connectionUnavailable)
        XCTAssertEqual(requestCount.value, 1)
    }

    func testConnectionProbeRejectsSameOrigin307WithoutForwarding() async throws {
        try await assertConnectionProbeRejectsRedirect(
            statusCode: 307,
            redirectURL: URL(string: "https://example.test/api/redirected")!
        )
    }

    func testConnectionProbeRejectsSameOrigin308WithoutForwarding() async throws {
        try await assertConnectionProbeRejectsRedirect(
            statusCode: 308,
            redirectURL: URL(string: "https://example.test/api/redirected")!
        )
    }

    func testConnectionProbeRejectsCrossOrigin307WithoutForwarding() async throws {
        try await assertConnectionProbeRejectsRedirect(
            statusCode: 307,
            redirectURL: URL(string: "https://redirected.example.test/api/meal-estimate")!
        )
    }

    func testConnectionProbeRejectsCrossOrigin308WithoutForwarding() async throws {
        try await assertConnectionProbeRejectsRedirect(
            statusCode: 308,
            redirectURL: URL(string: "https://redirected.example.test/api/meal-estimate")!
        )
    }

    func testConnectionProbeCancelsOversizedChunkedResponseWithoutContentLength() async throws {
        let exactEnvelope = connectionProbeErrorData()
        let oversizedWhitespace = Data(
            repeating: 0x20,
            count: URLSessionMealConnectionTester.maximumResponseBytes + 1
        )
        MealAnalysisURLProtocol.install { request in
            MealAnalysisURLProtocol.Stub(
                response: HTTPURLResponse(
                    url: try XCTUnwrap(request.url),
                    statusCode: 415,
                    httpVersion: nil,
                    headerFields: ["Content-Type": "application/json"]
                )!,
                data: Data(),
                streamedChunks: [exactEnvelope, oversizedWhitespace, Data("   ".utf8)],
                streamDelay: 0.03
            )
        }
        let tester = URLSessionMealConnectionTester(urlProtocolClass: MealAnalysisURLProtocol.self)

        let error = await captureAsyncError {
            try await tester.test(configuration: connectionProbeConfiguration())
        }
        try await waitUntil {
            MealAnalysisURLProtocol.stopLoadingCount >= 1
        }

        XCTAssertEqual(error as? AISettingsError, .connectionUnavailable)
        XCTAssertEqual(MealAnalysisURLProtocol.deliveredStreamChunkCount, 2)
        XCTAssertGreaterThanOrEqual(MealAnalysisURLProtocol.stopLoadingCount, 1)
    }

    @MainActor
    func testObsoleteConnectionProbeCannotPublishAfterEndpointAndTokenMutation() async throws {
        let preferences = MemoryAISettingsPreferences()
        let keychain = RecordingKeychainStore(token: UUID().uuidString)
        let tester = DelayedMealConnectionTester()
        let settings = AISettingsStore(
            preferences: preferences,
            keychain: keychain,
            connectionTester: tester
        )
        XCTAssertTrue(settings.saveEndpoint("https://example.test/old"))
        let probe = Task { await settings.testConnection() }
        await tester.waitUntilStarted()

        XCTAssertTrue(settings.saveEndpoint("https://example.test/new"))
        XCTAssertTrue(settings.replaceToken(UUID().uuidString))
        await tester.succeed()
        await probe.value

        XCTAssertEqual(settings.endpoint?.absoluteString, "https://example.test/new")
        XCTAssertEqual(settings.statusMessage, "Replacement token saved")
        XCTAssertNil(settings.errorMessage)
        XCTAssertFalse(settings.isTestingConnection)
    }

    @MainActor
    func testPendingDraftStoreRestoresEveryStateAndNormalizesInterruptedUpload() throws {
        let container = try AppModelContainer.makeInMemory()
        let store = SwiftDataPendingMealDraftStore(container: container)

        for state in PendingMealDraftState.allCases {
            let draft = try pendingDraft(state: state)
            try store.save(draft)

            let restored = try SwiftDataPendingMealDraftStore(container: container).load()
            XCTAssertEqual(restored?.id, draft.id)
            XCTAssertEqual(restored?.requestId, draft.requestId)
            XCTAssertEqual(restored?.sanitizedJPEG, jpegData)
            XCTAssertEqual(
                restored?.state,
                state == .uploading ? .captured : state
            )
        }
    }

    @MainActor
    func testPendingDraftRoundTripsVersionedNutritionOverride() throws {
        let container = try AppModelContainer.makeInMemory()
        let store = SwiftDataPendingMealDraftStore(container: container)
        var draft = try pendingDraft(state: .needsReview)
        draft.nutritionOverride = NutritionValues(
            caloriesBest: 620,
            caloriesLower: 500,
            caloriesUpper: 760,
            proteinGrams: 31,
            carbohydrateGrams: 72,
            fatGrams: 18,
            fibreGrams: 8
        )

        try store.save(draft)
        let restored = try XCTUnwrap(store.load())

        XCTAssertEqual(restored.estimate, draft.estimate)
        XCTAssertEqual(restored.nutritionOverride, draft.nutritionOverride)
        let entity = try XCTUnwrap(
            container.mainContext.fetch(FetchDescriptor<PendingMealDraftEntity>()).first
        )
        let json = try XCTUnwrap(
            JSONSerialization.jsonObject(with: try XCTUnwrap(entity.estimateData))
                as? [String: Any]
        )
        XCTAssertEqual(json["version"] as? Int, 1)
        XCTAssertNotNil(json["estimate"])
    }

    @MainActor
    func testPendingDraftRoundTripCanonicalizesItemSumOverrideAtBothTrustBoundaries() throws {
        let container = try AppModelContainer.makeInMemory()
        let store = SwiftDataPendingMealDraftStore(container: container)
        var draft = try pendingDraft(state: .needsReview)
        let itemSum = try XCTUnwrap(draft.estimate).nutrition
        draft.nutritionOverride = itemSum

        try store.save(draft)

        let entity = try XCTUnwrap(
            container.mainContext.fetch(FetchDescriptor<PendingMealDraftEntity>()).first
        )
        var persistedJSON = try XCTUnwrap(
            JSONSerialization.jsonObject(with: try XCTUnwrap(entity.estimateData))
                as? [String: Any]
        )
        XCTAssertNil(persistedJSON["nutritionOverride"])
        XCTAssertNil(try store.load()?.nutritionOverride)

        persistedJSON["nutritionOverride"] = try JSONSerialization.jsonObject(
            with: JSONEncoder().encode(itemSum)
        )
        entity.estimateData = try JSONSerialization.data(
            withJSONObject: persistedJSON,
            options: [.sortedKeys]
        )
        try container.mainContext.save()

        let restored = try XCTUnwrap(
            SwiftDataPendingMealDraftStore(container: container).load()
        )
        XCTAssertNil(restored.nutritionOverride)
        XCTAssertEqual(restored.estimate?.nutrition, itemSum)
    }

    @MainActor
    func testPendingDraftLoadsLegacyRawEstimateWithNoOverride() throws {
        let container = try AppModelContainer.makeInMemory()
        let store = SwiftDataPendingMealDraftStore(container: container)
        let draft = try pendingDraft(state: .needsReview)
        try store.save(draft)
        let entity = try XCTUnwrap(
            container.mainContext.fetch(FetchDescriptor<PendingMealDraftEntity>()).first
        )
        entity.estimateData = try JSONEncoder().encode(try XCTUnwrap(draft.estimate))
        try container.mainContext.save()

        let restored = try XCTUnwrap(store.load())
        XCTAssertEqual(restored.estimate, draft.estimate)
        XCTAssertNil(restored.nutritionOverride)
    }

    @MainActor
    func testPendingDraftReplaceDeleteAndFailedSaveAreAtomic() throws {
        let container = try AppModelContainer.makeInMemory()
        let saver = ToggleModelContextSaver()
        let store = SwiftDataPendingMealDraftStore(container: container, saver: saver)
        let first = try pendingDraft(state: .captured)
        var replacement = try pendingDraft(state: .failed)
        replacement = replacement.replacingIdentity(id: UUID(), requestId: UUID())

        try store.save(first)
        try store.save(replacement)
        XCTAssertEqual(try store.load()?.id, replacement.id)
        XCTAssertEqual(try container.mainContext.fetch(FetchDescriptor<PendingMealDraftEntity>()).count, 1)

        saver.shouldFail = true
        let failedReplacement = try pendingDraft(state: .captured)
            .replacingIdentity(id: UUID(), requestId: UUID())
        XCTAssertThrowsError(try store.save(failedReplacement))
        XCTAssertEqual(try store.load()?.id, replacement.id)
        XCTAssertEqual(try container.mainContext.fetch(FetchDescriptor<PendingMealDraftEntity>()).count, 1)

        saver.shouldFail = false
        try store.delete()
        XCTAssertNil(try store.load())
        XCTAssertTrue(try container.mainContext.fetch(FetchDescriptor<PendingMealDraftEntity>()).isEmpty)
    }

    @MainActor
    func testCorruptPersistedDraftsFailClosedAndAreNeverAnalyzed() async throws {
        let container = try AppModelContainer.makeInMemory()
        let store = SwiftDataPendingMealDraftStore(container: container)
        try store.save(try pendingDraft(state: .captured))
        let entity = try XCTUnwrap(
            container.mainContext.fetch(FetchDescriptor<PendingMealDraftEntity>()).first
        )
        entity.stateRawValue = "raw upstream response body"
        entity.note = String(repeating: "x", count: 501)
        entity.sanitizedJPEG = Data([0x00, 0x01])
        try container.mainContext.save()

        XCTAssertEqual(
            captureError { try store.load() } as? PendingMealDraftStoreError,
            .invalidState
        )

        let preferences = MemoryAISettingsPreferences()
        let consent = AIConsentStore(preferences: preferences, now: { fixedNow })
        consent.accept()
        let analyzer = RecordingDraftAnalyzer(outcomes: [.success])
        let coordinator = try taskSixCoordinator(pendingDraftStore: store)
        let workflow = MealDraftWorkflow(
            store: store,
            initialDraft: coordinator.pendingMealDraft,
            consent: consent,
            analyzerFactory: { analyzer },
            now: { fixedNow },
            localeIdentifier: { "en-SG" },
            timeZoneIdentifier: { "Asia/Singapore" }
        )

        XCTAssertNil(workflow.draft)
        XCTAssertEqual(coordinator.pendingDraftRestorationIssue, .corruptDraftDiscarded)
        XCTAssertTrue(try container.mainContext.fetch(FetchDescriptor<PendingMealDraftEntity>()).isEmpty)
        let corruptDraftRequestCount = await analyzer.requestCount
        XCTAssertEqual(corruptDraftRequestCount, 0)
    }

    @MainActor
    func testUnknownPersistedReviewVersionIsDiscardedAndNeverAnalyzed() async throws {
        let container = try AppModelContainer.makeInMemory()
        let store = SwiftDataPendingMealDraftStore(container: container)
        try store.save(try pendingDraft(state: .needsReview))
        let entity = try XCTUnwrap(
            container.mainContext.fetch(FetchDescriptor<PendingMealDraftEntity>()).first
        )
        try setPersistedReviewVersion(2, on: entity)
        try container.mainContext.save()

        XCTAssertEqual(
            captureError { try store.load() } as? PendingMealDraftStoreError,
            .invalidEstimate
        )

        let analyzer = RecordingDraftAnalyzer(outcomes: [.success])
        let coordinator = try taskSixCoordinator(pendingDraftStore: store)
        let workflow = MealDraftWorkflow(
            store: store,
            initialDraft: coordinator.pendingMealDraft,
            consent: acceptedConsentStore(),
            analyzerFactory: { analyzer },
            now: { fixedNow },
            localeIdentifier: { "en-SG" },
            timeZoneIdentifier: { "Asia/Singapore" }
        )

        XCTAssertNil(workflow.draft)
        XCTAssertEqual(coordinator.pendingDraftRestorationIssue, .corruptDraftDiscarded)
        XCTAssertTrue(try container.mainContext.fetch(FetchDescriptor<PendingMealDraftEntity>()).isEmpty)
        let requestCount = await analyzer.requestCount
        XCTAssertEqual(requestCount, 0)
    }

    @MainActor
    func testVersionBearingLegacyShapedEstimateIsDiscardedAndNeverAnalyzed() async throws {
        let container = try AppModelContainer.makeInMemory()
        let store = SwiftDataPendingMealDraftStore(container: container)
        let draft = try pendingDraft(state: .needsReview)
        try store.save(draft)
        let entity = try XCTUnwrap(
            container.mainContext.fetch(FetchDescriptor<PendingMealDraftEntity>()).first
        )
        try setVersionBearingLegacyEstimate(
            2,
            estimate: try XCTUnwrap(draft.estimate),
            on: entity
        )
        try container.mainContext.save()

        XCTAssertEqual(
            captureError { try store.load() } as? PendingMealDraftStoreError,
            .invalidEstimate
        )

        let analyzer = RecordingDraftAnalyzer(outcomes: [.success])
        let coordinator = try taskSixCoordinator(pendingDraftStore: store)
        let workflow = MealDraftWorkflow(
            store: store,
            initialDraft: coordinator.pendingMealDraft,
            consent: acceptedConsentStore(),
            analyzerFactory: { analyzer },
            now: { fixedNow },
            localeIdentifier: { "en-SG" },
            timeZoneIdentifier: { "Asia/Singapore" }
        )

        XCTAssertNil(workflow.draft)
        XCTAssertEqual(coordinator.pendingDraftRestorationIssue, .corruptDraftDiscarded)
        XCTAssertTrue(try container.mainContext.fetch(FetchDescriptor<PendingMealDraftEntity>()).isEmpty)
        let requestCount = await analyzer.requestCount
        XCTAssertEqual(requestCount, 0)
    }

    @MainActor
    func testCentralRestorationPreservesTransientFailureAndRetriesWithoutDeleting() throws {
        let persisted = try pendingDraft(state: .failed)
        let store = MemoryPendingMealDraftStore(draft: persisted)
        store.loadError = SyntheticPendingDraftStoreError.transient
        let coordinator = try taskSixCoordinator(pendingDraftStore: store)

        XCTAssertNil(coordinator.pendingMealDraft)
        XCTAssertEqual(coordinator.pendingDraftRestorationIssue, .storageUnavailable)
        XCTAssertEqual(store.loadCallCount, 1)
        XCTAssertEqual(store.deleteCallCount, 0)

        store.loadError = nil
        coordinator.reloadPendingMealDraft()

        XCTAssertEqual(coordinator.pendingMealDraft, persisted)
        XCTAssertNil(coordinator.pendingDraftRestorationIssue)
        XCTAssertEqual(store.loadCallCount, 2)
        XCTAssertEqual(store.deleteCallCount, 0)
    }

    @MainActor
    func testCentralRestorationDeletesTypedCorruptionAndWorkflowDoesNotLoadAgain() throws {
        let store = MemoryPendingMealDraftStore(draft: try pendingDraft(state: .captured))
        store.loadError = PendingMealDraftStoreError.invalidState
        let coordinator = try taskSixCoordinator(pendingDraftStore: store)

        XCTAssertNil(coordinator.pendingMealDraft)
        XCTAssertEqual(coordinator.pendingDraftRestorationIssue, .corruptDraftDiscarded)
        XCTAssertEqual(store.loadCallCount, 1)
        XCTAssertEqual(store.deleteCallCount, 1)

        let workflow = MealDraftWorkflow(
            store: store,
            initialDraft: coordinator.pendingMealDraft,
            consent: acceptedConsentStore(),
            analyzerFactory: { RecordingDraftAnalyzer(outcomes: [.success]) },
            now: { fixedNow }
        )

        XCTAssertNil(workflow.draft)
        XCTAssertEqual(store.loadCallCount, 1)
        XCTAssertEqual(store.deleteCallCount, 1)
    }

    @MainActor
    func testReviewEditsPersistValueForValueAndFailedSaveKeepsOriginal() throws {
        let original = try pendingDraft(state: .needsReview)
        let store = MemoryPendingMealDraftStore(draft: original)
        let workflow = MealDraftWorkflow(
            store: store,
            initialDraft: original,
            consent: acceptedConsentStore(),
            analyzerFactory: { RecordingDraftAnalyzer(outcomes: [.success]) },
            now: { fixedNow.addingTimeInterval(90) }
        )
        var edited = try XCTUnwrap(original.estimate)
        edited.mealName = "Edited chicken rice"
        edited.items[0].name = "Roast chicken rice"
        edited.items[0].assumptions = ["Duplicate", "Duplicate"]
        edited.confidence = .low
        edited.confidenceReasons = ["Portion partly hidden", "Portion partly hidden"]
        edited.assumptions = ["Shared serving", "Shared serving"]
        edited.warnings = ["Estimate only", "Estimate only"]
        edited = try MealEstimateValidator.recalculated(edited)
        let nutritionOverride = NutritionValues(
            caloriesBest: 620,
            caloriesLower: 500,
            caloriesUpper: 760,
            proteinGrams: 31,
            carbohydrateGrams: 72,
            fatGrams: 18,
            fibreGrams: 8
        )
        let editedTimestamp = fixedMealTime.addingTimeInterval(1_800)

        try workflow.persistReview(
            reviewedEstimate: ReviewedMealEstimate(
                estimate: edited,
                nutritionOverride: nutritionOverride
            ),
            mealTimestamp: editedTimestamp,
            note: "  Extra sauce \n"
        )

        let saved = try XCTUnwrap(store.draft)
        XCTAssertEqual(saved.id, original.id)
        XCTAssertEqual(saved.requestId, original.requestId)
        XCTAssertEqual(saved.sanitizedJPEG, original.sanitizedJPEG)
        XCTAssertEqual(saved.note, "Extra sauce")
        XCTAssertEqual(saved.createdAt, original.createdAt)
        XCTAssertEqual(saved.state, .needsReview)
        XCTAssertEqual(saved.estimate, edited)
        XCTAssertEqual(saved.nutritionOverride, nutritionOverride)
        XCTAssertEqual(saved.mealTimestamp, editedTimestamp)

        var rejected = edited
        rejected.mealName = "Must not replace saved review"
        store.saveError = SyntheticPendingDraftStoreError.transient
        XCTAssertThrowsError(try workflow.persistReview(
            reviewedEstimate: ReviewedMealEstimate(
                estimate: rejected,
                nutritionOverride: NutritionValues(
                    caloriesBest: 700,
                    caloriesLower: 600,
                    caloriesUpper: 800,
                    proteinGrams: 40,
                    carbohydrateGrams: 80,
                    fatGrams: 20,
                    fibreGrams: 10
                )
            ),
            mealTimestamp: editedTimestamp.addingTimeInterval(60),
            note: "Must not replace saved note"
        ))
        XCTAssertEqual(workflow.draft, saved)
        XCTAssertEqual(store.draft, saved)

        store.saveError = nil
        let relaunchedCoordinator = try taskSixCoordinator(pendingDraftStore: store)
        let relaunchedWorkflow = MealDraftWorkflow(
            store: store,
            initialDraft: relaunchedCoordinator.pendingMealDraft,
            consent: acceptedConsentStore(),
            analyzerFactory: { RecordingDraftAnalyzer(outcomes: [.success]) }
        )
        XCTAssertEqual(relaunchedWorkflow.draft, saved)
    }

    @MainActor
    func testEveryNonPhotoFixtureUsesFailFastAnalyzerEvenWhenConfigured() async throws {
        for fixtureArgument in [
            "-FixtureDashboard",
            "-FixtureMissingActivity",
            "-FixtureNoSleep",
            "-FixtureNoDashboard"
        ] {
            let dependencies = AppLaunchDependencies.make(
                launchArguments: [fixtureArgument, "-DisableNetwork"]
            )
            XCTAssertTrue(dependencies.aiSettings.saveEndpoint(
                "https://configured.example.test/api/meal-estimate"
            ))
            XCTAssertTrue(dependencies.aiSettings.replaceToken(UUID().uuidString))
            let analyzer = try dependencies.mealAnalyzerFactory()
            let request = MealAnalysisRequest(
                requestId: UUID(),
                jpegData: jpegData,
                note: "fixture only",
                locale: "en-SG",
                timeZone: "Asia/Singapore",
                mealTimestamp: fixedMealTime
            )

            let error = await captureAsyncError {
                try await analyzer.analyze(request)
            }

            XCTAssertEqual(error as? MealAnalysisError, .unavailable, fixtureArgument)
        }
    }

    func testProcessLocalAIStoresRetainValuesWithoutSharingAcrossInstances() throws {
        let firstPreferences = MemoryAISettingsPreferences()
        let firstKeychain = MemoryKeychainStore()
        let secondPreferences = MemoryAISettingsPreferences()
        let secondKeychain = MemoryKeychainStore()

        firstPreferences.set("https://fixture.example.test/api/meal-estimate", forKey: "endpoint")
        try firstKeychain.set(
            Data("fixture-token".utf8),
            service: MealAnalysisConfiguration.service,
            account: MealAnalysisConfiguration.account
        )

        XCTAssertEqual(
            firstPreferences.object(forKey: "endpoint") as? String,
            "https://fixture.example.test/api/meal-estimate"
        )
        XCTAssertEqual(
            try firstKeychain.data(
                service: MealAnalysisConfiguration.service,
                account: MealAnalysisConfiguration.account
            ),
            Data("fixture-token".utf8)
        )
        XCTAssertNil(secondPreferences.object(forKey: "endpoint"))
        XCTAssertNil(try secondKeychain.data(
            service: MealAnalysisConfiguration.service,
            account: MealAnalysisConfiguration.account
        ))
    }

    @MainActor
    func testFixtureAIDependenciesIgnorePersistentStoresAndSeedFreshMemoryState() throws {
        let persistentPreferences = RecordingAISettingsPreferences(values: [
            "aiMealPhoto.endpoint": "https://persistent.example.test/api/meal-estimate",
            "aiMealPhotoConsent.version": AIConsentState.currentVersion,
            "aiMealPhotoConsent.acceptedAt": Date().timeIntervalSince1970,
            "aiMealPhotoConsent.disclosureRevision": AIConsentState.currentDisclosureRevision
        ])
        let persistentKeychain = RecordingKeychainStore(token: "persistent-token")
        var preferencesConstructions = 0
        var keychainConstructions = 0

        let first = AppLaunchDependencies.make(
            launchArguments: ["-FixtureMealPhoto", "-ResetFixtureStore", "-DisableNetwork"],
            liveAIPreferences: {
                preferencesConstructions += 1
                return persistentPreferences
            },
            liveAIKeychain: {
                keychainConstructions += 1
                return persistentKeychain
            }
        )

        XCTAssertEqual(preferencesConstructions, 0)
        XCTAssertEqual(keychainConstructions, 0)
        XCTAssertEqual(persistentPreferences.readCount, 0)
        XCTAssertEqual(persistentPreferences.writeCount, 0)
        XCTAssertEqual(persistentKeychain.readCount, 0)
        XCTAssertEqual(persistentKeychain.writeCount, 0)
        XCTAssertNil(first.aiSettings.endpoint)
        XCTAssertFalse(first.aiSettings.hasStoredToken)
        XCTAssertFalse(first.consentStore.hasCurrentConsent)

        XCTAssertTrue(first.aiSettings.saveEndpoint("https://fixture.example.test/api/meal-estimate"))
        XCTAssertTrue(first.aiSettings.replaceToken("fixture-token"))
        first.consentStore.accept()
        XCTAssertTrue(first.aiSettings.hasStoredToken)
        XCTAssertTrue(first.consentStore.hasCurrentConsent)

        let second = AppLaunchDependencies.make(
            launchArguments: ["-FixtureMealPhoto", "-ResetFixtureStore", "-DisableNetwork"],
            liveAIPreferences: {
                preferencesConstructions += 1
                return persistentPreferences
            },
            liveAIKeychain: {
                keychainConstructions += 1
                return persistentKeychain
            }
        )

        XCTAssertNil(second.aiSettings.endpoint)
        XCTAssertFalse(second.aiSettings.hasStoredToken)
        XCTAssertFalse(second.consentStore.hasCurrentConsent)
        XCTAssertEqual(preferencesConstructions, 0)
        XCTAssertEqual(keychainConstructions, 0)
        XCTAssertEqual(persistentPreferences.readCount, 0)
        XCTAssertEqual(persistentPreferences.writeCount, 0)
        XCTAssertEqual(persistentKeychain.readCount, 0)
        XCTAssertEqual(persistentKeychain.writeCount, 0)
        XCTAssertEqual(persistentKeychain.storedString, "persistent-token")
        XCTAssertEqual(
            persistentPreferences.storedValue(forKey: "aiMealPhoto.endpoint") as? String,
            "https://persistent.example.test/api/meal-estimate"
        )
    }

    @MainActor
    func testDraftValidationRejectsUUIDEstimateNoteImageAndPrivateErrorCorruption() throws {
        let container = try AppModelContainer.makeInMemory()
        let store = SwiftDataPendingMealDraftStore(container: container)
        let estimate = try XCTUnwrap(pendingDraft(state: .needsReview).estimate)

        let mutations: [(
            mutate: (PendingMealDraftEntity) throws -> Void,
            expectedError: PendingMealDraftStoreError
        )] = [
            ({ $0.requestID = "not-a-uuid" }, .invalidIdentifier),
            ({ $0.note = String(repeating: "n", count: 501) }, .invalidNote),
            ({
                $0.sanitizedJPEG = Data(repeating: 0xff, count: 2 * 1_024 * 1_024 + 1)
            }, .invalidJPEG),
            ({
                $0.lastPublicErrorCode = "server said user@example.test"
            }, .invalidState),
            ({ $0.estimateData = Data("not-json".utf8) }, .invalidEstimate),
            ({ try setPersistedReviewVersion(2, on: $0) }, .invalidEstimate),
            ({ $0.estimateData = Data(#"{"version":1}"#.utf8) }, .invalidEstimate),
            ({
                try setVersionBearingLegacyEstimate(
                    "2",
                    estimate: estimate,
                    on: $0
                )
            }, .invalidEstimate)
        ]

        for (index, mutation) in mutations.enumerated() {
            try store.delete()
            try store.save(try pendingDraft(state: .needsReview))
            let entity = try XCTUnwrap(
                container.mainContext.fetch(FetchDescriptor<PendingMealDraftEntity>()).first
            )
            try mutation.mutate(entity)
            try container.mainContext.save()
            XCTAssertEqual(
                captureError { try store.load() } as? PendingMealDraftStoreError,
                mutation.expectedError,
                "mutation \(index)"
            )
        }
    }

    @MainActor
    func testDraftValidationRejectsMarkerWrappedInvalidJPEGBeforeUpload() throws {
        let container = try AppModelContainer.makeInMemory()
        let store = SwiftDataPendingMealDraftStore(container: container)
        var draft = try pendingDraft(state: .captured)
        draft.sanitizedJPEG = Data([0xff, 0xd8, 0xff, 0xe0, 0x00, 0x02, 0xff, 0xd9])

        XCTAssertEqual(
            captureError { try store.save(draft) } as? PendingMealDraftStoreError,
            .invalidJPEG
        )
        XCTAssertTrue(
            try container.mainContext.fetch(FetchDescriptor<PendingMealDraftEntity>()).isEmpty
        )
    }

    func testVisualFixtureJPEGPassesTheSameStructuralDraftBoundary() throws {
        let data = FixtureMealPhoto.makeJPEG()
        var draft = try pendingDraft(state: .captured)
        draft.sanitizedJPEG = data
        let source = try XCTUnwrap(CGImageSourceCreateWithData(
            data as CFData,
            [kCGImageSourceShouldCache: false] as CFDictionary
        ))
        let properties = try XCTUnwrap(
            CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        )

        XCTAssertLessThanOrEqual(data.count, PendingMealDraftValidator.maximumJPEGBytes)
        XCTAssertEqual(CGImageSourceGetCount(source), 1)
        XCTAssertEqual(CGImageSourceGetStatusAtIndex(source, 0), .statusComplete)
        XCTAssertEqual(properties[kCGImagePropertyPixelWidth] as? Int, 640)
        XCTAssertEqual(properties[kCGImagePropertyPixelHeight] as? Int, 480)
        XCTAssertNoThrow(try PendingMealDraftValidator.validate(draft))
    }

    @MainActor
    func testDraftConfirmationUsesOneSaveIsIdempotentAndRollsBackOnFailure() throws {
        let container = try AppModelContainer.makeInMemory()
        let saver = ToggleModelContextSaver()
        let draftStore = SwiftDataPendingMealDraftStore(container: container, saver: saver)
        var draft = try pendingDraft(state: .needsReview)
        let nutritionOverride = NutritionValues(
            caloriesBest: 620,
            caloriesLower: 500,
            caloriesUpper: 760,
            proteinGrams: 31,
            carbohydrateGrams: 72,
            fatGrams: 18,
            fibreGrams: 8
        )
        draft.nutritionOverride = nutritionOverride
        draft.note = "Stored review note"
        try draftStore.save(draft)
        saver.resetCount()
        let service = MealDraftConfirmationService(
            container: container,
            saver: saver,
            now: { fixedNow },
            timeZone: { TimeZone(identifier: "Asia/Singapore")! }
        )
        let estimate = try XCTUnwrap(draft.estimate)

        let confirmed = try service.confirm(
            draftID: draft.id,
            reviewedEstimate: ReviewedMealEstimate(
                estimate: estimate,
                nutritionOverride: nutritionOverride
            ),
            mealTimestamp: draft.mealTimestamp,
            note: draft.note
        )

        XCTAssertEqual(saver.saveCount, 1)
        XCTAssertEqual(confirmed.id, draft.id)
        XCTAssertEqual(confirmed.source, .aiPhoto)
        XCTAssertEqual(confirmed.status, .confirmed)
        XCTAssertEqual(confirmed.nutrition, nutritionOverride)
        XCTAssertEqual(confirmed.note, "Stored review note")
        XCTAssertNil(try draftStore.load())
        XCTAssertEqual(try SwiftDataMealStore(container: container).allMeals(), [confirmed])

        var invalidRepeatEstimate = estimate
        invalidRepeatEstimate.items[0].nutrition.caloriesBest = -1
        let repeated = try service.confirm(
            draftID: draft.id,
            reviewedEstimate: ReviewedMealEstimate(
                estimate: invalidRepeatEstimate,
                nutritionOverride: NutritionValues(
                    caloriesBest: 0,
                    caloriesLower: -1,
                    caloriesUpper: 0,
                    proteinGrams: .infinity,
                    carbohydrateGrams: 0,
                    fatGrams: 0,
                    fibreGrams: 0
                )
            ),
            mealTimestamp: Date(timeIntervalSinceReferenceDate: .infinity),
            note: String(
                repeating: "n",
                count: MealCaptureNote.maximumUnicodeScalars + 1
            )
        )
        XCTAssertEqual(repeated, confirmed)
        XCTAssertEqual(saver.saveCount, 1)
        XCTAssertEqual(try SwiftDataMealStore(container: container).allMeals().count, 1)

        var rollbackDraft = try pendingDraft(state: .needsReview)
            .replacingIdentity(id: UUID(), requestId: UUID())
        rollbackDraft.mealTimestamp = fixedMealTime.addingTimeInterval(3_600)
        rollbackDraft.note = "Rollback must preserve this note"
        rollbackDraft.nutritionOverride = nutritionOverride
        try draftStore.save(rollbackDraft)
        saver.shouldFail = true
        XCTAssertThrowsError(try service.confirm(
            draftID: rollbackDraft.id,
            reviewedEstimate: ReviewedMealEstimate(
                estimate: try XCTUnwrap(rollbackDraft.estimate),
                nutritionOverride: rollbackDraft.nutritionOverride
            ),
            mealTimestamp: rollbackDraft.mealTimestamp,
            note: rollbackDraft.note
        ))
        XCTAssertEqual(try draftStore.load(), rollbackDraft)
        XCTAssertNil(try SwiftDataMealStore(container: container).meal(id: rollbackDraft.id))
    }

    @MainActor
    func testDraftConfirmationUsesOverrideAndPreservesDetectedItems() throws {
        let container = try AppModelContainer.makeInMemory()
        let draftStore = SwiftDataPendingMealDraftStore(container: container)
        let draft = try pendingDraft(state: .needsReview)
        try draftStore.save(draft)
        let base = try XCTUnwrap(draft.estimate)
        let override = NutritionValues(
            caloriesBest: 620,
            caloriesLower: 500,
            caloriesUpper: 760,
            proteinGrams: 31,
            carbohydrateGrams: 72,
            fatGrams: 18,
            fibreGrams: 8
        )
        let reviewed = ReviewedMealEstimate(
            estimate: base,
            nutritionOverride: override
        )

        let meal = try MealDraftConfirmationService(container: container).confirm(
            draftID: draft.id,
            reviewedEstimate: reviewed,
            mealTimestamp: draft.mealTimestamp,
            note: "Extra sauce"
        )

        XCTAssertEqual(meal.nutrition, override)
        XCTAssertEqual(meal.note, "Extra sauce")
        XCTAssertEqual(meal.items.map(\.nutrition), base.items.map(\.nutrition))
        XCTAssertNil(try draftStore.load())
    }

    @MainActor
    func testInvalidReviewedEstimateCannotPartiallyConfirmOrDeleteDraft() throws {
        let container = try AppModelContainer.makeInMemory()
        let draftStore = SwiftDataPendingMealDraftStore(container: container)
        let draft = try pendingDraft(state: .needsReview)
        try draftStore.save(draft)
        let service = MealDraftConfirmationService(container: container)
        var invalid = try XCTUnwrap(draft.estimate)
        invalid.items[0].nutrition.caloriesBest = -1

        XCTAssertThrowsError(try service.confirm(
            draftID: draft.id,
            reviewedEstimate: ReviewedMealEstimate(
                estimate: invalid,
                nutritionOverride: NutritionValues(
                    caloriesBest: 620,
                    caloriesLower: 500,
                    caloriesUpper: 760,
                    proteinGrams: 31,
                    carbohydrateGrams: 72,
                    fatGrams: 18,
                    fibreGrams: 8
                )
            ),
            mealTimestamp: draft.mealTimestamp,
            note: "Must not persist"
        ))
        XCTAssertEqual(try draftStore.load()?.id, draft.id)
        XCTAssertTrue(try SwiftDataMealStore(container: container).allMeals().isEmpty)
    }

    @MainActor
    func testWorkflowUsesStableRequestAcrossRetryAndPersistsOnlyCuratedFailureCode() async throws {
        let store = MemoryPendingMealDraftStore()
        let consent = acceptedConsentStore()
        let analyzer = RecordingDraftAnalyzer(outcomes: [.rawFailure, .success])
        let workflow = MealDraftWorkflow(
            store: store,
            consent: consent,
            analyzerFactory: { analyzer },
            now: { fixedNow },
            localeIdentifier: { "en-SG" },
            timeZoneIdentifier: { "Asia/Singapore" }
        )

        try workflow.submit(
            sanitizedJPEG: jpegData,
            note: "Less rice",
            mealTimestamp: fixedMealTime
        )
        await workflow.waitForCurrentAnalysis()
        let failed = try XCTUnwrap(workflow.draft)
        XCTAssertEqual(failed.state, .failed)
        XCTAssertEqual(failed.lastPublicErrorCode, MealAnalysisPublicErrorCode.unavailable.rawValue)
        XCTAssertFalse(failed.lastPublicErrorCode?.contains("Synthetic private body") == true)

        try workflow.retry()
        await workflow.waitForCurrentAnalysis()
        let reviewed = try XCTUnwrap(workflow.draft)
        let requests = await analyzer.requests
        XCTAssertEqual(requests.count, 2)
        XCTAssertEqual(requests.map(\.requestId), [failed.requestId, failed.requestId])
        XCTAssertEqual(requests.map(\.jpegData), [jpegData, jpegData])
        XCTAssertEqual(requests.map(\.note), ["Less rice", "Less rice"])
        XCTAssertEqual(requests.map(\.locale), ["en-SG", "en-SG"])
        XCTAssertEqual(requests.map(\.timeZone), ["Asia/Singapore", "Asia/Singapore"])
        XCTAssertEqual(requests.map(\.mealTimestamp), [fixedMealTime, fixedMealTime])
        XCTAssertEqual(reviewed.state, .needsReview)
        XCTAssertEqual(reviewed.requestId, failed.requestId)
        XCTAssertNil(reviewed.nutritionOverride)
    }

    @MainActor
    func testFailOnceAnalysisCompletionSaveRetriesLocallyWithoutSecondAnalyzerCall() async throws {
        let store = MemoryPendingMealDraftStore()
        let analyzer = StaleCompletionDraftAnalyzer()
        let workflow = MealDraftWorkflow(
            store: store,
            consent: acceptedConsentStore(),
            analyzerFactory: { analyzer },
            now: { fixedNow },
            localeIdentifier: { "en-SG" },
            timeZoneIdentifier: { "Asia/Singapore" }
        )

        try workflow.submit(
            sanitizedJPEG: jpegData,
            note: "Keep this exact note",
            mealTimestamp: fixedMealTime
        )
        await analyzer.waitForFirstRequest()
        let requestID = try XCTUnwrap(workflow.draft?.requestId)
        store.saveFailuresRemaining = 1
        await analyzer.completeFirstRequest()
        await workflow.waitForCurrentAnalysis()

        XCTAssertEqual(workflow.draft?.state, .captured)
        XCTAssertEqual(workflow.draft?.requestId, requestID)
        XCTAssertEqual(workflow.draft?.sanitizedJPEG, jpegData)
        XCTAssertEqual(workflow.draft?.note, "Keep this exact note")
        XCTAssertEqual(store.draft?.state, .uploading)

        try workflow.retry()
        await workflow.waitForCurrentAnalysis()
        let reviewed = try XCTUnwrap(workflow.draft)
        let analyzerRequestCount = await analyzer.requestCount
        XCTAssertEqual(analyzerRequestCount, 1)
        XCTAssertEqual(reviewed.state, .needsReview)
        XCTAssertEqual(reviewed.requestId, requestID)
        XCTAssertEqual(reviewed.estimate?.requestId, requestID)
        XCTAssertEqual(store.draft, reviewed)
    }

    @MainActor
    func testFailOncePhotoFixtureSharesAnalyzerAcrossRetryFactoryCalls() async throws {
        let dependencies = AppLaunchDependencies.make(launchArguments: [
            "-FixtureMealPhoto",
            "-FixtureMealAnalysisFailOnce",
            "-DisableNetwork",
            "-ResetFixtureStore"
        ])
        let request = MealAnalysisRequest(
            requestId: UUID(),
            jpegData: try XCTUnwrap(dependencies.fixtureMealPhoto),
            note: "fixture only",
            locale: "en-SG",
            timeZone: "Asia/Singapore",
            mealTimestamp: fixedMealTime
        )

        let firstAnalyzer = try dependencies.mealAnalyzerFactory()
        let firstError = await captureAsyncError {
            try await firstAnalyzer.analyze(request)
        }
        XCTAssertEqual(firstError as? MealAnalysisError, .unavailable)
        let retryAnalyzer = try dependencies.mealAnalyzerFactory()
        let estimate = try await retryAnalyzer.analyze(request)

        XCTAssertEqual(estimate.requestId, request.requestId)
    }

    func testTaskSixUIErrorMessagesNeverExposeRawWorkflowOrSystemText() {
        let rawError = NSError(
            domain: "private persistence response",
            code: 500,
            userInfo: [NSLocalizedDescriptionKey: "raw model body user@example.test"]
        )

        let workflowMessage = MealDraftPublicMessage.workflowError(rawError)

        XCTAssertEqual(workflowMessage, MealDraftPublicMessage.storageFailure)
        XCTAssertFalse(workflowMessage.contains("raw model body"))
        XCTAssertEqual(
            MealDraftPublicMessage.captureError(rawError),
            MealDraftPublicMessage.photoFailure
        )
    }

    func testMealReviewNavigationBarDeclaresOpaqueSystemBackground() throws {
        let iosDirectory = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: iosDirectory.appendingPathComponent("MealReviewView.swift"),
            encoding: .utf8
        )

        XCTAssertTrue(source.contains(
            ".toolbarBackground(Color(uiColor: .systemBackground), for: .navigationBar)"
        ))
        XCTAssertTrue(source.contains(".toolbarBackground(.visible, for: .navigationBar)"))
        XCTAssertTrue(source.contains(".toolbarColorScheme(.dark, for: .navigationBar)"))
    }

    func testMealReviewNavigationBarDeclaresExplicitHighContrastContent() throws {
        let iosDirectory = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: iosDirectory.appendingPathComponent("MealReviewView.swift"),
            encoding: .utf8
        )

        XCTAssertTrue(source.contains("ToolbarItem(placement: .principal)"))
        XCTAssertEqual(
            source.components(separatedBy: ".foregroundStyle(.white)").count - 1,
            2
        )
    }

    @MainActor
    func testWorkflowRechecksConsentBeforeRetryAndConfigurationBeforeAnyAnalyzerCall() async throws {
        let store = MemoryPendingMealDraftStore()
        let consent = acceptedConsentStore()
        let analyzer = RecordingDraftAnalyzer(outcomes: [.unavailable, .success])
        let workflow = MealDraftWorkflow(
            store: store,
            consent: consent,
            analyzerFactory: { analyzer },
            now: { fixedNow },
            localeIdentifier: { "en-SG" },
            timeZoneIdentifier: { "Asia/Singapore" }
        )
        try workflow.submit(sanitizedJPEG: jpegData, note: nil, mealTimestamp: fixedMealTime)
        await workflow.waitForCurrentAnalysis()
        consent.revoke()

        XCTAssertEqual(captureError { try workflow.retry() } as? MealDraftWorkflowError, .consentRequired)
        XCTAssertEqual(workflow.draft?.state, .failed)
        XCTAssertEqual(
            workflow.draft?.lastPublicErrorCode,
            MealAnalysisPublicErrorCode.consentRequired.rawValue
        )
        let revokedRequestCount = await analyzer.requestCount
        XCTAssertEqual(revokedRequestCount, 1)

        let configuredStore = MemoryPendingMealDraftStore()
        let configuredConsent = acceptedConsentStore()
        let unavailableWorkflow = MealDraftWorkflow(
            store: configuredStore,
            consent: configuredConsent,
            analyzerFactory: { throw MealAnalysisError.accessTokenMissing },
            now: { fixedNow },
            localeIdentifier: { "en-SG" },
            timeZoneIdentifier: { "Asia/Singapore" }
        )
        try unavailableWorkflow.submit(
            sanitizedJPEG: jpegData,
            note: nil,
            mealTimestamp: fixedMealTime
        )
        await unavailableWorkflow.waitForCurrentAnalysis()
        XCTAssertEqual(unavailableWorkflow.draft?.state, .failed)
        XCTAssertEqual(
            unavailableWorkflow.draft?.lastPublicErrorCode,
            MealAnalysisPublicErrorCode.configurationRequired.rawValue
        )
        let unconfiguredRequestCount = await analyzer.requestCount
        XCTAssertEqual(unconfiguredRequestCount, 1)
    }

    @MainActor
    func testWorkflowRejectsConcurrentAttemptAndStaleCompletionCannotReplaceNewerDraft() async throws {
        let store = MemoryPendingMealDraftStore()
        let consent = acceptedConsentStore()
        let analyzer = StaleCompletionDraftAnalyzer()
        let workflow = MealDraftWorkflow(
            store: store,
            consent: consent,
            analyzerFactory: { analyzer },
            now: { fixedNow },
            localeIdentifier: { "en-SG" },
            timeZoneIdentifier: { "Asia/Singapore" }
        )

        try workflow.submit(sanitizedJPEG: jpegData, note: "first", mealTimestamp: fixedMealTime)
        await analyzer.waitForFirstRequest()
        XCTAssertEqual(
            captureError { try workflow.retry() } as? MealDraftWorkflowError,
            .analysisAlreadyRunning
        )

        let discardTask = Task { try await workflow.discardDraft() }
        await analyzer.completeFirstRequest()
        try await discardTask.value
        XCTAssertNil(workflow.draft)
        try workflow.submit(
            sanitizedJPEG: jpegData,
            note: "second",
            mealTimestamp: fixedMealTime.addingTimeInterval(60)
        )
        await workflow.waitForCurrentAnalysis()
        let secondRequestID = try XCTUnwrap(workflow.draft?.requestId)

        XCTAssertEqual(workflow.draft?.requestId, secondRequestID)
        XCTAssertEqual(workflow.draft?.note, "second")
        XCTAssertEqual(workflow.draft?.state, .needsReview)
        let finalRequestCount = await analyzer.requestCount
        let maximumConcurrentRequests = await analyzer.maximumConcurrentRequests
        XCTAssertEqual(finalRequestCount, 2)
        XCTAssertEqual(maximumConcurrentRequests, 1)
    }

    @MainActor
    func testKeepingDraftCancelsActiveAnalysisAndPreservesCapturedDraft() async throws {
        let store = MemoryPendingMealDraftStore()
        let analyzer = CancellationRecordingDraftAnalyzer()
        let workflow = MealDraftWorkflow(
            store: store,
            consent: acceptedConsentStore(),
            analyzerFactory: { analyzer },
            now: { fixedNow },
            localeIdentifier: { "en-SG" },
            timeZoneIdentifier: { "Asia/Singapore" }
        )
        try workflow.submit(
            sanitizedJPEG: jpegData,
            note: "Preserve this draft",
            mealTimestamp: fixedMealTime
        )
        await analyzer.waitUntilStarted()
        let draftID = try XCTUnwrap(workflow.draft?.id)
        XCTAssertEqual(workflow.draft?.state, .uploading)
        XCTAssertNil(workflow.draft?.nutritionOverride)
        XCTAssertNil(store.draft?.nutritionOverride)

        try await workflow.keepDraftAndCancel()

        let cancellationCount = await analyzer.cancellationCount
        let requestCount = await analyzer.requestCount
        XCTAssertEqual(cancellationCount, 1)
        XCTAssertEqual(requestCount, 1)
        XCTAssertFalse(workflow.isAnalyzing)
        XCTAssertEqual(workflow.draft?.id, draftID)
        XCTAssertEqual(workflow.draft?.state, .captured)
        XCTAssertNil(workflow.draft?.nutritionOverride)
        XCTAssertNil(store.draft?.nutritionOverride)
        XCTAssertEqual(store.draft, workflow.draft)
        XCTAssertEqual(store.deleteCallCount, 0)
    }

    @MainActor
    func testDiscardingDraftCancelsActiveAnalysisAndDeletesDraft() async throws {
        let store = MemoryPendingMealDraftStore()
        let analyzer = CancellationRecordingDraftAnalyzer()
        let workflow = MealDraftWorkflow(
            store: store,
            consent: acceptedConsentStore(),
            analyzerFactory: { analyzer },
            now: { fixedNow },
            localeIdentifier: { "en-SG" },
            timeZoneIdentifier: { "Asia/Singapore" }
        )
        try workflow.submit(
            sanitizedJPEG: jpegData,
            note: "Discard this draft",
            mealTimestamp: fixedMealTime
        )
        await analyzer.waitUntilStarted()

        try await workflow.discardDraft()

        let cancellationCount = await analyzer.cancellationCount
        let requestCount = await analyzer.requestCount
        XCTAssertEqual(cancellationCount, 1)
        XCTAssertEqual(requestCount, 1)
        XCTAssertFalse(workflow.isAnalyzing)
        XCTAssertNil(workflow.draft)
        XCTAssertNil(store.draft)
        XCTAssertEqual(store.deleteCallCount, 1)
    }

    @MainActor
    func testPendingAndFailedDraftsContributeNothingToFuel() throws {
        let pending = Meal(
            id: UUID(), capturedAt: fixedNow, mealDate: "2026-07-10",
            name: "Pending estimate", note: nil, source: .aiPhoto, status: .pending,
            nutrition: NutritionValues(
                caloriesBest: 900, caloriesLower: 800, caloriesUpper: 1_000,
                proteinGrams: 20, carbohydrateGrams: 100, fatGrams: 30, fibreGrams: 8
            ),
            confidence: "low", assumptions: [], clarificationAnswer: nil,
            items: [MealItem(
                id: UUID(), name: "Estimate", amount: 1, unit: "estimated serving",
                nutrition: NutritionValues(
                    caloriesBest: 900, caloriesLower: 800, caloriesUpper: 1_000,
                    proteinGrams: 20, carbohydrateGrams: 100, fatGrams: 30, fibreGrams: 8
                ), uncertaintyNote: nil
            )],
            revision: 1, lastReconciledRevision: nil, healthKitSampleIDs: [],
            lastHealthKitError: nil, updatedAt: fixedNow, deletedAt: nil
        )

        XCTAssertEqual(NutritionAggregator.local(meals: [pending], goal: nil).values, .zero)
    }
}

private let requestId = UUID(uuidString: "12345678-1234-4123-8123-123456789abc")!
private let jpegData: Data = {
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let pixels = Data([
        0x20, 0x60, 0xa0, 0xff,
        0xa0, 0x60, 0x20, 0xff,
        0x30, 0x90, 0x50, 0xff,
        0xd0, 0xb0, 0x40, 0xff
    ])
    let provider = CGDataProvider(data: pixels as CFData)!
    let image = CGImage(
        width: 2,
        height: 2,
        bitsPerComponent: 8,
        bitsPerPixel: 32,
        bytesPerRow: 8,
        space: colorSpace,
        bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
        provider: provider,
        decode: nil,
        shouldInterpolate: false,
        intent: .defaultIntent
    )!
    return ImageIOJPEGEncoder().encode(image, quality: 0.8)!
}()
private let fixedNow = Date(timeIntervalSince1970: 1_784_020_000)
private let fixedMealTime = Date(timeIntervalSince1970: 1_784_000_000)

@MainActor
private func acceptedConsentStore() -> AIConsentStore {
    let store = AIConsentStore(preferences: MemoryAISettingsPreferences(), now: { fixedNow })
    store.accept()
    return store
}

private func pendingDraft(state: PendingMealDraftState) throws -> PendingMealDraft {
    let estimate = try StrictMealResponseDecoder().decode(
        validEstimateData(),
        expectedRequestId: requestId
    )
    return PendingMealDraft(
        id: UUID(uuidString: "20000000-0000-4000-8000-000000000001")!,
        requestId: requestId,
        mealTimestamp: fixedMealTime,
        note: "Less rice",
        sanitizedJPEG: jpegData,
        estimate: state == .needsReview ? estimate : nil,
        nutritionOverride: nil,
        state: state,
        lastPublicErrorCode: state == .failed
            ? MealAnalysisPublicErrorCode.unavailable.rawValue
            : nil,
        createdAt: fixedNow.addingTimeInterval(-60),
        updatedAt: fixedNow
    )
}

private func setPersistedReviewVersion(
    _ version: Int,
    on entity: PendingMealDraftEntity
) throws {
    var json = try XCTUnwrap(
        JSONSerialization.jsonObject(with: try XCTUnwrap(entity.estimateData))
            as? [String: Any]
    )
    json["version"] = version
    entity.estimateData = try JSONSerialization.data(
        withJSONObject: json,
        options: [.sortedKeys]
    )
}

private func setVersionBearingLegacyEstimate(
    _ version: Any,
    estimate: MealEstimate,
    on entity: PendingMealDraftEntity
) throws {
    var json = try XCTUnwrap(
        JSONSerialization.jsonObject(with: try JSONEncoder().encode(estimate))
            as? [String: Any]
    )
    json["version"] = version
    entity.estimateData = try JSONSerialization.data(
        withJSONObject: json,
        options: [.sortedKeys]
    )
}

@MainActor
private func taskSixCoordinator(
    pendingDraftStore: any PendingMealDraftStoring
) throws -> AppCoordinator {
    AppCoordinator(
        health: FixtureHealthRepository(),
        store: try SwiftDataAppStore.inMemory(),
        cache: MemoryDashboardCache(),
        pendingDraftStore: pendingDraftStore,
        launchArguments: []
    )
}

private extension PendingMealDraft {
    func replacingIdentity(id: UUID, requestId: UUID) -> PendingMealDraft {
        let estimate = estimate.map {
            MealEstimate(
                schemaVersion: $0.schemaVersion,
                requestId: requestId,
                mealName: $0.mealName,
                items: $0.items,
                nutrition: $0.nutrition,
                confidence: $0.confidence,
                confidenceReasons: $0.confidenceReasons,
                assumptions: $0.assumptions,
                clarification: $0.clarification,
                warnings: $0.warnings
            )
        }
        return PendingMealDraft(
            id: id,
            requestId: requestId,
            mealTimestamp: mealTimestamp,
            note: note,
            sanitizedJPEG: sanitizedJPEG,
            estimate: estimate,
            nutritionOverride: nutritionOverride,
            state: state,
            lastPublicErrorCode: lastPublicErrorCode,
            createdAt: createdAt,
            updatedAt: updatedAt
        )
    }
}

private func validRequest(
    note: String? = "Less rice",
    jpegData requestJPEGData: Data = jpegData
) -> MealAnalysisRequest {
    MealAnalysisRequest(
        requestId: requestId,
        jpegData: requestJPEGData,
        note: note,
        locale: "en-SG",
        timeZone: "Asia/Singapore",
        mealTimestamp: ISO8601DateFormatter().date(from: "2026-07-10T04:30:00Z")!
    )
}

private func validEstimateData() -> Data {
    estimateData { _ in }
}

private func maximalEscapedV1EstimateData() -> Data {
    let maximum200 = String(repeating: "\u{0001}", count: 200)
    let maximum500 = String(repeating: "\u{0001}", count: 500)
    let maximum100 = String(repeating: "\u{0001}", count: 100)
    let maximumAssumptions = Array(repeating: maximum500, count: 20)
    let items: [[String: Any]] = (0..<30).map { _ in
        [
            "name": maximum200,
            "portionDescription": maximum500,
            "calories": ["lower": 333, "best": 333, "upper": 333],
            "proteinGrams": 20.0,
            "carbohydrateGrams": 20.0,
            "fatGrams": 10.0,
            "fibreGrams": 1.0,
            "assumptions": maximumAssumptions
        ]
    }
    let clarificationOptions = ["\u{0001}", "\u{0002}", "\u{0003}", "\u{0004}"].map {
        String(repeating: $0, count: 200)
    }
    let object: [String: Any] = [
        "schemaVersion": 1,
        "requestId": requestId.uuidString.lowercased(),
        "mealName": maximum200,
        "items": items,
        "totals": [
            "calories": ["lower": 9_990, "best": 9_990, "upper": 9_990],
            "proteinGrams": 600.0,
            "carbohydrateGrams": 600.0,
            "fatGrams": 300.0,
            "fibreGrams": 30.0
        ],
        "confidence": "medium",
        "confidenceReasons": Array(repeating: maximum500, count: 20),
        "assumptions": maximumAssumptions,
        "clarification": [
            "question": maximum500,
            "impactDescription": maximum500,
            "options": clarificationOptions
        ],
        "warnings": Array(repeating: maximum100, count: 20)
    ]
    return try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
}

private func estimateData(_ mutate: (inout [String: Any]) -> Void) -> Data {
    var object: [String: Any] = [
        "schemaVersion": 1,
        "requestId": requestId.uuidString.lowercased(),
        "mealName": "Chicken rice",
        "items": [
            [
                "name": "Chicken rice",
                "portionDescription": "one plate",
                "calories": ["lower": 300, "best": 350, "upper": 400],
                "proteinGrams": 20.0,
                "carbohydrateGrams": 45.0,
                "fatGrams": 10.0,
                "fibreGrams": 4.0,
                "assumptions": ["Skin partly eaten"]
            ],
            [
                "name": "Cucumber",
                "portionDescription": "small side",
                "calories": ["lower": 100, "best": 150, "upper": 200],
                "proteinGrams": 5.0,
                "carbohydrateGrams": 20.0,
                "fatGrams": 3.0,
                "fibreGrams": 2.0,
                "assumptions": []
            ]
        ],
        "totals": [
            "calories": ["lower": 1, "best": 1, "upper": 1],
            "proteinGrams": 0.0,
            "carbohydrateGrams": 0.0,
            "fatGrams": 0.0,
            "fibreGrams": 0.0
        ],
        "confidence": "medium",
        "confidenceReasons": ["Portion is visible"],
        "assumptions": ["Standard preparation"],
        "clarification": [
            "question": "How much rice?",
            "impactDescription": "Rice changes calories most.",
            "options": ["Half plate", "Standard plate"]
        ],
        "warnings": []
    ]
    mutate(&object)
    return try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
}

private func applyParityMutation(_ mutation: String, to object: inout [String: Any]) {
    switch mutation {
    case "none":
        return
    case "whitespaceMealName":
        object["mealName"] = " \n\t"
    case "whitespaceConfidenceReason":
        object["confidenceReasons"] = ["   "]
    case "duplicateClarificationOptions":
        object["clarification"] = [
            "question": "Which portion?",
            "impactDescription": "Portion changes the estimate.",
            "options": ["Standard", "Standard"]
        ]
    case "derivedWarningAtLimit", "derivedWarningOverLimit":
        var item = (object["items"] as! [[String: Any]])[0]
        item["calories"] = ["lower": 1_000, "best": 1_000, "upper": 1_000]
        item["proteinGrams"] = 1.0
        item["carbohydrateGrams"] = 1.0
        item["fatGrams"] = 1.0
        item["fibreGrams"] = 0.0
        object["items"] = [item]
        let count = mutation == "derivedWarningAtLimit" ? 19 : 20
        object["warnings"] = (0..<count).map { "warning-\($0)" }
    default:
        XCTFail("Unknown shared parity mutation: \(mutation)")
    }
}

private func captureError<T>(_ operation: () throws -> T) -> Error? {
    do {
        _ = try operation()
        return nil
    } catch {
        return error
    }
}

private func captureAsyncError<T>(_ operation: () async throws -> T) async -> Error? {
    do {
        _ = try await operation()
        return nil
    } catch {
        return error
    }
}

private func metadataRichJPEG(width: Int, height: Int) throws -> Data {
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
    let context = try XCTUnwrap(CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: width * 4,
        space: colorSpace,
        bitmapInfo: bitmapInfo
    ))
    context.setFillColor(CGColor(red: 0.08, green: 0.18, blue: 0.28, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    context.setFillColor(CGColor(red: 0.95, green: 0.54, blue: 0.24, alpha: 1))
    context.fill(CGRect(x: width / 3, y: height / 4, width: width / 3, height: height / 2))
    let image = try XCTUnwrap(context.makeImage())
    let output = NSMutableData()
    let destination = try XCTUnwrap(CGImageDestinationCreateWithData(
        output,
        UTType.jpeg.identifier as CFString,
        1,
        nil
    ))
    let properties: [CFString: Any] = [
        kCGImagePropertyOrientation: CGImagePropertyOrientation.right.rawValue,
        kCGImagePropertyExifDictionary: [
            kCGImagePropertyExifUserComment: "synthetic-user-comment"
        ],
        kCGImagePropertyGPSDictionary: [
            kCGImagePropertyGPSLatitudeRef: "N",
            kCGImagePropertyGPSLatitude: 1.3521,
            kCGImagePropertyGPSLongitudeRef: "E",
            kCGImagePropertyGPSLongitude: 103.8198
        ],
        kCGImagePropertyTIFFDictionary: [
            kCGImagePropertyTIFFMake: "Synthetic Camera"
        ],
        kCGImagePropertyIPTCDictionary: [
            kCGImagePropertyIPTCKeywords: ["synthetic", "meal"]
        ],
        kCGImageDestinationLossyCompressionQuality: 0.9
    ]
    CGImageDestinationAddImage(destination, image, properties as CFDictionary)
    XCTAssertTrue(CGImageDestinationFinalize(destination))
    return output as Data
}

private func jpegDeclaringDimensions(width: Int, height: Int) throws -> Data {
    precondition((1...65_535).contains(width) && (1...65_535).contains(height))
    var data = try metadataRichJPEG(width: 16, height: 16)
    var index = 2
    while index + 8 < data.count {
        guard data[index] == 0xff else { break }
        let marker = data[index + 1]
        if [0xc0, 0xc1, 0xc2, 0xc3, 0xc5, 0xc6, 0xc7, 0xc9, 0xca, 0xcb, 0xcd, 0xce, 0xcf]
            .contains(marker) {
            data[index + 5] = UInt8((height >> 8) & 0xff)
            data[index + 6] = UInt8(height & 0xff)
            data[index + 7] = UInt8((width >> 8) & 0xff)
            data[index + 8] = UInt8(width & 0xff)
            return data
        }
        if marker == 0xd9 || marker == 0xda { break }
        let length = Int(data[index + 2]) << 8 | Int(data[index + 3])
        guard length >= 2 else { break }
        index += length + 2
    }
    throw PhotoPreprocessingError.invalidImage
}

private func imageProperties(_ data: Data) throws -> [CFString: Any] {
    let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
    return try XCTUnwrap(
        CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
    )
}

private func connectionProbeConfiguration() -> MealAnalysisConfiguration {
    MealAnalysisConfiguration(
        endpoint: URL(string: "https://example.test/api/meal-estimate")!,
        keychain: RecordingKeychainStore(token: UUID().uuidString)
    )
}

private func assertConnectionProbeRejectsRedirect(
    statusCode: Int,
    redirectURL: URL,
    file: StaticString = #filePath,
    line: UInt = #line
) async throws {
    let originalURL = URL(string: "https://example.test/api/meal-estimate")!
    let requestCount = LockedBox(0)
    MealAnalysisURLProtocol.install { request in
        requestCount.withValue { $0 += 1 }
        if request.url == redirectURL {
            return MealAnalysisURLProtocol.Stub(
                response: HTTPURLResponse(
                    url: redirectURL,
                    statusCode: 415,
                    httpVersion: nil,
                    headerFields: ["Content-Type": "application/json"]
                )!,
                data: connectionProbeErrorData()
            )
        }

        var redirectedRequest = request
        redirectedRequest.url = redirectURL
        return MealAnalysisURLProtocol.Stub(
            response: HTTPURLResponse(
                url: originalURL,
                statusCode: statusCode,
                httpVersion: nil,
                headerFields: ["Location": redirectURL.absoluteString]
            )!,
            data: Data(),
            redirectRequest: redirectedRequest
        )
    }
    let tester = URLSessionMealConnectionTester(urlProtocolClass: MealAnalysisURLProtocol.self)

    let error = await captureAsyncError {
        try await tester.test(configuration: connectionProbeConfiguration())
    }

    XCTAssertEqual(error as? AISettingsError, .connectionUnavailable, file: file, line: line)
    XCTAssertEqual(requestCount.value, 1, file: file, line: line)
}

private func connectionProbeErrorData(
    schemaVersion: Int = 1,
    code: String = "INVALID_CONTENT_TYPE",
    message: String = "The request content type is not supported.",
    mutate: (inout [String: Any]) -> Void = { _ in }
) -> Data {
    var object: [String: Any] = [
        "schemaVersion": schemaVersion,
        "error": [
            "code": code,
            "message": message
        ]
    ]
    mutate(&object)
    return try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
}

private let consentPreferenceKeys = [
    "aiMealPhotoConsent.version",
    "aiMealPhotoConsent.acceptedAt",
    "aiMealPhotoConsent.disclosureRevision"
]

private func setConsentRecord(
    _ record: (version: Any?, timestamp: Any?, revision: Any?),
    in preferences: MemoryAISettingsPreferences
) {
    for (key, value) in zip(
        consentPreferenceKeys,
        [record.version, record.timestamp, record.revision]
    ) where value != nil {
        preferences.set(value!, forKey: key)
    }
}

@MainActor
private func waitUntil(
    timeout: Duration = .seconds(3),
    condition: @escaping @MainActor () -> Bool
) async throws {
    let clock = ContinuousClock()
    let deadline = clock.now.advanced(by: timeout)
    while !condition() {
        if clock.now >= deadline { throw URLError(.timedOut) }
        try await Task.sleep(for: .milliseconds(10))
    }
}

private func testClient(keychain: RecordingKeychainStore) throws -> URLSessionMealAnalysisClient {
    try URLSessionMealAnalysisClient(
        configuration: MealAnalysisConfiguration(
            endpoint: URL(string: "http://example.test/api/meal-estimate")!,
            keychain: keychain
        ),
        urlProtocolClass: MealAnalysisURLProtocol.self
    )
}

private func successStub() -> MealAnalysisURLProtocol.Stub {
    MealAnalysisURLProtocol.Stub(
        response: HTTPURLResponse(
            url: URL(string: "http://example.test/api/meal-estimate")!,
            statusCode: 200,
            httpVersion: nil,
            headerFields: ["Content-Type": "application/json; charset=utf-8"]
        )!,
        data: validEstimateData()
    )
}

private func errorStub(
    status: Int,
    code: String,
    headers: [String: String] = [:],
    retryAfterSeconds: Any? = nil
) -> MealAnalysisURLProtocol.Stub {
    proxyErrorStub(
        status: status,
        data: proxyErrorData(code: code, retryAfterSeconds: retryAfterSeconds),
        headers: headers
    )
}

private func proxyErrorStub(
    status: Int,
    data: Data,
    headers: [String: String] = [:]
) -> MealAnalysisURLProtocol.Stub {
    var fields = headers
    fields["Content-Type"] = "application/json; charset=utf-8"
    return MealAnalysisURLProtocol.Stub(
        response: HTTPURLResponse(
            url: URL(string: "http://example.test/api/meal-estimate")!,
            statusCode: status,
            httpVersion: nil,
            headerFields: fields
        )!,
        data: data
    )
}

private func proxyErrorData(
    schemaVersion: Int = 1,
    code: String,
    retryAfterSeconds: Any? = nil,
    mutate: (inout [String: Any]) -> Void = { _ in }
) -> Data {
    var error: [String: Any] = [
        "code": code,
        "message": "Synthetic public error"
    ]
    if let retryAfterSeconds {
        error["retryAfterSeconds"] = retryAfterSeconds
    }
    var object: [String: Any] = [
        "schemaVersion": schemaVersion,
        "error": error
    ]
    mutate(&object)
    return try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
}

private func replacingRawJSONInteger(
    in data: Data,
    field: String,
    existingValue: String,
    rawValue: String
) -> Data {
    let target = Data("\"\(field)\":\(existingValue)".utf8)
    guard let range = data.range(of: target) else {
        preconditionFailure("Missing raw JSON field \(field)")
    }

    var result = data
    result.replaceSubrange(range, with: Data("\"\(field)\":\(rawValue)".utf8))
    return result
}

private func multipartNames(in body: String) -> [String] {
    let expression = try! NSRegularExpression(pattern: #";\s+name="([^"]+)""#)
    let range = NSRange(body.startIndex..., in: body)
    return expression.matches(in: body, range: range).compactMap { match in
        guard let range = Range(match.range(at: 1), in: body) else { return nil }
        return String(body[range])
    }
}

private extension Data {
    func occurrenceCount(of needle: Data) -> Int {
        guard !needle.isEmpty, count >= needle.count else { return 0 }
        var count = 0
        var searchStart = startIndex
        while searchStart < endIndex,
              let range = range(of: needle, options: [], in: searchStart..<endIndex) {
            count += 1
            searchStart = range.upperBound
        }
        return count
    }
}

private extension URLRequest {
    func bodyData() throws -> Data {
        if let httpBody { return httpBody }
        let stream = try XCTUnwrap(httpBodyStream)
        stream.open()
        defer { stream.close() }

        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4_096)
        while true {
            let byteCount = stream.read(&buffer, maxLength: buffer.count)
            if byteCount > 0 {
                data.append(contentsOf: buffer.prefix(byteCount))
            } else if byteCount == 0 {
                return data
            } else {
                throw stream.streamError ?? URLError(.cannotDecodeRawData)
            }
        }
    }
}

private final class LockedBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var storedValue: Value

    init(_ value: Value) {
        storedValue = value
    }

    var value: Value {
        lock.withLock { storedValue }
    }

    func withValue(_ body: (inout Value) -> Void) {
        lock.withLock { body(&storedValue) }
    }
}

private final class RecordingKeychainStore: KeychainStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var storedData: Data?
    private var storedReadCount = 0
    private var storedWriteCount = 0
    private var storedService: String?
    private var storedAccount: String?

    init(token: String? = nil) {
        storedData = token?.data(using: .utf8)
    }

    var readCount: Int { lock.withLock { storedReadCount } }
    var writeCount: Int { lock.withLock { storedWriteCount } }
    var lastService: String? { lock.withLock { storedService } }
    var lastAccount: String? { lock.withLock { storedAccount } }
    var storedString: String? {
        lock.withLock {
            storedData.flatMap { String(data: $0, encoding: .utf8) }
        }
    }

    func data(service: String, account: String) throws -> Data? {
        lock.withLock {
            storedReadCount += 1
            storedService = service
            storedAccount = account
            return storedData
        }
    }

    func set(_ data: Data, service: String, account: String) throws {
        lock.withLock {
            storedWriteCount += 1
            storedData = data
            storedService = service
            storedAccount = account
        }
    }

    func delete(service: String, account: String) throws {
        lock.withLock {
            storedWriteCount += 1
            storedData = nil
            storedService = service
            storedAccount = account
        }
    }
}

private final class RecordingAISettingsPreferences: AISettingsPreferences {
    private var values: [String: Any]
    private(set) var readCount = 0
    private(set) var writeCount = 0

    init(values: [String: Any] = [:]) {
        self.values = values
    }

    func object(forKey key: String) -> Any? {
        readCount += 1
        return values[key]
    }

    func set(_ value: Any, forKey key: String) {
        writeCount += 1
        values[key] = value
    }

    func removeObject(forKey key: String) {
        writeCount += 1
        values.removeValue(forKey: key)
    }

    func storedValue(forKey key: String) -> Any? {
        values[key]
    }
}

private enum SentinelAISettingsError: Error, LocalizedError, Sendable {
    static let text = "RAW_PRIVATE_SETTINGS_SENTINEL_user@example.test"
    case failure

    var errorDescription: String? { Self.text }
}

private final class FailingAISettingsKeychain: KeychainStoring, @unchecked Sendable {
    enum FailurePoint {
        case set
        case delete
    }

    private let token: String?
    private let failure: FailurePoint

    init(token: String? = nil, failure: FailurePoint) {
        self.token = token
        self.failure = failure
    }

    func data(service _: String, account _: String) throws -> Data? {
        token.map { Data($0.utf8) }
    }

    func set(_: Data, service _: String, account _: String) throws {
        if failure == .set { throw SentinelAISettingsError.failure }
    }

    func delete(service _: String, account _: String) throws {
        if failure == .delete { throw SentinelAISettingsError.failure }
    }
}

private enum AISettingsConnectionFailure: Sendable {
    case raw
    case rejected
    case unavailable
}

private struct FailingAISettingsConnectionTester: MealConnectionTesting {
    let failure: AISettingsConnectionFailure

    func test(configuration _: MealAnalysisConfiguration) async throws {
        switch failure {
        case .raw:
            throw SentinelAISettingsError.failure
        case .rejected:
            throw AISettingsError.connectionRejected
        case .unavailable:
            throw AISettingsError.connectionUnavailable
        }
    }
}

private final class OversizedJPEGEncoder: JPEGEncoding, @unchecked Sendable {
    struct Attempt: Equatable {
        let longestEdge: Int
        let quality: Double
    }

    private let lock = NSLock()
    private let byteCount: Int
    private var storedAttempts: [Attempt] = []

    init(byteCount: Int) {
        self.byteCount = byteCount
    }

    var attempts: [Attempt] { lock.withLock { storedAttempts } }

    func encode(_ image: CGImage, quality: Double) -> Data? {
        lock.withLock {
            storedAttempts.append(Attempt(
                longestEdge: max(image.width, image.height),
                quality: quality
            ))
        }
        return Data(repeating: 0xff, count: byteCount)
    }
}

private final class BlockingJPEGEncoder: JPEGEncoding, @unchecked Sendable {
    let started = DispatchSemaphore(value: 0)
    let release = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var storedAttemptCount = 0

    var attemptCount: Int { lock.withLock { storedAttemptCount } }

    func encode(_ image: CGImage, quality: Double) -> Data? {
        lock.withLock { storedAttemptCount += 1 }
        started.signal()
        _ = release.wait(timeout: .now() + 3)
        return Data([0xff, 0xd8, 0xff, 0xd9])
    }
}

private final class CancellationTrackingPhotoPreprocessor: PhotoPreprocessing, @unchecked Sendable {
    let started = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var activeCalls = 0
    private var storedMaximumConcurrentCalls = 0
    private var storedCancellationCount = 0

    var maximumConcurrentCalls: Int { lock.withLock { storedMaximumConcurrentCalls } }
    var cancellationCount: Int { lock.withLock { storedCancellationCount } }

    func sanitize(_ input: MealPhotoInput) throws -> SanitizedMealPhoto {
        let data: Data
        guard case let .encodedData(encoded) = input else {
            throw PhotoPreprocessingError.invalidImage
        }
        data = encoded
        lock.withLock {
            activeCalls += 1
            storedMaximumConcurrentCalls = max(storedMaximumConcurrentCalls, activeCalls)
        }
        defer { lock.withLock { activeCalls -= 1 } }

        if data == Data([0x01]) {
            started.signal()
            while true {
                if Task.isCancelled {
                    lock.withLock { storedCancellationCount += 1 }
                    throw CancellationError()
                }
                Thread.sleep(forTimeInterval: 0.005)
            }
        }
        return SanitizedMealPhoto(
            jpegData: data,
            pixelWidth: 1,
            pixelHeight: 1,
            mimeType: "image/jpeg"
        )
    }
}

private final class SequencedPhotoPreprocessor: PhotoPreprocessing, @unchecked Sendable {
    private let lock = NSLock()
    private var results: [Result<SanitizedMealPhoto, Error>]

    init(results: [Result<SanitizedMealPhoto, Error>]) {
        self.results = results
    }

    func sanitize(_ input: MealPhotoInput) throws -> SanitizedMealPhoto {
        try lock.withLock {
            guard !results.isEmpty else {
                throw PhotoPreprocessingError.invalidImage
            }
            return try results.removeFirst().get()
        }
    }
}

private final class ControlledPhotoPreprocessor: PhotoPreprocessing, @unchecked Sendable {
    private final class Step: @unchecked Sendable {
        let result: Result<SanitizedMealPhoto, Error>
        let started = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)

        init(result: Result<SanitizedMealPhoto, Error>) {
            self.result = result
        }
    }

    private let lock = NSLock()
    private let steps: [Step]
    private var nextStepIndex = 0

    init(results: [Result<SanitizedMealPhoto, Error>]) {
        steps = results.map(Step.init(result:))
    }

    func waitUntilStarted(at index: Int) -> Bool {
        steps[index].started.wait(timeout: .now() + 3) == .success
    }

    func release(at index: Int) {
        steps[index].release.signal()
    }

    func sanitize(_ input: MealPhotoInput) throws -> SanitizedMealPhoto {
        let step = try lock.withLock {
            guard nextStepIndex < steps.count else {
                throw PhotoPreprocessingError.invalidImage
            }
            defer { nextStepIndex += 1 }
            return steps[nextStepIndex]
        }
        step.started.signal()
        _ = step.release.wait(timeout: .now() + 3)
        try Task.checkCancellation()
        return try step.result.get()
    }
}

private actor DelayedMealConnectionTester: MealConnectionTesting {
    private var didStart = false
    private var startWaiters: [CheckedContinuation<Void, Never>] = []
    private var completion: CheckedContinuation<Void, Error>?

    func test(configuration: MealAnalysisConfiguration) async throws {
        didStart = true
        startWaiters.forEach { $0.resume() }
        startWaiters.removeAll()
        try await withCheckedThrowingContinuation { completion = $0 }
    }

    func waitUntilStarted() async {
        guard !didStart else { return }
        await withCheckedContinuation { startWaiters.append($0) }
    }

    func succeed() {
        completion?.resume()
        completion = nil
    }
}

@MainActor
private final class ToggleModelContextSaver: ModelContextSaving {
    enum SyntheticFailure: Error { case save }

    var shouldFail = false
    private(set) var saveCount = 0

    func save(_ context: ModelContext) throws {
        saveCount += 1
        if shouldFail { throw SyntheticFailure.save }
        try context.save()
    }

    func resetCount() {
        saveCount = 0
    }
}

@MainActor
private final class MemoryPendingMealDraftStore: PendingMealDraftStoring {
    private(set) var draft: PendingMealDraft?
    private(set) var savedDrafts: [PendingMealDraft] = []
    var loadError: Error?
    var saveError: Error?
    var saveFailuresRemaining = 0
    var deleteError: Error?
    private(set) var loadCallCount = 0
    private(set) var deleteCallCount = 0

    init(draft: PendingMealDraft? = nil) {
        self.draft = draft
    }

    func load() throws -> PendingMealDraft? {
        loadCallCount += 1
        if let loadError { throw loadError }
        return draft
    }

    func save(_ draft: PendingMealDraft) throws {
        if saveFailuresRemaining > 0 {
            saveFailuresRemaining -= 1
            throw SyntheticPendingDraftStoreError.transient
        }
        if let saveError { throw saveError }
        try PendingMealDraftValidator.validate(draft)
        self.draft = draft
        savedDrafts.append(draft)
    }

    func delete() throws {
        deleteCallCount += 1
        if let deleteError { throw deleteError }
        draft = nil
    }
}

private enum SyntheticPendingDraftStoreError: Error {
    case transient
}

private actor RecordingDraftAnalyzer: MealAnalyzing {
    enum Outcome: Sendable {
        case success
        case unavailable
        case rawFailure
    }

    private var outcomes: [Outcome]
    private(set) var requests: [MealAnalysisRequest] = []

    init(outcomes: [Outcome]) {
        self.outcomes = outcomes
    }

    var requestCount: Int { requests.count }

    func analyze(_ request: MealAnalysisRequest) async throws -> MealEstimate {
        requests.append(request)
        let outcome = outcomes.isEmpty ? .success : outcomes.removeFirst()
        switch outcome {
        case .success:
            return try estimateForRequest(request.requestId)
        case .unavailable:
            throw MealAnalysisError.unavailable
        case .rawFailure:
            throw NSError(
                domain: "Synthetic private body user@example.test",
                code: 401,
                userInfo: [NSLocalizedDescriptionKey: "Synthetic private body with model output"]
            )
        }
    }
}

private actor StaleCompletionDraftAnalyzer: MealAnalyzing {
    private var firstContinuation: CheckedContinuation<Void, Never>?
    private var firstStarted = false
    private var firstStartWaiters: [CheckedContinuation<Void, Never>] = []
    private var activeRequests = 0
    private(set) var requestCount = 0
    private(set) var maximumConcurrentRequests = 0

    func analyze(_ request: MealAnalysisRequest) async throws -> MealEstimate {
        requestCount += 1
        activeRequests += 1
        maximumConcurrentRequests = max(maximumConcurrentRequests, activeRequests)
        defer { activeRequests -= 1 }

        if requestCount == 1 {
            firstStarted = true
            firstStartWaiters.forEach { $0.resume() }
            firstStartWaiters.removeAll()
            await withCheckedContinuation { firstContinuation = $0 }
        }
        return try estimateForRequest(request.requestId)
    }

    func waitForFirstRequest() async {
        guard !firstStarted else { return }
        await withCheckedContinuation { firstStartWaiters.append($0) }
    }

    func completeFirstRequest() {
        firstContinuation?.resume()
        firstContinuation = nil
    }
}

private actor CancellationRecordingDraftAnalyzer: MealAnalyzing {
    private var didStart = false
    private var startWaiters: [CheckedContinuation<Void, Never>] = []
    private(set) var cancellationCount = 0
    private(set) var requestCount = 0

    func analyze(_ request: MealAnalysisRequest) async throws -> MealEstimate {
        requestCount += 1
        didStart = true
        startWaiters.forEach { $0.resume() }
        startWaiters.removeAll()
        do {
            try await Task.sleep(for: .seconds(30))
            return try estimateForRequest(request.requestId)
        } catch is CancellationError {
            cancellationCount += 1
            throw CancellationError()
        }
    }

    func waitUntilStarted() async {
        guard !didStart else { return }
        await withCheckedContinuation { startWaiters.append($0) }
    }
}

private func estimateForRequest(_ id: UUID) throws -> MealEstimate {
    let estimate = try StrictMealResponseDecoder().decode(
        validEstimateData(),
        expectedRequestId: requestId
    )
    return MealEstimate(
        schemaVersion: estimate.schemaVersion,
        requestId: id,
        mealName: estimate.mealName,
        items: estimate.items,
        nutrition: estimate.nutrition,
        confidence: estimate.confidence,
        confidenceReasons: estimate.confidenceReasons,
        assumptions: estimate.assumptions,
        clarification: estimate.clarification,
        warnings: estimate.warnings
    )
}

private final class FailingOnceMealPhotoStagingFileOperations:
    MealPhotoStagingFileOperating,
    @unchecked Sendable
{
    private enum SyntheticFailure: Error {
        case removal
    }

    private let base = DarwinMealPhotoStagingFileOperations()
    private let lock = NSLock()
    private var storedRemoveAttempts = 0

    var removeAttempts: Int { lock.withLock { storedRemoveAttempts } }

    func removeFile(at url: URL) throws {
        let shouldFail = lock.withLock {
            storedRemoveAttempts += 1
            return storedRemoveAttempts == 1
        }
        if shouldFail { throw SyntheticFailure.removal }
        try base.removeFile(at: url)
    }

    func itemKind(at url: URL) throws -> MealPhotoStagingItemKind {
        try base.itemKind(at: url)
    }

}

private final class MealAnalysisURLProtocol: URLProtocol, @unchecked Sendable {
    struct Stub {
        let response: HTTPURLResponse
        let data: Data
        let redirectRequest: URLRequest?
        let streamedChunks: [Data]?
        let streamDelay: TimeInterval

        init(
            response: HTTPURLResponse,
            data: Data,
            redirectRequest: URLRequest? = nil,
            streamedChunks: [Data]? = nil,
            streamDelay: TimeInterval = 0
        ) {
            self.response = response
            self.data = data
            self.redirectRequest = redirectRequest
            self.streamedChunks = streamedChunks
            self.streamDelay = streamDelay
        }
    }

    typealias Handler = (URLRequest) throws -> Stub

    private static let lock = NSLock()
    private static var storedHandler: Handler?
    private static var storedStopLoadingCount = 0
    private static var storedDeliveredStreamChunkCount = 0
    private let stateLock = NSLock()
    private var isStopped = false

    static var stopLoadingCount: Int { lock.withLock { storedStopLoadingCount } }
    static var deliveredStreamChunkCount: Int {
        lock.withLock { storedDeliveredStreamChunkCount }
    }

    static func install(_ handler: @escaping Handler) {
        lock.withLock { storedHandler = handler }
    }

    static func reset() {
        lock.withLock {
            storedHandler = nil
            storedStopLoadingCount = 0
            storedDeliveredStreamChunkCount = 0
        }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let handler = Self.lock.withLock { Self.storedHandler }
        guard let handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let stub = try handler(request)
            if let redirectRequest = stub.redirectRequest {
                client?.urlProtocol(
                    self,
                    wasRedirectedTo: redirectRequest,
                    redirectResponse: stub.response
                )
                return
            }
            client?.urlProtocol(self, didReceive: stub.response, cacheStoragePolicy: .notAllowed)
            if let chunks = stub.streamedChunks {
                deliver(chunks, index: 0, delay: stub.streamDelay)
            } else {
                client?.urlProtocol(self, didLoad: stub.data)
                client?.urlProtocolDidFinishLoading(self)
            }
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {
        stateLock.withLock { isStopped = true }
        Self.lock.withLock { Self.storedStopLoadingCount += 1 }
    }

    private func deliver(_ chunks: [Data], index: Int, delay: TimeInterval) {
        guard !stateLock.withLock({ isStopped }) else { return }
        guard index < chunks.count else {
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        Self.lock.withLock { Self.storedDeliveredStreamChunkCount += 1 }
        client?.urlProtocol(self, didLoad: chunks[index])
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.deliver(chunks, index: index + 1, delay: delay)
        }
    }
}
