# Evidence-Informed Sleep Score Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the current 50/30/20 Sleep Score with the approved automatic 35/30/25/10 evidence-informed model and expose clear duration, continuity, regularity, timing, stage-trend, driver, and confidence analysis.

**Architecture:** Keep `computeSleepScore(record, history, options)` as the public backend boundary so dashboard, Recovery Context, and habit associations remain compatible. Refactor its internals into focused private helpers in `lib/health-analysis.mjs`, extend the existing dashboard JSON rather than creating a competing score, and render the new fields in the existing game-dashboard Sleep view.

**Tech Stack:** Node.js ES modules, built-in `node:test`, vanilla HTML/CSS/JavaScript, existing Swift HealthKit companion compatibility checks.

## Global Constraints

- Score weights are Duration 35, Continuity 30, Regularity 25, and Timing 10.
- Adult duration adequacy reaches full credit at 420 minutes and does not penalize longer sleep.
- Whole missing nights and `inBedMinutes` are never imputed.
- Conventional sleep efficiency and sleep-onset latency remain unavailable when time-in-bed data is absent.
- Stage composition is descriptive only and cannot change score points.
- Overall score requires duration and at least 60 available points.
- Confidence describes data completeness, not predicted health.
- No generic heart-rate normal ranges, diagnostic labels, disease-risk output, or exercise clearance.
- No new runtime dependencies or external health-data transmission.
- Do not edit, replace, normalize, or copy live `data/health-imports.json`.
- This project is not a Git repository; use test gates, source diffs, and independent review instead of commit steps.

---

### Task 1: Core Score Components

**Files:**
- Modify: `tests/health-analysis.test.mjs:108-306`
- Modify: `lib/health-analysis.mjs:1-345`

**Interfaces:**
- Consumes: normalized Health records with `date`, sleep totals, timestamp bounds, stage segments, awake minutes, and sustained-awakening count.
- Produces: `computeSleepScore(record, history, { sleepTargetMinutes })` with `duration`, `continuity`, `regularity`, and `timing` components whose maxima are 35, 30, 25, and 10.
- Preserves: `computeSleepRegularityIndex(records, endDate) -> number|null` and `sleepScoreLabel(score) -> string`.

- [ ] **Step 1: Replace legacy component assertions with failing evidence-model tests**

Add focused tests covering the exact public behavior:

```js
test("duration adequacy uses nightly and seven-day evidence anchors", () => {
  const history = identicalSleepRecords("2026-07-14", 7);
  const record = { ...history.at(-1), sleepMinutes: 420, mainSleepMinutes: 420 };
  const result = computeSleepScore(record, history, { sleepTargetMinutes: 480 });

  assert.equal(result.components.duration.maximum, 35);
  assert.equal(result.components.duration.nightlyPoints, 20);
  assert.equal(result.components.duration.rollingPoints, 15);
  assert.equal(result.components.duration.shortfallMinutes, 0);
  assert.equal(result.components.duration.targetMinutes, 480);
});

test("duration adequacy is continuous from four to seven hours", () => {
  const points = (minutes) => computeSleepScore({
    date: "2026-07-14",
    mainSleepMinutes: minutes
  }, []).components.duration.nightlyPoints;

  assert.equal(points(240), 0);
  assert.equal(points(330), 10);
  assert.equal(points(420), 20);
  assert.equal(points(600), 20);
});

test("missing dates are omitted from seven-day duration rather than counted as zero", () => {
  const history = identicalSleepRecords("2026-07-14", 7).filter((_, index) => index !== 2);
  history[0].mainSleepMinutes = null;
  const result = computeSleepScore(history.at(-1), history);

  assert.equal(result.components.duration.rollingValidDays, 5);
  assert.equal(result.components.duration.rollingPoints, 15);
});

test("observed continuity resolves stage intervals and scores awake burden", () => {
  const record = {
    date: "2026-07-14",
    mainSleepMinutes: 420,
    sleepStart: "2026-07-13T23:00:00+08:00",
    sleepEnd: "2026-07-14T07:00:00+08:00",
    longAwakenings: 1,
    sleepSegments: detailedSegments
  };
  const result = computeSleepScore(record, identicalSleepRecords("2026-07-14", 14));
  const continuity = result.components.continuity;

  assert.equal(continuity.maximum, 30);
  assert.equal(continuity.method, "segments");
  assert.equal(continuity.windowMinutes, 480);
  assert.equal(continuity.asleepMinutes, 432);
  assert.equal(continuity.awakeMinutes, 48);
  assert.equal(continuity.unclassifiedMinutes, 0);
  assert.equal(continuity.segmentCoverage, 1);
  assert.equal(continuity.observedContinuity, 0.9);
  assert.equal(continuity.awakePoints, 6);
  assert.equal(continuity.awakeningPoints, 7.5);
});

test("timing points measure local overlap with 02:00 through 04:00", () => {
  const full = computeSleepScore({
    date: "2026-07-14",
    mainSleepMinutes: 420,
    awakeMinutes: 0,
    longAwakenings: 0,
    sleepStart: "2026-07-13T23:00:00+08:00",
    sleepEnd: "2026-07-14T07:00:00+08:00"
  }, []);
  const half = computeSleepScore({
    date: "2026-07-14",
    mainSleepMinutes: 420,
    awakeMinutes: 0,
    longAwakenings: 0,
    sleepStart: "2026-07-14T03:00:00+08:00",
    sleepEnd: "2026-07-14T10:00:00+08:00"
  }, []);

  assert.equal(full.components.timing.overlapMinutes, 120);
  assert.equal(full.components.timing.points, 10);
  assert.equal(half.components.timing.overlapMinutes, 60);
  assert.equal(half.components.timing.points, 5);
});
```

Add boundary tests for 20, 40, and 60 awake minutes; zero through four long awakenings; invalid and over-24-hour intervals; overlapping segments with the established stage priority; timestamp offsets; midnight crossing; and the requirement that duration plus at least 60 available points exist before the overall score appears.

- [ ] **Step 2: Run the focused backend tests and verify RED**

Run:

```bash
node --test tests/health-analysis.test.mjs
```

Expected: failures referencing missing `maximum`, `nightlyPoints`, `rollingPoints`, `timing`, `method`, `awakePoints`, and `confidence` fields plus legacy 50/30/20 expectations.

- [ ] **Step 3: Add constants and pure component helpers**

Add these constants near the existing sleep constants:

```js
const adultMinimumSleepMinutes = 420;
const durationFloorMinutes = 240;
const durationWindowDays = 7;
const minimumDurationWindowSamples = 4;
const timingWindowStartMinutes = 2 * 60;
const timingWindowEndMinutes = 4 * 60;
const scoreMinimumCoverage = 60;
const sleepComponentMaximums = Object.freeze({
  duration: 35,
  continuity: 30,
  regularity: 25,
  timing: 10
});
const stagePriority = Object.freeze(["awake", "deep", "rem", "core", "unspecified", "inBed"]);
const asleepStages = new Set(["core", "deep", "rem", "unspecified"]);
```

Implement these helpers using the formulas from the approved specification:

```js
function durationAdequacy(minutes) {
  return minutes === null
    ? null
    : clamp((minutes - durationFloorMinutes) /
      (adultMinimumSleepMinutes - durationFloorMinutes), 0, 1);
}

function totalSleepMinutes(record) {
  const total = finiteNonNegative(record?.sleepMinutes);
  if (total !== null) return total;
  const main = finiteNonNegative(record?.mainSleepMinutes);
  const naps = finiteNonNegative(record?.napMinutes);
  if (main === null) return null;
  return naps === null ? main : main + naps;
}

function sleepHistoryThroughDate(record, history) {
  const target = dateOrdinal(record?.date);
  if (target === null) return [];
  const byDate = new Map((Array.isArray(history) ? history : [])
    .filter((value) => {
      const day = dateOrdinal(value?.date);
      return day !== null && day <= target;
    })
    .map((value) => [value.date, value]));
  byDate.set(record.date, record);
  return [...byDate.values()].sort((a, b) => a.date.localeCompare(b.date));
}
```

Implement `durationComponent(record, history, targetMinutes)`, returning all fields asserted by Step 1. Build the rolling seven-date set by ordinal date, include only finite totals, require four valid dates, and sum shortfall only over valid dates.

Implement `resolvedSleepIntervals(record)` by clipping valid segments to `sleepStart` and `sleepEnd`, collecting every boundary, selecting the highest-priority active stage for each adjacent interval, and summing exact milliseconds. Implement `continuityComponent(record)` with segment-first and normalized-record fallback paths. Use:

```js
const awakePoints = awakeMinutes === null
  ? null
  : 20 * clamp((60 - awakeMinutes) / 40, 0, 1);
const awakeningPoints = longAwakenings === null
  ? null
  : 10 * clamp(1 - longAwakenings / 4, 0, 1);
```

Implement `timingComponent(record)` by converting the sleep-ending date's local 02:00 and 04:00 boundaries to absolute milliseconds using the timestamp offset, intersecting that interval with the main sleep interval, and returning `null` points for invalid offsets or bounds.

- [ ] **Step 4: Return SRI details without breaking the public SRI function**

Refactor the current calculation into:

```js
function sleepRegularityDetails(records, endDate) {
  return {
    sri,
    validPairs: validDayPairs,
    validMinutePairs: validPairs,
    windowDays: sleepWindowDays
  };
}

export function computeSleepRegularityIndex(records, endDate) {
  return sleepRegularityDetails(records, endDate)?.sri ?? null;
}
```

Return `null` from `sleepRegularityDetails` until seven valid adjacent-day comparisons exist, preserving all existing SRI timezone and window tests.

- [ ] **Step 5: Replace `computeSleepScore` orchestration**

Build each component once, calculate available maxima from non-null point subcomponents, and require duration plus 60 available points:

```js
const earnedPoints = sumAvailable([
  duration.points,
  continuity.points,
  regularity.points,
  timing.points
]);
const score = duration.nightlyPoints === null || coverage < scoreMinimumCoverage
  ? null
  : round(100 * earnedPoints / coverage);
```

Return `maximum` on each component. Do not retain legacy `efficiencyPoints`; return `conventionalEfficiency` only as descriptive analysis when valid `inBedMinutes` exists.

- [ ] **Step 6: Run the focused backend tests and verify GREEN**

Run:

```bash
node --test tests/health-analysis.test.mjs
```

Expected: all health-analysis tests pass, including unchanged SRI, baseline, Recovery Context, and association tests after their score expectations are updated to the new public formula.

---

### Task 2: Confidence, Trends, Stages, And Score Drivers

**Files:**
- Modify: `tests/health-analysis.test.mjs`
- Modify: `lib/health-analysis.mjs`

**Interfaces:**
- Consumes: the four Task 1 components plus records through the selected sleep-ending date.
- Produces: `sleepScore.confidence`, `sleepScore.analysis`, and `sleepScore.drivers`.

- [ ] **Step 1: Write failing analysis and data-quality tests**

Add exact tests for confidence weighting, circular schedule variability, stage median comparisons, minimum samples, neutral copy, and no stage-score coupling:

```js
test("confidence combines component, history, and segment coverage", () => {
  const history = identicalSleepRecords("2026-07-14", 14).map((record) => ({
    ...record,
    awakeMinutes: 0,
    sleepSegments: [segment(record.sleepStart, record.sleepEnd, "core")]
  }));
  const result = computeSleepScore(history.at(-1), history);

  assert.equal(result.coverage, 100);
  assert.deepEqual(result.confidence, { score: 100, label: "High" });
  assert.equal(result.analysis.dataQuality.validSleepDatesInLast14, 14);
});

test("stage medians require five classified nights and never change score", () => {
  const history = stagedSleepRecords("2026-07-14", 5);
  const score = computeSleepScore(history.at(-1), history);
  const changed = computeSleepScore({
    ...history.at(-1),
    coreSleepMinutes: 0,
    deepSleepMinutes: 0,
    remSleepMinutes: 480
  }, history);

  assert.equal(score.analysis.stages.windows.sevenDay.validNights, 5);
  assert.equal(typeof score.analysis.stages.current.deep.comparison, "string");
  assert.equal(score.score, changed.score);
  assert.deepEqual(score.components, changed.components);
});

test("a wholly missing night is never interpolated", () => {
  const history = identicalSleepRecords("2026-07-14", 14)
    .filter((record) => record.date !== "2026-07-10");
  const result = computeSleepScore({ date: "2026-07-10" }, history);

  assert.equal(result.score, null);
  assert.equal(result.components.duration.totalMinutes, null);
  assert.equal(result.analysis.duration.rollingAverageMinutes, null);
  assert.equal(result.drivers.some((driver) => /estimated/i.test(driver.message)), false);
});
```

Add a regression that changes Core, Deep, and REM values while holding score inputs fixed and requires identical component points and overall score.

- [ ] **Step 2: Run the focused tests and verify RED**

Run:

```bash
node --test tests/health-analysis.test.mjs
```

Expected: failures because `confidence`, `analysis`, `dataQuality`, stage windows, and drivers are absent.

- [ ] **Step 3: Implement confidence and data-quality analysis**

Implement:

```js
function sleepConfidence({ componentCoverage, validSleepDatesInLast14, segmentCoverage }) {
  const inputs = [
    { value: componentCoverage, weight: 0.50 },
    { value: 100 * clamp(validSleepDatesInLast14 / 12, 0, 1), weight: 0.30 }
  ];
  if (Number.isFinite(segmentCoverage)) {
    inputs.push({ value: 100 * clamp(segmentCoverage, 0, 1), weight: 0.20 });
  }
  const weight = inputs.reduce((sum, input) => sum + input.weight, 0);
  const score = round(inputs.reduce((sum, input) => sum + input.value * input.weight, 0) / weight);
  return { score, label: score >= 80 ? "High" : score >= 60 ? "Medium" : "Low" };
}
```

Count valid sleep dates only when main sleep has finite positive duration and valid start/end timestamps. Confidence remains available on partial records but never causes an overall score to appear.

- [ ] **Step 4: Implement rolling schedule and stage analysis**

Add `circularCenterMinutes(values)` and `circularVariabilityMinutes(values)` using mean sine/cosine and the median shortest circular distance. For each 7-date and 28-date window, return valid sample count plus bedtime, wake-time, and midpoint variability; require four valid intervals for a variability value.

Build stage percentages from classified Core, Deep, and REM minutes divided by their classified sum. For each stage and each window, return median minutes and median percentage when at least five valid nights exist. Compare today with the 28-date median using a neutral three-percentage-point band:

```js
function stageComparison(currentPercent, medianPercent) {
  if (!Number.isFinite(currentPercent) || !Number.isFinite(medianPercent)) return null;
  const difference = currentPercent - medianPercent;
  if (Math.abs(difference) <= 3) return "Near your 28-day median";
  return difference > 0
    ? "Above your 28-day median"
    : "Below your 28-day median";
}
```

Expose classified-stage coverage separately. Never use it in earned points.

- [ ] **Step 5: Implement deterministic score drivers**

Create one driver candidate per component with `id`, `title`, `message`, `tone`, `points`, `maximum`, and `lostPoints`. Sort available lost-point candidates descending by `lostPoints`, retain losses greater than one point, then fill up to three entries with the strongest positive components not already selected. Missing-component drivers may describe unavailable data but cannot imply a score penalty.

Messages must contain the observed basis, such as `6 h 12 min was below the 7 h duration anchor`, `48 observed awake minutes reduced continuity`, `SRI 82 across 10 valid day pairs`, or `120 of 120 nighttime minutes overlapped sleep`.

- [ ] **Step 6: Run focused and full Node tests**

Run:

```bash
node --test tests/health-analysis.test.mjs
npm test
```

Expected: all focused tests pass, followed by the complete Node suite with zero failures.

---

### Task 3: Dashboard API And Downstream Compatibility

**Files:**
- Modify: `tests/dashboard-api.test.mjs`
- Modify: `tests/api-regression.test.mjs`
- Modify: `lib/app-server.mjs:545-620`
- Modify: `lib/health-analysis.mjs:65-178`

**Interfaces:**
- Consumes: expanded `computeSleepScore` response from Tasks 1 and 2.
- Produces: unchanged `/api/dashboard` route with expanded `health.sleepScore`; trend rows retain `sleepScore` and `sleepCoverage`.
- Preserves: Recovery Context consumes `sleepScore.score`; association pair builders consume revised score values and skip unavailable scores.

- [ ] **Step 1: Add failing API contract regressions**

Extend the dashboard fixture assertions:

```js
assert.deepEqual(Object.keys(body.health.sleepScore.components), [
  "duration",
  "continuity",
  "regularity",
  "timing"
]);
assert.equal(body.health.sleepScore.components.duration.maximum, 35);
assert.equal(body.health.sleepScore.components.continuity.maximum, 30);
assert.equal(body.health.sleepScore.components.regularity.maximum, 25);
assert.equal(body.health.sleepScore.components.timing.maximum, 10);
assert.match(body.health.sleepScore.disclaimer, /not a medical assessment/i);
assert.equal(Array.isArray(body.health.sleepScore.drivers), true);
assert.equal(typeof body.health.sleepScore.analysis.dataQuality, "object");
```

Add regressions proving a missing Health date has `sleepScore.score === null`, trend rows keep missing sleep as `null`, Recovery Context does not invent its sleep component, and stage-only mutations cannot alter score or Recovery Context.

- [ ] **Step 2: Run API tests and verify RED**

Run:

```bash
node --test tests/dashboard-api.test.mjs tests/api-regression.test.mjs
```

Expected: failures on the legacy component shape and absent analysis fields.

- [ ] **Step 3: Update dashboard integration without duplicating analysis**

Keep `buildDashboard` and `trendRow` calling `computeSleepScore` once per selected date. Do not calculate sleep metrics inside `app-server.mjs`. Add `sleepConfidence` to trend rows only if the UI consumes it; retain existing `sleepScore`, `sleepCoverage`, and raw health values.

Update association expectations to the deterministic revised score values. Do not lower `minimumAssociationPairs`, change date alignment, or reinterpret missing scores.

- [ ] **Step 4: Run API and complete Node suites**

Run:

```bash
node --test tests/dashboard-api.test.mjs tests/api-regression.test.mjs
npm test
```

Expected: all tests pass with zero failures and no non-finite numbers in JSON responses.

---

### Task 4: Sleep Dashboard Presentation

**Files:**
- Modify: `tests/frontend-views.test.mjs`
- Modify: `public/js/ui-model.js`
- Modify: `public/js/views.js:85-140`
- Modify: `public/js/views.js:441-493`
- Modify: `public/styles.css:459-490`
- Modify: `public/styles.css:723-845`
- Modify: `public/styles.css:1135-1170`
- Modify: `public/styles.css:1345-1380`

**Interfaces:**
- Consumes: Task 3 `dashboard.health.sleepScore` response.
- Produces: four-component breakdown, confidence, explanation drivers, objective analysis grid, stage trend comparison, and explicit observed-continuity wording.

- [ ] **Step 1: Add failing pure presentation tests**

Export `sleepComponentRows(score)` and `sleepStageRows(score)` from `public/js/ui-model.js`, then test their required shape:

```js
test("sleep presentation uses the evidence-model component maxima", () => {
  const rows = sleepComponentRows({
    components: {
      duration: { points: 30, maximum: 35 },
      continuity: { points: 24, maximum: 30 },
      regularity: { points: 20, maximum: 25 },
      timing: { points: 8, maximum: 10 }
    }
  });

  assert.deepEqual(rows, [
    { id: "duration", label: "Duration", points: 30, maximum: 35 },
    { id: "continuity", label: "Continuity", points: 24, maximum: 30 },
    { id: "regularity", label: "Regularity", points: 20, maximum: 25 },
    { id: "timing", label: "Timing", points: 8, maximum: 10 }
  ]);
});
```

Extend the source contract to require `Observed continuity`, `Why this score`, and `Data confidence`, and to reject legacy `Efficiency` point labels and ideal Deep/REM percentage language.

- [ ] **Step 2: Run frontend tests and verify RED**

Run:

```bash
node --test tests/frontend-views.test.mjs tests/frontend-format.test.mjs
```

Expected: failures because the helpers and new copy do not exist.

- [ ] **Step 3: Implement pure row helpers and render the expanded Sleep view**

Use `sleepComponentRows(score)` to render four stable rows with their backend maxima. Add:

- confidence label and percentage beside score coverage;
- a `Why this score` unframed section containing up to three driver rows;
- an analysis definition grid with 7-day average, 7-day shortfall, SRI, valid pairs, observed awake time, observed continuity, nighttime overlap, and 28-day bedtime/wake variability;
- conventional efficiency only when finite, otherwise `Observed continuity`;
- stage comparison text supplied by the backend next to existing stage totals;
- `No data` from existing formatters for unavailable values.

Change Settings copy from `Used for the duration component of Sleep Score` to `Personal planning target; the evidence score reaches duration adequacy at 7 hours`.

- [ ] **Step 4: Add restrained responsive styling**

Reuse existing surface, definition-grid, and typography tokens. Add stable `.sleep-analysis-grid`, `.score-driver-list`, `.score-driver`, `.confidence-line`, and `.stage-comparison` rules. Keep cards at the existing radius, avoid nested cards, maintain single-column layouts below 520px, and retain the source contract forbidding image backgrounds and CSS gradients.

- [ ] **Step 5: Run frontend and complete Node suites**

Run:

```bash
node --test tests/frontend-views.test.mjs tests/frontend-format.test.mjs
npm test
```

Expected: all tests pass with zero failures.

- [ ] **Step 6: Browser verification**

Start the staging server on an unused localhost port and inspect Today, Sleep, Trends, and Settings at desktop and mobile widths. Verify no overlap, clipped text, blank stage timeline, inaccessible focus state, console error, or layout shift. Confirm the selected real Health date displays four score components, high/medium/low confidence, score drivers, stage comparisons, and `Observed continuity` rather than conventional efficiency.

---

### Task 5: Documentation, Review, Verification, And Live Sync

**Files:**
- Modify: `README.md:76-126`
- Modify: `README.md:249-258`
- Modify: `ios-health-sync/README.md:226`
- Read only: live `data/health-imports.json`

**Interfaces:**
- Produces: user-facing formula documentation matching code and an updated live local app with preserved private Health data.

- [ ] **Step 1: Replace legacy formula documentation**

Document the 35/30/25/10 weights, 420-minute duration anchor, seven-day rolling requirement, observed-continuity formula, SRI requirement, 02:00-04:00 timing overlap, minimum 60-point coverage, confidence formula, descriptive stage trends, and missing-data rules. State that exact weights and curves are transparent product choices rather than clinically validated scoring weights.

Keep the approved evidence links and replace the Apple 50/30/20 framing. Ensure the iOS guide points to the new main README formula.

- [ ] **Step 2: Run documentation and source scans**

Run:

```bash
rg -n "50/30/20|Duration: 50|Regularity: 30|Continuity: 20|efficiencyPoints" README.md public lib tests
rg -n "35|30|25|10|Observed continuity|seven hours|02:00" README.md lib/health-analysis.mjs public/js/views.js
```

Expected: the first command finds no active legacy sleep-score contract; the second finds the revised formula and user-facing wording.

- [ ] **Step 3: Run complete automated verification**

Run:

```bash
npm test
```

Expected: the complete Node suite passes with zero failures.

Compile and run the retained Swift Foundation reducers and transport compatibility runners with warnings as errors, then run the generic iOS device build with signing disabled and `SWIFT_STRICT_CONCURRENCY=complete`. Expected: both runners print PASS and `xcodebuild` exits 0. No Swift source behavior should change.

- [ ] **Step 4: Review against the approved specification**

Check every section of `docs/superpowers/specs/2026-07-11-evidence-informed-sleep-score-design.md` against implementation and tests. Search for non-finite JSON values, stage-to-score coupling, whole-night imputation, medical labels, generic HR thresholds, outdated point maxima, missing mobile rules, and hidden conventional-efficiency claims. Resolve every finding and rerun `npm test`.

- [ ] **Step 5: Fingerprint live private data before source sync**

From `/Users/jiarong/Documents/habitTracker`, record:

```bash
shasum -a 256 data/health-imports.json
stat -f "%z bytes %m mtime" data/health-imports.json
jq '{count:length, first:.[0].date, last:.[-1].date}' data/health-imports.json
```

Expected before sync: 120 records from 2026-03-14 through 2026-07-11 unless the user has performed a newer sync during implementation. Treat any newer valid state as authoritative.

- [ ] **Step 6: Synchronize source only to the live app**

Use a non-deleting source sync from staging to `/Users/jiarong/Documents/habitTracker` while excluding `data/`, `docs/superpowers/`, `xcuserdata/`, temporary products, and local runtime files. Do not overwrite live user data or Xcode UI state.

- [ ] **Step 7: Prove private Health data is unchanged**

Repeat the SHA-256, byte size, modification time, count, and date-range commands. Require exact equality with the pre-sync fingerprint. If any value differs, stop and investigate before starting the live server.

- [ ] **Step 8: Verify and run the live copy**

Run `npm test` from the live directory. Start the updated server, verify `/api/health/schema`, `/api/dashboard`, and the Sleep page in the browser, and provide the working localhost URL. Confirm the live response has 35/30/25/10 component maxima and the currently selected Health date reports an explicit data-confidence label.

## Completion

Report the implemented scoring model, actual current-data confidence, test and browser verification results, iOS build result, live URL, and exact proof that `data/health-imports.json` remained unchanged. Reiterate only that the score is a research-informed wellness summary and not a clinical assessment.

