# Native iOS Plan 2 Task 3 Report

## Scope

Implemented dietary HealthKit authorization and local-day read snapshots on `codex/native-ios-health-app` from base `8e64610f286fe282d162e54ab85b7755c52901b7`.

## Red Evidence

The existing focused nutrition baseline passed before edits: 9 tests, 0 failures.

After adding the transport-independent dietary snapshot tests and fake, but before adding production dietary types, this command failed with exit code 65:

```sh
xcodebuild test -quiet -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro' -derivedDataPath /private/tmp/HabitHealthSyncPlan2Task3Red -only-testing:HabitHealthSyncTests/NutritionTests
```

Expected compiler errors reported missing `NutritionHealthProviding`, `DietaryHealthSnapshot`, and `DietarySampleReference`.

During self-review, a focused test for strict revision metadata validation failed with exit code 65 before the parser existed:

```sh
xcodebuild test -quiet -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro' -derivedDataPath /private/tmp/HabitHealthSyncPlan2Task3RevisionRed -only-testing:HabitHealthSyncTests/NutritionTests/testNutritionMetadataAcceptsOnlyPositiveIntegerRevisions
```

Expected compiler error: `NutritionMetadata` had no member `revisionValue`.

## Green Evidence

Final focused nutrition run:

```sh
xcodebuild test -quiet -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro' -derivedDataPath /private/tmp/HabitHealthSyncPlan2Task3FinalFocused -only-testing:HabitHealthSyncTests/NutritionTests
```

Result bundle summary: 14 tests passed, 0 failed, 0 skipped.

Final full unit regression run:

```sh
xcodebuild test -quiet -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro' -derivedDataPath /private/tmp/HabitHealthSyncPlan2Task3FinalFullUnit -only-testing:HabitHealthSyncTests
```

Result bundle summary: 91 tests passed, 0 failed, 0 skipped.

Final unsigned strict-concurrency build:

```sh
xcodebuild -quiet -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath /private/tmp/HabitHealthSyncPlan2Task3FinalStrictBuild build CODE_SIGNING_ALLOWED=NO SWIFT_STRICT_CONCURRENCY=complete
```

Result: exit code 0 with no diagnostics.

Validation:

- `plutil -lint` passed for `Info.plist`, `HabitHealthSync.entitlements`, and `project.pbxproj`.
- `git diff --check` and staged `git diff --cached --check` passed.

## Implementation

- Added the exact transport-independent dietary nutrient, sample reference, and snapshot types plus `NutritionHealthProviding` and metadata constants.
- Added only the five dietary quantity types to HealthKit read and write authorization while preserving every existing read type.
- Added local calendar-day `HKSampleQuery` reads that total all readable samples as point estimates and return no-samples for empty results.
- Restricted meal/revision metadata inspection to samples owned by this app and required an energy sample with a valid UUID and positive integer revision.
- Added the exact `NSHealthUpdateUsageDescription` copy without changing the HealthKit entitlement or signing settings.

## Counts

- Production files changed: 4.
- Test files changed: 1.
- New snapshot tests: 4.
- New metadata validation tests: 1.
- Feature commit diff: 362 insertions, 1 deletion across 5 files.

## Files

- `ios-health-sync/NutritionHealthKit.swift`
- `ios-health-sync/HealthKitClient.swift`
- `ios-health-sync/Info.plist`
- `ios-health-sync/HabitHealthSyncTests/NutritionTests.swift`
- `ios-health-sync/HabitHealthSync.xcodeproj/project.pbxproj`

## Commit

- `539de2c2a31df06567f8710723d9083f3e29409b feat: read dietary data from HealthKit`

## Self-Review

- No HealthKit writes, deletions, network sends, live-device reads, or server/data changes were added.
- Existing activity, heart, workout, sleep reads, sleep cutoff behavior, entitlement, bundle identity, deployment target, development team, and code-signing settings are unchanged.
- The only Xcode project changes are the new Swift file reference, group membership, and app Sources membership.

## Concerns

None.

## Fix Review

### Scope

Fixed the verified dietary aggregation and revision metadata review findings at `539de2c2a31df06567f8710723d9083f3e29409b`. The change is limited to the Task 3 nutrition implementation, focused tests, and this report; HealthKit authorization, dietary types, ownership checks, and calendar-day query behavior are unchanged.

### Root Cause and Fix

- Both `HealthKitClient` and the test fake separately accumulated `Double` nutrient values without validating intermediate totals, and the client force-converted rounded energy to `Int`.
- `NutritionMetadata.revisionValue` converted integral `NSNumber` values through `Double`, losing precision above `2^53`.
- Added the transport-independent throwing `DietarySnapshotAggregator`, used by both the HealthKit client and fake. It rejects nonfinite samples or totals and rejects rounded energy that is outside `Int` exactly.
- Revision metadata now accepts only native signed or unsigned integer `NSNumber` encodings, range-checks with `Int(exactly:)`, and rejects floating-point metadata without rounding.

### TDD Evidence

After adding the five focused regressions and before adding the shared aggregator, this command failed with exit code 65 as expected:

```sh
xcodebuild test -quiet -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro' -derivedDataPath /private/tmp/HabitHealthSyncPlan2Task3ReviewRed -only-testing:HabitHealthSyncTests/NutritionTests
```

The compiler reported that `DietarySnapshotAggregator` and `DietarySnapshotAggregationError` were missing.

New focused coverage verifies deterministic failures for energy overflow, finite energy outside `Int` bounds, and macro overflow. It also verifies exact preservation of `9_007_199_254_740_993` on 64-bit platforms and rejection of both floating-point and out-of-`Int` revision metadata.

### Green Verification

Focused nutrition tests:

```sh
xcodebuild test -quiet -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro' -derivedDataPath /private/tmp/HabitHealthSyncPlan2Task3ReviewFocused -only-testing:HabitHealthSyncTests/NutritionTests
```

Result: 19 passed, 0 failed, 0 skipped.

Full unit target:

```sh
xcodebuild test -quiet -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro' -derivedDataPath /private/tmp/HabitHealthSyncPlan2Task3ReviewFullUnit -only-testing:HabitHealthSyncTests
```

Result: 96 passed, 0 failed, 0 skipped.

Unsigned strict-concurrency build:

```sh
xcodebuild -quiet -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath /private/tmp/HabitHealthSyncPlan2Task3ReviewStrictBuild build CODE_SIGNING_ALLOWED=NO SWIFT_STRICT_CONCURRENCY=complete
```

Result: exit code 0 with no diagnostics.

### Self-Review

- Both snapshot transports use the same pure aggregation path, so the tests cover production arithmetic rather than a duplicate fake implementation.
- The diff leaves Task 3 authorization, dietary types, ownership filtering, local-date predicate, signing, entitlements, live data, and Xcode user data untouched.
- `git diff --check` and `plutil -lint` for the existing plist and entitlement passed.

### Concerns

None.
