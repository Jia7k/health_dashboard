# Summary-First Nutrition Review Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Present AI meal results as a summary-first, editable nutrition review that logs user-reviewed calories and macros without weakening the strict item-reconciled AI estimate.

**Architecture:** `MealEstimate` remains the strict model response whose aggregate equals its item rows. `ReviewedMealEstimate` adds an optional local aggregate override; pending drafts persist that override in a versioned wrapper inside the existing `estimateData` blob, and confirmation writes effective aggregate nutrition while preserving detected-item nutrition unchanged.

**Tech Stack:** iOS 17+, SwiftUI, SwiftData, Foundation Codable, XCTest/XCUITest, existing HealthKit reconciliation through confirmed `Meal.nutrition`.

## Global Constraints

- `MealEstimate` and the proxy/OpenAI response schema do not change.
- Remote totals remain recalculated from items and strict item-total equality remains enforced.
- User-edited lower, best, upper, protein, carbohydrates, fat, and fibre values are local review data.
- Override validation requires lower `>= 0`, best in `1...10_000`, upper `<= 12_000`, `lower <= best <= upper`, and finite macros in `0...1_000`.
- An override equal to the strict item sum canonicalizes to `nil`.
- Editing an item retains a differing aggregate override and exposes `Use item sum`.
- No proportional redistribution and no synthetic balancing item are permitted.
- Existing pending drafts containing a legacy raw `MealEstimate` remain readable.
- No SwiftData schema version or model property is added for the override.
- The completed review order is summary, items, clarification/context, then confirmation.
- Every value is described as estimated; no UI copy may call it measured.
- `Log meal` saves locally before HealthKit reconciliation and must not promise that HealthKit has already succeeded.
- Every control is at least 44 by 44 points and the review remains operable at Accessibility XXXL.
- Respect Reduce Motion by using native sheet transitions and nonanimated programmatic scrolling; do not add decorative metric or card animations.

---

## File Map

- Create `ios-health-sync/MealNutritionReviewEditor.swift`: prefilled aggregate editor, field validation, and note/timestamp editing.
- Modify `ios-health-sync/MealAnalysisDomain.swift`: reviewed estimate, override validator, pending-draft override field, and draft validation.
- Modify `ios-health-sync/MealPersistence.swift`: versioned wrapper, legacy fallback, and confirmation through effective nutrition.
- Modify `ios-health-sync/NutritionDomain.swift`: conversion from reviewed estimate to confirmed `Meal`.
- Modify `ios-health-sync/MealCaptureView.swift`: workflow persistence of estimate plus override and edited note.
- Modify `ios-health-sync/MealReviewView.swift`: summary-first hierarchy, thumbnail, adaptive macros, edit sheet, override mismatch, item behavior, selected clarification traits, and fixed log action.
- Modify `ios-health-sync/AppCoordinator.swift`: reviewed-estimate confirmation signature.
- Modify `ios-health-sync/RootTabView.swift`: reviewed-estimate save and confirmation callbacks.
- Modify `ios-health-sync/HabitHealthSyncApp.swift`: fixture constructors initialize a nil override.
- Modify `ios-health-sync/HabitHealthSyncTests/MealAnalysisTests.swift`: domain, wrapper, workflow, and confirmation tests.
- Modify `ios-health-sync/HabitHealthSyncTests/NutritionTests.swift`: Fuel and HealthKit assertions for overrides.
- Modify `ios-health-sync/HabitHealthSyncUITests/MealCaptureSmokeTests.swift`: summary order, all seven fields, mismatch/reset, validation, confirmation, and Accessibility XXXL.
- Modify `ios-health-sync/HabitHealthSync.xcodeproj/project.pbxproj`: add the editor file to the app target.
- Modify `ios-health-sync/README.md`: document model estimate versus user-reviewed totals.

### Task 1: Reviewed Nutrition Domain

**Files:**
- Modify: `ios-health-sync/MealAnalysisDomain.swift:81-250`
- Modify: `ios-health-sync/MealAnalysisDomain.swift:114-360`
- Modify: `ios-health-sync/HabitHealthSyncTests/MealAnalysisTests.swift`

**Interfaces:**
- Produces: `ReviewedMealEstimate`
- Produces: `ReviewedMealEstimateValidationError`
- Produces: `ReviewedMealEstimateValidator.validated(_:)`
- Produces: `ReviewedMealEstimateValidator.recalculated(_:)`
- Changes: `PendingMealDraft` adds `nutritionOverride: NutritionValues?`

- [ ] **Step 1: Write failing review-domain tests**

Add:

```swift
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
```

- [ ] **Step 2: Run the tests and verify RED**

```bash
xcodebuild test \
  -project ios-health-sync/HabitHealthSync.xcodeproj \
  -scheme HabitHealthSync \
  -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro' \
  -only-testing:HabitHealthSyncTests/MealAnalysisTests/testReviewedEstimateSelectsOverrideWithoutChangingStrictBaseEstimate \
  -only-testing:HabitHealthSyncTests/MealAnalysisTests/testReviewedEstimateCanonicalizesItemSumAndRetainsOverrideAfterItemEdit \
  -only-testing:HabitHealthSyncTests/MealAnalysisTests/testReviewedEstimateRejectsInvalidOverrideFields
```

Expected: compilation fails because the reviewed-estimate types do not exist.

- [ ] **Step 3: Add the reviewed estimate and validator**

Insert after `MealEstimate`:

```swift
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
```

- [ ] **Step 4: Extend pending-draft state without changing SwiftData**

Add this stored property to `PendingMealDraft`:

```swift
var nutritionOverride: NutritionValues? = nil
```

Update `PendingMealDraftValidator.validate`:

```swift
if let estimate = draft.estimate {
    do {
        _ = try ReviewedMealEstimateValidator.validated(
            ReviewedMealEstimate(
                estimate: estimate,
                nutritionOverride: draft.nutritionOverride
            )
        )
    } catch {
        throw PendingMealDraftValidationError.invalidEstimate
    }
    guard estimate.requestId == draft.requestId else {
        throw PendingMealDraftValidationError.invalidEstimate
    }
} else if draft.nutritionOverride != nil {
    throw PendingMealDraftValidationError.invalidEstimate
}
```

For `.captured`, `.uploading`, and `.failed`, require both `estimate == nil` and `nutritionOverride == nil`. `.needsReview` continues to require an estimate.

- [ ] **Step 5: Run the focused tests and verify GREEN**

Run the command from Step 2.

Expected: all selected tests pass.

- [ ] **Step 6: Commit the domain boundary**

```bash
git add ios-health-sync/MealAnalysisDomain.swift ios-health-sync/HabitHealthSyncTests/MealAnalysisTests.swift
git commit -m "feat: add reviewed nutrition overrides"
```

### Task 2: Versioned Pending-Draft Persistence with Legacy Fallback

**Files:**
- Modify: `ios-health-sync/MealPersistence.swift:275-370`
- Modify: `ios-health-sync/HabitHealthSyncTests/MealAnalysisTests.swift:1608-1796`

**Interfaces:**
- Produces: internal `PersistedMealReview`
- Preserves: `PendingMealDraftEntity.estimateData`
- Preserves: `AppSchemaV3` and `AppMigrationPlan`

- [ ] **Step 1: Write failing persistence compatibility tests**

Add:

```swift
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
```

- [ ] **Step 2: Run the tests and verify RED**

```bash
xcodebuild test \
  -project ios-health-sync/HabitHealthSync.xcodeproj \
  -scheme HabitHealthSync \
  -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro' \
  -only-testing:HabitHealthSyncTests/MealAnalysisTests/testPendingDraftRoundTripsVersionedNutritionOverride \
  -only-testing:HabitHealthSyncTests/MealAnalysisTests/testPendingDraftLoadsLegacyRawEstimateWithNoOverride
```

Expected: the saved blob is still a raw `MealEstimate`, and the override is not restored.

- [ ] **Step 3: Add the versioned wrapper**

Add near `SwiftDataPendingMealDraftStore`:

```swift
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
```

Replace draft save encoding with:

```swift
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
```

- [ ] **Step 4: Decode wrapper first and legacy data second**

Add:

```swift
private func decodeReview(
    _ data: Data
) throws -> (estimate: MealEstimate, nutritionOverride: NutritionValues?) {
    if let persisted = try? decoder.decode(PersistedMealReview.self, from: data) {
        guard persisted.version == PersistedMealReview.currentVersion else {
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
```

Use it inside `decoded(_:)`:

```swift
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
```

- [ ] **Step 5: Add corrupt-version coverage**

Extend the existing corrupt-draft mutation list with wrapper JSON containing `"version": 2` and a valid encoded estimate. Assert `store.load()` maps it to `.invalidEstimate` and the coordinator corruption path deletes it rather than submitting it for analysis.

- [ ] **Step 6: Run persistence tests and verify GREEN**

Run:

```bash
xcodebuild test \
  -project ios-health-sync/HabitHealthSync.xcodeproj \
  -scheme HabitHealthSync \
  -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro' \
  -only-testing:HabitHealthSyncTests/MealAnalysisTests/testPendingDraftStoreRestoresEveryStateAndNormalizesInterruptedUpload \
  -only-testing:HabitHealthSyncTests/MealAnalysisTests/testPendingDraftRoundTripsVersionedNutritionOverride \
  -only-testing:HabitHealthSyncTests/MealAnalysisTests/testPendingDraftLoadsLegacyRawEstimateWithNoOverride \
  -only-testing:HabitHealthSyncTests/MealAnalysisTests/testDraftValidationRejectsUUIDEstimateNoteImageAndPrivateErrorCorruption
```

Expected: all selected tests pass.

- [ ] **Step 7: Commit persistence compatibility**

```bash
git add ios-health-sync/MealPersistence.swift ios-health-sync/HabitHealthSyncTests/MealAnalysisTests.swift
git commit -m "feat: persist reviewed meal nutrition"
```

### Task 3: Workflow, Confirmation, Fuel, and HealthKit Integration

**Files:**
- Modify: `ios-health-sync/NutritionDomain.swift:52-104`
- Modify: `ios-health-sync/MealCaptureView.swift:285-570`
- Modify: `ios-health-sync/MealPersistence.swift:414-480`
- Modify: `ios-health-sync/AppCoordinator.swift:223-242`
- Modify: `ios-health-sync/RootTabView.swift:180-294`
- Modify: `ios-health-sync/HabitHealthSyncApp.swift:80-110`
- Modify: `ios-health-sync/HabitHealthSyncTests/MealAnalysisTests.swift`
- Modify: `ios-health-sync/HabitHealthSyncTests/NutritionTests.swift:2142-2190`

**Interfaces:**
- Changes: workflow save callback receives `ReviewedMealEstimate`, timestamp, and optional note
- Changes: confirmation receives `ReviewedMealEstimate`, timestamp, and optional note
- Produces: confirmed aggregate from `effectiveNutrition`
- Preserves: detected item rows from strict estimate

- [ ] **Step 1: Write failing confirmation and Fuel tests**

Add or update tests to assert:

```swift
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
```

Update `testDraftConfirmationCommitsBeforeHealthKitAndFailureCannotRestoreDraft` to submit a 620 kcal override and assert `coordinator.dailyNutrition.values == override` both immediately and after the synthetic HealthKit failure.

Add `testConfirmedOverrideReconcilesEffectiveNutritionSamples`: confirm a review with 620 kcal, 31 g protein, 72 g carbohydrate, 18 g fat, and 8 g fibre; await successful reconciliation; build a `[DietaryNutrient: Double]` dictionary from the recording provider's samples for that meal; assert the five values equal the override rather than the detected-item sum.

- [ ] **Step 2: Run the focused tests and verify RED**

```bash
xcodebuild test \
  -project ios-health-sync/HabitHealthSync.xcodeproj \
  -scheme HabitHealthSync \
  -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro' \
  -only-testing:HabitHealthSyncTests/MealAnalysisTests/testDraftConfirmationUsesOverrideAndPreservesDetectedItems \
  -only-testing:HabitHealthSyncTests/NutritionTests/testDraftConfirmationCommitsBeforeHealthKitAndFailureCannotRestoreDraft
```

Expected: signatures accept only `MealEstimate`, and confirmed totals use the item sum.

- [ ] **Step 3: Convert reviewed estimates to confirmed meals**

Replace the conversion receiver with:

```swift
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
```

Update the existing direct conversion test to wrap its estimate in `ReviewedMealEstimate`.

- [ ] **Step 4: Persist edited review state in the workflow**

Change:

```swift
func persistReview(
    reviewedEstimate: ReviewedMealEstimate,
    mealTimestamp: Date,
    note: String?
) throws
```

Normalize and validate:

```swift
let reviewed = try ReviewedMealEstimateValidator.recalculated(reviewedEstimate)
guard reviewed.estimate.requestId == persisted.requestId else {
    throw PendingMealDraftValidationError.invalidEstimate
}
let normalizedNote: String?
if let note {
    guard note.unicodeScalars.count <= MealCaptureNote.maximumUnicodeScalars else {
        throw PendingMealDraftValidationError.invalidNote
    }
    let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
    normalizedNote = trimmed.isEmpty ? nil : trimmed
} else {
    normalizedNote = nil
}
persisted.estimate = reviewed.estimate
persisted.nutritionOverride = reviewed.nutritionOverride
persisted.mealTimestamp = mealTimestamp
persisted.note = normalizedNote
```

Whenever analysis creates a fresh estimate, set `draft.nutritionOverride = nil`. Whenever capture/upload/failure clears the estimate, also clear the override.

- [ ] **Step 5: Confirm with effective nutrition atomically**

Change the service signature:

```swift
func confirm(
    draftID: UUID,
    reviewedEstimate: ReviewedMealEstimate,
    mealTimestamp: Date,
    note: String?
) throws -> Meal
```

Use:

```swift
let reviewed = try ReviewedMealEstimateValidator.recalculated(reviewedEstimate)
guard reviewed.estimate.requestId == draft.requestId else {
    throw PendingMealDraftStoreError.invalidEstimate
}
let normalizedNote: String?
if let note {
    guard note.unicodeScalars.count <= MealCaptureNote.maximumUnicodeScalars else {
        throw PendingMealDraftStoreError.invalidNote
    }
    let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
    normalizedNote = trimmed.isEmpty ? nil : trimmed
} else {
    normalizedNote = nil
}
let meal = reviewed.reviewedMeal(
    id: draft.id,
    capturedAt: mealTimestamp,
    mealDate: Self.localDate(mealTimestamp, timeZone: timeZone()),
    note: normalizedNote,
    clarificationAnswer: reviewed.estimate.clarification?.selectedAnswer,
    updatedAt: confirmedAt
)
```

Keep the existing idempotency check, one-save transaction, deletion, and rollback ordering unchanged.

- [ ] **Step 6: Thread reviewed callbacks through coordinator and root view**

Change `AppCoordinator.confirmMealDraft`, `RootTabView.persistMealReview`, and `RootTabView.confirmMealDraft` to accept:

```swift
(_ reviewedEstimate: ReviewedMealEstimate, _ timestamp: Date, _ note: String?) -> String?
```

In the review presentation guard, continue requiring `draft.estimate != nil`; initialize the wrapper from both draft fields:

```swift
ReviewedMealEstimate(
    estimate: estimate,
    nutritionOverride: draft.nutritionOverride
)
```

Update fixture draft constructors and test helpers to pass `nutritionOverride: nil` where the memberwise initializer requires it.

- [ ] **Step 7: Run workflow, confirmation, and nutrition tests**

```bash
xcodebuild test \
  -project ios-health-sync/HabitHealthSync.xcodeproj \
  -scheme HabitHealthSync \
  -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro' \
  -only-testing:HabitHealthSyncTests/MealAnalysisTests/testReviewEditsPersistValueForValueAndFailedSaveKeepsOriginal \
  -only-testing:HabitHealthSyncTests/MealAnalysisTests/testDraftConfirmationUsesOverrideAndPreservesDetectedItems \
  -only-testing:HabitHealthSyncTests/MealAnalysisTests/testDraftConfirmationUsesOneSaveIsIdempotentAndRollsBackOnFailure \
  -only-testing:HabitHealthSyncTests/MealAnalysisTests/testInvalidReviewedEstimateCannotPartiallyConfirmOrDeleteDraft \
  -only-testing:HabitHealthSyncTests/NutritionTests/testDraftConfirmationCommitsBeforeHealthKitAndFailureCannotRestoreDraft \
  -only-testing:HabitHealthSyncTests/NutritionTests/testConfirmedOverrideReconcilesEffectiveNutritionSamples
```

Expected: all selected tests pass; Fuel and HealthKit receive only the confirmed meal aggregate once.

- [ ] **Step 8: Commit integration**

```bash
git add \
  ios-health-sync/MealAnalysisDomain.swift \
  ios-health-sync/NutritionDomain.swift \
  ios-health-sync/MealCaptureView.swift \
  ios-health-sync/MealPersistence.swift \
  ios-health-sync/AppCoordinator.swift \
  ios-health-sync/RootTabView.swift \
  ios-health-sync/HabitHealthSyncApp.swift \
  ios-health-sync/HabitHealthSyncTests/MealAnalysisTests.swift \
  ios-health-sync/HabitHealthSyncTests/NutritionTests.swift
git commit -m "feat: log reviewed meal nutrition"
```

### Task 4: Prefilled Nutrition Editor

**Files:**
- Create: `ios-health-sync/MealNutritionReviewEditor.swift`
- Modify: `ios-health-sync/HabitHealthSyncUITests/MealCaptureSmokeTests.swift`
- Modify: `ios-health-sync/HabitHealthSync.xcodeproj/project.pbxproj`

**Interfaces:**
- Produces: `MealNutritionReviewEditor`
- Input: `ReviewedMealEstimate`, timestamp, note
- Output: validated `ReviewedMealEstimate`, timestamp, normalized note
- Identifiers: `mealNutritionEditor.*`

- [ ] **Step 1: Write failing editor UI tests**

Add:

```swift
func testMealLevelEditorPrefillsAndSavesAllSevenNutritionValuesAndNote() {
    let app = launchFixture(resetAIState: true)
    openFixtureReview(in: app)
    app.buttons["mealReview.editValues"].tap()

    XCTAssertTrue(app.navigationBars["Edit Meal Values"].waitForExistence(timeout: 3))
    XCTAssertEqual(app.textFields["mealNutritionEditor.caloriesBest"].value as? String, "500")
    XCTAssertEqual(app.textFields["mealNutritionEditor.caloriesLower"].value as? String, "400")
    XCTAssertEqual(app.textFields["mealNutritionEditor.caloriesUpper"].value as? String, "600")

    replaceText(in: app.textFields["mealNutritionEditor.caloriesLower"], with: "500", app: app)
    replaceText(in: app.textFields["mealNutritionEditor.caloriesBest"], with: "620", app: app)
    replaceText(in: app.textFields["mealNutritionEditor.caloriesUpper"], with: "760", app: app)
    replaceText(in: app.textFields["mealNutritionEditor.protein"], with: "31", app: app)
    replaceText(in: app.textFields["mealNutritionEditor.carbs"], with: "72", app: app)
    replaceText(in: app.textFields["mealNutritionEditor.fat"], with: "18", app: app)
    replaceText(in: app.textFields["mealNutritionEditor.fibre"], with: "8", app: app)
    replaceText(in: app.textViews["mealNutritionEditor.note"], with: "Extra sauce", app: app)
    app.buttons["mealNutritionEditor.save"].tap()

    XCTAssertEqual(app.staticTexts["mealReview.summary.calories"].label, "620 kcal estimated")
    XCTAssertEqual(app.staticTexts["mealReview.summary.range"].label, "500–760 kcal estimated range")
    XCTAssertTrue(app.staticTexts["Meal totals edited separately from detected items"].exists)
}

func testMealLevelEditorBlocksInvalidRangeAndMacro() {
    let app = launchFixture(resetAIState: true)
    openFixtureReview(in: app)
    app.buttons["mealReview.editValues"].tap()
    replaceText(in: app.textFields["mealNutritionEditor.caloriesLower"], with: "700", app: app)
    replaceText(in: app.textFields["mealNutritionEditor.caloriesBest"], with: "600", app: app)
    replaceText(in: app.textFields["mealNutritionEditor.protein"], with: "1001", app: app)

    XCTAssertTrue(app.staticTexts["mealNutritionEditor.calories.error"].exists)
    XCTAssertTrue(app.staticTexts["mealNutritionEditor.macros.error"].exists)
    XCTAssertFalse(app.buttons["mealNutritionEditor.save"].isEnabled)
}
```

- [ ] **Step 2: Run the tests and verify RED**

```bash
xcodebuild test \
  -project ios-health-sync/HabitHealthSync.xcodeproj \
  -scheme HabitHealthSync \
  -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro' \
  -only-testing:HabitHealthSyncUITests/MealCaptureSmokeTests/testMealLevelEditorPrefillsAndSavesAllSevenNutritionValuesAndNote \
  -only-testing:HabitHealthSyncUITests/MealCaptureSmokeTests/testMealLevelEditorBlocksInvalidRangeAndMacro
```

Expected: `mealReview.editValues` and the editor fields do not exist.

- [ ] **Step 3: Implement the editor shell and visible labels**

Create `MealNutritionReviewEditor.swift`:

```swift
import SwiftUI
import UIKit

struct MealNutritionReviewEditor: View {
    let onSave: (ReviewedMealEstimate, Date, String?) -> Void
    let onReviewItems: (ReviewedMealEstimate, Date, String?) -> Void
    let onCancel: () -> Void

    @State private var review: ReviewedMealEstimate
    @State private var timestamp: Date
    @State private var note: String
    @State private var lower: String
    @State private var best: String
    @State private var upper: String
    @State private var protein: String
    @State private var carbs: String
    @State private var fat: String
    @State private var fibre: String

    init(
        review: ReviewedMealEstimate,
        timestamp: Date,
        note: String?,
        onSave: @escaping (ReviewedMealEstimate, Date, String?) -> Void,
        onReviewItems: @escaping (ReviewedMealEstimate, Date, String?) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.onSave = onSave
        self.onReviewItems = onReviewItems
        self.onCancel = onCancel
        let values = review.effectiveNutrition
        _review = State(initialValue: review)
        _timestamp = State(initialValue: timestamp)
        _note = State(initialValue: note ?? "")
        _lower = State(initialValue: String(values.caloriesLower))
        _best = State(initialValue: String(values.caloriesBest))
        _upper = State(initialValue: String(values.caloriesUpper))
        _protein = State(initialValue: String(values.proteinGrams))
        _carbs = State(initialValue: String(values.carbohydrateGrams))
        _fat = State(initialValue: String(values.fatGrams))
        _fibre = State(initialValue: String(values.fibreGrams))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Meal") {
                    labeledTextField(
                        "Meal name",
                        text: $review.estimate.mealName,
                        identifier: "mealNutritionEditor.mealName"
                    )
                    if errors.mealName != nil {
                        fieldError(errors.mealName!, identifier: "mealNutritionEditor.mealName.error")
                    }
                    DatePicker(
                        "Local meal time",
                        selection: $timestamp,
                        displayedComponents: [.date, .hourAndMinute]
                    )
                    .accessibilityIdentifier("mealNutritionEditor.timestamp")
                    labeledTextEditor(
                        "Optional note",
                        text: $note,
                        identifier: "mealNutritionEditor.note"
                    )
                    if errors.note != nil {
                        fieldError(errors.note!, identifier: "mealNutritionEditor.note.error")
                    }
                }

                Section("Estimated calories") {
                    integerField("Lower", text: $lower, identifier: "mealNutritionEditor.caloriesLower")
                    integerField("Best", text: $best, identifier: "mealNutritionEditor.caloriesBest")
                    integerField("Upper", text: $upper, identifier: "mealNutritionEditor.caloriesUpper")
                    if errors.calories != nil {
                        fieldError(errors.calories!, identifier: "mealNutritionEditor.calories.error")
                    }
                }

                Section("Estimated macros") {
                    decimalField("Protein (g)", text: $protein, identifier: "mealNutritionEditor.protein")
                    decimalField("Carbohydrates (g)", text: $carbs, identifier: "mealNutritionEditor.carbs")
                    decimalField("Fat (g)", text: $fat, identifier: "mealNutritionEditor.fat")
                    decimalField("Fibre (g)", text: $fibre, identifier: "mealNutritionEditor.fibre")
                    if errors.macros != nil {
                        fieldError(errors.macros!, identifier: "mealNutritionEditor.macros.error")
                    }
                }

                Section("Detected items") {
                    Button(
                        "Review \(review.estimate.items.count) detected items",
                        action: reviewItems
                    )
                    .frame(minHeight: 44)
                    .disabled(!errors.isEmpty)
                    .accessibilityIdentifier("mealNutritionEditor.items")
                }
            }
            .navigationTitle("Edit Meal Values")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .disabled(!errors.isEmpty)
                        .accessibilityIdentifier("mealNutritionEditor.save")
                }
            }
        }
        .preferredColorScheme(.dark)
        .interactiveDismissDisabled()
    }
}
```

- [ ] **Step 4: Add exact parsing and inline errors**

Implement `errors` so:

- meal name is nonempty and at most 200 Unicode scalars;
- note is at most 500 Unicode scalars;
- lower parses as `Int` and is at least 0;
- best parses as `Int` and is in `1...10_000`;
- upper parses as `Int` and is in `1...12_000`;
- lower, best, and upper are ordered;
- all four macro strings parse as finite `Double` values in `0...1_000`.

Use these concrete helpers:

```swift
private struct EditorErrors {
    let mealName: String?
    let note: String?
    let calories: String?
    let macros: String?

    var isEmpty: Bool {
        mealName == nil && note == nil && calories == nil && macros == nil
    }
}

private var errors: EditorErrors {
    let trimmedName = review.estimate.mealName
        .trimmingCharacters(in: .whitespacesAndNewlines)
    let parsedLower = Int(lower)
    let parsedBest = Int(best)
    let parsedUpper = Int(upper)
    let parsedMacros = [protein, carbs, fat, fibre].compactMap(Double.init)

    let calorieError: String?
    if let parsedLower, let parsedBest, let parsedUpper,
       parsedLower >= 0,
       (1...10_000).contains(parsedBest),
       (1...12_000).contains(parsedUpper),
       parsedLower <= parsedBest,
       parsedBest <= parsedUpper {
        calorieError = nil
    } else {
        calorieError = "Use ordered lower, best, and upper calories; best is 1 to 10,000 and upper is at most 12,000."
    }

    return EditorErrors(
        mealName: trimmedName.isEmpty
            || review.estimate.mealName.unicodeScalars.count > 200
            ? "Enter a meal name up to 200 characters."
            : nil,
        note: note.unicodeScalars.count > MealCaptureNote.maximumUnicodeScalars
            ? "Keep the optional note to 500 characters."
            : nil,
        calories: calorieError,
        macros: parsedMacros.count == 4
            && parsedMacros.allSatisfy({ $0.isFinite && (0...1_000).contains($0) })
            ? nil
            : "Each macro must be from 0 to 1,000 grams."
    )
}

private func labeledTextField(
    _ title: String,
    text: Binding<String>,
    identifier: String
) -> some View {
    VStack(alignment: .leading, spacing: 6) {
        Text(title).font(.subheadline.weight(.semibold))
        TextField(title, text: text)
            .frame(minHeight: 44)
            .accessibilityLabel(title)
            .accessibilityIdentifier(identifier)
    }
}

private func integerField(
    _ title: String,
    text: Binding<String>,
    identifier: String
) -> some View {
    labeledNumericField(
        title,
        text: text,
        identifier: identifier,
        keyboardType: .numberPad
    )
}

private func decimalField(
    _ title: String,
    text: Binding<String>,
    identifier: String
) -> some View {
    labeledNumericField(
        title,
        text: text,
        identifier: identifier,
        keyboardType: .decimalPad
    )
}

private func labeledNumericField(
    _ title: String,
    text: Binding<String>,
    identifier: String,
    keyboardType: UIKeyboardType
) -> some View {
    VStack(alignment: .leading, spacing: 6) {
        Text(title).font(.subheadline.weight(.semibold))
        TextField(title, text: text)
            .keyboardType(keyboardType)
            .frame(minHeight: 44)
            .accessibilityLabel(title)
            .accessibilityIdentifier(identifier)
    }
}

private func labeledTextEditor(
    _ title: String,
    text: Binding<String>,
    identifier: String
) -> some View {
    VStack(alignment: .leading, spacing: 6) {
        Text(title).font(.subheadline.weight(.semibold))
        TextEditor(text: text)
            .frame(minHeight: 96)
            .accessibilityLabel(title)
            .accessibilityIdentifier(identifier)
    }
}

private func fieldError(_ message: String, identifier: String) -> some View {
    Label(message, systemImage: "exclamationmark.circle.fill")
        .font(.caption)
        .foregroundStyle(.yellow)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityIdentifier(identifier)
}
```

Add:

```swift
private enum EditorErrorFocus: Hashable {
    case mealName
    case note
    case calories
    case macros
}

@AccessibilityFocusState private var focusedError: EditorErrorFocus?
```

Apply `.accessibilityFocused($focusedError, equals: ...)` to the corresponding inline error labels. When `errors` changes from valid to invalid, set `focusedError` to the first non-nil error in meal-name, note, calories, macros order and post a curated `UIAccessibility.Notification.announcement`. This gives VoiceOver the same field order as the visual form without moving any valid value.

`save()` must construct `NutritionValues`, assign it to `review.nutritionOverride`, run `ReviewedMealEstimateValidator.validated`, and call:

```swift
private func validatedOutput() -> (ReviewedMealEstimate, String?)? {
    guard errors.isEmpty,
          let lower = Int(lower),
          let best = Int(best),
          let upper = Int(upper),
          let protein = Double(protein),
          let carbs = Double(carbs),
          let fat = Double(fat),
          let fibre = Double(fibre) else {
        return nil
    }
    review.estimate.mealName = review.estimate.mealName
        .trimmingCharacters(in: .whitespacesAndNewlines)
    review.nutritionOverride = NutritionValues(
        caloriesBest: best,
        caloriesLower: lower,
        caloriesUpper: upper,
        proteinGrams: protein,
        carbohydrateGrams: carbs,
        fatGrams: fat,
        fibreGrams: fibre
    )
    guard let validated = try? ReviewedMealEstimateValidator.validated(review) else {
        return nil
    }
    return (validated, MealCaptureNote.requestValue(note))
}

private func save() {
    guard let (validated, note) = validatedOutput() else { return }
    onSave(validated, timestamp, note)
}

private func reviewItems() {
    guard let (validated, note) = validatedOutput() else { return }
    onReviewItems(validated, timestamp, note)
}
```

Use `.numberPad` for calories, `.decimalPad` for macros, visible `Text` labels for every field, minimum 44-point field height, and the stable identifiers from the tests.

- [ ] **Step 5: Add the editor to the app target**

Add unique PBX file/build references for `MealNutritionReviewEditor.swift`, place the file reference in the main app group, and place the build-file reference in the app target's `PBXSourcesBuildPhase`. Do not add it to either test target.

- [ ] **Step 6: Run the focused editor tests and verify GREEN**

Run the command from Step 2.

Expected: both tests pass.

- [ ] **Step 7: Commit the editor**

```bash
git add \
  ios-health-sync/MealNutritionReviewEditor.swift \
  ios-health-sync/HabitHealthSyncUITests/MealCaptureSmokeTests.swift \
  ios-health-sync/HabitHealthSync.xcodeproj/project.pbxproj
git commit -m "feat: add prefilled nutrition editor"
```

### Task 5: Summary-First Review and Override Disclosure

**Files:**
- Modify: `ios-health-sync/MealReviewView.swift:1-570`
- Modify: `ios-health-sync/HabitHealthSyncUITests/MealCaptureSmokeTests.swift:150-520`

**Interfaces:**
- Consumes: `ReviewedMealEstimate`, `MealNutritionReviewEditor`
- Produces identifiers: `mealReview.summary.*`, `mealReview.override.*`, item-row identifiers
- Changes callbacks to include optional note

- [ ] **Step 1: Write failing summary-order and override-reset tests**

Add:

```swift
func testSummaryAppearsBeforeItemsAndExposesEveryNutritionMetric() {
    let app = launchFixture(resetAIState: true)
    openFixtureReview(in: app)

    let summary = app.otherElements["mealReview.summary"]
    let items = app.otherElements["mealReview.items"]
    XCTAssertTrue(summary.waitForExistence(timeout: 3))
    XCTAssertTrue(items.exists)
    XCTAssertLessThan(summary.frame.minY, items.frame.minY)

    for identifier in [
        "mealReview.summary.calories",
        "mealReview.summary.range",
        "mealReview.summary.macro.protein",
        "mealReview.summary.macro.carbs",
        "mealReview.summary.macro.fat",
        "mealReview.summary.macro.fibre"
    ] {
        XCTAssertTrue(app.staticTexts[identifier].exists, identifier)
    }
}

func testItemEditRetainsMealOverrideUntilUseItemSum() {
    let app = launchFixture(resetAIState: true)
    openFixtureReview(in: app)
    app.buttons["mealReview.editValues"].tap()
    replaceText(in: app.textFields["mealNutritionEditor.caloriesBest"], with: "620", app: app)
    app.buttons["mealNutritionEditor.save"].tap()

    app.buttons["mealReview.item.0.edit"].tap()
    replaceText(in: app.textFields["mealItem.caloriesBest"], with: "400", app: app)
    app.buttons["Save Item"].tap()

    XCTAssertEqual(app.staticTexts["mealReview.summary.calories"].label, "620 kcal estimated")
    XCTAssertTrue(app.staticTexts["Meal totals edited separately from detected items"].exists)
    app.buttons["mealReview.override.useItemSum"].tap()
    XCTAssertEqual(app.staticTexts["mealReview.summary.calories"].label, "550 kcal estimated")
    XCTAssertFalse(app.staticTexts["Meal totals edited separately from detected items"].exists)
}
```

Also add `testMacroOnlyOverrideShowsDetectedItemSumDisclosure`: keep calories equal to the base, change only protein, save, and assert `mealReview.override.notice` plus `mealReview.override.itemSum` exist. This prevents the mismatch UI from relying on calorie differences alone.

- [ ] **Step 2: Run the tests and verify RED**

```bash
xcodebuild test \
  -project ios-health-sync/HabitHealthSync.xcodeproj \
  -scheme HabitHealthSync \
  -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro' \
  -only-testing:HabitHealthSyncUITests/MealCaptureSmokeTests/testSummaryAppearsBeforeItemsAndExposesEveryNutritionMetric \
  -only-testing:HabitHealthSyncUITests/MealCaptureSmokeTests/testItemEditRetainsMealOverrideUntilUseItemSum
```

Expected: the current review lacks the new identifiers, editor, and override behavior.

- [ ] **Step 3: Change review state and callback signatures**

Use:

```swift
let onConfirm: (ReviewedMealEstimate, Date, String?) -> String?
let onSaveDraft: (ReviewedMealEstimate, Date, String?) -> String?

@State private var review: ReviewedMealEstimate
@State private var mealTimestamp: Date
@State private var note: String
@State private var editingNutrition = false
@State private var reviewScrollTarget: String?
@AccessibilityFocusState private var summaryFocused: Bool
```

Initialize:

```swift
let estimate = draft.estimate ?? Self.emptyEstimate(requestID: draft.requestId)
_review = State(initialValue: ReviewedMealEstimate(
    estimate: estimate,
    nutritionOverride: draft.nutritionOverride
))
_mealTimestamp = State(initialValue: draft.mealTimestamp)
_note = State(initialValue: draft.note ?? "")
```

All item, clarification, confidence, assumption, warning, and meal-name references move through `review.estimate`. Aggregate display reads `review.effectiveNutrition`.

- [ ] **Step 4: Build the summary-first hierarchy**

The scroll order must be:

```swift
ScrollViewReader { proxy in
    ScrollView {
        LazyVStack(spacing: 1) {
            photoSummaryBand
            nutritionSummaryBand
            itemsBand.id("mealReview.items.anchor")
            if review.estimate.clarification != nil { clarificationBand }
            contextBand
            secondaryActionsBand
        }
    }
    .onChange(of: reviewScrollTarget) { _, target in
        guard let target else { return }
        proxy.scrollTo(target, anchor: .top)
        reviewScrollTarget = nil
    }
}
```

`photoSummaryBand` displays the sanitized thumbnail, editable meal name/time summary, `Editable estimate`, and qualitative confidence.

`nutritionSummaryBand` must:

- expose `mealReview.summary`;
- expose separate calories and range elements;
- use `effectiveNutrition`;
- show four macro metrics in an `HStack` at ordinary sizes and `VStack` at accessibility sizes;
- use `.monospacedDigit()`;
- avoid `.minimumScaleFactor`;
- include `Edit values`;
- include the mismatch notice and reset action when `nutritionOverride != nil`.

Apply `.accessibilityFocused($summaryFocused)` to the summary heading and set `summaryFocused = true` on first appearance so VoiceOver lands on the completed estimate rather than the navigation bar.

Use:

```swift
Text("\(nutrition.caloriesBest) kcal estimated")
    .font(.largeTitle.bold())
    .monospacedDigit()
    .accessibilityIdentifier("mealReview.summary.calories")

Text("\(nutrition.caloriesLower)–\(nutrition.caloriesUpper) kcal estimated range")
    .font(.headline)
    .monospacedDigit()
    .accessibilityIdentifier("mealReview.summary.range")
```

Macro identifiers are exactly:

```text
mealReview.summary.macro.protein
mealReview.summary.macro.carbs
mealReview.summary.macro.fat
mealReview.summary.macro.fibre
```

Add:

```swift
Button("Edit values") { editingNutrition = true }
    .frame(minHeight: 44)
    .accessibilityIdentifier("mealReview.editValues")

if review.nutritionOverride != nil {
    Label(
        "Meal totals edited separately from detected items",
        systemImage: "slider.horizontal.3"
    )
    .accessibilityIdentifier("mealReview.override.notice")

    Text(
        "Detected item sum: \(review.estimate.nutrition.caloriesBest) kcal · "
            + "Protein \(macro(review.estimate.nutrition.proteinGrams)) g · "
            + "Carbs \(macro(review.estimate.nutrition.carbohydrateGrams)) g · "
            + "Fat \(macro(review.estimate.nutrition.fatGrams)) g · "
            + "Fibre \(macro(review.estimate.nutrition.fibreGrams)) g"
    )
    .font(.caption)
    .foregroundStyle(.secondary)
    .fixedSize(horizontal: false, vertical: true)
    .accessibilityIdentifier("mealReview.override.itemSum")

    Button("Use item sum") {
        review.useItemSum()
        confirmationError = nil
    }
    .frame(minHeight: 44)
    .accessibilityIdentifier("mealReview.override.useItemSum")
}
```

- [ ] **Step 5: Connect the editor sheet**

```swift
.sheet(isPresented: $editingNutrition) {
    MealNutritionReviewEditor(
        review: review,
        timestamp: mealTimestamp,
        note: note,
        onSave: { updatedReview, updatedTimestamp, updatedNote in
            review = updatedReview
            mealTimestamp = updatedTimestamp
            note = updatedNote ?? ""
            editingNutrition = false
            confirmationError = nil
        },
        onReviewItems: { updatedReview, updatedTimestamp, updatedNote in
            review = updatedReview
            mealTimestamp = updatedTimestamp
            note = updatedNote ?? ""
            editingNutrition = false
            reviewScrollTarget = "mealReview.items.anchor"
        },
        onCancel: {
            editingNutrition = false
        }
    )
}
```

- [ ] **Step 6: Preserve overrides during item changes**

After add/edit/remove:

```swift
private func recalculateItemTotals() {
    do {
        review = try ReviewedMealEstimateValidator.recalculated(review)
        confirmationError = nil
    } catch {
        confirmationError = "The edited estimated item values are outside the supported range."
    }
}
```

Do not assign `review.nutritionOverride = nil` in item callbacks. Add:

```text
mealReview.item.{index}.row
mealReview.item.{index}.calories
```

while preserving edit/remove identifiers and the 1-to-30 item behavior.

- [ ] **Step 7: Add clarification selected state and fixed confirmation**

Each clarification option uses:

```swift
.accessibilityAddTraits(
    clarification.selectedAnswer == option ? .isSelected : []
)
.accessibilityIdentifier("mealReview.clarification.option.\(index)")
```

Move the primary action into:

```swift
.safeAreaInset(edge: .bottom) {
    VStack(spacing: 6) {
        Button(action: confirm) {
            Text("Log meal · \(review.effectiveNutrition.caloriesBest) kcal")
                .frame(maxWidth: .infinity, minHeight: 52)
        }
        .buttonStyle(.borderedProminent)
        .tint(.mint)
        .foregroundStyle(.black)
        .disabled(validationMessage != nil)
        .accessibilityIdentifier("mealReview.confirm")

        Text("Saves locally first. Health sync may complete later.")
            .font(.caption)
            .foregroundStyle(.secondary)
    }
    .padding(.horizontal, 16)
    .padding(.top, 10)
    .padding(.bottom, 8)
    .background(.bar)
}
```

Keep retry, manual entry, cancel, and errors in the scrollable secondary actions band.

- [ ] **Step 8: Save and confirm normalized reviewed state**

Use:

```swift
private func normalizedReview() throws -> ReviewedMealEstimate {
    try ReviewedMealEstimateValidator.recalculated(review)
}

private func saveReviewDraft() {
    do {
        confirmationError = onSaveDraft(
            try normalizedReview(),
            mealTimestamp,
            MealCaptureNote.requestValue(note)
        )
    } catch {
        confirmationError = "Review the estimated values before saving the draft."
    }
}

private func confirm() {
    do {
        confirmationError = onConfirm(
            try normalizedReview(),
            mealTimestamp,
            MealCaptureNote.requestValue(note)
        )
    } catch {
        confirmationError = "Review the estimated values before logging the meal."
    }
}
```

Post a curated accessibility announcement whenever `confirmationError` becomes non-nil. Persistence and confirmation errors must remain visible in place and must never announce an underlying SwiftData, network, or HealthKit error.

- [ ] **Step 9: Run summary, editor, and existing recovery tests**

Before running, expand `testKeepDraftPersistsReviewEditsBeforeDismissalAndReopen` to save a 620 kcal override, at least one changed macro, meal name, timestamp, and note; reopen the draft and assert the summary/editor fields still contain those exact values. This is the UI proof that background/keep-draft persistence includes the override rather than only the strict estimate.

```bash
xcodebuild test \
  -project ios-health-sync/HabitHealthSync.xcodeproj \
  -scheme HabitHealthSync \
  -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro' \
  -parallel-testing-enabled NO \
  -only-testing:HabitHealthSyncUITests/MealCaptureSmokeTests/testSummaryAppearsBeforeItemsAndExposesEveryNutritionMetric \
  -only-testing:HabitHealthSyncUITests/MealCaptureSmokeTests/testMacroOnlyOverrideShowsDetectedItemSumDisclosure \
  -only-testing:HabitHealthSyncUITests/MealCaptureSmokeTests/testMealLevelEditorPrefillsAndSavesAllSevenNutritionValuesAndNote \
  -only-testing:HabitHealthSyncUITests/MealCaptureSmokeTests/testMealLevelEditorBlocksInvalidRangeAndMacro \
  -only-testing:HabitHealthSyncUITests/MealCaptureSmokeTests/testItemEditRetainsMealOverrideUntilUseItemSum \
  -only-testing:HabitHealthSyncUITests/MealCaptureSmokeTests/testClosingOrReplacingPersistedDraftRequiresExplicitChoice \
  -only-testing:HabitHealthSyncUITests/MealCaptureSmokeTests/testKeepDraftPersistsReviewEditsBeforeDismissalAndReopen
```

Expected: all selected tests pass.

- [ ] **Step 10: Commit the summary-first experience**

```bash
git add \
  ios-health-sync/MealReviewView.swift \
  ios-health-sync/MealNutritionReviewEditor.swift \
  ios-health-sync/HabitHealthSyncUITests/MealCaptureSmokeTests.swift
git commit -m "feat: add summary first meal review"
```

### Task 6: Accessibility XXXL, One-Time Logging, Project Wiring, and Documentation

**Files:**
- Modify: `ios-health-sync/HabitHealthSyncUITests/MealCaptureSmokeTests.swift`
- Modify: `ios-health-sync/HabitHealthSync.xcodeproj/project.pbxproj`
- Modify: `ios-health-sync/README.md`

**Interfaces:**
- Verifies `MealNutritionReviewEditor.swift` remains in the app target only
- Preserves stable test identifiers regardless of dynamic button copy

- [ ] **Step 1: Add one-time logging and Accessibility XXXL tests**

Add:

```swift
func testReviewedOverrideLogsFuelExactlyOnceAndClearsDraft() {
    let app = launchFixture(resetAIState: true)
    openFixtureReview(in: app)
    app.buttons["mealReview.editValues"].tap()
    replaceText(in: app.textFields["mealNutritionEditor.caloriesBest"], with: "620", app: app)
    app.buttons["mealNutritionEditor.save"].tap()
    app.buttons["mealReview.confirm"].tap()

    XCTAssertFalse(app.navigationBars["Review Estimate"].waitForExistence(timeout: 2))
    app.tabBars.buttons["Today"].tap()
    XCTAssertEqual(app.staticTexts["fuel.calories"].label, "620 kcal")
    XCTAssertFalse(app.buttons["Meal draft waiting for review"].exists)

    app.tabBars.buttons["Meal"].tap()
    XCTAssertEqual(
        app.staticTexts.matching(
            NSPredicate(format: "label == %@", "Chicken rice")
        ).count,
        1
    )
}

func testSummaryFirstReviewAtAccessibilityXXXLKeepsControlsReachable() {
    let app = XCUIApplication()
    app.launchArguments = fixtureArguments(resetAIState: true) + [
        "-FixturePendingMealDraft",
        "-UIPreferredContentSizeCategoryName",
        "UICTContentSizeCategoryAccessibilityXXXL"
    ]
    app.launch()
    app.buttons["Meal draft waiting for review"].tap()

    for identifier in [
        "mealReview.summary.calories",
        "mealReview.summary.range",
        "mealReview.summary.macro.protein",
        "mealReview.summary.macro.carbs",
        "mealReview.summary.macro.fat",
        "mealReview.summary.macro.fibre",
        "mealReview.item.0.edit",
        "mealReview.confirm"
    ] {
        let element = app.descendants(matching: .any)[identifier]
        element.scrollToVisible(in: app)
        XCTAssertTrue(element.exists, identifier)
        if element.elementType == .button {
            XCTAssertTrue(element.isHittable, identifier)
        }
    }
}
```

- [ ] **Step 2: Run the tests and verify RED if acceptance is incomplete**

```bash
xcodebuild test \
  -project ios-health-sync/HabitHealthSync.xcodeproj \
  -scheme HabitHealthSync \
  -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro' \
  -parallel-testing-enabled NO \
  -only-testing:HabitHealthSyncUITests/MealCaptureSmokeTests/testReviewedOverrideLogsFuelExactlyOnceAndClearsDraft \
  -only-testing:HabitHealthSyncUITests/MealCaptureSmokeTests/testSummaryFirstReviewAtAccessibilityXXXLKeepsControlsReachable
```

Expected before final polish: any hidden or clipped control causes a focused test failure.

- [ ] **Step 3: Verify editor source membership**

Confirm the project contains unique PBX entries equivalent to:

```text
3D4000032C54001400000001 /* MealNutritionReviewEditor.swift in Sources */
3D4000042C54001400000001 /* MealNutritionReviewEditor.swift */
```

The file reference must remain in the main app group and the build-file reference must remain in the app target's `PBXSourcesBuildPhase`. It must not appear in a test target.

- [ ] **Step 4: Update visual QA**

Update `captureTask6VisualQA` to capture, at standard and Accessibility XXXL:

```text
/private/tmp/meal-review-summary-{suffix}.png
/private/tmp/meal-review-editor-{suffix}.png
/private/tmp/meal-review-items-{suffix}.png
/private/tmp/meal-review-clarification-{suffix}.png
/private/tmp/meal-review-confirm-{suffix}.png
/private/tmp/meal-review-validation-{suffix}.png
```

Use identifiers for scrolling; remove raw coordinate dragging. Screenshots supplement but never replace the functional assertions.

- [ ] **Step 5: Document reviewed totals**

Add:

```markdown
### AI estimate and reviewed meal totals

The model result remains item-reconciled: its meal total is always the sum of its detected items. The review screen can store a separate local total when the user edits calories or macros. The app labels that difference, keeps item values unchanged, and offers **Use item sum**. Only the reviewed aggregate is used for the confirmed local meal, Fuel, and later HealthKit reconciliation.

Older pending drafts remain readable because the reviewed state is versioned inside the existing local estimate payload. No photo or reviewed estimate is uploaded again merely because a local value was edited.
```

- [ ] **Step 6: Run complete verification**

```bash
xcodebuild test \
  -project ios-health-sync/HabitHealthSync.xcodeproj \
  -scheme HabitHealthSync \
  -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro' \
  -only-testing:HabitHealthSyncTests

xcodebuild test \
  -project ios-health-sync/HabitHealthSync.xcodeproj \
  -scheme HabitHealthSync \
  -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro' \
  -parallel-testing-enabled NO \
  -only-testing:HabitHealthSyncUITests/MealCaptureSmokeTests

xcodebuild \
  -project ios-health-sync/HabitHealthSync.xcodeproj \
  -scheme HabitHealthSync \
  -sdk iphoneos \
  -destination 'generic/platform=iOS' \
  -derivedDataPath /private/tmp/HabitHealthSyncMealReviewBuild \
  build \
  CODE_SIGNING_ALLOWED=NO \
  SWIFT_STRICT_CONCURRENCY=complete

plutil -lint \
  ios-health-sync/Info.plist \
  ios-health-sync/HabitHealthSync.entitlements \
  ios-health-sync/HabitHealthSync.xcodeproj/project.pbxproj

git diff --check
```

Expected: all unit tests and meal-capture UI tests pass, the generic device build exits 0, plist checks report `OK`, and `git diff --check` prints nothing.

- [ ] **Step 7: Commit review completion**

```bash
git add \
  ios-health-sync/MealAnalysisDomain.swift \
  ios-health-sync/MealPersistence.swift \
  ios-health-sync/NutritionDomain.swift \
  ios-health-sync/MealCaptureView.swift \
  ios-health-sync/MealReviewView.swift \
  ios-health-sync/MealNutritionReviewEditor.swift \
  ios-health-sync/AppCoordinator.swift \
  ios-health-sync/RootTabView.swift \
  ios-health-sync/HabitHealthSyncApp.swift \
  ios-health-sync/HabitHealthSyncTests/MealAnalysisTests.swift \
  ios-health-sync/HabitHealthSyncTests/NutritionTests.swift \
  ios-health-sync/HabitHealthSyncUITests/MealCaptureSmokeTests.swift \
  ios-health-sync/HabitHealthSync.xcodeproj/project.pbxproj \
  ios-health-sync/README.md
git commit -m "feat: complete reviewed meal nutrition flow"
```

## Integration Acceptance Checkpoint

- Native Focus capture still sanitizes before consent or analysis.
- Summary calories, range, and four macros precede item detail.
- All seven aggregate fields, meal name, time, and note can be edited.
- Invalid fields stay visible and block Save and Log Meal.
- Item edits retain a differing override; `Use item sum` clears it.
- Clarification selection does not change nutrition.
- Confirmed aggregate uses effective nutrition while detected items remain unchanged.
- Fuel updates once and the pending draft disappears.
- HealthKit reconciliation receives the confirmed aggregate through `Meal.nutrition`.
- Legacy pending drafts load without an override.
- Standard and Accessibility XXXL layouts remain operable.
