# Native iOS Plan 2 Task 5 Report

## Scope And Takeovers

Task 5 originally started from `2b95df6e0bd2070b7cf14e88e8469447e5d89a2` and shipped as:

- `f2ec162e1e1bb03b1a3ab99c278e30776aadb62d feat: add offline meal tracking`
- `ad552e5 docs: report native iOS plan 2 task 5`

The first implementation was itself a takeover after a simulator run stalled. The independent-review fix was then taken over from clean `ad552e5`, preserving the existing implementation and all unrelated signing, xcuserdata, server/data, and prior-commit state.

Independent-review production and test fixes:

- `d7c8573 fix: address offline meal review findings`
- `fb37fdfd8ba3834be8f7026e6aab35ad2ecceb37 fix: mark incomplete Health nutrition pending`

The independent re-review was taken over from clean `0890d44`, again preserving prior work and unrelated files. Its production/test fix is:

- `a2bb04b880f64188d4c3dcfee11346594a641eaa fix: harden Task 5 meal reconciliation`

## Original Task 5 RED Evidence

The original Step 2 result bundle is not recoverable. Base `2b95df6` is recoverable and has the expected pre-Task 5 state: `RootTabView` intercepted Meal with `Meal entry unavailable`, while the Meal tab itself rendered `Color.clear`. The planned manual-entry flow therefore could not reach `Manual Entry` or update Fuel.

Later exported failures remain at `/private/tmp/task5-ui-failures-2`:

- `B7BC2C9B-68C9-4A7F-8097-4FAEB5B06A88.txt` could not find `Edit Lunch` while the hierarchy still showed the Manual Entry editor.
- `D3D2BE22-EA95-4067-B7A8-EE2B4474718F.txt` could not find `Retry Health sync Retry lunch` while the hierarchy still showed the Manual Entry editor.

Those files predate later Task 5 edits and are retained as historical RED evidence, not as failures of `ad552e5` or the review fix.

## Independent Review RED

The independent reviewer returned `CHANGES REQUIRED` for stale owned revisions, tombstone retry/relaunch, read ordering, partial nutrients, refresh coupling, best-first entry, range bounds, and More without a dashboard snapshot.

Tests were added or strengthened before each production layer:

- Snapshot/aggregation compile RED: focused `NutritionTests` exited 65 because `DietaryHealthSnapshot.ownedContributions` and `NutritionAggregator.daily(...pendingTombstoneIDs:)` did not exist.
- Coordinator compile RED: focused coordinator selectors exited 65 because `refreshNutrition()` and `pendingMealDeletions` did not exist.
- Deterministic tests suspend dietary reads while ignoring cancellation, resume reads out of order, suspend reconciliation queries, inject query/delete failures, and verify dashboard completion independently.
- Editor and deletion UI expectations were changed before presentation/fixture production changes: exact best-lower-upper order, a 12,000 upper bound, UUID/revision preservation, explicit failed-deletion Retry, and local Meal sync without a dashboard snapshot.
- Final fixture self-review found that a generic first-delete failure could be consumed by edit cleanup. `testFixtureNutritionProviderFailsOnlyTheConfiguredDeleteCall` first exited 65 on the missing `.failDeleteCall(2)` mode, then passed after the fixture was made call-selective.
- Final provenance audit changed the macro-only matching test to require Health plus pending and added an energy-anchored contribution missing expected nutrients. The two-selector RED run exited 65 with both tests failing only on provenance before the stricter coverage gate was implemented.

No existing test was weakened.

## Independent Re-Review RED

The re-review identified five remaining defects. Each root behavior received a focused RED before its production change:

- Durable deletion authority: `testReconciledTombstoneSuppressesNewerOwnedHealthRevisionAndKeepsForeignValues` exited 65 in `/private/tmp/HabitHealthSyncPlan2Task5Debug/Logs/Test/Test-HabitHealthSync-2026.07.13_23-23-11-+0800.xcresult`; Fuel returned 725 kcal instead of the foreign-only 125 kcal because reconciled tombstone suppression had been cleared.
- Duplicate current samples: `testDailyAggregateUsesLocalValueForDuplicateCurrentOwnedEnergy` exited 65 in `Test-HabitHealthSync-2026.07.13_23-25-43-+0800.xcresult`; Fuel returned the raw 1,325 kcal instead of 725 kcal. The follow-up count assertion also produced the expected compile RED because `DietaryOwnedContribution.sampleCounts` did not exist.
- Historical failed deletion retry: `testHistoricalFailedTombstoneIsVisibleAndRetryableWhileTodayIsSelected` exited 65 in `Test-HabitHealthSync-2026.07.13_23-30-52-+0800.xcresult`; `pendingMealDeletions` was empty instead of containing the prior-day tombstone, date, and persisted error.
- Nontrapping extremes: `testDailyAggregateClampsExtremeUpperRangeWithForeignHealth` exited 65 with an arithmetic crash in `Test-HabitHealthSync-2026.07.13_23-33-49-+0800.xcresult` for `Int.max` upper plus foreign calories.
- Best-first replacement: the focused unit first failed to compile because `CalorieRangeInput` was absent. The exact runtime selector then exited 65 in `Test-HabitHealthSync-2026.07.13_23-35-38-+0800.xcresult`, reporting `550650`/`780650` instead of `550`/`780`. A second runtime RED showed that the UI test's old cursor-dependent replacement helper left Best as `700650`; that helper was made deterministic without reducing any behavioral assertion.

Two stale UI assertions exposed by the stronger behavior were narrowed, not weakened: deletion now checks that the active meal row UUID disappears while the intentionally visible cleanup row remains, and the More identifier query is independent of SwiftUI's runtime accessibility element type. Boundary labels assert the localized `10,000`/`12,000` values rendered by SwiftUI.

## Review Resolution

### Structured Health Snapshot

`DietaryHealthSnapshot` still exposes raw totals over every readable dietary sample and keeps `currentOwnedRevisions` energy-anchored, preserving the Task 3 contract. It now also carries one structured `DietaryOwnedContribution` per app meal/revision, including values, the exact observed nutrient set, and per-nutrient readable sample counts.

`DietarySnapshotAggregator` groups valid app metadata without excluding samples from raw totals. Macro-only owned samples are represented even when energy is unreadable; they do not become energy anchors.

### Presentation Aggregation

`NutritionAggregator.daily` starts from raw Health totals and identifies contributions belonging to relevant active local meals or any retained tombstone. It subtracts all readable contributions for those IDs before adding presentation values:

- A matching local revision uses a Health nutrient only when it is expected and has exactly one readable sample.
- Unreadable nutrients are filled from the local revision.
- Observed energy keeps the local lower/upper uncertainty offsets.
- Duplicate or unexpected owned nutrients are removed from raw presentation totals, replaced by the local value, and marked Health plus pending.
- A matching revision reports full Health provenance only when `currentOwnedRevisions` energy-anchors that revision, the observed set exactly equals the expected set, and every expected nutrient count is one. Macro-only or otherwise incomplete matches report Health plus pending.
- Stale, mismatched, or absent owned revisions are replaced immediately with the complete latest local revision and marked Health plus pending.
- Every stale and current contribution for the same meal is removed, so revision 1 plus revision 2 cannot double-count.
- Unrelated and foreign readable Health samples remain in Fuel.
- Every retained tombstone UUID removes only its app-owned contributions indefinitely, even after reconciliation; the rest of the Health snapshot remains visible.
- Historical tombstones without an owned contribution in the selected snapshot do not make unrelated future-day Health data pending.
- All calorie accumulation, owned subtraction/re-addition, and uncertainty offset arithmetic uses deterministic saturating integer operations.

### Coordinator Ordering And Retry

The app launch dependencies still construct and retain one shared `MealHealthKitReconciler`. `AppCoordinator` adds only lifecycle ownership around that reconciler:

- Local save/edit/delete commits and reloads synchronously before reconciliation.
- Dietary reads use a monotonically increasing generation. A read invalidated by create/edit/delete, cancellation, or a newer read cannot commit later.
- `MealStoring.tombstones()` reloads every retained deletion authority. Reconciled tombstones remain suppressed indefinitely, so a newer Health revision cannot resurrect a deleted local meal.
- Persisted reconciliation success or failure reloads before a new dietary read begins, so failed rows and Retry are immediate even when that read suspends.
- Dashboard refresh completion no longer awaits the dietary read.
- Refresh, foreground, and relaunch enqueue all `pendingHealthKitMeals`, including active revisions and tombstones.
- The coordinator keeps at most one reconciliation task per meal ID; repeated refreshes do not create duplicate queues.
- Pending tombstones from every date are visible in Meal history with meal identity, date, persisted error, and `Retry deletion`; More counts all of them. Active confirmed-but-pending and failed revisions both expose Retry.

### Editor And More

- Untouched lower/upper fields still display Best virtually.
- A small range-field state arms the virtual Best value on first focus. Its binding setter synchronously removes that virtual text from the first keyboard update whether iOS inserts before, after, or through the displayed value.
- Explicit lower/upper values survive later Best edits.
- Best remains `1...10,000`; manual lower/upper values accept domain-valid nonnegative integers beyond 10,000. Unparsable and negative values show `Lower and upper calories must be whole numbers of 0 or more`.
- The boundary flow verifies Best 10,000 and Upper 12,000.
- Edit coverage verifies stable meal/item UUIDs, explicit range preservation, and exactly one revision increment.
- More renders local Meal sync independently of `DashboardSnapshot`, and includes pending deletion failures/pending cleanup in its summary.
- All five tabs remain concrete and stable: Today, Quests, Meal, Sleep, and More.

## Re-Review GREEN Evidence

All commands reused `/private/tmp/HabitHealthSyncPlan2Task5Debug`.

Focused Nutrition tests:

```sh
xcodebuild test -quiet -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -destination 'platform=iOS Simulator,id=E7692C45-0DD5-4FDA-BCF3-8B3DC29199A1' -derivedDataPath /private/tmp/HabitHealthSyncPlan2Task5Debug -only-testing:HabitHealthSyncTests/NutritionTests
```

Result bundle: `/private/tmp/HabitHealthSyncPlan2Task5Debug/Logs/Test/Test-HabitHealthSync-2026.07.13_23-52-47-+0800.xcresult`

Result: 61 passed, 0 failed, 0 skipped.

Affected Dashboard domain/coordinator tests:

```sh
xcodebuild test -quiet -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -destination 'platform=iOS Simulator,id=E7692C45-0DD5-4FDA-BCF3-8B3DC29199A1' -derivedDataPath /private/tmp/HabitHealthSyncPlan2Task5Debug -only-testing:HabitHealthSyncTests/DashboardDomainTests
```

Result bundle: `/private/tmp/HabitHealthSyncPlan2Task5Debug/Logs/Test/Test-HabitHealthSync-2026.07.13_23-53-17-+0800.xcresult`

Result: 77 passed, 0 failed, 0 skipped.

Full unit target after all re-review fixes:

```sh
xcodebuild test -quiet -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -destination 'platform=iOS Simulator,id=E7692C45-0DD5-4FDA-BCF3-8B3DC29199A1' -derivedDataPath /private/tmp/HabitHealthSyncPlan2Task5Debug -only-testing:HabitHealthSyncTests
```

Result bundle: `/private/tmp/HabitHealthSyncPlan2Task5Debug/Logs/Test/Test-HabitHealthSync-2026.07.13_23-53-50-+0800.xcresult`

Result: 138 passed, 0 failed, 0 skipped.

All unit and UI test bundles compiled:

```sh
xcodebuild -quiet -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -destination 'platform=iOS Simulator,id=E7692C45-0DD5-4FDA-BCF3-8B3DC29199A1' -derivedDataPath /private/tmp/HabitHealthSyncPlan2Task5Debug build-for-testing
```

Result: exit code 0.

Strict unsigned iPhone build:

```sh
xcodebuild -quiet -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath /private/tmp/HabitHealthSyncPlan2Task5Debug build CODE_SIGNING_ALLOWED=NO SWIFT_STRICT_CONCURRENCY=complete
```

Result: exit code 0 with no diagnostics.

Working and staged `git diff --check` both passed.

## UI Runner Evidence

All seven `NutritionSmokeTests` ran to actual GREEN results in bounded calls. The recurring `DebuggerVersionStore` / `no debugger version` lines were warnings only; every command was polled through its final exit code.

Exact best-first selector required by the re-review:

```sh
xcodebuild test -quiet -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -destination 'platform=iOS Simulator,id=E7692C45-0DD5-4FDA-BCF3-8B3DC29199A1' -derivedDataPath /private/tmp/HabitHealthSyncPlan2Task5Debug -only-testing:HabitHealthSyncUITests/NutritionSmokeTests/testManualMealUpdatesFuelWithoutNetwork
```

Result: 1 passed, exit code 0. This proves Best was entered first, Lower/Upper synchronously replaced their virtual values, and explicit 550/780 overrides survived the later Best change to 700.

Boundary selector:

```sh
xcodebuild test -quiet -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -destination 'platform=iOS Simulator,id=E7692C45-0DD5-4FDA-BCF3-8B3DC29199A1' -derivedDataPath /private/tmp/HabitHealthSyncPlan2Task5Debug -only-testing:HabitHealthSyncUITests/NutritionSmokeTests/testBestCaloriesPopulateUntouchedRangeDefaultsAndValidationIsInline
```

Result: 1 passed, exit code 0, including Best 10,000 and Upper 12,000. Later reuse of the derived-data path rotated these first two result bundles after their results were recorded.

Remaining bounded GREEN bundles:

- `testHealthKitFailureRemainsVisibleAndRetryDoesNotDuplicateMeal` plus `testLargestDynamicTypeFuelAndMealActionsDoNotOverlap`: 2 passed in `/private/tmp/HabitHealthSyncPlan2Task5Debug/Logs/Test/Test-HabitHealthSync-2026.07.14_00-03-14-+0800.xcresult`.
- `testEditCreatesNewRevisionAndDeleteRemovesFuelImmediately`: 1 passed in `Test-HabitHealthSync-2026.07.13_23-57-06-+0800.xcresult`.
- `testMealSurfacePreservesFiveStableTabs`: 1 passed in `Test-HabitHealthSync-2026.07.14_00-00-03-+0800.xcresult`.
- `testCaptureTask5VisualQA`: 1 passed in `Test-HabitHealthSync-2026.07.14_00-00-39-+0800.xcresult`.

Runtime total: 7 passed, 0 failed, 0 skipped across the final bounded invocations.

## Visual Review

Inspected at original resolution:

- `/private/tmp/task5-fuel-standard.png`
- `/private/tmp/task5-meals-standard.png`
- `/private/tmp/task5-fuel-ax3.png`
- `/private/tmp/task5-meals-ax3.png`

The standard and Accessibility XXXL captures have no internal control or text collisions. AX content is intentionally very large and scrolls beneath translucent navigation and tab bars. `testLargestDynamicTypeFuelAndMealActionsDoNotOverlap` deterministically calls `scrollToVisible`, requires the long meal's delete action to be hittable, and verifies `delete.frame.maxY <= tabBar.frame.minY`; this is standard translucent scroll behavior, so no safe-area workaround was added.

## Review Fix Files

- `ios-health-sync/AppCoordinator.swift`
- `ios-health-sync/FixtureHealthRepository.swift`
- `ios-health-sync/FixtureNutritionHealthProvider.swift`
- `ios-health-sync/HabitHealthSyncApp.swift`
- `ios-health-sync/HabitHealthSyncTests/NutritionTests.swift`
- `ios-health-sync/HabitHealthSyncUITests/NutritionSmokeTests.swift`
- `ios-health-sync/MealEntryView.swift`
- `ios-health-sync/MealHistoryView.swift`
- `ios-health-sync/MealPersistence.swift`
- `ios-health-sync/MoreView.swift`
- `ios-health-sync/NutritionDomain.swift`
- `ios-health-sync/NutritionHealthKit.swift`
- `.superpowers/sdd/native-ios-plan2-task-5-report.md`

## Self-Review

- Raw snapshot totals and energy-anchored ownership remain unchanged while structured contributions add observed nutrients and per-nutrient counts for presentation.
- Full Health provenance requires the current energy anchor, an exact expected nutrient set, and one readable sample per expected nutrient; partial, duplicate, and unexpected owned data remains visibly pending while local values fill the gaps.
- Foreign Health values survive stale revision replacement, partial readability, and failed tombstone cleanup.
- Local revision 2 is visible immediately over stale Health revision 1, including during suspended reads and after reconciliation failure.
- Generation checks cover older reads, explicit reload, mutation, and cancellation; dashboard completion is independent.
- Every retained tombstone remains the durable deletion authority after successful reconciliation; a surviving or newer owned Health revision cannot resurrect it.
- Historical tombstones without selected-day owned contributions do not incorrectly mark foreign Health totals pending.
- Refresh/relaunch retry and explicit UI Retry cover active and deleted pending meals without duplicate coordinator tasks.
- Pending deletion cleanup spans all dates and exposes meal identity, date, error, and Retry while More counts the same durable queue.
- The shared Task 4 reconciler remains the only reconciler and still owns per-meal serialization.
- Best-first replacement is synchronous under the concrete iOS insertion behavior; high manual bounds, UUID stability, one-step revision advance, More without dashboard data, and five tabs are directly covered.
- Saturating integer arithmetic covers local totals, foreign totals, owned subtraction/re-addition, and uncertainty offsets without trapping.
- Fixture launches remain in-memory and do not call live HealthKit.
- No signing, entitlements, xcuserdata, server code, live Health data, repository data, or unrelated files changed.

## Concerns

- No Task 5 review concern remains open. The simulator emitted a debugger-version warning during UI launches, but all seven bounded selectors reached actual passing results.
- Signed real-device HealthKit authorization and sample acceptance remain the planned Task 7 gate; simulator fixtures cannot prove device authorization behavior.
