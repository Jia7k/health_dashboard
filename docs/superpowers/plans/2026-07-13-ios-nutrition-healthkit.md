# iOS Nutrition and HealthKit Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add complete local meal tracking, manual nutrition entry, daily Fuel totals, and idempotent HealthKit dietary reads/writes before introducing AI photo analysis.

**Architecture:** SwiftData owns editable meal details and revisions; HealthKit owns dietary samples visible to the wider device ecosystem. A reconciliation service joins the two through meal UUID and revision metadata, while a pure aggregator prevents duplicate calories and provides an honest `HealthKit` or `App meals` provenance label.

**Tech Stack:** Swift 5, SwiftUI, SwiftData versioned schemas, HealthKit dietary quantity types, XCTest/XCUITest, iOS 17+, Xcode 26.6.

## Global Constraints

- Plan 2 of 4; it requires every Plan 1 completion gate to pass.
- Manual meal entry must work with no network, Vercel account, OpenAI account, or Mac.
- Do not send meals, nutrition, HealthKit values, profile data, or photos to any server in this plan.
- Confirmed meals affect daily totals; pending and deleted meals do not.
- Meal dates use ordinary local calendar dates and never use the 08:00 sleep-day shift.
- Daily totals retain best, lower, and upper calories plus protein, carbohydrates, fat, and fibre.
- Calorie goals are optional and user-entered; do not infer a goal from age, activity, or heart condition.
- HealthKit types are dietary energy, protein, carbohydrates, total fat, and fibre only.
- Never edit or delete HealthKit samples created by another app.
- A failed HealthKit write leaves the local confirmed meal visible and retryable.
- Do not turn missing HealthKit read data into a claim that permission was denied.
- Keep iOS 17, existing signing values, local SwiftData ownership, personal-baseline-only heart behavior, and all Plan 1 UI constraints.

---

## File Structure

### Existing Files to Modify

- `ios-health-sync/DashboardDomain.swift`: add nutrition to `DashboardSnapshot`.
- `ios-health-sync/DashboardComposer.swift`: compose local and HealthKit nutrition.
- `ios-health-sync/AppPersistence.swift`: move to versioned schema V2 and register meal entities.
- `ios-health-sync/AppCoordinator.swift`: refresh nutrition and run reconciliation without blocking health dashboard refresh.
- `ios-health-sync/HealthKitClient.swift`: request dietary read/write types and implement nutrition operations.
- `ios-health-sync/TodayView.swift`: replace the interim Fuel state with real totals and provenance.
- `ios-health-sync/RootTabView.swift`: replace the unavailable meal action with entry choices.
- `ios-health-sync/MoreView.swift`: add meal history, calorie-goal settings, and HealthKit write status.
- `ios-health-sync/Info.plist`: add `NSHealthUpdateUsageDescription`.
- `ios-health-sync/HabitHealthSync.xcodeproj/project.pbxproj`: add source and test membership.
- `ios-health-sync/README.md` and `README.md`: document nutrition behavior and permissions.

### Files to Create

- `ios-health-sync/NutritionDomain.swift`: nutrition values, meal item, meal, revision, provenance, and daily aggregate types.
- `ios-health-sync/MealPersistence.swift`: SwiftData meal entities and `SwiftDataMealStore`.
- `ios-health-sync/NutritionHealthKit.swift`: dietary query/write protocol, metadata keys, and reconciliation service.
- `ios-health-sync/FuelView.swift`: reusable daily calorie/macro presentation.
- `ios-health-sync/MealEntryView.swift`: manual meal and item editor.
- `ios-health-sync/MealHistoryView.swift`: list, edit, retry, and delete confirmed meals.
- `ios-health-sync/HabitHealthSyncTests/NutritionTests.swift`: domain, persistence, aggregation, and reconciliation tests.
- `ios-health-sync/HabitHealthSyncUITests/NutritionSmokeTests.swift`: manual meal and goal UI tests.

## Stable Interfaces Produced by This Plan

```swift
struct NutritionValues: Codable, Equatable, Sendable {
    var caloriesBest: Int
    var caloriesLower: Int
    var caloriesUpper: Int
    var proteinGrams: Double
    var carbohydrateGrams: Double
    var fatGrams: Double
    var fibreGrams: Double
}

struct DailyNutrition: Equatable, Sendable {
    let values: NutritionValues
    let provenance: NutritionProvenance
    let goal: Int?
}

@MainActor
protocol MealStoring {
    func meals(on date: String) throws -> [Meal]
    func meal(id: UUID) throws -> Meal?
    func save(_ meal: Meal) throws
    func markDeleted(id: UUID, at date: Date) throws
    func pendingHealthKitMeals() throws -> [Meal]
}

protocol NutritionHealthProviding: Sendable {
    func dietarySnapshot(for date: Date) async throws -> DietaryHealthSnapshot
    func samplesForMeal(id: UUID) async throws -> [DietarySampleReference]
    func saveDietarySamples(for meal: Meal) async throws -> [DietarySampleReference]
    func deleteDietarySamples(_ references: [DietarySampleReference]) async throws
}
```

Plan 3 consumes `Meal`, `MealItem`, `NutritionValues`, `MealStoring`, and the manual Structured Review editor.

---

### Task 1: Define Nutrition Domain and Pure Daily Aggregation

**Files:**
- Create: `ios-health-sync/NutritionDomain.swift`
- Create: `ios-health-sync/HabitHealthSyncTests/NutritionTests.swift`
- Modify: `ios-health-sync/DashboardDomain.swift`
- Modify: `ios-health-sync/HabitHealthSync.xcodeproj/project.pbxproj`

**Interfaces:**
- Produces: `NutritionValues`, `MealItem`, `Meal`, `MealStatus`, `NutritionProvenance`, `DailyNutrition`, and `NutritionAggregator`.
- Consumes: date keys from Plan 1.

- [ ] **Step 1: Write failing aggregation tests**

```swift
import XCTest
@testable import HabitHealthSync

final class NutritionTests: XCTestCase {
    func testDailyAggregateUsesConfirmedMealsAndSumsRanges() {
        let meals = [
            Meal.fixture(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, status: .confirmed, best: 500, lower: 420, upper: 620),
            Meal.fixture(id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!, status: .healthKitFailed, best: 300, lower: 250, upper: 380),
            Meal.fixture(id: UUID(uuidString: "00000000-0000-0000-0000-000000000003")!, status: .pending, best: 900, lower: 800, upper: 1000)
        ]
        let result = NutritionAggregator.local(meals: meals, goal: 2_250)
        XCTAssertEqual(result.values.caloriesBest, 800)
        XCTAssertEqual(result.values.caloriesLower, 670)
        XCTAssertEqual(result.values.caloriesUpper, 1_000)
        XCTAssertEqual(result.provenance, .appMeals)
        XCTAssertEqual(result.goal, 2_250)
    }
}
```

Add this test-only constructor once in `NutritionTests.swift`; every later `Meal.fixture` call uses it:

```swift
private extension Meal {
    static func fixture(
        id: UUID = UUID(uuidString: "00000000-0000-4000-8000-000000000001")!,
        status: MealStatus = .confirmed,
        revision: Int = 1,
        best: Int = 600,
        lower: Int = 500,
        upper: Int = 750
    ) -> Meal {
        let values = NutritionValues(
            caloriesBest: best, caloriesLower: lower, caloriesUpper: upper,
            proteinGrams: 30, carbohydrateGrams: 70, fatGrams: 20, fibreGrams: 8
        )
        return Meal(
            id: id, capturedAt: Date(timeIntervalSince1970: 100), mealDate: "2026-07-10",
            name: "Fixture meal", note: nil, source: .manual, status: status,
            nutrition: values, confidence: nil, assumptions: [], clarificationAnswer: nil,
            items: [MealItem(id: UUID(uuidString: "00000000-0000-4000-8000-000000000002")!, name: "Fixture item", amount: 1, unit: "serving", nutrition: values, uncertaintyNote: nil)],
            revision: revision, lastReconciledRevision: nil,
            healthKitSampleIDs: [], lastHealthKitError: nil,
            updatedAt: Date(timeIntervalSince1970: 100), deletedAt: nil
        )
    }
}
```

- [ ] **Step 2: Run and verify failure**

```bash
xcodebuild test -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro' -only-testing:HabitHealthSyncTests/NutritionTests
```

Expected: FAIL because the nutrition domain does not exist.

- [ ] **Step 3: Implement exact value and status types**

```swift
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
```

- [ ] **Step 4: Implement validation and aggregation**

Require nonempty names, `1...10_000` best calories for confirmed meals, `lower <= best <= upper`, finite macros from `0...1_000`, revisions starting at 1, and item count `1...30`. Manual entry can use one item named after the meal. `DailyNutrition` is the exact value/provenance/optional-goal structure shown in the stable interfaces section.

`NutritionAggregator` sums only `.confirmed` and `.healthKitFailed` meals. It rounds gram totals to one decimal only for presentation, not storage.

- [ ] **Step 5: Run focused tests and build**

Expected: nutrition tests PASS and unsigned app build succeeds.

- [ ] **Step 6: Commit**

```bash
git add ios-health-sync/NutritionDomain.swift ios-health-sync/DashboardDomain.swift ios-health-sync/HabitHealthSyncTests/NutritionTests.swift ios-health-sync/HabitHealthSync.xcodeproj/project.pbxproj
git commit -m "feat: add local nutrition domain"
```

---

### Task 2: Persist Meals with SwiftData Schema V2

**Files:**
- Create: `ios-health-sync/MealPersistence.swift`
- Modify: `ios-health-sync/AppPersistence.swift`
- Modify: `ios-health-sync/HabitHealthSyncTests/NutritionTests.swift`
- Modify: `ios-health-sync/HabitHealthSync.xcodeproj/project.pbxproj`

**Interfaces:**
- Produces: `MealStoring` and `SwiftDataMealStore`.
- Consumes: Plan 1's persistent schema and nutrition domain types.

- [ ] **Step 1: Write failing migration and CRUD tests**

```swift
@MainActor
func testMealEditIncrementsRevisionAndDeletionKeepsTombstone() throws {
    let store = try SwiftDataMealStore.inMemory()
    var meal = Meal.fixture(status: .confirmed, best: 600, lower: 500, upper: 750)
    try store.save(meal)
    meal.name = "Edited lunch"
    meal.revision = 2
    try store.save(meal)
    XCTAssertEqual(try store.meal(id: meal.id)?.revision, 2)
    try store.markDeleted(id: meal.id, at: Date(timeIntervalSince1970: 100))
    XCTAssertEqual(try store.meal(id: meal.id)?.status, .deleted)
    XCTAssertEqual(try store.meal(id: meal.id)?.deletedAt, Date(timeIntervalSince1970: 100))
}
```

- [ ] **Step 2: Run and verify failure**

Expected: FAIL because no meal store exists.

- [ ] **Step 3: Add versioned SwiftData schema**

Keep Plan 1 profile/habit/entry classes in `AppSchemaV1`. Define `AppSchemaV2` with those models plus `StoredMeal` and `StoredMealItem`; use a lightweight migration stage from V1 to V2.

```swift
enum AppMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [AppSchemaV1.self, AppSchemaV2.self] }
    static var stages: [MigrationStage] { [.lightweight(fromVersion: AppSchemaV1.self, toVersion: AppSchemaV2.self)] }
}
```

Store arrays such as assumptions and sample UUID strings as transformable Codable values. Persist `lastReconciledRevision` as an optional integer. Use a cascade relationship from stored meal to stored items and a unique meal UUID string.

- [ ] **Step 4: Implement `SwiftDataMealStore`**

Fetch by stable UUID, sort daily meals by `capturedAt`, update existing records in place, and preserve tombstones. `pendingHealthKitMeals` returns `.confirmed`, `.healthKitFailed`, and `.deleted` records only when `lastReconciledRevision != revision`. Editing or deleting increments `revision`; successful write/delete reconciliation sets `lastReconciledRevision = revision`.

In `NutritionTests.swift`, define `SwiftDataMealStore.inMemory(seed:)` as a test helper that creates `ModelConfiguration(isStoredInMemoryOnly: true)`, constructs the V2 container, saves each seed through the public store, and returns that store. Calls with no argument use `seed: []`.

- [ ] **Step 5: Run migration, CRUD, and relaunch tests**

Create an in-memory V1 store with profile/habits, migrate to V2, and assert those records survive with zero meals. Persist a temporary on-disk V2 container, reopen it, and verify meal items and sample IDs survive.

Expected: all tests PASS.

- [ ] **Step 6: Commit**

```bash
git add ios-health-sync/MealPersistence.swift ios-health-sync/AppPersistence.swift ios-health-sync/HabitHealthSyncTests/NutritionTests.swift ios-health-sync/HabitHealthSync.xcodeproj/project.pbxproj
git commit -m "feat: persist meals with SwiftData"
```

---

### Task 3: Add Dietary HealthKit Authorization and Read Snapshots

**Files:**
- Create: `ios-health-sync/NutritionHealthKit.swift`
- Modify: `ios-health-sync/HealthKitClient.swift`
- Modify: `ios-health-sync/Info.plist`
- Modify: `ios-health-sync/HabitHealthSyncTests/NutritionTests.swift`
- Modify: `ios-health-sync/HabitHealthSync.xcodeproj/project.pbxproj`

**Interfaces:**
- Produces: `NutritionHealthProviding`, `DietaryHealthSnapshot`, `DietarySampleReference`, and metadata constants.
- Consumes: `Meal`, `NutritionValues`, and HealthKit.

- [ ] **Step 1: Write failing dietary snapshot tests against a fake**

Use these exact transport-independent types:

```swift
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
```

```swift
func testHealthSnapshotTracksOwnedMealRevisions() async throws {
    let mealID = UUID(uuidString: "00000000-0000-4000-8000-000000000010")!
    let provider = FakeNutritionHealthProvider(samples: [
        .fixture(type: .energy, value: 500, mealID: mealID, revision: 2),
        .fixture(type: .protein, value: 35, mealID: mealID, revision: 2)
    ])
    let snapshot = try await provider.dietarySnapshot(for: Date(timeIntervalSince1970: 0))
    XCTAssertTrue(snapshot.hasAnySamples)
    XCTAssertEqual(snapshot.currentOwnedRevisions[mealID], 2)
    XCTAssertEqual(snapshot.totals.caloriesBest, 500)
}
```

Add one test-only `DietarySampleReference.fixture(type:value:mealID:revision:)` whose defaults are `.energy`, `500`, the caller's meal UUID, and revision `1`; generate a new sample UUID for each call. Also add `completeSet(for:revision:)`, returning energy plus every nonzero macro/fibre nutrient in the meal. The fake provider computes point totals with `lower == best == upper` and includes a meal in `currentOwnedRevisions` only when its energy sample has a valid integer revision.

- [ ] **Step 2: Run and verify failure**

Expected: FAIL because dietary protocols and values are absent.

- [ ] **Step 3: Add HealthKit types and usage copy**

Extend `readTypes` with `.dietaryEnergyConsumed`, `.dietaryProtein`, `.dietaryCarbohydrates`, `.dietaryFatTotal`, and `.dietaryFiber`. Add those same quantity types to `writeTypes` and request authorization with `toShare: writeTypes`.

Add:

```xml
<key>NSHealthUpdateUsageDescription</key>
<string>Good Day Guild writes only the meals you confirm as dietary energy and macronutrient samples so your nutrition totals are available in Apple Health.</string>
```

- [ ] **Step 4: Implement dietary reads**

Query the local calendar day with `HKSampleQuery`, total every readable sample by type, and inspect only app-owned metadata keys:

```swift
enum NutritionMetadata {
    static let mealID = "com.local.HabitHealthSync.mealID"
    static let revision = "com.local.HabitHealthSync.mealRevision"
    static let source = "com.local.HabitHealthSync.source"
}
```

Return `hasAnySamples = false` when no readable dietary samples are returned. Do not label that state as denied.

- [ ] **Step 5: Run tests and unsigned build**

Expected: fake tests PASS; project builds with HealthKit capability unchanged.

- [ ] **Step 6: Commit**

```bash
git add ios-health-sync/NutritionHealthKit.swift ios-health-sync/HealthKitClient.swift ios-health-sync/Info.plist ios-health-sync/HabitHealthSyncTests/NutritionTests.swift ios-health-sync/HabitHealthSync.xcodeproj/project.pbxproj
git commit -m "feat: read dietary data from HealthKit"
```

---

### Task 4: Implement Idempotent HealthKit Meal Reconciliation

**Files:**
- Modify: `ios-health-sync/NutritionHealthKit.swift`
- Modify: `ios-health-sync/HealthKitClient.swift`
- Modify: `ios-health-sync/MealPersistence.swift`
- Modify: `ios-health-sync/HabitHealthSyncTests/NutritionTests.swift`

**Interfaces:**
- Produces: `MealHealthKitReconciler.reconcile(meal:)` and `delete(meal:)`.
- Consumes: `NutritionHealthProviding` and `MealStoring`.

- [ ] **Step 1: Write failing exactly-once tests**

```swift
@MainActor
func testRetryDoesNotDuplicateCurrentRevision() async throws {
    let meal = Meal.fixture(status: .confirmed, revision: 3)
    let health = RecordingNutritionHealthProvider(existing: DietarySampleReference.completeSet(for: meal, revision: 3))
    let store = try SwiftDataMealStore.inMemory(seed: [meal])
    let reconciler = MealHealthKitReconciler(health: health, store: store)
    try await reconciler.reconcile(mealID: meal.id)
    XCTAssertEqual(health.saveCalls, 0)
    XCTAssertEqual(health.deleteCalls, 0)
    XCTAssertEqual(try store.meal(id: meal.id)?.status, .confirmed)
}

@MainActor
func testEditDeletesOnlyOlderAppOwnedRevisionThenWritesCurrent() async throws {
    let meal = Meal.fixture(status: .confirmed, revision: 2)
    let health = RecordingNutritionHealthProvider(existing: DietarySampleReference.completeSet(for: meal, revision: 1))
    let store = try SwiftDataMealStore.inMemory(seed: [meal])
    try await MealHealthKitReconciler(health: health, store: store).reconcile(mealID: meal.id)
    XCTAssertEqual(health.deletedRevisions, [1])
    XCTAssertEqual(health.savedRevisions, [2])
}
```

`RecordingNutritionHealthProvider` records unique deleted and saved revision numbers, so the assertions remain `[1]` and `[2]` even though each revision contains multiple nutrient samples.

- [ ] **Step 2: Run and verify failure**

Expected: FAIL because reconciliation is not implemented.

- [ ] **Step 3: Implement sample creation**

Create one `HKQuantitySample` per nonzero nutrition type at `capturedAt`. Use kcal for energy and grams for macros. Every sample includes meal UUID, integer revision, and source metadata. Return stable `DietarySampleReference` values after save.

- [ ] **Step 4: Implement reconciliation state machine**

```swift
if existing.contains(where: { $0.revision == meal.revision }) {
    let current = existing.filter { $0.revision == meal.revision }
    let expected = DietarySampleReference.expectedNutrients(for: meal)
    if Set(current.map(\.nutrient)) == expected {
        try store.markHealthKitSynced(mealID: meal.id, revision: meal.revision, references: current)
        return
    }
}
let obsolete = existing.filter { $0.revision <= meal.revision }
if !obsolete.isEmpty { try await health.deleteDietarySamples(obsolete) }
do {
    let saved = try await health.saveDietarySamples(for: meal)
    try store.markHealthKitSynced(mealID: meal.id, revision: meal.revision, references: saved)
} catch {
    try store.markHealthKitFailed(mealID: meal.id, message: error.localizedDescription)
    throw error
}
```

`expectedNutrients(for:)` includes energy and each nonzero macro/fibre type, so a partial current revision is deleted and rewritten as one complete set. Deletion queries only app-owned samples with the exact meal UUID, removes them, sets the tombstone's `lastReconciledRevision` to its deletion revision, and retains the local tombstone. Never build a broad date-only deletion predicate.

- [ ] **Step 5: Test current, old, partial, failed, retry, edit, and delete cases**

Expected: all reconciliation tests PASS and no case records two saves for one current revision.

- [ ] **Step 6: Commit**

```bash
git add ios-health-sync/NutritionHealthKit.swift ios-health-sync/HealthKitClient.swift ios-health-sync/MealPersistence.swift ios-health-sync/HabitHealthSyncTests/NutritionTests.swift
git commit -m "feat: reconcile meals with HealthKit"
```

---

### Task 5: Build Manual Meal Entry, Fuel, and Meal History

**Files:**
- Create: `ios-health-sync/FuelView.swift`
- Create: `ios-health-sync/MealEntryView.swift`
- Create: `ios-health-sync/MealHistoryView.swift`
- Modify: `ios-health-sync/TodayView.swift`
- Modify: `ios-health-sync/RootTabView.swift`
- Modify: `ios-health-sync/MoreView.swift`
- Modify: `ios-health-sync/AppCoordinator.swift`
- Create: `ios-health-sync/HabitHealthSyncUITests/NutritionSmokeTests.swift`
- Modify: `ios-health-sync/HabitHealthSync.xcodeproj/project.pbxproj`

**Interfaces:**
- Produces: offline manual add/edit/delete/retry UI and real Fuel section.
- Consumes: meal store, reconciler, and daily aggregator.

- [ ] **Step 1: Write failing manual-entry UI test**

```swift
func testManualMealUpdatesFuelWithoutNetwork() {
    let app = XCUIApplication()
    app.launchArguments = ["-FixtureDashboard", "-ResetFixtureStore", "-DisableNetwork"]
    app.launch()
    app.buttons["Log meal"].tap()
    app.buttons["Manual Entry"].tap()
    app.textFields["Meal name"].tap()
    app.textFields["Meal name"].typeText("Lunch")
    app.textFields["Best calories"].typeText("650")
    app.textFields["Lower calories"].typeText("550")
    app.textFields["Upper calories"].typeText("780")
    app.buttons["Confirm meal"].tap()
    XCTAssertTrue(app.staticTexts["650 kcal"].waitForExistence(timeout: 2))
    XCTAssertTrue(app.staticTexts["550-780 estimated range"].exists)
}
```

- [ ] **Step 2: Run and verify failure**

Expected: FAIL because the Meal action is still unavailable.

- [ ] **Step 3: Build `MealEntryView`**

Use numeric keyboards for best/lower/upper calories and macro grams; default lower and upper to best until edited. Validate inline, disable confirmation while invalid, assign a stable UUID, set source `.manual`, revision 1, and save locally before starting HealthKit reconciliation.

- [ ] **Step 4: Build Fuel and history views**

Fuel shows best total, combined range, optional goal, and macro progress with a provenance label. Meal history groups by local day and offers edit, retry HealthKit, and delete. Long names wrap; numeric totals remain stable-width.

When HealthKit has readable samples, use its total and add only local current revisions absent from `currentOwnedRevisions`. Otherwise use local confirmed meals and label the section `App meals`.

- [ ] **Step 5: Run UI tests in offline and HealthKit-failure fixtures**

Expected: manual entry updates immediately; failed HealthKit state remains visible; retry does not duplicate; delete removes the meal from Fuel totals.

- [ ] **Step 6: Commit**

```bash
git add ios-health-sync/FuelView.swift ios-health-sync/MealEntryView.swift ios-health-sync/MealHistoryView.swift ios-health-sync/TodayView.swift ios-health-sync/RootTabView.swift ios-health-sync/MoreView.swift ios-health-sync/AppCoordinator.swift ios-health-sync/HabitHealthSyncUITests/NutritionSmokeTests.swift ios-health-sync/HabitHealthSync.xcodeproj/project.pbxproj
git commit -m "feat: add offline meal tracking"
```

---

### Task 6: Add Optional Calorie Goal and Nutrition Settings

**Files:**
- Modify: `ios-health-sync/MoreView.swift`
- Modify: `ios-health-sync/AppPersistence.swift`
- Modify: `ios-health-sync/DashboardComposer.swift`
- Modify: `ios-health-sync/HabitHealthSyncTests/NutritionTests.swift`
- Modify: `ios-health-sync/HabitHealthSyncUITests/NutritionSmokeTests.swift`

**Interfaces:**
- Produces: user-entered optional `dailyCalorieGoal` stored in profile.
- Consumes: Plan 1 `AppProfile` and Fuel presentation.

- [ ] **Step 1: Write failing goal tests**

```swift
@MainActor
func testCalorieGoalIsOptionalAndUserControlled() throws {
    let store = try SwiftDataAppStore.inMemory()
    var profile = try store.loadProfile()
    XCTAssertNil(profile.dailyCalorieGoal)
    profile.dailyCalorieGoal = 2_250
    try store.saveProfile(profile)
    XCTAssertEqual(try store.loadProfile().dailyCalorieGoal, 2_250)
}
```

- [ ] **Step 2: Run and verify failure**

Expected: FAIL until profile persistence saves the optional goal.

- [ ] **Step 3: Implement setting and bounds**

Accept blank as `nil` and integer goals from 500 through 10,000 kcal. Copy states that this is a display target set by the user, not a recommendation. No profile field or Health data automatically changes it.

- [ ] **Step 4: Run tests and inspect Dynamic Type**

Expected: goal saves, clears, and relaunches; Fuel omits goal progress when nil; accessibility text does not clip.

- [ ] **Step 5: Commit**

```bash
git add ios-health-sync/MoreView.swift ios-health-sync/AppPersistence.swift ios-health-sync/DashboardComposer.swift ios-health-sync/HabitHealthSyncTests/NutritionTests.swift ios-health-sync/HabitHealthSyncUITests/NutritionSmokeTests.swift
git commit -m "feat: add optional calorie goal"
```

---

### Task 7: Verify Real-Device Nutrition and Finish Documentation

**Files:**
- Modify: `ios-health-sync/README.md`
- Modify: `README.md`
- Modify: `ios-health-sync/HabitHealthSyncTests/NutritionTests.swift`

**Interfaces:**
- Produces: completed, documented local nutrition foundation.
- Consumes: every Plan 2 component.

- [ ] **Step 1: Run the complete automated matrix**

```bash
npm test
xcodebuild test -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro'
xcodebuild -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath /private/tmp/HabitHealthSyncBuild build CODE_SIGNING_ALLOWED=NO SWIFT_STRICT_CONCURRENCY=complete
```

Expected: every command PASS.

- [ ] **Step 2: Run signed-device HealthKit acceptance**

Create a clearly named test meal with known values. Confirm it, inspect Apple Health for exactly one current energy/protein/carbohydrate/fat/fibre sample set, relaunch, retry, edit, and delete. Verify each operation leaves at most one current revision and never touches another app's samples.

- [ ] **Step 3: Verify denied and partial permission states**

Disable dietary write permission and confirm local logging still works with `Not written to HealthKit`. Re-enable permission and retry. Remove dietary read permission and confirm the app says `App meals`, not `permission denied` or `zero total`.

- [ ] **Step 4: Update documentation**

Document every dietary type, exact metadata ownership rule, manual-entry bounds, range aggregation, optional goal, permission recovery, edit/delete semantics, and the fact that HealthKit data from other apps may be unavailable.

- [ ] **Step 5: Commit**

```bash
git add ios-health-sync/README.md README.md ios-health-sync/HabitHealthSyncTests/NutritionTests.swift
git commit -m "docs: finish HealthKit nutrition tracking"
```

## Plan 2 Completion Gate

Do not begin Plan 3 until:

- manual meal capture works with Wi-Fi, cellular, Mac, and proxy all unavailable;
- daily best/range/macros and optional goal survive relaunch;
- HealthKit reconciliation tests prove no duplicate current revision;
- signed-device confirm, retry, edit, and delete checks pass;
- denied dietary write access leaves a usable local meal record;
- the UI never claims full HealthKit coverage when dietary reads are unavailable; and
- all Plan 1 tests remain green.
