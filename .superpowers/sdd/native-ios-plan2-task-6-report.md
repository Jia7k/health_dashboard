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

## Independent Review Fixes

The accepted follow-up findings shipped in `16925cd fix: address calorie goal review findings`.

- More now keeps a visible `Daily calorie goal` label and concise `500...10,000 kcal` guidance after text entry. The field retains its identifier, number pad, and 44-point minimum height.
- `CalorieGoalSettings`, the small state/persistence boundary used directly by More, clears prior success and error feedback before any profile load/save. It publishes success only after save, retains a dismissible localized failure, and returns success so More reloads local Fuel only after persistence completes.
- Parser regression coverage now includes whitespace-only, surrounding whitespace, signs, non-ASCII digits, and overflowing integer text without changing parser behavior.
- Fuel overage now subtracts only when `current > goal`. Persisted goals are bounded to `500...10,000`, but `DailyNutrition` does not type-enforce nonnegative calories for every internal/Health snapshot construction, so a nonnegative-current invariant could not be proven. The guard makes every `Int` input nontrapping while preserving normal and over-goal output.

### Review RED/GREEN

Focused settings/parser command:

```sh
xcodebuild test -quiet -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -destination 'platform=iOS Simulator,id=E7692C45-0DD5-4FDA-BCF3-8B3DC29199A1' -derivedDataPath /private/tmp/HabitHealthSyncTask6Review -only-testing:HabitHealthSyncTests/NutritionTests/testCalorieGoalInputAcceptsBlankAndInclusiveWholeNumberBounds -only-testing:HabitHealthSyncTests/NutritionTests/testCalorieGoalInputRejectsOutOfRangeAndNonWholeValues -only-testing:HabitHealthSyncTests/NutritionTests/testCalorieGoalSettingsClearsPriorSuccessWhenClearPersistenceFails
```

- RED: `/private/tmp/task6-review-parser-characterization.xcresult` failed to compile because the wished-for `CalorieGoalSettings` boundary was missing. Parser cases were characterization coverage, not falsely claimed as behavioral RED.
- GREEN: `/private/tmp/task6-review-settings-green.xcresult` - 3 passed, 0 failed.
- Visible-label runtime RED: `/private/tmp/task6-review-label-runtime-red.xcresult` - 0 passed, 1 failed at the first absent `more.calorieGoal.label` assertion.
- Visible-label/set-clear GREEN: `/private/tmp/task6-review-set-clear-green.xcresult` - 1 passed, 0 failed.
- Fuel overflow RED: `/private/tmp/task6-review-fuel-overflow-red.xcresult` - 0 passed, 1 crashed while evaluating `Int.min - 500`.
- Fuel overflow GREEN: `/private/tmp/task6-review-fuel-overflow-green.xcresult` - 1 passed, 0 failed.

### Final Review Verification

- Nutrition tests: `/private/tmp/task6-review-nutrition-final.xcresult` - 79 passed, 0 failed.
- Full `HabitHealthSyncTests`: `/private/tmp/task6-review-unit-final.xcresult` - 156 passed, 0 failed.
- Bounded set/clear plus visual selectors: `/private/tmp/task6-review-ui-final.xcresult` - 2 passed, 0 failed in 97 seconds.
- Build for testing: `/private/tmp/task6-review-build-for-testing-final.xcresult` - succeeded, 0 errors, 0 warnings.
- Strict unsigned iPhone build with `SWIFT_STRICT_CONCURRENCY=complete`: `/private/tmp/task6-review-device-strict-final.xcresult` - succeeded, 0 errors, 0 warnings.
- `git diff --check` passed before the production commit.

The first full-unit attempt, `/private/tmp/task6-review-unit-all.xcresult`, passed 154 and failed the unchanged `testRepeatedRefreshKeepsOneCoordinatorReconciliationTaskPerPendingMeal` at its shared two-second polling assertion. The exact selector then passed 1/1 without code changes in `/private/tmp/task6-review-reconciliation-rerun.xcresult`; the immediate full rerun passed 155/155, and the final post-Fuel run passed 156/156. No unrelated timing or coordinator code was changed.

### Regenerated More Evidence

- Standard: `/private/tmp/task6-more-standard.png`
- Accessibility XXXL: `/private/tmp/task6-more-ax3.png`

Both final images were regenerated by `/private/tmp/task6-review-ui-final.xcresult` after entering `2250`. Standard keeps the label, field, guidance, and actions balanced. Accessibility XXXL wraps the label to two lines, preserves field and guidance spacing, and stacks Save/Clear without overlap or clipping. Text from the preceding band is partly above the navigation bar at the selected scroll position; it does not overlap the calorie-goal controls.
