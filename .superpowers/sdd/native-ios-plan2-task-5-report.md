# Native iOS Plan 2 Task 5 Report

## Scope And Takeover

Finished Native iOS Plan 2 Task 5 on `codex/native-ios-health-app` from base `2b95df6e0bd2070b7cf14e88e8469447e5d89a2`.

This was a takeover of the existing uncommitted Task 5 implementation after the previous worker's long simulator process stalled. All inherited Task 5 edits were audited and preserved. No unrelated files, signing settings, entitlements, xcuserdata, server code, repository data, or prior commits were reverted.

The parent had already rerun these three flows individually against the later code and reported exit code 0:

- `testBestCaloriesPopulateUntouchedRangeDefaultsAndValidationIsInline`
- `testEditCreatesNewRevisionAndDeleteRemovesFuelImmediately`
- `testHealthKitFailureRemainsVisibleAndRetryDoesNotDuplicateMeal`

All three were rerun after relevant takeover fixes rather than treated as the only GREEN evidence.

## Original RED Evidence

The original Step 2 result bundle is not recoverable from the current artifacts. The base source at `2b95df6` is recoverable and shows the expected pre-Task 5 failure state: `RootTabView` intercepted the Meal tab with `Meal entry unavailable`, and the Meal tab content was `Color.clear`. The planned manual-entry UI flow therefore could not reach `Manual Entry` or update Fuel.

Later exported failures are retained at `/private/tmp/task5-ui-failures-2`:

- `B7BC2C9B-68C9-4A7F-8097-4FAEB5B06A88.txt` failed to find `Edit Lunch` while the exported hierarchy still showed the `Manual Entry` editor.
- `D3D2BE22-EA95-4067-B7A8-EE2B4474718F.txt` failed to find `Retry Health sync Retry lunch` while the exported hierarchy still showed the `Manual Entry` editor.

Those artifacts predate later edits and are recorded as takeover history, not as failures of the final code.

## Takeover RED To GREEN

Concrete defects were reproduced before their fixes with existing or strengthened tests:

- Manual save briefly collapsed an edited `550-780` range to `650-650` after the Health snapshot arrived. The UI test failed on the exact range label before aggregation preserved local uncertainty for the represented owned revision.
- A local revision 2 with an older owned Health revision 1 was added in full to aggregate Health totals. The new unit test expected 600 kcal and observed 1,300 before stale owned revisions were treated as pending without being double-counted.
- The invalid editor confirmation remained enabled and inline errors were not shown when editing began. The strengthened UI test failed before `canSave` disabled confirmation and focus revealed validation.
- A delete against a cached Health snapshot still showed the deleted meal's 500 kcal locally. The strengthened coordinator test failed before a pending tombstone forced an immediate active-local fallback.
- The post-delete reconciliation path republished a stale Health snapshot before awaiting the fresh snapshot. A deterministic suspended-snapshot test failed before the premature reload was removed.

No test was weakened to obtain GREEN.

## Implementation

- Built offline manual add, edit, delete, and Health retry UI with stable meal and item UUIDs, numeric keyboards, lower/upper defaults tied to best until edited, inline validation, and invalid confirmation disabled.
- Added Fuel best calories, combined range, optional goal text, macro totals, provenance, and visible pending or failed sync state.
- Added meal history grouped by local day with wrapping names, stable numeric presentation, revision status, edit, retry, and tombstone delete actions.
- Constructed one shared `MealHealthKitReconciler` in launch dependencies and retained it through the coordinator.
- Kept fixture launches isolated from real HealthKit with an in-memory meal store, `FixtureHealthRepository`, and `FixtureNutritionHealthProvider`.
- Saved and reloaded local meals synchronously before launching asynchronous reconciliation. Tombstones are likewise persisted and removed from Fuel before Health deletion begins.
- Aggregated readable Health totals without adding exact or stale app-owned revisions twice. Exact current owned revisions contribute only their local lower/upper uncertainty deltas; UUIDs absent from Health contribute their full local current values.
- Prevented a pending deleted meal from remaining visible through a cached aggregate Health snapshot, and publish the post-reconciliation aggregate only after a fresh dietary snapshot returns.
- Preserved five concrete tabs: Today, Quests, Meal, Sleep, and More.

## GREEN Evidence

All commands used the existing derived data directory `/private/tmp/HabitHealthSyncPlan2Task5Debug`.

Focused nutrition unit suite:

```sh
xcodebuild test -quiet -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro' -derivedDataPath /private/tmp/HabitHealthSyncPlan2Task5Debug -only-testing:HabitHealthSyncTests/NutritionTests
```

Result bundle: `/private/tmp/HabitHealthSyncPlan2Task5Debug/Logs/Test/Test-HabitHealthSync-2026.07.13_21-29-54-+0800.xcresult`

Result: 42 passed, 0 failed, 0 skipped.

Full unit target:

```sh
xcodebuild test -quiet -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro' -derivedDataPath /private/tmp/HabitHealthSyncPlan2Task5Debug -only-testing:HabitHealthSyncTests
```

Result bundle: `/private/tmp/HabitHealthSyncPlan2Task5Debug/Logs/Test/Test-HabitHealthSync-2026.07.13_21-30-16-+0800.xcresult`

Result: 119 passed, 0 failed, 0 skipped.

Strict unsigned iPhone build:

```sh
xcodebuild -quiet -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath /private/tmp/HabitHealthSyncPlan2Task5Debug build CODE_SIGNING_ALLOWED=NO SWIFT_STRICT_CONCURRENCY=complete
```

Result: exit code 0 with no diagnostics.

Validation: working and staged `git diff --check` passed.

## Bounded UI Commands

Every `NutritionSmokeTests` method ran individually or in a small bounded invocation. The exact command shape was:

```sh
xcodebuild test -quiet -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro' -derivedDataPath /private/tmp/HabitHealthSyncPlan2Task5Debug -only-testing:HabitHealthSyncUITests/NutritionSmokeTests/<test-name>
```

Selectors, all GREEN:

- `testManualMealUpdatesFuelWithoutNetwork`
- `testBestCaloriesPopulateUntouchedRangeDefaultsAndValidationIsInline`
- `testHealthKitFailureRemainsVisibleAndRetryDoesNotDuplicateMeal`
- `testEditCreatesNewRevisionAndDeleteRemovesFuelImmediately`
- `testMealSurfacePreservesFiveStableTabs`
- `testLargestDynamicTypeFuelAndMealActionsDoNotOverlap`
- `testCaptureTask5VisualQA`

Result: 7 passed, 0 failed, 0 skipped across the bounded runs.

Affected Dashboard smoke tests ran in two bounded pairs:

```sh
xcodebuild test -quiet -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro' -derivedDataPath /private/tmp/HabitHealthSyncPlan2Task5Debug -only-testing:HabitHealthSyncUITests/DashboardSmokeTests/testDailyCommandShowsCoreSections -only-testing:HabitHealthSyncUITests/DashboardSmokeTests/testDailyCommandShowsFiveStableTabLabels
```

```sh
xcodebuild test -quiet -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro' -derivedDataPath /private/tmp/HabitHealthSyncPlan2Task5Debug -only-testing:HabitHealthSyncUITests/DashboardSmokeTests/testFiveStableTabLabelsRemainVisibleAfterSwitchingTabs -only-testing:HabitHealthSyncUITests/DashboardSmokeTests/testMealCommandShowsManualEntrySurface
```

Result: 4 passed, 0 failed, 0 skipped.

One UI attempt encountered a simulator runner `Busy` preflight while the selected simulator was shut down. The exact iPhone 17 Pro destination was booted, and the same product test then passed. This was simulator infrastructure, not an assertion or app failure.

The full UI target was intentionally not run. The requested seven Nutrition flows and four affected Dashboard flows were bounded and GREEN, avoiding another opaque long-running UI invocation.

## Visual Review

Inspected at original resolution:

- `/private/tmp/task5-fuel-standard.png`
- `/private/tmp/task5-meals-standard.png`
- `/private/tmp/task5-fuel-ax3.png`
- `/private/tmp/task5-meals-ax3.png`

Standard and AX captures have no internal control or text collisions. AX content is intentionally very large and scrolls under the translucent navigation and tab bars. `testLargestDynamicTypeFuelAndMealActionsDoNotOverlap` deterministically scrolls the long meal's delete action, asserts that it is hittable, and verifies `frame.maxY <= tabBar.frame.minY`; no safe-area production fix was needed.

## Files

- `ios-health-sync/AppCoordinator.swift`
- `ios-health-sync/FixtureNutritionHealthProvider.swift`
- `ios-health-sync/FuelView.swift`
- `ios-health-sync/HabitHealthSync.xcodeproj/project.pbxproj`
- `ios-health-sync/HabitHealthSyncApp.swift`
- `ios-health-sync/HabitHealthSyncTests/NutritionTests.swift`
- `ios-health-sync/HabitHealthSyncUITests/DashboardSmokeTests.swift`
- `ios-health-sync/HabitHealthSyncUITests/NutritionSmokeTests.swift`
- `ios-health-sync/MealEntryView.swift`
- `ios-health-sync/MealHistoryView.swift`
- `ios-health-sync/MealPersistence.swift`
- `ios-health-sync/MoreView.swift`
- `ios-health-sync/NutritionDomain.swift`
- `ios-health-sync/RootTabView.swift`
- `ios-health-sync/TodayView.swift`
- `.superpowers/sdd/native-ios-plan2-task-5-report.md`

## Feature Commit

- `f2ec162e1e1bb03b1a3ab99c278e30776aadb62d feat: add offline meal tracking`

## Self-Review

- Launch dependencies retain one reconciler and use the same meal store and nutrition provider for coordinator operations.
- Fixture mode never invokes the live HealthKit factory and resets into an isolated in-memory container.
- Local save and delete publication precede every asynchronous Health operation.
- Aggregation distinguishes exact current, stale owned, absent owned, and pending tombstone states without double-counting app-owned calories or macros.
- Retry keeps a failed meal visible and the per-meal reconciler gate prevents duplicate current sample sets.
- Edits preserve UUID ownership and advance revision; deletes advance revision into a local tombstone before Health cleanup.
- Long names wrap, invalid confirmation is disabled, numeric inputs use numeric keyboards, all action icons have accessibility labels, and all five tabs remain stable.
- No signing, entitlements, xcuserdata, server code, live Health data, repository data, or unrelated files changed.

## Concerns

- Signed real-device HealthKit authorization and sample acceptance remain the Task 7 gate defined by the plan; simulator fixtures cannot prove device authorization behavior.
- While a tombstone is pending against a cached owned Health revision, Fuel deliberately falls back to active App meals because the aggregate Health snapshot cannot safely subtract one meal. Fresh Health totals resume after reconciliation.
