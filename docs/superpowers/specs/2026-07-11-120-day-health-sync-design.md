# 120-Day Health Sync Design

## Goal

Make the iPhone Health companion request 120 days by default while retaining a bounded selector for shorter or longer backfills.

## Approved Behavior

- The day selector starts at 120 days whenever the companion launches.
- The selectable range is 1 through 180 days, in one-day steps.
- `HealthKitClient` clamps all requested counts to the same 1-through-180 range, so callers cannot bypass the UI limit.
- The current exact-date filtering remains in place: attributed sleep records outside the requested target-date set are not uploaded.
- Sleep-query days and summary-query days each run with at most four day-level tasks active. A summary may retain its existing internal metric concurrency.
- Imports are greedily encoded from whole records into sequential request bodies no larger than 900,000 bytes, below the server's 1,048,576-byte body cap.
- Batch responses are aggregated for the companion's final imported count and records. Earlier batches may remain if a later request fails; retry is safe because matching dates are replaced.
- A repeated sync replaces records only for matching dates and preserves all other Health dates, quests, completions, and profile settings.
- The endpoint and selected day count remain session-only values. Relaunching restores the 120-day default.

## Scope

### iPhone UI

Update `ios-health-sync/ContentView.swift`:

- initialize `daysToSync` to `120.0`;
- change the Stepper range from `1...90` to `1...180`;
- keep the existing one-day step and displayed integer label.

### HealthKit Boundary

Update `ios-health-sync/HealthKitClient.swift`:

- change the defensive day-count clamp from 90 to 180;
- bound both day-level task-group phases to four concurrent tasks;
- leave each summary's internal metric concurrency, final date sorting, and exact `allowedDates: targetDates` filtering unchanged.

### Upload Boundary

Update `ios-health-sync/LocalWebAppClient.swift`:

- greedily batch complete `HealthSummary` records into encoded `HealthImportPayload` values no larger than 900,000 bytes;
- upload batches sequentially and aggregate every successful response;
- encode one empty payload for an empty input and fail with `uploadFailed` when one record cannot fit;
- keep the server body limit unchanged.

### Documentation

Update `README.md` and `ios-health-sync/README.md`:

- replace the old 30-day default, 90-day maximum, and 45-day backfill instructions;
- document a 120-day default and 180-day maximum;
- tell the user to verify 120 days after relaunch and use a smaller range when troubleshooting.

## Approaches Considered

1. Default and maximum both 120 days. This minimizes query load but gives no room for a slightly longer backfill.
2. Default 120 days and maximum 180 days. This is the approved balance of useful history and bounded HealthKit work.
3. Default 120 days and maximum 365 days. This offers more history but substantially increases concurrent HealthKit query load and upload time.

## Testing

- Add a retained source-contract test that fails unless the SwiftUI default is 120 and both UI and client limits are 180.
- Add a Swift scale runner covering dense 120-day and 180-day batching, exact order and coverage, empty and oversized inputs, four-task concurrency, and error propagation.
- Add an API characterization regression proving a matching-date replacement preserves older/newer Health dates plus habits, entries, and profile.
- Compile and run the Foundation sleep reducer and transport compatibility runners with warnings as errors.
- Build the generic iOS device target with code signing disabled and strict concurrency enabled.
- Run the full Node test suite to confirm no server or dashboard regression.
- Verify documentation contains the new values and no obsolete 30/45/90-day sync instructions.

## Data Safety

- Do not edit or copy `data/health-imports.json` during implementation or review.
- Sync source to the live project with `data/`, internal work artifacts, and user-specific Xcode state excluded.
- Record the live Health file checksum, count, date range, size, and modification time before and after source sync.

## Limitations

The updated source still has to be built and run from Xcode on the physical iPhone. Apple requires the user to approve signing, local-network access, and Health read permissions on the Mac or phone.
