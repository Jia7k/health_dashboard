# Plan 1 Device Date Coverage Report

## Status

DONE

Implementation commit: `ede4faa fix: preserve requested HealthKit calendar dates`

## Root Cause and Fix

`HealthKitClient.summariesForRecentDays` collapsed sleep candidates and then built Health summaries only for the collapsed dates. An early-morning episode could correctly attribute to the previous day while removing the requested current calendar date entirely.

Added the pure `SleepRecordAttribution.align(candidates:to:calendar:)` helper. It retains the preferred collapsed candidate for each attributed requested date, returns one ascending record for every requested calendar date, and supplies a missing sleep summary when no candidate belongs to that date. `HealthKitClient` now queries activity and daily heart values with the aligned requested date.

## TDD Evidence

### RED

Added `testDateAlignmentKeepsCurrentDayWhenEarlySleepBelongsToPreviousDay` to the standalone Swift runner before adding the alignment helper.

```bash
xcrun swiftc ios-health-sync/SleepWindowAnalyzer.swift tests/SleepWindowAnalyzerTests.swift -o /private/tmp/SleepWindowAnalyzerTests
```

Result: exit `1`, expected compiler failure:

```text
type 'SleepRecordAttribution' has no member 'align'
```

### GREEN

After implementing the helper and wiring the HealthKit client:

```bash
xcrun swiftc ios-health-sync/SleepWindowAnalyzer.swift tests/SleepWindowAnalyzerTests.swift -o /private/tmp/SleepWindowAnalyzerTests
/private/tmp/SleepWindowAnalyzerTests
```

Result: compile exit `0`; runner exit `0`; `SleepWindowAnalyzerTests PASS` (`17` checks, including the device regression).

## Verification

- Focused iOS unit tests: `77` passed, `0` failed.
- Full Xcode scheme: `77` unit tests and `19` UI tests passed, `0` failed.
- Unsigned generic iPhone device build with `SWIFT_STRICT_CONCURRENCY=complete`: `BUILD SUCCEEDED`.
- Node suite: `231` passed, `0` failed.
- `git diff --check` and `git diff --cached --check`: clean before the implementation commit.

The first sandboxed `npm test` could not bind `127.0.0.1` and reported `EPERM`; the unrestricted rerun completed with all `231` tests passing.

## Files Changed

- `ios-health-sync/SleepWindowAnalyzer.swift`
- `ios-health-sync/HealthKitClient.swift`
- `tests/SleepWindowAnalyzerTests.swift`
- `.superpowers/sdd/plan1-device-date-coverage-report.md`

## Self-Review

- The inclusive 08:00 attribution and duplicate preference logic are unchanged.
- The helper filters candidates through the existing allowed-date boundary, retains deterministic collapsed selection, and uses an empty analyzer result instead of fabricating sleep data.
- The existing `1...180` clamp and both bounded-concurrency passes remain unchanged.
- Daily HealthKit queries now use the requested aligned date, rather than a candidate query-window date.
- No signing, entitlement, deployment, persistence, scoring, UI, or unrelated files changed.

## Concerns

No unresolved concerns.
