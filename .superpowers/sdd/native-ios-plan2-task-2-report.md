# Native iOS Plan 2 Task 2 Report

## Scope

Implemented additive SwiftData meal persistence on `codex/native-ios-health-app` from base `2adc467e7df04d0ca662b47f9a1bc3f2677d7f63`.

## Red Evidence

Baseline focused nutrition tests passed before edits: 4 tests, 0 failures.

After adding the migration, CRUD, pending-reconciliation, and relaunch tests but before production code, this command failed with exit code 65:

```sh
xcodebuild test -quiet -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro' -derivedDataPath /private/tmp/HabitHealthSyncPlan2Task2Red -only-testing:HabitHealthSyncTests/NutritionTests
```

The expected compiler error was `cannot find type 'SwiftDataMealStore' in scope` from the new test-only helper.

## Green Evidence

Final focused nutrition run:

```sh
xcodebuild test -quiet -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro' -derivedDataPath /private/tmp/HabitHealthSyncPlan2Task2FinalFocused -only-testing:HabitHealthSyncTests/NutritionTests
```

Result: 9 tests passed, 0 failed, 0 skipped.

Required migration and reopen checks:

```sh
xcodebuild test -quiet -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro' -derivedDataPath /private/tmp/HabitHealthSyncPlan2Task2MigrationChecks -only-testing:HabitHealthSyncTests/NutritionTests/testV1MigrationPreservesProfileHabitsAndEntriesWithNoMeals -only-testing:HabitHealthSyncTests/NutritionTests/testV2RelaunchRoundTripsMealItemsAndHealthKitSampleIDs
```

Result: 2 tests passed, 0 failed, 0 skipped. The synthetic temporary V1 store retained its profile, habit, and entry after lightweight V2 migration and contained zero meals. A temporary V2 store reopened with the exact meal UUID, ordered item UUIDs, assumptions, optional values, and HealthKit sample UUIDs.

Required unsigned strict-concurrency build:

```sh
xcodebuild build -quiet -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath /private/tmp/HabitHealthSyncPlan2Task2StrictBuild2 CODE_SIGNING_ALLOWED=NO SWIFT_STRICT_CONCURRENCY=complete
```

Result: exit code 0 with no diagnostics.

## Implementation

- Added `StoredMeal` and cascade-owned `StoredMealItem` models to `AppSchemaV2`.
- Added the exact V1-to-V2 lightweight `AppMigrationPlan` stage while retaining `HabitHealthSyncLocal` and `cloudKitDatabase: .none`.
- Added `MealStoring` and `SwiftDataMealStore` with stable UUID lookup, in-place upsert, captured-time day sorting, revisioned tombstones, and pending HealthKit revision filtering.
- Stored assumptions and HealthKit UUID strings as SwiftData transformable Codable arrays and retained optional `lastReconciledRevision`.

## Files

- `ios-health-sync/MealPersistence.swift`
- `ios-health-sync/AppPersistence.swift`
- `ios-health-sync/HabitHealthSyncTests/NutritionTests.swift`
- `ios-health-sync/HabitHealthSync.xcodeproj/project.pbxproj`

## Commit

- `7b2fb63c41185fd633205e3bd3ce156cc1d668c0 feat: persist meals with SwiftData`

## Self-Review

- `git diff --cached --check` passed before commit.
- `plutil -lint ios-health-sync/HabitHealthSync.xcodeproj/project.pbxproj` passed.
- No changes touched `data/`, entitlements, signing, bundle identity, iOS 17 deployment settings, or `xcuserdata`.
- Tests used only in-memory containers and unique temporary directories under the system temporary directory.

## Concerns

None.

## Fix Review

- Updated `DashboardDomainTests.testContainerUsesVersionedLocalOnlyConfiguration` to assert V1 `1.0.0`, V2 `2.0.0`, both migration-plan schemas, and exactly one migration stage.
- Preserved the local-only storage mode, in-memory configuration, and nil CloudKit container assertions.
- No production code was modified.
- Focused test: `xcodebuild test -quiet -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro' -derivedDataPath /private/tmp/HabitHealthSyncPlan2Task2ReviewFocused2 -only-testing:HabitHealthSyncTests/DashboardDomainTests/testContainerUsesVersionedLocalOnlyConfiguration` -> 1 passed, 0 failed, 0 skipped.
- Full unit target: `xcodebuild test -quiet -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro' -derivedDataPath /private/tmp/HabitHealthSyncPlan2Task2ReviewFull -only-testing:HabitHealthSyncTests` -> 86 passed, 0 failed, 0 skipped.
