# 120-Day Health Sync Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make the iPhone companion start at 120 sync days and permit a bounded range of 1 through 180 days.

**Architecture:** Keep the existing SwiftUI state and HealthKit defensive clamp, changing both literals together. Bound each day-level HealthKit phase with a reusable four-task map, and greedily encode whole Health records into sequential request bodies no larger than 900,000 bytes. Retained Swift and Node regressions protect the scale, replacement, UI, and guide contracts.

**Tech Stack:** SwiftUI, HealthKit, Swift 6, Node.js built-in test runner, Markdown.

## Global Constraints

- Default sync range is exactly 120 days.
- Selectable and defensive maximum is exactly 180 days; minimum remains 1 day.
- Exact requested-date filtering remains unchanged.
- Encoded upload batches are at most 900,000 bytes and are sent sequentially without increasing the server's 1,048,576-byte limit.
- Sleep-query and summary-query phases each have at most four day-level tasks active; summary metric queries retain their existing concurrency.
- Earlier successful batches may remain after a later failure, and retry is safe because imports replace matching dates.
- Do not edit, reset, copy, or snapshot live `data/health-imports.json`.
- Live source sync excludes `data/`, `.superpowers/`, temporary products, and user-specific Xcode state.
- This project is not a Git repository; use before/after snapshots and independent review instead of commits.

---

### Task 1: Sync Range Contract And Implementation

**Files:**
- Create: `tests/ios-sync-config.test.mjs`
- Modify: `ios-health-sync/ContentView.swift:5`
- Modify: `ios-health-sync/ContentView.swift:22`
- Modify: `ios-health-sync/HealthKitClient.swift:34`
- Modify: `README.md`
- Modify: `ios-health-sync/README.md`

**Interfaces:**
- Consumes: existing `daysToSync` SwiftUI state and `HealthKitClient.summariesForRecentDays(_:)`.
- Produces: a 120-day launch default, a 1-through-180 day selector, and a matching 1-through-180 client clamp.

- [ ] **Step 1: Write the failing source-contract test**

Create `tests/ios-sync-config.test.mjs`:

```js
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";

const root = new URL("../", import.meta.url);

async function source(path) {
  return readFile(new URL(path, root), "utf8");
}

test("iPhone sync defaults to 120 days and is bounded at 180", async () => {
  const [contentView, healthKitClient, readme, iosReadme] = await Promise.all([
    source("ios-health-sync/ContentView.swift"),
    source("ios-health-sync/HealthKitClient.swift"),
    source("README.md"),
    source("ios-health-sync/README.md")
  ]);

  assert.match(contentView, /@State private var daysToSync = 120\.0/);
  assert.match(contentView, /in: 1\.\.\.180, step: 1/);
  assert.match(healthKitClient, /let days = max\(1, min\(count, 180\)\)/);

  const userGuides = `${readme}\n${iosReadme}`;
  assert.match(userGuides, /120 days/i);
  assert.match(userGuides, /1 to 180 days/i);
  assert.doesNotMatch(userGuides, /45-day|45 days|starts at \*\*30 days\*\*|1 to 90 days/i);
});
```

- [ ] **Step 2: Run the focused test and verify RED**

Run:

```bash
node --test tests/ios-sync-config.test.mjs
```

Expected: FAIL because `ContentView.swift` still initializes 30 days and both UI/client limits are 90.

- [ ] **Step 3: Implement the exact Swift values**

In `ios-health-sync/ContentView.swift`, use:

```swift
@State private var daysToSync = 120.0
```

and:

```swift
Stepper("\(Int(daysToSync)) days", value: $daysToSync, in: 1...180, step: 1)
```

In `ios-health-sync/HealthKitClient.swift`, use:

```swift
let days = max(1, min(count, 180))
```

- [ ] **Step 4: Update both user guides**

In `README.md` and `ios-health-sync/README.md`:

- rename the exact backfill/resync instructions from 45 days to 120 days;
- state that the companion starts at 120 and accepts 1 through 180 days;
- remove instructions to change the default 30-day value to 45;
- tell users to confirm 120 after relaunch and use a smaller range only when troubleshooting.

- [ ] **Step 5: Run the focused test and verify GREEN**

Run:

```bash
node --test tests/ios-sync-config.test.mjs
```

Expected: 1 test passed, 0 failed.

- [ ] **Step 6: Run complete verification**

Run:

```bash
npm test
```

Expected: 150 tests passed, 0 failed after the final-review replacement regression is added.

Compile and run the retained Foundation checks with `-warnings-as-errors`, then build the generic iOS device target with signing disabled and `SWIFT_STRICT_CONCURRENCY=complete`. Expected: both runners print PASS and `xcodebuild` exits 0.

- [ ] **Step 7: Review and guarded live sync**

Compare the Task 1 before-snapshot with the completed source and resolve any review findings. Record the live Health file count, date range, byte size, mtime, and SHA-256; sync source to `/Users/jiarong/Documents/habitTracker` with all global exclusions; repeat the fingerprint and require exact equality.

- [ ] **Step 8: Verify the live copy**

Run the focused configuration test and generic iOS build from `/Users/jiarong/Documents/habitTracker`. Expected: the configuration test passes and the build exits 0. Confirm the running web server remains reachable; no restart is required because no server runtime file changes.

## Completion

Report the new 120-day default and 180-day maximum, verification results, Health-data preservation evidence, and the remaining user action: rebuild and Run the updated companion from Xcode on the physical iPhone before resyncing.

## Final-Review Scale Safety Addendum

### Task 2: Bounded Health Work And Upload Transport

**Files:**
- Create: `tests/HealthSyncScaleTests.swift`
- Modify: `ios-health-sync/HealthKitClient.swift`
- Modify: `ios-health-sync/LocalWebAppClient.swift`
- Modify: `tests/api-regression.test.mjs`
- Modify: both user guides and the superseded 45-day design/plan

**Interfaces:**
- `HealthImportBatcher.encodedBatches(for:) -> [Data]` preserves every input record exactly once and in order, with `maximumBodyBytes = 900_000`.
- `BoundedTaskGroup.map(_:maximumConcurrency:operation:)` preserves successful outputs and propagates errors and cancellation.
- `LocalWebAppClient.upload(_:to:)` sends batches sequentially and returns one aggregated `HealthImportResponse`.

The Swift scale runner must be RED before these helpers exist, then compile with warnings as errors and print `HealthSyncScaleTests PASS`. The server replacement test is a characterization regression when existing behavior already passes. Focused tests, the complete 150-test Node suite, both Foundation runners, and the unsigned strict-concurrency generic iOS build form final verification.
