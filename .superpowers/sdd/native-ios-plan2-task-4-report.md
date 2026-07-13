# Native iOS Plan 2 Task 4 Report

## Scope

Implemented idempotent HealthKit meal reconciliation on `codex/native-ios-health-app` from base `ee5f8db4024fb5b1457ce68232b9fe5bbb52c39d`.

## Red Evidence

The focused nutrition baseline passed before edits with 19 tests and 0 failures.

After adding all exactly-once, current, old, partial, failure, retry, edit, and delete tests before production changes, this command failed with exit code 65:

```sh
xcodebuild test -quiet -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro' -derivedDataPath /private/tmp/HabitHealthSyncPlan2Task4Red -only-testing:HabitHealthSyncTests/NutritionTests
```

The expected compiler failures reported that `MealHealthKitReconciler` was not in scope and `DietarySampleReference` had no `expectedNutrients` member. The remaining `Set` inference diagnostics cascaded from the missing expected-nutrient API. No unrelated source failure appeared.

The first post-implementation compile then identified the local Xcode SDK spelling for the exact UUID predicate as `predicateForObjects(with:)`; correcting that one API label allowed the same focused suite to run green.

## Green Evidence

Final focused nutrition tests:

```sh
xcodebuild test -quiet -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro' -derivedDataPath /private/tmp/HabitHealthSyncPlan2Task4FinalFocused -only-testing:HabitHealthSyncTests/NutritionTests
```

Result bundle summary: 30 passed, 0 failed, 0 skipped.

Final full unit target:

```sh
xcodebuild test -quiet -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro' -derivedDataPath /private/tmp/HabitHealthSyncPlan2Task4FinalFullUnit -only-testing:HabitHealthSyncTests
```

Result bundle summary: 107 passed, 0 failed, 0 skipped.

Unsigned strict-concurrency build:

```sh
xcodebuild -quiet -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath /private/tmp/HabitHealthSyncPlan2Task4StrictBuild build CODE_SIGNING_ALLOWED=NO SWIFT_STRICT_CONCURRENCY=complete
```

Result: exit code 0 with no diagnostics.

Validation: `git diff --check` and staged `git diff --cached --check` passed.

## Implementation

- Extended `NutritionHealthProviding` with exact meal query, complete dietary save, and reference-based delete operations while leaving daily snapshot behavior unchanged.
- Added one energy sample and one sample for each nonzero macro or fibre value at `capturedAt`, using kcal or grams and meal UUID, positive integer revision, and source metadata.
- Restricted meal queries to this app's HealthKit source and exact meal UUID metadata. Deletes additionally require exact sample UUIDs and never use a date predicate.
- Added a main-actor reconciliation state machine for complete current, obsolete old, partial or duplicate current, failed write, retry, edit, and tombstone paths.
- Added revision-checked metadata-only persistence updates. Sync and failure outcomes do not increment the meal edit revision, and stale async outcomes cannot mark a newer local revision.
- Preserved newer HealthKit revisions and unrelated meal samples during edit and tombstone reconciliation.

## Counts

- Focused nutrition tests: 30 total, including 11 new Task 4 tests.
- Full unit tests: 107 total.
- Production files changed: 3.
- Test files changed: 1.
- Feature commit diff: 700 insertions, 1 deletion across 4 files.

## Files

- `ios-health-sync/NutritionHealthKit.swift`
- `ios-health-sync/HealthKitClient.swift`
- `ios-health-sync/MealPersistence.swift`
- `ios-health-sync/HabitHealthSyncTests/NutritionTests.swift`
- `.superpowers/sdd/native-ios-plan2-task-4-report.md`

## Commit

- `96750a16ba4380e8a270a733a960416bc93d465a feat: reconcile meals with HealthKit`

## Self-Review

- Complete current revisions make zero HealthKit save or delete calls and still repair local reconciliation metadata.
- Partial and duplicate current revisions delete only exact app-owned references at or below the local revision before writing one complete current set.
- HealthKit source, exact meal UUID metadata, and exact sample UUID predicates prevent another app's or another meal's samples from being deleted.
- Edit and tombstone paths filter out revisions newer than the local meal.
- Failed writes keep meals visible and retryable; failed tombstone deletions remain deleted locally but unreconciled until a successful retry.
- Reconciliation status, references, errors, and deletion reconciliation update directly without changing `revision` or `updatedAt`.
- No UI, signing, entitlements, xcuserdata, server code, live device data, or repository `data/` files were changed.

## Concerns

None.

## Review Fix

### Verdict Addressed

Addressed the independent `CHANGES REQUIRED` finding that main-actor reconciliation remained reentrant across HealthKit awaits. The fix is based on `fda4ccb9e6cd2fc86a58032e96658fbcf533bc3c` and remains limited to the Task 4 reconciler, nutrition tests, and this report.

### Review RED Evidence

The unchanged 30-test focused baseline passed before review edits. After adding seven review regressions before production changes, this command failed with exit code 65:

```sh
xcodebuild test -quiet -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro' -derivedDataPath /private/tmp/HabitHealthSyncPlan2Task4ReviewRed -only-testing:HabitHealthSyncTests/NutritionTests
```

Result bundle summary: 37 total, 33 passed, 4 failed, 0 skipped.

The four expected behavioral failures were:

- Concurrent same-revision calls saved twice instead of once.
- A queued cancellation completed instead of throwing `CancellationError`.
- A query failure left the meal `confirmed` instead of visible and retryable as `healthKitFailed`.
- A stale reconcile racing a newer tombstone surfaced `revisionChanged`, reproducing the path that could leave stale HealthKit samples after the tombstone was marked current.

The new persistence-outcome retry, unrelated-meal progress, and exact delete-success/save-failure retry-order tests already passed against the pre-fix implementation.

### Review GREEN Evidence

Focused nutrition tests:

```sh
xcodebuild test -quiet -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro' -derivedDataPath /private/tmp/HabitHealthSyncPlan2Task4ReviewGreen1 -only-testing:HabitHealthSyncTests/NutritionTests
```

Result bundle summary: 37 passed, 0 failed, 0 skipped.

Full unit target:

```sh
xcodebuild test -quiet -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro' -derivedDataPath /private/tmp/HabitHealthSyncPlan2Task4ReviewFullUnit -only-testing:HabitHealthSyncTests
```

Result bundle summary: 114 passed, 0 failed, 0 skipped.

Unsigned strict-concurrency iPhone build:

```sh
xcodebuild -quiet -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath /private/tmp/HabitHealthSyncPlan2Task4ReviewStrictBuild build CODE_SIGNING_ALLOWED=NO SWIFT_STRICT_CONCURRENCY=complete
```

Result: exit code 0 with no diagnostics.

Validation: working and staged `git diff --check` passed.

### Review Implementation

- Added a FIFO async gate keyed by meal UUID. Every public entry point uses the same gate, while different meal UUIDs continue independently.
- Queued cancellation removes and resumes its exact waiter with `CancellationError`; active success, error, or cancellation releases the next waiter through `defer`.
- `reconcile(meal:)` and `delete(meal:)` now use only the passed UUID and reload the current meal from storage after entering the gate, so queued stale values cannot drive side effects.
- Revalidated stored revision and status after every HealthKit query, delete, and save await. State changes restart the attempt from the latest stored meal.
- A save that completes after a local edit or tombstone is detected as stale; the gated loop queries again and removes the obsolete app-owned samples before the newer revision can be marked current.
- Query failures now use the same metadata-only failure outcome as write failures, leaving confirmed meals visible and retryable without advancing their edit revision.
- Added deterministic continuation-based coverage for same-meal concurrency, stale tombstone races, unrelated IDs, queued cancellation, query failure/retry, persistence outcome failure/retry, and delete-success/save-failure retry ordering.

### Review Commit

- `53a90037d38aece072d1bb562556ccce2263fb51 fix: serialize HealthKit meal reconciliation`

### Review Self-Review

- The gate is per reconciler and per meal UUID; it does not globally serialize unrelated meals.
- Gate state is released on every acquired-operation exit, and canceled queued waiters cannot remove or release a different request.
- All destructive filtering remains exact-meal and `revision <= local revision`; newer revisions remain untouched.
- `HealthKitClient` ownership predicates and exact UUID deletion code are unchanged.
- Existing 30 focused tests remain enabled and passing; no assertions or protections were weakened.
- No UI, signing, entitlements, xcuserdata, server code, live device data, or repository `data/` files changed.

### Review Concerns

None.
