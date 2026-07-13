# Native iOS Plan 2 Task 7 Report

## Status

`NEEDS_CONTEXT`: the complete automated matrix, contract-gap review, documentation, signed device build, and in-place install are complete. The installed app could not be launched because the iPhone locked, so no physical app or Health observation is claimed and the Plan 2 completion gate remains closed.

Base and branch:

- Base: `1ee4eea29964afc49281b5679d002288919331c1`
- Branch: `codex/native-ios-health-app`
- Documentation commit: `26fdf16 docs: finish HealthKit nutrition tracking`

## Automated Matrix

All native commands used iPhone 17 Pro simulator `E7692C45-0DD5-4FDA-BCF3-8B3DC29199A1`, iOS 26.5 (`23F77`).

### Repository Tests

```sh
npm test
```

- First sandboxed attempt: exit 1; 187 passed and 44 failed because the sandbox denied every required `127.0.0.1` listener with `listen EPERM`. This was an execution-environment failure, not a product assertion failure.
- One elevated retry: 231 passed, 0 failed, 0 skipped, exit 0.
- Post-document rerun: 231 passed, 0 failed, 0 skipped, exit 0.
- Final successful runs emitted no warnings.

### Full Unit Target

```sh
xcodebuild test -quiet -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -destination 'platform=iOS Simulator,id=E7692C45-0DD5-4FDA-BCF3-8B3DC29199A1' -derivedDataPath /private/tmp/HabitHealthSyncTask7Units-20260714-0310 -resultBundlePath /private/tmp/HabitHealthSyncTask7Units-20260714-0310.xcresult -only-testing:HabitHealthSyncTests
```

Result: 156 passed, 0 failed, 0 skipped, exit 0. This comprises 77 `DashboardDomainTests` and all 79 `NutritionTests`. The xcresult reports 0 errors, 0 warnings, and 0 analyzer warnings.

Result bundle: `/private/tmp/HabitHealthSyncTask7Units-20260714-0310.xcresult`

### Every UI Selector

The UI target contains exactly 30 selectors. They were run in two bounded class groups, and neither bundle contains a skip.

```sh
xcodebuild test -quiet -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -destination 'platform=iOS Simulator,id=E7692C45-0DD5-4FDA-BCF3-8B3DC29199A1' -derivedDataPath /private/tmp/HabitHealthSyncTask7DashboardUI-20260714-0311 -resultBundlePath /private/tmp/HabitHealthSyncTask7DashboardUI-20260714-0311.xcresult -only-testing:HabitHealthSyncUITests/DashboardSmokeTests
```

Result: all 19 `DashboardSmokeTests` passed, 0 failed, 0 skipped, exit 0. The xcresult reports 0 errors/warnings. The console emitted 22 paired `DebuggerVersionStore.StoreError` / `no debugger version` launch diagnostics; the command was polled through its final result and no diagnostic became an xcresult warning.

```sh
xcodebuild test -quiet -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -destination 'platform=iOS Simulator,id=E7692C45-0DD5-4FDA-BCF3-8B3DC29199A1' -derivedDataPath /private/tmp/HabitHealthSyncTask7NutritionUI-20260714-0315 -resultBundlePath /private/tmp/HabitHealthSyncTask7NutritionUI-20260714-0315.xcresult -only-testing:HabitHealthSyncUITests/NutritionSmokeTests
```

Result: all 11 `NutritionSmokeTests` passed, 0 failed, 0 skipped, exit 0. The xcresult reports 0 errors/warnings. The console emitted 14 paired debugger-store/no-version launch diagnostics; the final xcresult passed.

Result bundles:

- `/private/tmp/HabitHealthSyncTask7DashboardUI-20260714-0311.xcresult`
- `/private/tmp/HabitHealthSyncTask7NutritionUI-20260714-0315.xcresult`

### Compile Gates

```sh
xcodebuild build-for-testing -quiet -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -destination 'platform=iOS Simulator,id=E7692C45-0DD5-4FDA-BCF3-8B3DC29199A1' -derivedDataPath /private/tmp/HabitHealthSyncTask7BuildForTesting-20260714-0322 -resultBundlePath /private/tmp/HabitHealthSyncTask7BuildForTesting-20260714-0322.xcresult
```

Result: succeeded, exit 0, 0 errors/warnings/analyzer warnings. Bundle: `/private/tmp/HabitHealthSyncTask7BuildForTesting-20260714-0322.xcresult`.

```sh
xcodebuild build -quiet -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath /private/tmp/HabitHealthSyncTask7StrictDevice-20260714-0323 -resultBundlePath /private/tmp/HabitHealthSyncTask7StrictDevice-20260714-0323.xcresult CODE_SIGNING_ALLOWED=NO SWIFT_STRICT_CONCURRENCY=complete
```

Result: succeeded, exit 0, 0 errors/warnings/analyzer warnings. Bundle: `/private/tmp/HabitHealthSyncTask7StrictDevice-20260714-0323.xcresult`.

### Static Gates

```sh
plutil -lint ios-health-sync/Info.plist ios-health-sync/HabitHealthSync.entitlements ios-health-sync/HabitHealthSync.xcodeproj/project.pbxproj
git diff --check
```

Result: all three plist/project inputs reported `OK`; `git diff --check` passed before and after documentation edits.

Environment retries outside the matrix: initial sandboxed CoreSimulator discovery and `xcresulttool` reads were denied access to developer services/caches, then each succeeded once with the required scoped access. No test command was called successful until its exit code and xcresult summary were available.

## Nutrition Test Gap Review

No Task 7 contract gap justified a new test or live HealthKit XCTest. The existing 79 deterministic `NutritionTests` cover:

- exact source/meal UUID/positive-integer revision ownership parsing;
- one complete current set, partial/duplicate current-set repair, stale revision replacement, and ambiguous-write retry;
- immediate local confirm/edit/delete presentation and persistent SwiftData relaunch;
- same-UUID edit revision advancement and exact owned-sample deletion;
- durable tombstone suppression, failed cleanup retry, and outcome-save recovery;
- failed writes leaving visible retryable local meals;
- `App meals`, `Health`, and `Health + pending` aggregation without invented data;
- manual Best/range/macro boundaries, ordinary local-day intervals, and the optional user-only goal.

The UI fixtures cover the corresponding visible workflows without live Health access. A real-device XCTest would add accidental execution and cleanup risk without improving these deterministic contracts, so `NutritionTests.swift` was intentionally not changed.

## Documentation

Updated `README.md` and `ios-health-sync/README.md` to remove stale read-only/Meal-unavailable claims and document all five dietary permissions, local SwiftData/offline ownership, exact metadata and revision rules, entry bounds, macro/date validation, honest provenance, idempotent reconciliation/tombstones, optional goal, permission recovery/read limitations, other-app data limitations, and general-wellness language.

## Signed Device Preparation

Discovery confirmed:

- Xcode destination `00008140-000675041E98801C`: iPhone 16 Pro, iOS 26.5.2 (`23F84`).
- CoreDevice `A014A795-92D8-544F-9518-0DF337F6A540`: `available (paired)`.

Signed build:

```sh
xcodebuild build -quiet -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -destination 'platform=iOS,id=00008140-000675041E98801C' -derivedDataPath /private/tmp/HabitHealthSyncTask7SignedDevice-20260714-0328 -resultBundlePath /private/tmp/HabitHealthSyncTask7SignedDevice-20260714-0328.xcresult
```

Result: succeeded, exit 0, 0 errors/warnings. The product is signed as bundle `com.local.HabitHealthSync`, team `C49CJS5VQ2`. Bundle: `/private/tmp/HabitHealthSyncTask7SignedDevice-20260714-0328.xcresult`.

Upgrade install:

```sh
xcrun devicectl device install app --device A014A795-92D8-544F-9518-0DF337F6A540 /private/tmp/HabitHealthSyncTask7SignedDevice-20260714-0328/Build/Products/Debug-iphoneos/HabitHealthSync.app
```

Result: exit 0; CoreDevice reported `App installed` for `com.local.HabitHealthSync`. No uninstall or container operation was run.

Launch attempt:

```sh
xcrun devicectl device process launch --device A014A795-92D8-544F-9518-0DF337F6A540 --terminate-existing com.local.HabitHealthSync
```

Result: exit 1. SpringBoard denied launch because the device was locked (`FBSOpenApplicationErrorDomain`, `Locked`). This is the only launch attempt; no permission state was inferred.

## Physical Acceptance Evidence

### Code-Proven

The automated tests prove local-first confirmation, one-current-revision reconciliation, retry idempotency, edit replacement, immediate Fuel deletion, owned-only cleanup, generic write-failure recovery behavior, honest unavailable-read provenance, and goal persistence/clear semantics against deterministic providers and stores. Actual denied-permission behavior remains a physical observation.

### App-Observed On Physical iPhone

None. The signed build was installed, but the locked device prevented launch.

### Health-App-Observed

None. No Health permission sheet or dietary sample was inspected.

## Exact Remaining User Interaction

1. Unlock the iPhone 16 Pro, leave it unlocked on the Home Screen, and resume this task so the same installed bundle can be launched. Do not delete or reset the app.
2. If Apple's Health sheet appears, enable read and write access for Dietary Energy, Protein, Carbohydrates, Total Fat, and Fibre; leave unrelated choices unchanged.
3. With Wi-Fi and cellular unavailable, use **Meal > Manual Entry** to create `TASK7 DEVICE ACCEPTANCE 2026-07-14`: Best 730, Lower 680, Upper 820 kcal; Protein 41 g, Carbohydrates 82 g, Fat 24 g, Fibre 9 g. Confirm that Fuel immediately shows 730 and 680-820 with those macros.
4. In Health, inspect all five Nutrition types and record that exactly one Good Day Guild sample exists at that meal timestamp/value. Force quit/relaunch, use Refresh or Retry if offered, and confirm counts remain one.
5. Edit the same app meal to revision 2: Best 760, Lower 700, Upper 850; Protein 43 g, Carbohydrates 85 g, Fat 25 g, Fibre 10 g. Confirm Fuel changes and Health shows one current sample per type with old values removed.
6. Set Fuel target 2,250, relaunch to confirm it persists, then Clear it and confirm the goal UI disappears.
7. Disable all five dietary writes in Health, create `TASK7 DENIED WRITE 2026-07-14` with nonzero macros, and confirm the local meal remains in Fuel/history as failed or pending with Retry. Re-enable writes, use **More > Refresh Health permissions and data**, retry, and confirm one sample per type.
8. Disable dietary reads, force quit/relaunch, and confirm Fuel says **App meals** or other honest pending wording, never `permission denied` or a fabricated Health zero. Re-enable reads afterward.
9. Delete both named acceptance meals. Confirm each disappears from Fuel immediately; in Health confirm the app-owned samples at their timestamps are gone while unrelated samples remain. If cleanup is pending, use **Meal > Pending Health cleanup > Retry deletion** until Health confirms removal.

## Data-Safety Audit And Concerns

- No command touched `/Users/jiarong/Documents/habitTracker`, repository `data/`, signing values, xcuserdata, or any SwiftData store file.
- No uninstall, simulator/device erase, app reset, Health reset, container delete, or live data read was performed.
- Simulator UI tests used isolated in-memory fixtures; generated screenshots and all build/test products are under `/private/tmp`.
- The device install used upgrade semantics for the existing bundle identifier. The denied launch did not create a meal or dietary sample, so there is no acceptance UUID/name to clean up.
- Concern: signed-device launch and every app/Health observation remain unverified until the phone is unlocked. Plan 3 must not begin until the physical checklist is completed and cleanup is proven.

## Files

- `README.md`
- `ios-health-sync/README.md`
- `.superpowers/sdd/native-ios-plan2-task-7-report.md`
