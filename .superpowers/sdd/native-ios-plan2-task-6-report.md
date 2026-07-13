# Native iOS Plan 2 Task 6 Report

## Scope

Task 6 adds an optional, user-entered daily calorie display target without inferring it from profile, Health, activity, weight, birth year, or heart data.

- More has an unframed alternating `Fuel target` band with a number-pad field, inline validation, explicit Save/Clear controls, a keyboard Done action, and stable identifiers.
- Blank parses to `nil`; only whole numbers from 500 through 10,000 kcal are accepted. Save and Clear update only `dailyCalorieGoal`, preserve the rest of the profile, persist through reopen, and call the local nutrition reload path.
- Fuel omits goal UI completely when nil. When set, it renders current versus target, an honest over-goal message, a native capped `ProgressView`, and a VoiceOver value.
- The implementation and tests shipped in `a085bb2 feat: add optional calorie goal`.

## TDD Evidence

### RED

Focused Task 6 tests were added before the input/presentation production behavior and run with `xcodebuild test` against the iOS Simulator using Task 6 selectors. The expected compile RED is preserved at:

`/private/tmp/task6-red.xcresult`

Result: build failed before test execution because `CalorieGoalInput` and `FuelGoalPresentation` did not exist. This is the intended missing-input/presentation RED; existing persistence was not falsely presented as RED because the Task 5 profile contract already persisted `dailyCalorieGoal`.

### GREEN

The focused command selected the five Task 6 `NutritionTests` methods:

```sh
xcodebuild test -quiet -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -destination 'platform=iOS Simulator' -only-testing:HabitHealthSyncTests/NutritionTests
```

Result bundle: `/private/tmp/task6-unit-green-2.xcresult`

Result: 5 passed, 0 failed. Coverage includes blank/numeric bounds/invalid parser behavior, set and clear across reopen while preserving unrelated profile values, nil default/no inference, and nil/over-goal Fuel presentation.

## Verification

- Nutrition tests: `/private/tmp/task6-nutrition-all.xcresult` - 77 passed, 0 failed.
- Dashboard domain tests: `/private/tmp/task6-dashboard-domain.xcresult` - 77 passed, 0 failed.
- Full `HabitHealthSyncTests`: `/private/tmp/task6-unit-all.xcresult` - 154 passed, 0 failed.
- Bounded Task 6 UI selectors: `/private/tmp/task6-goal-ui-final.xcresult` - 3 passed, 0 failed. They set 2,250, verify immediate Today/Fuel progress, clear and verify its absence, reject 499/10,001 without saving, and capture standard plus Accessibility XXXL.
- Build for testing: `/private/tmp/task6-build-for-testing.xcresult` - succeeded, 0 errors, 0 warnings.
- Strict unsigned iPhone build with `SWIFT_STRICT_CONCURRENCY=complete`: `/private/tmp/task6-device-strict.xcresult` - succeeded, 0 errors, 0 warnings.
- `git diff --check` passed before commit and for `3044b95..a085bb2`.

## Visual Evidence

- Standard More: `/private/tmp/task6-more-standard.png`
- Standard Fuel: `/private/tmp/task6-fuel-standard.png`
- Accessibility XXXL More: `/private/tmp/task6-more-ax3.png`
- Accessibility XXXL Fuel: `/private/tmp/task6-fuel-ax3.png`

Inspection confirmed the More target band remains full-width and unframed, controls stack at Accessibility XXXL without overlap, and the Fuel progress sits between range and macros without overlap. At XXXL the Fuel view is scrollable and the screenshot is centered on the goal row, so lower macro content falls below the viewport rather than overlapping.

## Files

- `ios-health-sync/MoreView.swift`
- `ios-health-sync/FuelView.swift`
- `ios-health-sync/HabitHealthSyncTests/NutritionTests.swift`
- `ios-health-sync/HabitHealthSyncUITests/NutritionSmokeTests.swift`

## Self-Review And Concerns

The complete production/test diff `3044b95..a085bb2` was reviewed after commit: 4 files, 382 insertions, 14 deletions. No unrelated files, persistence schema edits, signing, xcuserdata, server, or repository data were changed.

The final UI bundle emits `Invalid frame dimension (negative or non-finite).` from the iOS 26.5 simulator runtime. The pre-existing `testManualMealUpdatesFuelWithoutNetwork` baseline also passes while emitting the same warning at `/private/tmp/task6-keyboard-baseline.xcresult`; it is recorded as an environment concern, not attributed to Task 6. No UI run remains hung: the final bounded Task 6 selector result completed at `/private/tmp/task6-goal-ui-final.xcresult`.
