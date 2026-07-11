# Cozy Guild Health Dashboard Implementation Plan

> **Superseded sync-range guidance:** This plan's 45-day instructions are historical. Use the [120-Day Health Sync Implementation Plan](2026-07-11-120-day-health-sync.md) for the approved 120-day default, 180-day maximum, bounded sequential uploads, and bounded HealthKit day work.

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Turn the existing local habit tracker into the approved Cozy Guild dashboard, expand the iPhone HealthKit bridge to send sleep stages and heart metrics, and add transparent backend scoring, personal baselines, gamification, migration, and trend analysis without losing existing data.

**Architecture:** Keep the dependency-free Node/HTML/CSS/JavaScript stack. Extract pure analytics, statistics, validation, storage, and gamification modules behind a small HTTP application server, then consume one display-ready dashboard API from native browser modules. Expand the Swift HealthKit adapter with optional fields so old health records remain valid.

**Tech Stack:** Node.js ES modules, Node built-in test runner, native HTTP server, JSON files, HTML5, CSS, browser ES modules, SwiftUI, HealthKit, Xcode 26.

## Global Constraints

- Project root is `/Users/jiarong/Documents/habitTracker`.
- Never overwrite or delete `/Users/jiarong/Documents/habitTracker/data/health-imports.json` during source synchronization.
- Preserve every existing health record, browser habit, and browser completion entry.
- Keep new health fields optional; absence means missing, not zero.
- Use no database, frontend framework, cloud service, background image, decorative image, or new runtime dependency.
- Use **Recovery Context**, never “exercise clearance” or “safe to exercise.”
- Interpret resting, daily average, and sleeping heart rate only against the user's personal baseline; never use population labels.
- The disclosed aortic valve regurgitation changes heart-rate wording only. It does not change sleep, activity, quest, XP, or level calculations.
- Award XP only for intentional quest completion, never for health measurements.
- Treat Apple Watch sleep stages as wearable estimates and exclude stage percentages from Sleep Score points.
- Keep the app usable with total-sleep-only legacy records and while the 28-day baseline is calibrating.
- Use 44px minimum touch targets, visible focus states, reduced-motion support, and WCAG AA text contrast.
- The folder is not currently a Git repository. Do not initialize Git. Conditional commit steps are skipped unless the user creates a repository first.

## File Map

### Server

- Create `lib/app-server.mjs`: HTTP server factory and route dispatch.
- Create `lib/storage.mjs`: JSON reads and atomic writes.
- Create `lib/validation.mjs`: API and persisted-record normalization.
- Create `lib/statistics.mjs`: robust baselines, ranking, Spearman correlation, and deterministic bootstrap intervals.
- Create `lib/health-analysis.mjs`: Sleep Score, SRI, continuity, personal heart baselines, Recovery Context, and associations.
- Create `lib/gamification.mjs`: XP, levels, board bonuses, and streaks.
- Modify `server.mjs`: process entrypoint only.
- Modify `package.json`: test scripts.

### Browser

- Modify `public/index.html`: approved semantic dashboard shell and five views.
- Modify `public/styles.css`: Cozy Guild tokens, responsive layout, charts, states, and accessibility.
- Modify `public/app.js`: application entrypoint and event wiring.
- Create `public/js/api.js`: HTTP client and error normalization.
- Create `public/js/format.js`: date, number, duration, and safe-text formatting.
- Create `public/js/views.js`: view renderers with safe DOM construction.

### iPhone

- Modify `ios-health-sync/HealthSummary.swift`: optional sleep-stage, interval, heart-rate, and HRV fields.
- Create `ios-health-sync/SleepWindowAnalyzer.swift`: pure sleep-source selection and episode reduction.
- Modify `ios-health-sync/HealthKitClient.swift`: new queries and wake-date windows.
- Modify `ios-health-sync/HabitHealthSync.xcodeproj/project.pbxproj`: compile the new Swift source.

### Tests And Documentation

- Create `tests/helpers.mjs`: temporary server and fixture helpers.
- Create `tests/api-regression.test.mjs`.
- Create `tests/storage-validation.test.mjs`.
- Create `tests/statistics.test.mjs`.
- Create `tests/health-analysis.test.mjs`.
- Create `tests/gamification.test.mjs`.
- Create `tests/dashboard-api.test.mjs`.
- Create `tests/frontend-format.test.mjs`.
- Create `tests/SleepWindowAnalyzerTests.swift`.
- Modify `README.md` and `ios-health-sync/README.md`.

---

### Task 1: Protect Existing API Behavior With A Test Harness

**Files:**
- Create: `lib/app-server.mjs`
- Create: `tests/helpers.mjs`
- Create: `tests/api-regression.test.mjs`
- Modify: `server.mjs`
- Modify: `package.json`

**Interfaces:**
- Produces: `createAppServer({ publicDir, dataDir, now }) -> http.Server`
- Produces: `startTestServer({ seedHealthRecords }) -> { baseUrl, dataDir, close }`
- Preserves: `GET /api/health/schema`, `GET /api/health/summary`, and `POST /api/health/import`

- [ ] **Step 1: Add the Node test script**

Change `package.json` scripts to:

```json
{
  "start": "node server.mjs",
  "start:lan": "HOST=0.0.0.0 node server.mjs",
  "test": "node --test tests/*.test.mjs",
  "test:watch": "node --test --watch tests/*.test.mjs"
}
```

- [ ] **Step 2: Write the failing API regression test**

Create `tests/api-regression.test.mjs` with tests that start on port `0`, post this legacy record, and read it back unchanged:

```js
import test from "node:test";
import assert from "node:assert/strict";
import { startTestServer } from "./helpers.mjs";

test("legacy health import remains compatible", async (t) => {
  const app = await startTestServer();
  t.after(app.close);

  const record = {
    date: "2026-07-10",
    sleepMinutes: 407,
    steps: 6115,
    exerciseMinutes: 13,
    activeEnergy: 466,
    restingHeartRate: 80,
    source: "healthkit"
  };

  const imported = await fetch(`${app.baseUrl}/api/health/import`, {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ records: [record] })
  });
  assert.equal(imported.status, 200);

  const summary = await fetch(`${app.baseUrl}/api/health/summary?days=365`).then((response) => response.json());
  assert.equal(summary.records.length, 1);
  assert.equal(summary.records[0].date, record.date);
  assert.equal(summary.records[0].sleepMinutes, record.sleepMinutes);
  assert.equal(summary.records[0].source, "healthkit");
});

test("health schema remains discoverable", async (t) => {
  const app = await startTestServer();
  t.after(app.close);
  const response = await fetch(`${app.baseUrl}/api/health/schema`);
  assert.equal(response.status, 200);
  const schema = await response.json();
  assert.equal(schema.date, "YYYY-MM-DD");
});
```

- [ ] **Step 3: Run the test and verify it fails**

Run: `cd /Users/jiarong/Documents/habitTracker && npm test`

Expected: FAIL because `tests/helpers.mjs` and `lib/app-server.mjs` do not exist.

- [ ] **Step 4: Extract the server factory and add the helper**

Move request handling from `server.mjs` into `lib/app-server.mjs` and export:

```js
export function createAppServer({ publicDir, dataDir, now = () => new Date() }) {
  return createServer((req, res) => handleRequest(req, res, { publicDir, dataDir, now }));
}
```

Keep `server.mjs` as the entrypoint that resolves project paths, calls `createAppServer`, listens on `HOST`/`PORT`, and prints the current local/LAN URLs.

Create `tests/helpers.mjs` using `mkdtemp`, `tmpdir`, and `server.listen(0, "127.0.0.1")`. Its `close` function must close the server and remove only the temporary test directory.

- [ ] **Step 5: Run regression tests**

Run: `cd /Users/jiarong/Documents/habitTracker && npm test`

Expected: 2 tests pass; production data remains untouched.

- [ ] **Step 6: Conditional commit checkpoint**

If the project has become a Git repository, commit `feat: add server regression harness`. Otherwise skip the commit without initializing Git.

---

### Task 2: Add Atomic Storage And Extended Health Validation

**Files:**
- Create: `lib/storage.mjs`
- Create: `lib/validation.mjs`
- Create: `tests/storage-validation.test.mjs`
- Modify: `lib/app-server.mjs`

**Interfaces:**
- Produces: `readJson(filePath, fallback) -> Promise<unknown>`
- Produces: `writeJsonAtomic(filePath, value) -> Promise<void>`
- Produces: `normalizeHealthRecord(input, { now }) -> HealthRecord`
- Consumes: `createAppServer` from Task 1

- [ ] **Step 1: Write failing storage and validation tests**

Create tests covering legacy fields, optional missing values, sleep-segment stages, malformed timestamps, and atomic replacement:

```js
test("missing optional heart and stage metrics stay null", () => {
  const result = normalizeHealthRecord({
    date: "2026-07-10",
    sleepMinutes: 407,
    steps: 6115,
    source: "healthkit"
  }, { now: () => new Date("2026-07-11T00:00:00Z") });
  assert.equal(result.restingHeartRate, null);
  assert.equal(result.averageHeartRate, null);
  assert.equal(result.sleepingHeartRate, null);
  assert.equal(result.coreSleepMinutes, null);
  assert.deepEqual(result.sleepSegments, []);
});

test("valid sleep segments are normalized", () => {
  const result = normalizeHealthRecord({
    date: "2026-07-10",
    sleepMinutes: 60,
    sleepSegments: [{
      start: "2026-07-10T00:00:00+08:00",
      end: "2026-07-10T01:00:00+08:00",
      stage: "core"
    }]
  });
  assert.equal(result.sleepSegments[0].stage, "core");
});
```

Add a file test that writes `[1]`, replaces it with `[2]`, reads `[2]`, and confirms no `.tmp` sibling remains.

- [ ] **Step 2: Run the focused test and verify it fails**

Run: `cd /Users/jiarong/Documents/habitTracker && node --test tests/storage-validation.test.mjs`

Expected: FAIL because the modules do not exist.

- [ ] **Step 3: Implement storage and validation**

`writeJsonAtomic` must create the parent directory, write to a same-directory temporary filename, then call `rename` so readers never observe partial JSON.

`normalizeHealthRecord` must accept the existing fields and these optional fields:

```js
const optionalMetricRanges = {
  mainSleepMinutes: [0, 1440],
  napMinutes: [0, 1440],
  inBedMinutes: [0, 1440],
  awakeMinutes: [0, 1440],
  coreSleepMinutes: [0, 1440],
  deepSleepMinutes: [0, 1440],
  remSleepMinutes: [0, 1440],
  unspecifiedSleepMinutes: [0, 1440],
  longAwakenings: [0, 100],
  restingHeartRate: [20, 220],
  averageHeartRate: [20, 240],
  sleepingHeartRate: [20, 220],
  heartRateVariabilitySDNN: [1, 500]
};

const sleepStages = new Set(["inBed", "awake", "core", "deep", "rem", "unspecified"]);
```

Return `null` when an optional metric is absent. Reject more than 1,000 segments, unknown stage names, invalid timestamps, or segments whose end is not after start.

- [ ] **Step 4: Replace direct JSON writes in the health routes**

Use `readJson` and `writeJsonAtomic` in `lib/app-server.mjs`. Preserve date de-duplication and chronological sorting.

- [ ] **Step 5: Run all tests**

Run: `cd /Users/jiarong/Documents/habitTracker && npm test`

Expected: storage, validation, and regression tests pass.

- [ ] **Step 6: Conditional commit checkpoint**

If Git exists, commit `feat: validate extended health records safely`.

---

### Task 3: Implement Deterministic Statistical Primitives

**Files:**
- Create: `lib/statistics.mjs`
- Create: `tests/statistics.test.mjs`

**Interfaces:**
- Produces: `median(values) -> number`
- Produces: `medianAbsoluteDeviation(values) -> number`
- Produces: `robustZScore(value, values) -> number | null`
- Produces: `spearmanCorrelation(xs, ys) -> number | null`
- Produces: `bootstrapSpearman(pairs, { iterations, seed }) -> { low, high } | null`

- [ ] **Step 1: Write failing tests for exact statistics**

```js
test("median and MAD are deterministic", () => {
  assert.equal(median([4, 1, 3, 2]), 2.5);
  assert.equal(medianAbsoluteDeviation([1, 1, 2, 2, 4]), 1);
});

test("robust z score uses scaled MAD", () => {
  const result = robustZScore(3, [1, 1, 2, 2, 4]);
  assert.ok(Math.abs(result - 0.67449) < 0.0001);
  assert.equal(robustZScore(2, [2, 2, 2]), null);
});

test("Spearman detects inverse ranking", () => {
  assert.equal(spearmanCorrelation([1, 2, 3, 4], [4, 3, 2, 1]), -1);
});

test("bootstrap interval is repeatable", () => {
  const pairs = [[1, 2], [2, 4], [3, 6], [4, 8], [5, 10]];
  const first = bootstrapSpearman(pairs, { iterations: 500, seed: 42 });
  const second = bootstrapSpearman(pairs, { iterations: 500, seed: 42 });
  assert.deepEqual(first, second);
  assert.equal(first.low, 1);
  assert.equal(first.high, 1);
});
```

- [ ] **Step 2: Run and verify failure**

Run: `cd /Users/jiarong/Documents/habitTracker && node --test tests/statistics.test.mjs`

Expected: FAIL because `lib/statistics.mjs` does not exist.

- [ ] **Step 3: Implement pure statistics**

Use average ranks for tied values. Spearman is Pearson correlation of those ranks. Use a local seeded `mulberry32` generator for bootstrap resampling, sort valid bootstrap correlations, and select 2.5th/97.5th percentile indices. Return `null` for fewer than three valid pairs or zero variance.

- [ ] **Step 4: Run focused and complete tests**

Run: `cd /Users/jiarong/Documents/habitTracker && node --test tests/statistics.test.mjs`

Expected: 4 tests pass.

Run: `cd /Users/jiarong/Documents/habitTracker && npm test`

Expected: all tests pass.

- [ ] **Step 5: Conditional commit checkpoint**

If Git exists, commit `feat: add deterministic health statistics`.

---

### Task 4: Implement Sleep Intervals, SRI, And Sleep Score

**Files:**
- Create: `lib/health-analysis.mjs`
- Create: `tests/health-analysis.test.mjs`

**Interfaces:**
- Produces: `computeSleepRegularityIndex(records, endDate) -> number | null`
- Produces: `computeSleepScore(record, history, { sleepTargetMinutes }) -> SleepScoreResult`
- Produces: `sleepScoreLabel(score) -> "Very Low" | "Low" | "OK" | "High" | "Very High"`
- Consumes: normalized health records and statistics utilities

- [ ] **Step 1: Write failing Sleep Score tests**

Use 14 records with identical `23:00` to `07:00` main sleep intervals and detailed segments. Assert:

```js
assert.equal(computeSleepRegularityIndex(records, "2026-07-14"), 100);

const result = computeSleepScore({
  date: "2026-07-14",
  mainSleepMinutes: 432,
  sleepStart: "2026-07-13T23:00:00+08:00",
  sleepEnd: "2026-07-14T07:00:00+08:00",
  longAwakenings: 1,
  sleepSegments: detailedSegments
}, records, { sleepTargetMinutes: 480 });

assert.equal(result.components.duration.points, 45);
assert.equal(result.components.regularity.points, 30);
assert.ok(Math.abs(result.components.continuity.efficiencyPoints - 9.6) < 0.01);
assert.equal(result.components.continuity.awakeningPoints, 6);
assert.equal(result.coverage, 100);
```

Add a duration-only record and assert a rescaled score of `87.5`, coverage `50`, and no invented continuity or regularity values.

- [ ] **Step 2: Run and verify failure**

Run: `cd /Users/jiarong/Documents/habitTracker && node --test tests/health-analysis.test.mjs`

Expected: FAIL because sleep analysis functions do not exist.

- [ ] **Step 3: Implement minute-state SRI**

For each valid sleep interval in the previous 14 days, mark minute buckets as asleep; unmarked valid minutes are awake. Compare each bucket with the bucket exactly 1,440 minutes later. SRI is `100 * matchingPairs / validPairs`. Require seven valid day pairs.

- [ ] **Step 4: Implement Sleep Score components**

Use these exact formulas:

```js
const durationPoints = 50 * clamp(mainSleepMinutes / sleepTargetMinutes, 0, 1);
const regularityPoints = sri === null ? null : 30 * sri / 100;
const efficiency = mainSleepMinutes / sessionMinutes;
const efficiencyPoints = 12 * clamp((efficiency - 0.70) / 0.25, 0, 1);
const awakeningPoints = 8 * clamp(1 - longAwakenings / 4, 0, 1);
```

Compute the final score as available points divided by available maximum points, multiplied by 100. Return component values, coverage, label, and the disclaimer `Wearable estimate, not a medical assessment.`

- [ ] **Step 5: Run score tests**

Run: `cd /Users/jiarong/Documents/habitTracker && node --test tests/health-analysis.test.mjs`

Expected: all sleep tests pass.

- [ ] **Step 6: Conditional commit checkpoint**

If Git exists, commit `feat: add transparent sleep scoring`.

---

### Task 5: Add Personal Heart Baselines And Recovery Context

**Files:**
- Modify: `lib/health-analysis.mjs`
- Modify: `tests/health-analysis.test.mjs`

**Interfaces:**
- Produces: `buildPersonalBaseline(records, field, date) -> BaselineResult | null`
- Produces: `describeBaselineDeviation(value, baseline) -> string`
- Produces: `computeRecoveryContext(record, history, sleepScore) -> RecoveryResult`
- Preserves: heart values are personal-trend-only; only resting HR and HRV contribute points

- [ ] **Step 1: Write failing baseline tests**

Create 28 dated records and assert:

```js
const baseline = buildPersonalBaseline(records, "restingHeartRate", "2026-07-29");
assert.equal(baseline.sampleCount, 28);
assert.equal(baseline.windowDays, 28);
assert.match(describeBaselineDeviation(80, baseline), /baseline/);
assert.doesNotMatch(describeBaselineDeviation(80, baseline), /normal|healthy|danger|safe/i);
```

Add tests for fewer than 14 valid observations, zero MAD, one large outlier, and missing `averageHeartRate`/`sleepingHeartRate`.

- [ ] **Step 2: Write failing Recovery Context tests**

Assert that 27 calendar days returns `{ status: "calibrating", daysCollected: 27, daysRequired: 28 }`. For 28 days, assert the configured weights and that missing HRV reweights remaining components instead of inserting zero.

- [ ] **Step 3: Run and verify failure**

Run: `cd /Users/jiarong/Documents/habitTracker && node --test tests/health-analysis.test.mjs`

Expected: FAIL on missing baseline and recovery functions.

- [ ] **Step 4: Implement robust personal baselines**

Use the previous 28 dated values, median, MAD, and:

```js
const robustZ = (value - median) / (1.4826 * mad);
const hrvPoints = clamp(50 + 20 * robustZ, 0, 100);
const restingHeartRatePoints = clamp(50 - 20 * robustZ, 0, 100);
```

Daily average and sleeping heart rate return baseline data and neutral copy only. They must never enter Recovery Context a second time.

- [ ] **Step 5: Implement activity and confidence**

```js
const loadDeviation = mean([
  Math.max(exerciseZ ?? 0, 0),
  Math.max(activeEnergyZ ?? 0, 0)
]);
const activityPoints = clamp(75 - 20 * loadDeviation, 25, 75);
```

Recovery weights are Sleep Score `50`, HRV `20`, resting HR `15`, and activity `15`. Reweight available components to 100. Confidence is available weight multiplied by baseline maturity; label `<60` Low, `60-84` Medium, and `>=85` High.

- [ ] **Step 6: Run health-analysis tests**

Run: `cd /Users/jiarong/Documents/habitTracker && node --test tests/health-analysis.test.mjs`

Expected: Sleep Score, baseline, wording, calibration, and recovery tests pass.

- [ ] **Step 7: Conditional commit checkpoint**

If Git exists, commit `feat: add personal recovery context`.

---

### Task 6: Add Server-Side Quests, XP, Levels, And Migration

**Files:**
- Create: `lib/gamification.mjs`
- Create: `tests/gamification.test.mjs`
- Modify: `lib/validation.mjs`
- Modify: `lib/storage.mjs`

**Interfaces:**
- Produces: `normalizeHabit(input) -> Habit`
- Produces: `normalizeHabitEntry(input) -> HabitEntry`
- Produces: `calculateProgress(habits, entries, activeDate) -> Progress`
- Produces: `streakForHabit(entries, habitId, activeDate) -> { current, best }`

Use these persisted shapes:

```js
const habit = {
  id: "morning-walk",
  name: "Morning walk",
  category: "Movement",
  active: true,
  createdAt: "2026-07-11T00:00:00.000Z",
  archivedAt: null
};

const entry = {
  date: "2026-07-11",
  completedHabitIds: ["morning-walk"],
  activeHabitIds: ["morning-walk", "hydrate"]
};
```

- [ ] **Step 1: Write failing gamification tests**

Test 25 XP per completion, 25 XP full-board bonus, no duplicate XP, undo removal, 1,500 XP per level, current streak, and best streak:

```js
const progress = calculateProgress(habits, entries, "2026-07-11");
assert.equal(progress.totalXP, 75);
assert.equal(progress.level, 1);
assert.equal(progress.xpIntoLevel, 75);
assert.equal(progress.xpToNextLevel, 1425);
```

- [ ] **Step 2: Run and verify failure**

Run: `cd /Users/jiarong/Documents/habitTracker && node --test tests/gamification.test.mjs`

Expected: FAIL because `lib/gamification.mjs` does not exist.

- [ ] **Step 3: Implement deterministic progress**

Calculate XP from unique IDs intersecting each entry's `activeHabitIds`. Grant the board bonus only when the nonempty active set is fully complete. Compute:

```js
const level = Math.floor(totalXP / 1500) + 1;
const xpIntoLevel = totalXP % 1500;
const xpToNextLevel = 1500 - xpIntoLevel;
```

Rank titles are `Newcomer` for levels 1-4, `Steady Pathfinder` for 5-9, `Guild Keeper` for 10-14, and `Master of Rhythm` for 15+.

- [ ] **Step 4: Implement browser-state conversion**

Add `convertLegacyBrowserState({ habits, entries })` that preserves habit IDs and converts each date's truthy completion map into the new entry shape. Snapshot all unarchived imported habit IDs as `activeHabitIds` for historical dates.

- [ ] **Step 5: Run all gamification tests**

Run: `cd /Users/jiarong/Documents/habitTracker && node --test tests/gamification.test.mjs`

Expected: all gamification and migration tests pass.

- [ ] **Step 6: Conditional commit checkpoint**

If Git exists, commit `feat: add quest progression and migration`.

---

### Task 7: Build Dashboard, Quest, Profile, And Analysis APIs

**Files:**
- Create: `tests/dashboard-api.test.mjs`
- Modify: `lib/app-server.mjs`
- Modify: `lib/health-analysis.mjs`
- Modify: `lib/validation.mjs`

**Interfaces:**
- Produces: `GET /api/dashboard?date=YYYY-MM-DD&days=60`
- Produces: `GET|POST /api/habits`
- Produces: `PATCH /api/habits/:id`
- Produces: `PUT /api/completions/:date/:habitId`
- Produces: `POST /api/migrations/browser-state`
- Produces: `GET /api/health/analysis?days=60`
- Produces: `GET|PATCH /api/profile`
- Produces: `GET /api/export`
- Produces: `POST /api/reset`

- [ ] **Step 1: Write failing route tests**

Use a temporary data directory. Test that browser migration succeeds once, a second migration returns `409`, quest completion is idempotent, profile targets clamp to `420-540`, export contains health/habits/entries/profile, reset rejects an incorrect confirmation phrase, and dashboard output contains:

```js
assert.deepEqual(Object.keys(payload).sort(), [
  "activeDate",
  "analysis",
  "health",
  "insights",
  "profile",
  "progress",
  "quests",
  "sync",
  "trends"
]);
```

- [ ] **Step 2: Add association tests before implementation**

Create 27 paired days and assert no relationship is emitted. Add a 28th monotonic pair and assert the result includes `sampleCount: 28`, `rho`, `confidenceInterval`, and the word `associated`, never `caused`.

- [ ] **Step 3: Run and verify failure**

Run: `cd /Users/jiarong/Documents/habitTracker && node --test tests/dashboard-api.test.mjs`

Expected: FAIL with route-not-found responses.

- [ ] **Step 4: Implement route persistence**

Use `data/habits.json`, `data/habit-entries.json`, and `data/profile.json`. Default profile:

```js
{
  "sleepTargetMinutes": 480,
  "heartContext": "personal-baseline-only",
  "browserMigrationCompleted": false
}
```

Completion updates must snapshot current active habit IDs. All writes use `writeJsonAtomic`.

`GET /api/export` returns one JSON object with `exportedAt`, `healthRecords`, `habits`, `entries`, and `profile`. `POST /api/reset` accepts only `{ "scope": "quests", "confirmation": "RESET QUESTS" }` or `{ "scope": "all", "confirmation": "RESET ALL DATA" }`. Quest reset preserves Health imports; all-data reset clears the four JSON data files only after exact confirmation.

- [ ] **Step 5: Implement predeclared associations**

Compute only the five relationships listed in the design spec. Require 28 paired dates, use Spearman correlation and 1,000 deterministic bootstrap iterations, and emit an insight only when the 95% interval excludes zero. Otherwise return `No clear pattern yet.`

- [ ] **Step 6: Implement the aggregate dashboard response**

Return selected-date health, scores, coverage, progress, quests, 60-day trend rows, up to three insights, profile, and latest `importedAt`. Keep all old health endpoints working.

- [ ] **Step 7: Run API tests and full suite**

Run: `cd /Users/jiarong/Documents/habitTracker && node --test tests/dashboard-api.test.mjs`

Expected: dashboard route tests pass.

Run: `cd /Users/jiarong/Documents/habitTracker && npm test`

Expected: all tests pass.

- [ ] **Step 8: Conditional commit checkpoint**

If Git exists, commit `feat: expose guild dashboard APIs`.

---

### Task 8: Expand The iPhone HealthKit Bridge

**Files:**
- Modify: `ios-health-sync/HealthSummary.swift`
- Create: `ios-health-sync/SleepWindowAnalyzer.swift`
- Create: `tests/SleepWindowAnalyzerTests.swift`
- Modify: `ios-health-sync/HealthKitClient.swift`
- Modify: `ios-health-sync/HabitHealthSync.xcodeproj/project.pbxproj`

**Interfaces:**
- Produces: Codable `SleepSegment`
- Produces: `RawSleepSample(stage:start:end:sourceIdentifier:)`
- Produces: `SleepWindowAnalyzer.analyze(samples:targetDate:calendar:) -> SleepWindowSummary`
- Produces: optional `mainSleepMinutes`, stage totals, sleep timestamps, heart-rate summaries, and HRV SDNN on `HealthSummary`
- Consumes: existing `LocalWebAppClient` import payload

- [ ] **Step 1: Add Codable transport models**

Add these declarations and optional fields so decoding legacy server records still works:

```swift
struct SleepSegment: Codable, Equatable {
    let start: String
    let end: String
    let stage: String
}

struct HealthSummary: Codable, Identifiable {
    let date: String
    let sleepMinutes: Int
    let mainSleepMinutes: Int?
    let napMinutes: Int?
    let inBedMinutes: Int?
    let awakeMinutes: Int?
    let coreSleepMinutes: Int?
    let deepSleepMinutes: Int?
    let remSleepMinutes: Int?
    let unspecifiedSleepMinutes: Int?
    let sleepStart: String?
    let sleepEnd: String?
    let longAwakenings: Int?
    let sleepSegments: [SleepSegment]?
    let steps: Int
    let exerciseMinutes: Int
    let activeEnergy: Int
    let restingHeartRate: Int?
    let averageHeartRate: Int?
    let sleepingHeartRate: Int?
    let heartRateVariabilitySDNN: Double?
    let source: String
    var id: String { date }
}
```

- [ ] **Step 2: Write a failing Foundation-only sleep reducer test**

Create `tests/SleepWindowAnalyzerTests.swift` with an `@main` runner. Feed it two overlapping sources: a Watch source with Core/Deep/REM segments from 23:00 to 06:00 and a phone source with one unspecified segment over the same interval. Add a separate 30-minute afternoon episode. Assert the Watch source wins, main sleep is 420 minutes, nap sleep is 30 minutes, and totals are not doubled.

Compile it with:

```bash
xcrun swiftc /Users/jiarong/Documents/habitTracker/ios-health-sync/SleepWindowAnalyzer.swift /Users/jiarong/Documents/habitTracker/tests/SleepWindowAnalyzerTests.swift -o /private/tmp/SleepWindowAnalyzerTests
```

Expected: FAIL because `SleepWindowAnalyzer.swift` does not exist.

- [ ] **Step 3: Run an app build and capture the expected compile failure**

Run:

```bash
xcodebuild -project /Users/jiarong/Documents/habitTracker/ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath /private/tmp/HabitHealthSyncPlanBuild build CODE_SIGNING_ALLOWED=NO
```

Expected: FAIL because existing `HealthSummary` initializers do not provide the new fields.

- [ ] **Step 4: Implement pure sleep-window reduction**

`SleepWindowAnalyzer` accepts Foundation-only samples containing stage, start, end, and source identifier. It must:

- Group samples by source.
- Select the source with greatest non-overlapping detailed asleep coverage.
- Group asleep segments into episodes separated by more than 90 minutes.
- Select the longest episode as main sleep.
- Count additional episodes of at least 20 minutes as naps.
- Count awake segments of at least five minutes inside main-sleep bounds.
- Return totals and ISO-8601 segments without summing overlapping sources.

Use these exact public types so the test runner and HealthKit adapter share one reducer:

```swift
struct RawSleepSample: Equatable {
    let stage: String
    let start: Date
    let end: Date
    let sourceIdentifier: String
}

struct SleepWindowSummary: Equatable {
    let selectedSourceIdentifier: String?
    let sleepMinutes: Int
    let mainSleepMinutes: Int
    let napMinutes: Int
    let inBedMinutes: Int?
    let awakeMinutes: Int
    let coreSleepMinutes: Int
    let deepSleepMinutes: Int
    let remSleepMinutes: Int
    let unspecifiedSleepMinutes: Int
    let sleepStart: Date?
    let sleepEnd: Date?
    let longAwakenings: Int
    let segments: [RawSleepSample]
}

enum SleepWindowAnalyzer {
    static func analyze(samples: [RawSleepSample], targetDate: Date, calendar: Calendar) -> SleepWindowSummary
}
```

- [ ] **Step 5: Compile and run the reducer test**

Run the `xcrun swiftc` command above, then run `/private/tmp/SleepWindowAnalyzerTests`.

Expected: the executable prints `SleepWindowAnalyzerTests PASS`.

- [ ] **Step 6: Add HealthKit read types and queries**

Add `.heartRate` and `.heartRateVariabilitySDNN` to authorization. Query sleep from 18:00 on the previous day to 18:00 on the target date. Map HealthKit values to `inBed`, `awake`, `core`, `deep`, `rem`, and `unspecified`.

Calculate daily average heart rate over the calendar day. Calculate sleeping heart rate and HRV as medians of samples overlapping the main-sleep interval. Return `nil` for no-data results.

- [ ] **Step 7: Add the new Swift file to the Xcode target**

Update `project.pbxproj` file reference, Sources build phase entry, and group entry for `SleepWindowAnalyzer.swift`.

- [ ] **Step 8: Build the device target**

Run the same `xcodebuild` command.

Expected: `** BUILD SUCCEEDED **` with no new deprecation warnings from sleep-stage APIs.

- [ ] **Step 9: Verify JSON compatibility against the local server**

Start the server in LAN mode, use the iPhone app's `Test server connection`, then sync 45 days. Expected server result: imported records include optional stage/heart fields; records without those fields remain readable.

- [ ] **Step 10: Conditional commit checkpoint**

If Git exists, commit `feat: sync sleep stages and heart trends`.

---

### Task 9: Add Browser API, Migration, And Formatting Modules

**Files:**
- Create: `public/js/api.js`
- Create: `public/js/format.js`
- Create: `tests/frontend-format.test.mjs`
- Modify: `public/app.js`

**Interfaces:**
- Produces: `api.getDashboard(date)`, `api.migrateBrowserState(payload)`, `api.setCompletion(date, habitId, completed)`, `api.createHabit(input)`, `api.updateHabit(id, patch)`, `api.updateProfile(patch)`
- Produces: `formatDuration`, `formatNumber`, `formatDateLabel`, `escapeText`

- [ ] **Step 1: Write failing formatter tests**

```js
test("formats health values without inventing missing data", () => {
  assert.equal(formatDuration(407), "6h 47m");
  assert.equal(formatDuration(null), "No data");
  assert.equal(formatNumber(6115), "6,115");
});

test("escapes habit text", () => {
  assert.equal(escapeText("<script>"), "&lt;script&gt;");
});
```

- [ ] **Step 2: Run and verify failure**

Run: `cd /Users/jiarong/Documents/habitTracker && node --test tests/frontend-format.test.mjs`

Expected: FAIL because `public/js/format.js` does not exist.

- [ ] **Step 3: Implement formatters and API errors**

`request` must throw an `ApiError` containing `status` and the server's JSON `error` message. Formatters must accept `null` without coercing it to zero.

- [ ] **Step 4: Implement one-time browser migration**

On startup, read the existing keys:

```js
const storageKeys = {
  habits: "habit-health-tracker:habits",
  entries: "habit-health-tracker:entries",
  migration: "habit-health-tracker:server-migration-v1",
  dashboardCache: "habit-health-tracker:dashboard-cache-v1"
};
```

If no migration marker exists, POST current habits and entries. Set the marker only after a successful response or a `409` indicating the server already has data. Do not delete old local-storage values.

After every successful dashboard fetch, cache the payload. If the initial fetch fails, render the cache with a visible `Cached` status; never overwrite a newer cache with an error response.

- [ ] **Step 5: Run formatter and backend tests**

Run: `cd /Users/jiarong/Documents/habitTracker && npm test`

Expected: all tests pass.

- [ ] **Step 6: Conditional commit checkpoint**

If Git exists, commit `feat: add dashboard client and safe migration`.

---

### Task 10: Build The Approved Cozy Guild Interface

**Files:**
- Modify: `public/index.html`
- Modify: `public/styles.css`
- Modify: `public/app.js`
- Create: `public/js/views.js`

**Interfaces:**
- Consumes: display-ready dashboard payload from Task 7
- Produces: Today, Quests, Sleep, Trends, and Settings views

- [ ] **Step 1: Replace the HTML shell with semantic regions**

Create one application shell containing:

- `aside.guild-rail` with five text navigation buttons.
- `nav.mobile-tabs` with the same five destinations.
- `header.guild-topbar` with date navigation, title, sync state, and rank progress.
- `main#viewRoot` as the active-view mount point.
- `dialog#habitDialog` for add/edit quest.
- `div#toastRegion` with `aria-live="polite"`.

Use symbol controls `‹`, `›`, `+`, and `×` with `aria-label` and `title` instead of text-filled directional buttons.

- [ ] **Step 2: Implement safe view renderers**

Export these functions from `public/js/views.js`:

```js
export function renderToday(root, dashboard, handlers) {}
export function renderQuests(root, dashboard, handlers) {}
export function renderSleep(root, dashboard) {}
export function renderTrends(root, dashboard) {}
export function renderSettings(root, dashboard, handlers) {}
```

Build user-authored habit names with `textContent`, not raw HTML. Each quest completion control exposes `aria-pressed` and a 44px hit area. Sleep Score and Recovery Context include component lists and coverage/confidence text next to the ring.

- [ ] **Step 3: Implement event flow**

`public/app.js` keeps `activeView`, `activeDate`, and `dashboard`. Every mutation awaits the API, refreshes the dashboard, and restores focus to the triggering control. On failure, keep the previous dashboard and show a toast.

Settings provides `Export local data`, `Reset quests`, and `Reset all data`. Export creates a JSON Blob from `/api/export`. Each reset opens a confirmation dialog and sends the exact server phrase only after the user confirms; the browser never calls reset during startup or migration.

- [ ] **Step 4: Implement Cozy Guild CSS tokens and layout**

Use these root tokens:

```css
:root {
  --bg: #f5f1fa;
  --rail: #292238;
  --rail-active: #40354f;
  --surface: #ffffff;
  --surface-soft: #fbf9fd;
  --ink: #2c2535;
  --muted: #756a82;
  --line: #ded5e7;
  --violet: #7b4fc2;
  --gold: #efb654;
  --coral: #ef8e72;
  --green: #66bf99;
  --blue: #78afc7;
  --danger: #ad3f4f;
  --radius: 8px;
}
```

Desktop grid is `150px minmax(0, 1fr)`. At `760px`, hide the rail, reserve space for the fixed bottom tabs, and collapse dashboard columns. At `520px`, use two-column health stats and one-column score/sleep layouts. Do not use CSS background images.

- [ ] **Step 5: Implement charts without canvas dependencies**

Use semantic HTML/CSS bars for 14/28/60-day rhythm charts. Each bar has an accessible date/value label and a hover/focus tooltip. Stage timelines use proportional flex segments with text legend; no stage contributes to score points.

- [ ] **Step 6: Add state styling and accessibility**

Implement loading skeleton dimensions, empty states, cached/offline status, calibration progress, low/medium/high confidence badges, focus-visible outlines, and `@media (prefers-reduced-motion: reduce)`.

- [ ] **Step 7: Manually exercise core workflows**

At `http://127.0.0.1:3000` verify date changes, all five views, quest add/edit/archive, completion/undo, XP update, settings target clamp, sync refresh, and no-data display.

- [ ] **Step 8: Conditional commit checkpoint**

If Git exists, commit `feat: build cozy guild dashboard`.

---

### Task 11: End-To-End Verification And Documentation

**Files:**
- Modify: `README.md`
- Modify: `ios-health-sync/README.md`

**Interfaces:**
- Verifies every task as one local workflow

- [ ] **Step 1: Run the complete Node suite**

Run: `cd /Users/jiarong/Documents/habitTracker && npm test`

Expected: every test passes with zero unhandled rejections.

- [ ] **Step 2: Build the iPhone app**

Run:

```bash
xcodebuild -project /Users/jiarong/Documents/habitTracker/ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath /private/tmp/HabitHealthSyncFinalBuild build CODE_SIGNING_ALLOWED=NO
```

Expected: `** BUILD SUCCEEDED **`.

- [ ] **Step 3: Verify legacy data preservation**

Before and after the build, compare the count and dates in `data/health-imports.json`. Expected: all original dates remain; new syncs replace only matching dates and add optional fields.

- [ ] **Step 4: Verify API output**

Run the LAN server and request:

```text
GET http://127.0.0.1:3000/api/health/schema
GET http://127.0.0.1:3000/api/dashboard?date=2026-07-10&days=60
GET http://127.0.0.1:3000/api/health/analysis?days=60
```

Expected: JSON responses, no `NaN`, no `undefined`, legacy records marked partial, and Recovery Context marked calibrating until enough history exists.

- [ ] **Step 5: Run browser visual verification**

Use the in-app browser at desktop `1440x900`, tablet `820x1180`, and mobile `390x844`. Capture screenshots for Today, Sleep, and Quests at each relevant breakpoint. Confirm no overlap, clipping, horizontal page scroll, blank charts, or illegible contrast.

- [ ] **Step 6: Verify keyboard and reduced motion**

Tab through navigation, date controls, quests, dialog, and settings. Enable reduced motion and confirm XP/score animations become static while state changes remain visible.

- [ ] **Step 7: Update documentation**

Document:

- `npm start` and `npm run start:lan`.
- The new server-side habit migration.
- Sleep Score formula and coverage.
- Recovery Context calibration and personal heart baselines.
- Sleep-stage and HRV permissions.
- The wellness-only, non-diagnostic limitation.
- The exact iPhone resync step required to backfill new fields.

- [ ] **Step 8: Start the final LAN server**

Run: `cd /Users/jiarong/Documents/habitTracker && npm run start:lan`

Expected: the app is available at `http://127.0.0.1:3000`, and the printed LAN import URL uses the Mac's current IP address.

- [ ] **Step 9: Conditional final commit**

If Git exists, commit `feat: deliver cozy guild health dashboard`. Otherwise leave the fully tested files in place and report that no commit was created because the project is not a repository.
