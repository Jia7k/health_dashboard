# Native iOS Plan 2 Task 7 Report

## Status

`COMPLETE`: the automated Plan 2 matrix, documentation, HealthKit revision fix, signed-device positive lifecycle, denied-write recovery, cleanup, final harness-free build, in-place install, and normal launch are complete.

The user explicitly waived the separate physical dietary read-denial toggle. That one state was not physically observed and is not claimed below. The deterministic suite still proves unavailable dietary reads use `App meals` and never fabricate `permission denied` or a zero Health total. This waiver does not erase that deterministic coverage. No required user interaction or cleanup remains.

Base, branch, and commits:

- Base: `1ee4eea29964afc49281b5679d002288919331c1`
- Branch: `codex/native-ios-health-app`
- Documentation: `26fdf16 docs: finish HealthKit nutrition tracking`
- Initial Task 7 report: `5947281 docs: report native iOS plan 2 task 7`
- Physical-device revision fix: `2c1bcf6 fix: parse HealthKit meal revisions on device`

## Fresh Post-Fix Matrix

All native tests used iPhone 17 Pro simulator `E7692C45-0DD5-4FDA-BCF3-8B3DC29199A1`, iOS 26.5 (`23F77`). These results supersede the earlier pre-fix matrix as the final automated gate.

### Repository Tests

```sh
npm test
```

Result: 231 passed, 0 failed, 0 skipped, exit 0.

### Full Native Unit Target

```sh
xcodebuild test -quiet -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -destination 'platform=iOS Simulator,id=E7692C45-0DD5-4FDA-BCF3-8B3DC29199A1' -derivedDataPath /private/tmp/HabitHealthSyncTask7PostFixUnits-20260714-0415 -resultBundlePath /private/tmp/HabitHealthSyncTask7PostFixUnits-20260714-0415.xcresult -only-testing:HabitHealthSyncTests
```

Result: 156 passed, 0 failed, 0 skipped, exit 0. The xcresult reports 0 errors, 0 warnings, and 0 analyzer warnings.

Result bundle: `/private/tmp/HabitHealthSyncTask7PostFixUnits-20260714-0415.xcresult`

### Full Native UI Target

```sh
xcodebuild test -quiet -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -destination 'platform=iOS Simulator,id=E7692C45-0DD5-4FDA-BCF3-8B3DC29199A1' -derivedDataPath /private/tmp/HabitHealthSyncTask7PostFixUI-20260714-0417 -resultBundlePath /private/tmp/HabitHealthSyncTask7PostFixUI-20260714-0417.xcresult -only-testing:HabitHealthSyncUITests
```

Result: all 30 UI selectors passed, 0 failed, 0 skipped, exit 0. The xcresult reports 0 errors, 0 warnings, and 0 analyzer warnings.

Result bundle: `/private/tmp/HabitHealthSyncTask7PostFixUI-20260714-0417.xcresult`

### Compile Gates

```sh
xcodebuild build-for-testing -quiet -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -destination 'platform=iOS Simulator,id=E7692C45-0DD5-4FDA-BCF3-8B3DC29199A1' -derivedDataPath /private/tmp/HabitHealthSyncTask7PostFixBuildForTesting-20260714-0428 -resultBundlePath /private/tmp/HabitHealthSyncTask7PostFixBuildForTesting-20260714-0428.xcresult
```

Result: succeeded, exit 0, with 0 errors, 0 warnings, and 0 analyzer warnings.

```sh
xcodebuild build -quiet -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath /private/tmp/HabitHealthSyncTask7PostFixStrictDevice-20260714-0429 -resultBundlePath /private/tmp/HabitHealthSyncTask7PostFixStrictDevice-20260714-0429.xcresult CODE_SIGNING_ALLOWED=NO SWIFT_STRICT_CONCURRENCY=complete
```

Result: succeeded, exit 0, with 0 errors, 0 warnings, and 0 analyzer warnings.

Result bundles:

- `/private/tmp/HabitHealthSyncTask7PostFixBuildForTesting-20260714-0428.xcresult`
- `/private/tmp/HabitHealthSyncTask7PostFixStrictDevice-20260714-0429.xcresult`

## Earlier Task 7 Matrix Evidence

The earlier evidence remains valid historical coverage and is retained here rather than rewritten as post-fix evidence.

- `npm test`: the first sandboxed attempt had 187 passes and 44 `listen EPERM` failures because loopback listeners were denied. One scoped retry passed 231/231, and the post-document rerun also passed 231/231.
- Full `HabitHealthSyncTests`: 156 passed, 0 failed/skipped in `/private/tmp/HabitHealthSyncTask7Units-20260714-0310.xcresult`, with 0 xcresult warnings/errors.
- Bounded UI classes: 19/19 `DashboardSmokeTests` passed in `/private/tmp/HabitHealthSyncTask7DashboardUI-20260714-0311.xcresult`; 11/11 `NutritionSmokeTests` passed in `/private/tmp/HabitHealthSyncTask7NutritionUI-20260714-0315.xcresult`. Both had 0 failures/skips and 0 xcresult warnings/errors.
- The UI consoles emitted recurring `DebuggerVersionStore.StoreError` / `no debugger version` launch diagnostics. Every command was polled through exit 0 and a passing xcresult; none became an xcresult warning.
- Build-for-testing passed with 0 diagnostics in `/private/tmp/HabitHealthSyncTask7BuildForTesting-20260714-0322.xcresult`.
- The strict unsigned device build passed with 0 diagnostics in `/private/tmp/HabitHealthSyncTask7StrictDevice-20260714-0323.xcresult`.
- `plutil -lint` reported `OK` for `Info.plist`, the entitlements, and `project.pbxproj`; `git diff --check` passed.

No test command was called successful until its exit code and final xcresult were available.

## Documentation

`README.md` and `ios-health-sync/README.md` remove the stale read-only/Meal-unavailable claims and document:

- dietary energy, protein, carbohydrates, total fat, and fibre permissions;
- local SwiftData ownership and offline confirmation;
- exact app-source, meal UUID, positive revision, and owned-only deletion rules;
- Best `1...10,000`, nonnegative ordered ranges including Upper 12,000, and finite macro validation;
- ordinary local meal dates with no sleep-day 08:00 shift;
- honest `App meals`, `Health`, and `Health + pending` provenance and other-app read limitations;
- idempotent confirmation/retry/edit/delete, durable tombstones, and failure recovery;
- the optional user-only `500...10,000` goal with no inferred recommendation; and
- partial/denied permission recovery plus general-wellness, non-diagnostic language.

Documentation commit: `26fdf16 docs: finish HealthKit nutrition tracking`.

## Physical Bug, TDD, And Review

### Initial Positive-Lifecycle Failure

The first physical create exposed a real device-only metadata bridge difference. The app wrote a custom integer meal revision, but iOS 26.5.2 HealthKit returned it as `__NSCFNumber` with Objective-C type `d`. Device diagnostics recorded integral revision values 1 and 2 with `objcType=d`.

The old parser accepted signed/unsigned integer Objective-C encodings only. It therefore treated those app-owned revision values as invalid. Reconciliation could no longer recognize the complete current set, and cleanup refused to delete references with an untrusted revision. That refusal was the safe outcome: stranded app-owned samples remained for recovery instead of broadening deletion or touching another source.

### RED And Fix

Before production code changed, `testNutritionMetadataAcceptsOnlyPositiveIntegerRevisions` was extended with an integral-double `NSNumber`; it failed because revision `2.0` returned `nil`.

Commit `2c1bcf6` updates `NutritionMetadata.revisionValue(from:)` to accept `f`/`d` values only when they are:

- finite;
- at least 1;
- exactly integral; and
- exactly convertible to `Int`.

The parser continues to reject booleans, fractions, zero, negatives, NaN, infinity, and values outside `Int`. Integer encodings retain their prior exact behavior, including large valid 64-bit integer revisions.

Focused GREEN covered integral double acceptance plus malformed and out-of-range rejection: 3 passed, 0 failed/skipped. An independent review of only `NutritionHealthKit.swift` and `NutritionTests.swift` approved the change with no findings. The review rerun is preserved at `/private/tmp/HabitHealthSyncMetadataReview-20260714.xcresult` and reports 3/3 with 0 warnings/errors/analyzer warnings.

No permanent live-device integration XCTest was added. The temporary physical diagnostics and acceptance harness were removed before the final clean build, and no harness file or launch branch remains in tracked source.

## Signed Device And Final Install

Device identity:

- Xcode destination `00008140-000675041E98801C`
- CoreDevice identifier `A014A795-92D8-544F-9518-0DF337F6A540`
- iPhone 16 Pro, iOS 26.5.2 (`23F84`)
- Bundle identifier `com.local.HabitHealthSync`
- Existing signing team `C49CJS5VQ2`

The initial signed build and in-place install succeeded at `/private/tmp/HabitHealthSyncTask7SignedDevice-20260714-0328.xcresult`. Subsequent acceptance launches and the final normal launch succeeded.

After the fix and removal of all diagnostics/harness code, a fresh signed device build ran:

```sh
xcodebuild build -quiet -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -destination 'platform=iOS,id=00008140-000675041E98801C' -derivedDataPath /private/tmp/HabitHealthSyncTask7FinalClean-20260714-0510 -resultBundlePath /private/tmp/HabitHealthSyncTask7FinalClean-20260714-0510.xcresult
```

Result: succeeded for iPhone 16 Pro, with 0 errors, 0 warnings, and 0 analyzer warnings.

The final signed app was installed in place without uninstalling or deleting its container. CoreDevice reported the same database UUID, `496598B8-7A45-4353-9EE0-887E9D32C890`, preserving the existing app database/container identity.

Final normal launch, with no fixture or acceptance arguments:

```sh
xcrun devicectl device process launch --device A014A795-92D8-544F-9518-0DF337F6A540 --terminate-existing com.local.HabitHealthSync
```

Result: exit 0.

Final clean build bundle: `/private/tmp/HabitHealthSyncTask7FinalClean-20260714-0510.xcresult`.

## Physical Acceptance Evidence

### Positive Create, Relaunch, Retry, Edit, And Delete

The fixed build completed three separate process-relaunch phases against the physical iPhone and live HealthKit:

| Phase | App and HealthKit evidence |
| --- | --- |
| `CREATE` | `revision=1`, `samples=5`, `fuel=730`. Live queries found exactly one current dietary energy, protein, carbohydrate, fat, and fibre sample for the acceptance meal. |
| `EDIT` | `revision=2`, `samples=5`, `retryStable=true`, `fuel=760`, `goal=2250`. Live queries confirmed the revision-1 sample IDs were replaced by one revision-2 ID per nutrient, and retry/relaunch did not duplicate the set. |
| `CLEANUP` | `active=0`, `samples=0`, `pending=0`, `goalRestored=true`. The meal disappeared from Fuel, all samples owned by that meal UUID were absent, no cleanup row remained, and the pre-acceptance goal state was restored. |

The sample counts and replacement IDs were checked through live HealthKit APIs, not inferred from an empty UI. Ownership queries remained constrained to the app source and exact acceptance meal UUID. No unrelated Health sample was queried for deletion or changed.

### Denied Dietary Writes And Recovery

The user manually disabled write access for all five dietary types in Health. The denied-write phase then passed:

```text
DENIED_WRITE local=true status=healthKitFailed samples=0 fuel=510 retryable=true
```

This physically confirms that denied dietary writes leave the local meal visible in Fuel/history, persist a failed status, create no owned dietary samples, and expose Retry.

The user re-enabled all five dietary writes. Refresh/Retry then passed:

```text
RECOVERED_WRITE status=confirmed samples=5 retryCleared=true
```

Live queries confirmed one recovered energy/protein/carbohydrate/fat/fibre set. Permission-test cleanup then passed:

```text
active=0 samples=0 pending=0
```

No permission-test meal or app-owned dietary sample remains.

### User-Waived Physical Read-Denial Observation

The user explicitly asked to skip the separate physical dietary read-denial toggle. Accordingly:

- there is no claim that read denial was physically observed on this iPhone;
- no permission state is inferred from missing data; and
- Task 7 closes with this device observation explicitly waived by the user, not silently treated as passed.

The deterministic suite still proves that an unavailable dietary snapshot falls back to local `App meals` provenance and never displays fabricated permission-denied or Health-zero copy. The fresh post-fix 156/156 unit result includes that coverage.

## Data-Safety Audit

- The initial parser failure left samples in place because cleanup could not prove a valid revision; it did not attempt unsafe broad deletion.
- All live writes, queries, replacement checks, and deletes were scoped to unique acceptance meal UUIDs and this app's Health source.
- Positive-lifecycle cleanup ended `active=0 samples=0 pending=0`; permission cleanup ended the same way. No user cleanup remains.
- No app uninstall, app/container reset, simulator/device erase, Health reset, signing change, xcuserdata edit, or SwiftData file manipulation occurred.
- In-place installs preserved database UUID `496598B8-7A45-4353-9EE0-887E9D32C890`.
- Temporary diagnostics and physical acceptance harness code were removed. The final signed build was harness-free, and `git status --short` was empty before this report-only edit.
- No command touched `/Users/jiarong/Documents/habitTracker`, repository `data/`, or any live repository data outside the requested checkout.

## Files And Evidence

Intentional committed files across Task 7:

- `README.md`
- `ios-health-sync/README.md`
- `ios-health-sync/NutritionHealthKit.swift`
- `ios-health-sync/HabitHealthSyncTests/NutritionTests.swift`
- `.superpowers/sdd/native-ios-plan2-task-7-report.md`

Final evidence:

- Units: `/private/tmp/HabitHealthSyncTask7PostFixUnits-20260714-0415.xcresult` - 156/156, 0 skipped, 0 diagnostics.
- UI: `/private/tmp/HabitHealthSyncTask7PostFixUI-20260714-0417.xcresult` - 30/30, 0 skipped, 0 diagnostics.
- Build-for-testing: `/private/tmp/HabitHealthSyncTask7PostFixBuildForTesting-20260714-0428.xcresult` - succeeded, 0 diagnostics.
- Strict unsigned device build: `/private/tmp/HabitHealthSyncTask7PostFixStrictDevice-20260714-0429.xcresult` - succeeded, 0 diagnostics.
- Independent focused review: `/private/tmp/HabitHealthSyncMetadataReview-20260714.xcresult` - 3/3, 0 diagnostics, approved with no findings.
- Final clean signed build: `/private/tmp/HabitHealthSyncTask7FinalClean-20260714-0510.xcresult` - succeeded, 0 diagnostics.
- Final physical state: positive and permission meals removed, app-owned dietary samples 0, pending cleanup 0, prior goal restored, normal launch exit 0.

No live repository data was touched, and no required user cleanup remains.
