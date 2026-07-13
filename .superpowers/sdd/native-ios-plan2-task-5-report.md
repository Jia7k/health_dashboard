# Native iOS Plan 2 Task 5 Report

## Scope And Takeovers

Task 5 originally started from `2b95df6e0bd2070b7cf14e88e8469447e5d89a2` and shipped as:

- `f2ec162e1e1bb03b1a3ab99c278e30776aadb62d feat: add offline meal tracking`
- `ad552e5 docs: report native iOS plan 2 task 5`

The first implementation was itself a takeover after a simulator run stalled. The independent-review fix was then taken over from clean `ad552e5`, preserving the existing implementation and all unrelated signing, xcuserdata, server/data, and prior-commit state.

Independent-review production and test fixes:

- `d7c8573 fix: address offline meal review findings`
- `fb37fdfd8ba3834be8f7026e6aab35ad2ecceb37 fix: mark incomplete Health nutrition pending`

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

## Review Resolution

### Structured Health Snapshot

`DietaryHealthSnapshot` still exposes raw totals over every readable dietary sample and keeps `currentOwnedRevisions` energy-anchored, preserving the Task 3 contract. It now also carries one structured `DietaryOwnedContribution` per app meal/revision, including values and the exact observed nutrient set.

`DietarySnapshotAggregator` groups valid app metadata without excluding samples from raw totals. Macro-only owned samples are represented even when energy is unreadable; they do not become energy anchors.

### Presentation Aggregation

`NutritionAggregator.daily` starts from raw Health totals and identifies contributions belonging to relevant active local meals or pending tombstones. It subtracts all readable contributions for those IDs before adding presentation values:

- A matching local revision uses Health values only for observed nutrients.
- Unreadable nutrients are filled from the local revision.
- Observed energy keeps the local lower/upper uncertainty offsets.
- A matching revision reports full Health provenance only when `currentOwnedRevisions` energy-anchors that revision and its observed nutrients include every nutrient expected for the local meal. Macro-only or otherwise incomplete matches report Health plus pending.
- Stale, mismatched, or absent owned revisions are replaced immediately with the complete latest local revision and marked Health plus pending.
- Every stale and current contribution for the same meal is removed, so revision 1 plus revision 2 cannot double-count.
- Unrelated and foreign readable Health samples remain in Fuel.
- Pending tombstone IDs remove only their app-owned contributions; the rest of the Health snapshot remains visible.

### Coordinator Ordering And Retry

The app launch dependencies still construct and retain one shared `MealHealthKitReconciler`. `AppCoordinator` adds only lifecycle ownership around that reconciler:

- Local save/edit/delete commits and reloads synchronously before reconciliation.
- Dietary reads use a monotonically increasing generation. A read invalidated by create/edit/delete, cancellation, or a newer read cannot commit later.
- A successful tombstone remains locally suppressed until the generation-current post-delete read commits.
- Persisted reconciliation success or failure reloads before a new dietary read begins, so failed rows and Retry are immediate even when that read suspends.
- Dashboard refresh completion no longer awaits the dietary read.
- Refresh, foreground, and relaunch enqueue all `pendingHealthKitMeals`, including active revisions and tombstones.
- The coordinator keeps at most one reconciliation task per meal ID; repeated refreshes do not create duplicate queues.
- Failed tombstones are visible in Meal history with `Retry deletion`. Active confirmed-but-pending and failed revisions both expose Retry.

### Editor And More

- Untouched lower/upper fields still display Best virtually.
- On first focus of an untouched range field, the virtual value becomes empty so typing replaces instead of appending.
- Explicit lower/upper values survive later Best edits.
- Best remains `1...10,000`; manual lower/upper values accept domain-valid nonnegative integers beyond 10,000. Unparsable and negative values show `Lower and upper calories must be whole numbers of 0 or more`.
- The boundary flow verifies Best 10,000 and Upper 12,000.
- Edit coverage verifies stable meal/item UUIDs, explicit range preservation, and exactly one revision increment.
- More renders local Meal sync independently of `DashboardSnapshot`, and includes pending deletion failures/pending cleanup in its summary.
- All five tabs remain concrete and stable: Today, Quests, Meal, Sleep, and More.

## Review GREEN Evidence

All commands reused `/private/tmp/HabitHealthSyncPlan2Task5Debug`.

Focused Nutrition tests:

```sh
xcodebuild -quiet -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -destination 'platform=iOS Simulator,id=E7692C45-0DD5-4FDA-BCF3-8B3DC29199A1' -derivedDataPath /private/tmp/HabitHealthSyncPlan2Task5Debug test -only-testing:HabitHealthSyncTests/NutritionTests
```

Result bundle: `/private/tmp/HabitHealthSyncPlan2Task5Debug/Logs/Test/Test-HabitHealthSync-2026.07.13_22-51-49-+0800.xcresult`

Result: 55 passed, 0 failed, 0 skipped.

Affected Dashboard domain/coordinator tests:

```sh
xcodebuild -quiet -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -destination 'platform=iOS Simulator,id=E7692C45-0DD5-4FDA-BCF3-8B3DC29199A1' -derivedDataPath /private/tmp/HabitHealthSyncPlan2Task5Debug test -only-testing:HabitHealthSyncTests/DashboardDomainTests
```

Result bundle: `/private/tmp/HabitHealthSyncPlan2Task5Debug/Logs/Test/Test-HabitHealthSync-2026.07.13_22-52-27-+0800.xcresult`

Result: 77 passed, 0 failed, 0 skipped.

Full unit target after the final provenance audit:

```sh
xcodebuild -quiet -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -destination 'platform=iOS Simulator,id=E7692C45-0DD5-4FDA-BCF3-8B3DC29199A1' -derivedDataPath /private/tmp/HabitHealthSyncPlan2Task5Debug test -only-testing:HabitHealthSyncTests
```

Result bundle: `/private/tmp/HabitHealthSyncPlan2Task5Debug/Logs/Test/Test-HabitHealthSync-2026.07.13_22-53-15-+0800.xcresult`

Result: 132 passed, 0 failed, 0 skipped.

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

Before the independent review, all seven `NutritionSmokeTests` and four affected `DashboardSmokeTests` were GREEN in bounded calls at `ad552e5`. The parent also independently reran these three current-at-the-time flows with exit code 0:

- `testBestCaloriesPopulateUntouchedRangeDefaultsAndValidationIsInline`
- `testEditCreatesNewRevisionAndDeleteRemovesFuelImmediately`
- `testHealthKitFailureRemainsVisibleAndRetryDoesNotDuplicateMeal`

The review fix strengthens those UI tests, so fresh runtime execution was attempted. The first exact best-first selector stalled before any test assertion with:

```text
IDELaunchParametersSnapshot: DebuggerLLDB.DebuggerVersionStore.StoreError
IDELaunchParametersSnapshot: no debugger version
```

It was interrupted after no progress. The iPhone 17 Pro was shut down, booted, and retried with `test-without-building`; the same host error blocked worker materialization and the command was interrupted. A clean iPhone 17 Pro Max was then booted and produced the same host-side error. No further UI selectors were launched because the failure was independent of selector and simulator, and the request explicitly prohibited leaving opaque UI commands running.

Current review-fix UI runtime count is therefore not claimed as GREEN. `build-for-testing` proves all seven strengthened `NutritionSmokeTests` compile. Their selectors remain:

- `testManualMealUpdatesFuelWithoutNetwork`
- `testBestCaloriesPopulateUntouchedRangeDefaultsAndValidationIsInline`
- `testHealthKitFailureRemainsVisibleAndRetryDoesNotDuplicateMeal`
- `testEditCreatesNewRevisionAndDeleteRemovesFuelImmediately`
- `testMealSurfacePreservesFiveStableTabs`
- `testLargestDynamicTypeFuelAndMealActionsDoNotOverlap`
- `testCaptureTask5VisualQA`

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
- `ios-health-sync/MoreView.swift`
- `ios-health-sync/NutritionDomain.swift`
- `ios-health-sync/NutritionHealthKit.swift`
- `.superpowers/sdd/native-ios-plan2-task-5-report.md`

## Self-Review

- Raw snapshot totals and energy-anchored ownership remain unchanged while structured contributions add the information presentation needs.
- Full Health provenance requires both the current energy anchor and complete expected nutrient observation; partial matching contributions remain visibly pending while local values fill the gaps.
- Foreign Health values survive stale revision replacement, partial readability, and failed tombstone cleanup.
- Local revision 2 is visible immediately over stale Health revision 1, including during suspended reads and after reconciliation failure.
- Generation checks cover older reads, explicit reload, mutation, and cancellation; dashboard completion is independent.
- Tombstone suppression lasts through successful Health deletion until a current fresh read commits.
- Refresh/relaunch retry and explicit UI Retry cover active and deleted pending meals without duplicate coordinator tasks.
- The shared Task 4 reconciler remains the only reconciler and still owns per-meal serialization.
- Best-first replacement, high manual bounds, UUID stability, one-step revision advance, More without dashboard data, and five tabs are directly covered.
- Fixture launches remain in-memory and do not call live HealthKit.
- No signing, entitlements, xcuserdata, server code, live Health data, repository data, or unrelated files changed.

## Concerns

- The current strengthened UI assertions could not execute because Xcode's host `DebuggerVersionStore` failed before UI worker materialization on two simulator devices. This is the only review verification gap; the UI bundles compile and the prior bounded UI baseline is recorded above.
- Signed real-device HealthKit authorization and sample acceptance remain the Task 7 gate; simulator fixtures cannot prove device authorization behavior.
