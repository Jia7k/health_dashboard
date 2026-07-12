# Sleep-Day Attribution Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Attribute main sleep and naps by their local start time with an inclusive 08:00 previous-day cutoff, across existing and future history, without rewriting Apple Health imports or shifting calendar-day activity metrics.

**Architecture:** Add a pure read-time projection that separates calendar fields from sleep episodes. Feed the projected history into dashboard reads and analysis while leaving the import/storage path canonical; adjust date-sensitive scoring helpers to use actual timestamps where relabeling must not change physiology.

**Tech Stack:** Node.js ES modules, built-in `node:test`, vanilla browser JavaScript, Swift/Foundation regression runners, Xcode command-line build tools.

## Global Constraints

- The cutoff is inclusive: starts at or before `08:00:00.000` use the previous local date; `08:00:00.001` and later use the current local date.
- Use the local date, clock, and UTC offset embedded in each ISO-8601 timestamp; `Z` means UTC.
- Project every persisted record before filtering a requested date range.
- Never mutate or rewrite canonical records in `data/health-imports.json`.
- Keep `steps`, `exerciseMinutes`, `activeEnergy`, `restingHeartRate`, and `averageHeartRate` on canonical calendar dates.
- Move `sleepingHeartRate` and `heartRateVariabilitySDNN` only with the selected main sleep.
- Keep a nap classified as a nap after attribution, including on a nap-only destination day.
- Do not estimate missing timestamps, stage allocation, heart values, or nap timing.
- Keep the existing association IDs and `previousDayActivity` response key for compatibility; change their date selection and visible wording.
- Add no runtime dependency.
- Do not change HealthKit permissions, iPhone query windows, upload payloads, the 120-day default, or the 180-day maximum.
- Do not edit `ios-health-sync/HabitHealthSync.xcodeproj/project.pbxproj`; it contains personal signing settings.
- The project is not currently a Git repository. Do not initialize Git during this feature; commit steps are intentionally omitted.

---

## File Map

- Create `lib/sleep-day-attribution.mjs`: parse local timestamp dates, normalize sleep segments, reconstruct episodes, apply the cutoff, and compose analytical daily records.
- Create `tests/sleep-day-attribution.test.mjs`: unit coverage for cutoff, episode classification, collisions, fallbacks, conservation, and immutability.
- Modify `lib/health-analysis.mjs`: align relationships and recovery activity to the attributed day; preserve SRI and timing from actual timestamp observation dates.
- Modify `tests/health-analysis.test.mjs`: replace next-day assumptions and add timestamp-invariance regressions.
- Modify `lib/app-server.mjs`: project once per read request and use the same projected history throughout each dashboard response.
- Modify `tests/dashboard-api.test.mjs`: verify API projection, canonical imports, range boundaries, and calendar-field immobility.
- Modify `public/js/views.js`: update human-visible sleep-day and pre-sleep wording.
- Modify `tests/frontend-views.test.mjs`: enforce the new wording and prevent old sleep-ending labels from returning.
- Modify `README.md`: document analytical sleep-day attribution and pre-sleep activity.
- Modify `ios-health-sync/README.md`: distinguish the canonical iPhone record date from the web app's analytical sleep day.

---

### Task 1: Inclusive 08:00 Attribution Primitive

**Files:**
- Create: `lib/sleep-day-attribution.mjs`
- Create: `tests/sleep-day-attribution.test.mjs`

**Interfaces:**
- Produces: `attributedSleepDate(timestamp: unknown) -> string | null`
- Contract: return a valid `YYYY-MM-DD` derived from the timestamp's own local fields, or `null` when the timestamp cannot be trusted.

- [ ] **Step 1: Write the failing cutoff and offset tests**

Create `tests/sleep-day-attribution.test.mjs` with:

```js
import test from "node:test";
import assert from "node:assert/strict";

import { attributedSleepDate } from "../lib/sleep-day-attribution.mjs";

test("sleep-day cutoff is inclusive at exactly 08:00 local time", () => {
  const cases = [
    ["2026-07-11T00:00:00+08:00", "2026-07-10"],
    ["2026-07-11T07:59:59.999+08:00", "2026-07-10"],
    ["2026-07-11T08:00:00+08:00", "2026-07-10"],
    ["2026-07-11T08:00:00.001+08:00", "2026-07-11"],
    ["2026-07-11T08:00:01+08:00", "2026-07-11"],
    ["2026-07-11T23:00:00+08:00", "2026-07-11"]
  ];

  for (const [timestamp, expected] of cases) {
    assert.equal(attributedSleepDate(timestamp), expected, timestamp);
  }
});

test("sleep-day cutoff uses embedded local fields across offsets", () => {
  assert.equal(attributedSleepDate("2026-07-11T07:30:00-04:00"), "2026-07-10");
  assert.equal(attributedSleepDate("2026-07-11T09:30:00-04:00"), "2026-07-11");
  assert.equal(attributedSleepDate("2026-07-11T08:00:00Z"), "2026-07-10");
  assert.equal(attributedSleepDate("2026-01-01T07:00:00+08:00"), "2025-12-31");
});

test("sleep-day cutoff rejects untrustworthy timestamps", () => {
  for (const value of [null, undefined, 123, "", "not-a-date", "2026-07-11", "2026-07-11T08:00:00"]) {
    assert.equal(attributedSleepDate(value), null);
  }
});
```

- [ ] **Step 2: Run the new test and confirm the missing-module failure**

Run:

```bash
node --test tests/sleep-day-attribution.test.mjs
```

Expected: FAIL with `ERR_MODULE_NOT_FOUND` for `lib/sleep-day-attribution.mjs`.

- [ ] **Step 3: Implement the timestamp parser and date arithmetic**

Create `lib/sleep-day-attribution.mjs` with:

```js
const cutoffMilliseconds = 8 * 60 * 60 * 1_000;
const localTimestampPattern = /^(\d{4}-\d{2}-\d{2})T(\d{2}):(\d{2})(?::(\d{2})(\.\d+)?)?(Z|[+-]\d{2}:?\d{2})$/;

export function attributedSleepDate(timestamp) {
  if (typeof timestamp !== "string") return null;
  const match = timestamp.match(localTimestampPattern);
  if (!match || !Number.isFinite(Date.parse(timestamp))) return null;

  const [, localDate, hoursText, minutesText, secondsText = "0", fractionText = ""] = match;
  if (!isValidDate(localDate)) return null;
  const hours = Number(hoursText);
  const minutes = Number(minutesText);
  const seconds = Number(secondsText);
  const fractionMilliseconds = fractionText === "" ? 0 : Number(`0${fractionText}`) * 1_000;
  if (hours > 23 || minutes > 59 || seconds > 59 || !Number.isFinite(fractionMilliseconds)) return null;

  const localClockMilliseconds = ((hours * 60 + minutes) * 60 + seconds) * 1_000 + fractionMilliseconds;
  return addDays(localDate, localClockMilliseconds <= cutoffMilliseconds ? -1 : 0);
}

function addDays(date, amount) {
  const value = new Date(`${date}T00:00:00.000Z`);
  value.setUTCDate(value.getUTCDate() + amount);
  return value.toISOString().slice(0, 10);
}

function isValidDate(value) {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(value)) return false;
  const milliseconds = Date.parse(`${value}T00:00:00.000Z`);
  return Number.isFinite(milliseconds) && new Date(milliseconds).toISOString().slice(0, 10) === value;
}
```

- [ ] **Step 4: Run the cutoff tests and confirm they pass**

Run:

```bash
node --test tests/sleep-day-attribution.test.mjs
```

Expected: 3 tests pass, 0 fail.

---

### Task 2: Detailed Segment Projection

**Files:**
- Modify: `lib/sleep-day-attribution.mjs`
- Modify: `tests/sleep-day-attribution.test.mjs`

**Interfaces:**
- Consumes: `attributedSleepDate(timestamp)` from Task 1.
- Produces: `projectHealthRecords(records: unknown) -> Array<object>`.
- Private units: `normalizeSegments`, `buildEpisodes`, `preferredEpisode`, `composeBucket`, and `allocateRoundedMinutes`.
- Projection output never mutates the input and is sorted by `date` ascending.

- [ ] **Step 1: Add a failing main-sleep, early-nap, and nap-only test**

Change the existing attribution import at the top of `tests/sleep-day-attribution.test.mjs` to:

```js
import { attributedSleepDate, projectHealthRecords } from "../lib/sleep-day-attribution.mjs";
```

Then append:

```js

test("detailed main sleep and naps project independently without moving calendar metrics", () => {
  const records = [
    healthRecord("2026-07-10", {
      steps: 1_111,
      exerciseMinutes: 11,
      activeEnergy: 211,
      restingHeartRate: 61,
      averageHeartRate: 71
    }),
    healthRecord("2026-07-11", {
      sleepMinutes: 480,
      mainSleepMinutes: 420,
      napMinutes: 60,
      inBedMinutes: 440,
      awakeMinutes: 0,
      coreSleepMinutes: 450,
      remSleepMinutes: 30,
      sleepStart: "2026-07-10T23:00:00+08:00",
      sleepEnd: "2026-07-11T06:00:00+08:00",
      sleepSegments: [
        segment("2026-07-10T23:00:00+08:00", "2026-07-11T06:00:00+08:00", "core"),
        segment("2026-07-11T07:45:00+08:00", "2026-07-11T08:15:00+08:00", "core"),
        segment("2026-07-11T10:00:00+08:00", "2026-07-11T10:30:00+08:00", "rem")
      ],
      steps: 2_222,
      exerciseMinutes: 22,
      activeEnergy: 322,
      restingHeartRate: 62,
      averageHeartRate: 72,
      sleepingHeartRate: 52,
      heartRateVariabilitySDNN: 48
    })
  ];

  const projected = projectHealthRecords(records);
  const july10 = projected.find((record) => record.date === "2026-07-10");
  const july11 = projected.find((record) => record.date === "2026-07-11");

  assert.equal(july10.steps, 1_111);
  assert.equal(july10.exerciseMinutes, 11);
  assert.equal(july10.restingHeartRate, 61);
  assert.equal(july10.mainSleepMinutes, 420);
  assert.equal(july10.napMinutes, 30);
  assert.equal(july10.sleepMinutes, 450);
  assert.equal(july10.sleepStart, "2026-07-10T23:00:00+08:00");
  assert.equal(july10.sleepingHeartRate, 52);
  assert.equal(july10.heartRateVariabilitySDNN, 48);

  assert.equal(july11.steps, 2_222);
  assert.equal(july11.exerciseMinutes, 22);
  assert.equal(july11.restingHeartRate, 62);
  assert.equal(july11.mainSleepMinutes, null);
  assert.equal(july11.napMinutes, 30);
  assert.equal(july11.sleepMinutes, 30);
  assert.equal(july11.sleepStart, null);
  assert.equal(july11.sleepingHeartRate, null);
  assert.equal(july11.remSleepMinutes, 30);
});

function healthRecord(date, overrides = {}) {
  return {
    date,
    sleepMinutes: 0,
    mainSleepMinutes: null,
    napMinutes: null,
    inBedMinutes: null,
    awakeMinutes: null,
    coreSleepMinutes: null,
    deepSleepMinutes: null,
    remSleepMinutes: null,
    unspecifiedSleepMinutes: null,
    sleepStart: null,
    sleepEnd: null,
    longAwakenings: null,
    sleepSegments: null,
    steps: 5_000,
    exerciseMinutes: 20,
    activeEnergy: 300,
    restingHeartRate: null,
    averageHeartRate: null,
    sleepingHeartRate: null,
    heartRateVariabilitySDNN: null,
    source: "healthkit",
    importedAt: "2026-07-12T00:00:00.000Z",
    ...overrides
  };
}

function segment(start, end, stage) {
  return { start, end, stage };
}
```

- [ ] **Step 2: Run the projection test and confirm the missing-export failure**

Run:

```bash
node --test tests/sleep-day-attribution.test.mjs
```

Expected: FAIL because `projectHealthRecords` is not exported.

- [ ] **Step 3: Add projection constants and the non-mutating composition shell**

Add below the Task 1 constants in `lib/sleep-day-attribution.mjs`:

```js
const minuteMilliseconds = 60_000;
const episodeJoinMilliseconds = 90 * minuteMilliseconds;
const minimumNapMilliseconds = 20 * minuteMilliseconds;
const stagePriority = Object.freeze(["awake", "deep", "rem", "core", "unspecified", "inBed"]);
const asleepStages = new Set(["deep", "rem", "core", "unspecified"]);
const sleepFields = Object.freeze([
  "sleepMinutes",
  "mainSleepMinutes",
  "napMinutes",
  "inBedMinutes",
  "awakeMinutes",
  "coreSleepMinutes",
  "deepSleepMinutes",
  "remSleepMinutes",
  "unspecifiedSleepMinutes",
  "sleepStart",
  "sleepEnd",
  "longAwakenings",
  "sleepSegments",
  "sleepingHeartRate",
  "heartRateVariabilitySDNN"
]);

export function projectHealthRecords(records) {
  const sourceRecords = Array.isArray(records)
    ? records.filter((record) => record && isValidDate(record.date)).slice().sort((a, b) => a.date.localeCompare(b.date))
    : [];
  const projectedByDate = new Map(sourceRecords.map((record) => [record.date, calendarShell(record)]));
  const buckets = new Map();
  const seenSegments = new Set();

  for (const record of sourceRecords) {
    const { candidates } = detailedCandidates(record, seenSegments);
    for (const candidate of candidates) addCandidate(buckets, candidate);
  }

  for (const [date, bucket] of buckets) {
    const target = projectedByDate.get(date) ?? calendarShell({ date, source: "derived" });
    projectedByDate.set(date, Object.assign(target, composeBucket(bucket)));
  }

  return [...projectedByDate.values()].sort((a, b) => a.date.localeCompare(b.date));
}

function calendarShell(record) {
  const result = { ...record };
  for (const field of sleepFields) result[field] = null;
  return result;
}

function bucketFor(buckets, date) {
  const existing = buckets.get(date);
  if (existing) return existing;
  const created = { mainCandidates: [], naps: [], anchoredRecords: [] };
  buckets.set(date, created);
  return created;
}

function addCandidate(buckets, candidate) {
  const bucket = bucketFor(buckets, candidate.date);
  (candidate.role === "main" ? bucket.mainCandidates : bucket.naps).push(candidate);
}
```

- [ ] **Step 4: Add deterministic normalization and episode reconstruction**

Add these private functions to `lib/sleep-day-attribution.mjs`:

```js
function detailedCandidates(record, seenSegments) {
  const { segments, hadValidSample } = normalizeSegments(record, seenSegments);
  const episodes = buildEpisodes(segments);
  if (episodes.length === 0) return { candidates: [], hadValidSample };
  const main = [...episodes].sort(preferredEpisode)[0];
  const candidates = episodes
    .filter((episode) => episode === main || episode.durationMilliseconds >= minimumNapMilliseconds)
    .map((episode) => ({
      ...episode,
      date: attributedSleepDate(episode.start),
      role: episode === main ? "main" : "nap",
      detailed: true
    }))
    .filter((candidate) => candidate.date !== null);
  return { candidates, hadValidSample };
}

function normalizeSegments(record, seenSegments) {
  const samples = [];
  let hadValidSample = false;
  for (const [index, value] of (Array.isArray(record?.sleepSegments) ? record.sleepSegments : []).entries()) {
    const stage = normalizedStage(value?.stage);
    const startMilliseconds = timestampMilliseconds(value?.start);
    const endMilliseconds = timestampMilliseconds(value?.end);
    if (stage === null || startMilliseconds === null || endMilliseconds === null || endMilliseconds <= startMilliseconds) continue;
    hadValidSample = true;
    const key = `${stage}|${startMilliseconds}|${endMilliseconds}`;
    if (seenSegments.has(key)) continue;
    seenSegments.add(key);
    samples.push({
      stage,
      start: value.start,
      end: value.end,
      startMilliseconds,
      endMilliseconds,
      index,
      sourceRecord: record
    });
  }
  if (samples.length === 0) return { segments: [], hadValidSample };

  const timestampByBoundary = new Map();
  for (const sample of samples) {
    if (!timestampByBoundary.has(sample.startMilliseconds)) timestampByBoundary.set(sample.startMilliseconds, sample.start);
    if (!timestampByBoundary.has(sample.endMilliseconds)) timestampByBoundary.set(sample.endMilliseconds, sample.end);
  }
  const boundaries = [...new Set(samples.flatMap((sample) => [sample.startMilliseconds, sample.endMilliseconds]))]
    .sort((left, right) => left - right);
  const normalized = [];

  for (let index = 0; index < boundaries.length - 1; index += 1) {
    const startMilliseconds = boundaries[index];
    const endMilliseconds = boundaries[index + 1];
    const selected = samples
      .filter((sample) => sample.startMilliseconds < endMilliseconds && sample.endMilliseconds > startMilliseconds)
      .sort((left, right) => {
        const priorityDifference = stagePriority.indexOf(left.stage) - stagePriority.indexOf(right.stage);
        return priorityDifference === 0 ? left.index - right.index : priorityDifference;
      })[0];
    if (!selected) continue;
    const current = {
      stage: selected.stage,
      start: timestampByBoundary.get(startMilliseconds),
      end: timestampByBoundary.get(endMilliseconds),
      startMilliseconds,
      endMilliseconds,
      sourceRecord: record
    };
    const previous = normalized.at(-1);
    if (previous?.stage === current.stage && previous.endMilliseconds === current.startMilliseconds) {
      previous.end = current.end;
      previous.endMilliseconds = current.endMilliseconds;
    } else {
      normalized.push(current);
    }
  }
  return { segments: normalized, hadValidSample };
}

function buildEpisodes(segments) {
  const asleep = segments.filter((segment) => asleepStages.has(segment.stage));
  if (asleep.length === 0) return [];
  const groups = [];
  let current = [asleep[0]];
  for (const segment of asleep.slice(1)) {
    if (segment.startMilliseconds - current.at(-1).endMilliseconds <= episodeJoinMilliseconds) {
      current.push(segment);
    } else {
      groups.push(current);
      current = [segment];
    }
  }
  groups.push(current);

  return groups.map((asleepSegments) => {
    const startMilliseconds = asleepSegments[0].startMilliseconds;
    const endMilliseconds = asleepSegments.at(-1).endMilliseconds;
    return {
      start: asleepSegments[0].start,
      end: asleepSegments.at(-1).end,
      startMilliseconds,
      endMilliseconds,
      durationMilliseconds: asleepSegments.reduce(
        (sum, segment) => sum + segment.endMilliseconds - segment.startMilliseconds,
        0
      ),
      segments: segments.filter(
        (segment) => segment.startMilliseconds < endMilliseconds && segment.endMilliseconds > startMilliseconds
      ),
      sourceRecord: asleepSegments[0].sourceRecord
    };
  });
}

function preferredEpisode(left, right) {
  if (left.durationMilliseconds !== right.durationMilliseconds) {
    return right.durationMilliseconds - left.durationMilliseconds;
  }
  if (left.startMilliseconds !== right.startMilliseconds) return left.startMilliseconds - right.startMilliseconds;
  return left.endMilliseconds - right.endMilliseconds;
}

function normalizedStage(value) {
  if (typeof value !== "string") return null;
  const normalized = value.trim().toLowerCase();
  if (normalized === "inbed") return "inBed";
  return stagePriority.includes(normalized) ? normalized : null;
}

function timestampMilliseconds(value) {
  if (typeof value !== "string") return null;
  const milliseconds = Date.parse(value);
  return Number.isFinite(milliseconds) ? milliseconds : null;
}
```

- [ ] **Step 5: Add bucket composition with role preservation and conserved rounding**

Add these private functions to `lib/sleep-day-attribution.mjs`:

```js
function composeBucket(bucket) {
  const orderedMains = [...bucket.mainCandidates].sort(preferredEpisode);
  const main = orderedMains[0] ?? null;
  const demotedMains = orderedMains.slice(1).filter(
    (episode) => episode.durationMilliseconds >= minimumNapMilliseconds
  );
  const naps = [...bucket.naps, ...demotedMains].sort(preferredEpisode);
  const included = main === null ? naps : [main, ...naps];
  const episodeMinutes = allocateRoundedMinutes([
    main?.durationMilliseconds ?? 0,
    naps.reduce((sum, episode) => sum + episode.durationMilliseconds, 0)
  ]);
  const mainSleepMinutes = main === null ? null : episodeMinutes[0];
  const napMinutes = episodeMinutes[1];
  const stageMilliseconds = ["core", "deep", "rem", "unspecified"].map((stage) => (
    included.flatMap((episode) => episode.segments)
      .filter((segment) => segment.stage === stage)
      .reduce((sum, segment) => sum + segment.endMilliseconds - segment.startMilliseconds, 0)
  ));
  const stageMinutes = allocateRoundedMinutes(stageMilliseconds);
  const observedStages = new Set(included.flatMap((episode) => episode.segments).map((segment) => segment.stage));
  const mainAwake = main?.segments.filter((segment) => segment.stage === "awake") ?? [];
  const supportsAwakening = main !== null && main.segments.some(
    (segment) => ["awake", "core", "deep", "rem"].includes(segment.stage)
  );
  const segments = deduplicatedSegments(included.flatMap((episode) => episode.segments));

  return {
    sleepMinutes: (mainSleepMinutes ?? 0) + napMinutes,
    mainSleepMinutes,
    napMinutes,
    inBedMinutes: finiteNonNegative(main?.sourceRecord?.inBedMinutes),
    awakeMinutes: supportsAwakening
      ? Math.round(mainAwake.reduce(
        (sum, segment) => sum + segment.endMilliseconds - segment.startMilliseconds,
        0
      ) / minuteMilliseconds)
      : null,
    coreSleepMinutes: observedStages.has("core") ? stageMinutes[0] : null,
    deepSleepMinutes: observedStages.has("deep") ? stageMinutes[1] : null,
    remSleepMinutes: observedStages.has("rem") ? stageMinutes[2] : null,
    unspecifiedSleepMinutes: observedStages.has("unspecified") ? stageMinutes[3] : null,
    sleepStart: main?.start ?? null,
    sleepEnd: main?.end ?? null,
    longAwakenings: supportsAwakening
      ? mainAwake.filter(
        (segment) => segment.endMilliseconds - segment.startMilliseconds >= 5 * minuteMilliseconds
      ).length
      : null,
    sleepSegments: segments.length === 0
      ? null
      : segments.map(({ start, end, stage }) => ({ start, end, stage })),
    sleepingHeartRate: finiteNumber(main?.sourceRecord?.sleepingHeartRate),
    heartRateVariabilitySDNN: finiteNumber(main?.sourceRecord?.heartRateVariabilitySDNN)
  };
}

function allocateRoundedMinutes(milliseconds) {
  const exact = milliseconds.map((value) => Math.max(0, value) / minuteMilliseconds);
  const floors = exact.map((value) => Math.floor(value));
  const target = Math.round(exact.reduce((sum, value) => sum + value, 0));
  const additions = target - floors.reduce((sum, value) => sum + value, 0);
  const ranked = exact.map((value, index) => ({ index, remainder: value - floors[index] }))
    .sort((left, right) => right.remainder - left.remainder || left.index - right.index);
  const promoted = new Set(ranked.slice(0, additions).map(({ index }) => index));
  return floors.map((value, index) => value + (promoted.has(index) ? 1 : 0));
}

function deduplicatedSegments(segments) {
  const byKey = new Map();
  for (const segment of segments) {
    const key = `${segment.stage}|${segment.startMilliseconds}|${segment.endMilliseconds}`;
    if (!byKey.has(key)) byKey.set(key, segment);
  }
  return [...byKey.values()].sort(
    (left, right) => left.startMilliseconds - right.startMilliseconds
      || left.endMilliseconds - right.endMilliseconds
      || stagePriority.indexOf(left.stage) - stagePriority.indexOf(right.stage)
  );
}

function finiteNumber(value) {
  return Number.isFinite(value) ? value : null;
}

function finiteNonNegative(value) {
  return Number.isFinite(value) && value >= 0 ? value : null;
}
```

- [ ] **Step 6: Run the projection tests and fix only failures within the new module**

Run:

```bash
node --test tests/sleep-day-attribution.test.mjs
```

Expected: 4 tests pass, 0 fail. Confirm the nap-only July 11 record has `mainSleepMinutes: null`.

---

### Task 3: Aggregate Fallbacks, Collisions, and Safety Invariants

**Files:**
- Modify: `lib/sleep-day-attribution.mjs`
- Modify: `tests/sleep-day-attribution.test.mjs`

**Interfaces:**
- Extends `projectHealthRecords` without changing its signature.
- Aggregate main sleep uses `sleepStart` only when start/end and positive main duration are valid.
- Untimed naps stay on the canonical source date.
- Invalid-start records retain canonical sleep fields.

**Execution resolution:** A review found that the original fallback snippet converted a missing `napMinutes` value to zero and did not deduplicate aggregate candidates. The approved rule is: prefer detailed evidence for duplicate intervals; count repeated aggregate/detail episodes once; retain known `mainSleepMinutes`; and return `napMinutes: null` plus `sleepMinutes: null` when the nap amount is unknown.

- [ ] **Step 1: Add failing aggregate and no-mutation tests**

Append to `tests/sleep-day-attribution.test.mjs`:

```js
test("aggregate fallback moves main sleep but leaves an untimed nap on its source date", () => {
  const records = [
    healthRecord("2026-07-10", { steps: 1_000 }),
    healthRecord("2026-07-11", {
      sleepMinutes: 450,
      mainSleepMinutes: 420,
      napMinutes: 30,
      coreSleepMinutes: 250,
      deepSleepMinutes: 80,
      remSleepMinutes: 120,
      sleepStart: "2026-07-10T23:00:00+08:00",
      sleepEnd: "2026-07-11T06:00:00+08:00",
      sleepingHeartRate: 51,
      heartRateVariabilitySDNN: 49,
      sleepSegments: null,
      steps: 2_000
    })
  ];

  const projected = projectHealthRecords(records);
  const july10 = projected.find((record) => record.date === "2026-07-10");
  const july11 = projected.find((record) => record.date === "2026-07-11");

  assert.equal(july10.mainSleepMinutes, 420);
  assert.equal(july10.napMinutes, 0);
  assert.equal(july10.sleepingHeartRate, 51);
  assert.equal(july10.coreSleepMinutes, null);
  assert.equal(july11.mainSleepMinutes, null);
  assert.equal(july11.napMinutes, 30);
  assert.equal(july11.sleepMinutes, 30);
  assert.equal(july11.coreSleepMinutes, null);
  assert.equal(july10.steps, 1_000);
  assert.equal(july11.steps, 2_000);
});

test("missing main start keeps canonical sleep fields instead of guessing", () => {
  const source = healthRecord("2026-07-11", {
    sleepMinutes: 300,
    mainSleepMinutes: 300,
    napMinutes: 0,
    coreSleepMinutes: 300,
    sleepStart: null,
    sleepEnd: null,
    sleepSegments: []
  });
  const [projected] = projectHealthRecords([source]);
  assert.equal(projected.date, "2026-07-11");
  assert.equal(projected.sleepMinutes, 300);
  assert.equal(projected.mainSleepMinutes, 300);
  assert.equal(projected.coreSleepMinutes, 300);
});

test("malformed detailed segments fall back to a valid aggregate main interval", () => {
  const records = [
    healthRecord("2026-07-10"),
    healthRecord("2026-07-11", {
      sleepMinutes: 420,
      mainSleepMinutes: 420,
      napMinutes: 0,
      sleepStart: "2026-07-10T23:00:00+08:00",
      sleepEnd: "2026-07-11T06:00:00+08:00",
      sleepSegments: [
        segment("2026-07-11T06:00:00+08:00", "2026-07-10T23:00:00+08:00", "core"),
        segment("2026-07-10T23:00:00+08:00", "2026-07-11T06:00:00+08:00", "unsupported")
      ]
    })
  ];
  const july10 = projectHealthRecords(records).find((record) => record.date === "2026-07-10");
  assert.equal(july10.mainSleepMinutes, 420);
  assert.equal(july10.sleepStart, "2026-07-10T23:00:00+08:00");
  assert.equal(july10.sleepSegments, null);
});

test("projection creates a sleep-only destination and leaves inputs deeply unchanged", () => {
  const records = [healthRecord("2026-07-11", {
    sleepMinutes: 420,
    mainSleepMinutes: 420,
    napMinutes: 0,
    sleepStart: "2026-07-10T23:00:00+08:00",
    sleepEnd: "2026-07-11T06:00:00+08:00",
    sleepSegments: null
  })];
  const before = structuredClone(records);
  const projected = projectHealthRecords(records);
  assert.deepEqual(records, before);
  assert.equal(projected.find((record) => record.date === "2026-07-10").mainSleepMinutes, 420);
  assert.equal(projected.find((record) => record.date === "2026-07-10").steps, undefined);
  assert.equal(projected.find((record) => record.date === "2026-07-11").steps, 5_000);
});
```

- [ ] **Step 2: Add failing collision, duplicate, and conservation tests**

Append:

```js
test("colliding main candidates choose the longest and demote the shorter to a nap", () => {
  const records = [
    healthRecord("2026-07-10", {
      sleepMinutes: 300,
      mainSleepMinutes: 300,
      napMinutes: 0,
      sleepStart: "2026-07-10T10:00:00+08:00",
      sleepEnd: "2026-07-10T15:00:00+08:00",
      sleepSegments: [segment("2026-07-10T10:00:00+08:00", "2026-07-10T15:00:00+08:00", "core")]
    }),
    healthRecord("2026-07-11", {
      sleepMinutes: 420,
      mainSleepMinutes: 420,
      napMinutes: 0,
      sleepStart: "2026-07-10T23:00:00+08:00",
      sleepEnd: "2026-07-11T06:00:00+08:00",
      sleepSegments: [segment("2026-07-10T23:00:00+08:00", "2026-07-11T06:00:00+08:00", "rem")]
    })
  ];
  const july10 = projectHealthRecords(records).find((record) => record.date === "2026-07-10");
  assert.equal(july10.mainSleepMinutes, 420);
  assert.equal(july10.napMinutes, 300);
  assert.equal(july10.sleepMinutes, 720);
  assert.equal(july10.sleepStart, "2026-07-10T23:00:00+08:00");
  assert.equal(july10.coreSleepMinutes + july10.remSleepMinutes, july10.sleepMinutes);
});

test("exact duplicate segments are counted once and rounded totals remain conserved", () => {
  const duplicate = segment("2026-07-10T23:00:00+08:00", "2026-07-11T06:00:30+08:00", "core");
  const records = [
    healthRecord("2026-07-10"),
    healthRecord("2026-07-11", {
      sleepMinutes: 421,
      mainSleepMinutes: 421,
      napMinutes: 0,
      sleepStart: duplicate.start,
      sleepEnd: duplicate.end,
      sleepSegments: [duplicate, { ...duplicate }]
    })
  ];
  const july10 = projectHealthRecords(records).find((record) => record.date === "2026-07-10");
  assert.equal(july10.sleepMinutes, 421);
  assert.equal(july10.mainSleepMinutes + july10.napMinutes, july10.sleepMinutes);
  assert.equal(july10.coreSleepMinutes, july10.sleepMinutes);
  assert.equal(july10.sleepSegments.length, 1);
});
```

- [ ] **Step 3: Run the tests and confirm fallback/collision failures**

Run:

```bash
node --test tests/sleep-day-attribution.test.mjs
```

Expected: the Task 1 and Task 2 tests pass; new aggregate fallback tests fail because canonical records are currently cleared without fallback candidates.

- [ ] **Step 4: Add aggregate candidates and canonical anchoring**

Change the projection loop in `projectHealthRecords` to:

```js
  for (const record of sourceRecords) {
    const { candidates, hadValidSample } = detailedCandidates(record, seenSegments);
    if (candidates.length > 0 || hadValidSample) {
      for (const candidate of candidates) addCandidate(buckets, candidate);
      continue;
    }
    addAggregateFallback(buckets, record);
  }
```

Add:

```js
function addAggregateFallback(buckets, record) {
  const mainMinutes = finitePositive(record?.mainSleepMinutes);
  const napMinutes = finiteNonNegative(record?.napMinutes) ?? 0;
  const startMilliseconds = timestampMilliseconds(record?.sleepStart);
  const endMilliseconds = timestampMilliseconds(record?.sleepEnd);
  const validMainInterval = mainMinutes !== null
    && startMilliseconds !== null
    && endMilliseconds !== null
    && endMilliseconds > startMilliseconds;

  if (!validMainInterval) {
    if (finitePositive(record?.sleepMinutes) !== null || mainMinutes !== null || napMinutes > 0) {
      bucketFor(buckets, record.date).anchoredRecords.push(record);
    }
    return;
  }

  const mainDate = attributedSleepDate(record.sleepStart);
  if (mainDate === null) {
    bucketFor(buckets, record.date).anchoredRecords.push(record);
    return;
  }
  addCandidate(buckets, {
    date: mainDate,
    role: "main",
    detailed: false,
    start: record.sleepStart,
    end: record.sleepEnd,
    startMilliseconds,
    endMilliseconds,
    durationMilliseconds: mainMinutes * minuteMilliseconds,
    segments: [],
    sourceRecord: record,
    aggregateStagesAvailable: napMinutes === 0 || mainDate === record.date
  });
  if (napMinutes > 0) {
    addCandidate(buckets, {
      date: record.date,
      role: "nap",
      detailed: false,
      start: null,
      end: null,
      startMilliseconds: Number.MAX_SAFE_INTEGER,
      endMilliseconds: Number.MAX_SAFE_INTEGER,
      durationMilliseconds: napMinutes * minuteMilliseconds,
      segments: [],
      sourceRecord: record,
      aggregateStagesAvailable: mainDate === record.date
    });
  }
}

function finitePositive(value) {
  return Number.isFinite(value) && value > 0 ? value : null;
}
```

- [ ] **Step 5: Replace bucket composition with the final aggregate-aware implementation**

Replace `composeBucket` from Task 2 with:

```js
function composeBucket(bucket) {
  const hasCandidates = bucket.mainCandidates.length > 0 || bucket.naps.length > 0;
  if (bucket.anchoredRecords.length > 0 && !hasCandidates) {
    const anchored = [...bucket.anchoredRecords].sort((left, right) => left.date.localeCompare(right.date))[0];
    return Object.fromEntries(sleepFields.map((field) => [field, anchored[field] ?? null]));
  }
  if (bucket.anchoredRecords.length > 0 && hasCandidates) {
    return Object.fromEntries(sleepFields.map((field) => [field, null]));
  }

  const orderedMains = [...bucket.mainCandidates].sort(preferredEpisode);
  const main = orderedMains[0] ?? null;
  const demotedMains = orderedMains.slice(1).filter(
    (episode) => episode.durationMilliseconds >= minimumNapMilliseconds
  );
  const naps = [...bucket.naps, ...demotedMains].sort(preferredEpisode);
  const included = main === null ? naps : [main, ...naps];
  const episodeMinutes = allocateRoundedMinutes([
    main?.durationMilliseconds ?? 0,
    naps.reduce((sum, episode) => sum + episode.durationMilliseconds, 0)
  ]);
  const mainSleepMinutes = main === null ? null : episodeMinutes[0];
  const napMinutes = episodeMinutes[1];

  const allDetailed = included.length > 0 && included.every((episode) => episode.detailed);
  const oneAggregateSource = included.length > 0
    && included.every((episode) => !episode.detailed && episode.sourceRecord === included[0].sourceRecord);
  const preserveAggregateStages = oneAggregateSource
    && included.every((episode) => episode.aggregateStagesAvailable);
  const aggregateSource = preserveAggregateStages ? included[0].sourceRecord : null;

  const includedSegments = included.flatMap((episode) => episode.segments);
  const observedStages = new Set(includedSegments.map((segment) => segment.stage));
  const stageNames = ["core", "deep", "rem", "unspecified"];
  const stageMilliseconds = stageNames.map((stage) => (
    includedSegments
      .filter((segment) => segment.stage === stage)
      .reduce((sum, segment) => sum + segment.endMilliseconds - segment.startMilliseconds, 0)
  ));
  const stageMinutes = allocateRoundedMinutes(stageMilliseconds);
  const stageValue = (stage, index) => {
    if (allDetailed) return observedStages.has(stage) ? stageMinutes[index] : null;
    return preserveAggregateStages ? finiteNonNegative(aggregateSource?.[`${stage}SleepMinutes`]) : null;
  };

  const mainAwake = main?.segments.filter((segment) => segment.stage === "awake") ?? [];
  const supportsAwakening = main !== null && main.segments.some(
    (segment) => ["awake", "core", "deep", "rem"].includes(segment.stage)
  );
  const detailedAwakeMinutes = supportsAwakening
    ? Math.round(mainAwake.reduce(
      (sum, segment) => sum + segment.endMilliseconds - segment.startMilliseconds,
      0
    ) / minuteMilliseconds)
    : null;
  const detailedLongAwakenings = supportsAwakening
    ? mainAwake.filter(
      (segment) => segment.endMilliseconds - segment.startMilliseconds >= 5 * minuteMilliseconds
    ).length
    : null;
  const outputSegments = allDetailed ? deduplicatedSegments(includedSegments) : [];
  const mainSource = main?.sourceRecord ?? null;

  return {
    sleepMinutes: (mainSleepMinutes ?? 0) + napMinutes,
    mainSleepMinutes,
    napMinutes,
    inBedMinutes: finiteNonNegative(mainSource?.inBedMinutes),
    awakeMinutes: main === null
      ? null
      : main.detailed ? detailedAwakeMinutes : finiteNonNegative(mainSource?.awakeMinutes),
    coreSleepMinutes: stageValue("core", 0),
    deepSleepMinutes: stageValue("deep", 1),
    remSleepMinutes: stageValue("rem", 2),
    unspecifiedSleepMinutes: stageValue("unspecified", 3),
    sleepStart: main?.start ?? null,
    sleepEnd: main?.end ?? null,
    longAwakenings: main === null
      ? null
      : main.detailed ? detailedLongAwakenings : finiteNonNegative(mainSource?.longAwakenings),
    sleepSegments: outputSegments.length === 0
      ? null
      : outputSegments.map(({ start, end, stage }) => ({ start, end, stage })),
    sleepingHeartRate: finiteNumber(mainSource?.sleepingHeartRate),
    heartRateVariabilitySDNN: finiteNumber(mainSource?.heartRateVariabilitySDNN)
  };
}
```

The second anchored branch intentionally returns unavailable sleep fields when an unplaceable canonical sleep collides with timestamped episodes. This avoids inventing a main/nap relationship; the canonical input remains untouched for future reprocessing.

- [ ] **Step 6: Run all projection tests**

Run:

```bash
node --test tests/sleep-day-attribution.test.mjs
```

Expected: 10 tests pass, 0 fail. Also run the test twice to confirm deterministic tie-breaking and ordering.

---

### Task 4: Analysis Alignment Without Physiological Drift

**Files:**
- Modify: `lib/health-analysis.mjs:46-80, 125-163, 298-305, 807-850, 963-968, 1001-1023, 1065-1086`
- Modify: `tests/health-analysis.test.mjs:1-110, 430-490, 1180-1300`

**Interfaces:**
- `computeSleepScore` remains source-compatible.
- `computeRecoveryContext` retains `components.previousDayActivity` but the component's `date` and metrics use the attributed record date.
- Existing association IDs remain unchanged; their pairs become same-attributed-day pairs.
- SRI and timing derive their observation date from `sleepEnd`, falling back to the record date only when necessary.

- [ ] **Step 1: Replace next-day association tests with same-day expectations**

Replace the first association test in `tests/health-analysis.test.mjs` with:

```js
test("sleep-day associations pair exercise, quests, sleep score, and bedtime on the attributed date", () => {
  const healthRecords = [
    {
      date: "2026-07-09",
      exerciseMinutes: 42,
      mainSleepMinutes: 480,
      awakeMinutes: 0,
      sleepStart: "2026-07-09T23:50:00+08:00",
      sleepEnd: "2026-07-10T07:00:00+08:00",
      longAwakenings: 0
    },
    {
      date: "2026-07-10",
      exerciseMinutes: 7,
      mainSleepMinutes: 480,
      awakeMinutes: 0,
      sleepStart: "2026-07-11T00:10:00+08:00",
      sleepEnd: "2026-07-11T07:00:00+08:00",
      longAwakenings: 0
    }
  ];
  const entries = [{
    date: "2026-07-09",
    completedHabitIds: ["walk"],
    activeHabitIds: ["walk", "read"]
  }];

  const pairs = buildHabitHealthPairSets({
    healthRecords,
    entries,
    startDate: "2026-07-09",
    endDate: "2026-07-10",
    sleepTargetMinutes: 480
  });

  assert.deepEqual(pairs["exercise-next-sleep-score"], [
    { date: "2026-07-09", x: 42, y: 100 },
    { date: "2026-07-10", x: 7, y: 100 }
  ]);
  assert.equal(pairs["quest-completion-next-bedtime-consistency"].length, 1);
  assert.equal(pairs["quest-completion-next-bedtime-consistency"][0].date, "2026-07-09");
  assert.equal(pairs["quest-completion-next-bedtime-consistency"][0].x, 50);
  assert.ok(pairs["quest-completion-next-bedtime-consistency"][0].y > 95);
});
```

- [ ] **Step 2: Add timing and SRI invariance tests**

Append near the current regularity tests:

```js
test("sleep-day relabeling does not change timestamp-based timing or SRI", () => {
  const canonical = identicalSleepRecords("2026-07-14", 14);
  const attributed = canonical.map((record) => ({ ...record, date: addDays(record.date, -1) }));
  const canonicalScore = computeSleepScore(canonical.at(-1), canonical);
  const attributedScore = computeSleepScore(attributed.at(-1), attributed);

  assert.equal(attributedScore.components.timing.overlapMinutes, canonicalScore.components.timing.overlapMinutes);
  assert.equal(attributedScore.components.timing.points, canonicalScore.components.timing.points);
  assert.equal(attributedScore.components.regularity.sri, canonicalScore.components.regularity.sri);
  assert.equal(attributedScore.components.regularity.validPairs, canonicalScore.components.regularity.validPairs);
});
```

- [ ] **Step 3: Change recovery tests to use same-date pre-sleep activity**

In `recoveryFixture`, move the selected exercise and energy values onto `record`:

```js
  const record = {
    date: "2026-07-30",
    heartRateVariabilitySDNN: 56,
    restingHeartRate: 63,
    averageHeartRate: 76,
    sleepingHeartRate: 57,
    exerciseMinutes: 33,
    activeEnergy: 430
  };
```

Delete these lines from `recoveryFixture`:

```js
  const previousDay = history.at(-1);
  previousDay.exerciseMinutes = 33;
  previousDay.activeEnergy = 430;
```

Update the recovery tests with these exact ownership changes:

```js
// Missing both metrics
delete record.exerciseMinutes;
delete record.activeEnergy;

// One available metric
record.exerciseMinutes = 33 + 1.4826 * 7;
delete record.activeEnergy;

// Two available metrics
record.exerciseMinutes = 33 + 1.4826 * 7;
record.activeEnergy = 430 + 3 * 1.4826 * 70;

// High-load comparison
highLoadFixture.record.exerciseMinutes = 10_000;
highLoadFixture.record.activeEnergy = 100_000;
```

Change the affected test names from `previous-day activity` to `pre-sleep activity`. In the configured-components test, add:

```js
  assert.equal(result.components.previousDayActivity.date, record.date);
```

Where confidence fixtures delete activity inputs, delete them from the fixture's `record`, not `history.at(-1)`. Rename `a stale date cannot replace the immediately previous calendar day` to `missing a calibration date keeps Recovery Context in calibration`; its history-count assertions remain unchanged.

- [ ] **Step 4: Run health-analysis tests and confirm the old assumptions fail**

Run:

```bash
node --test tests/health-analysis.test.mjs
```

Expected: failures in same-day association pairing, SRI/timing invariance, and activity component date.

- [ ] **Step 5: Align association definitions and pair construction**

In `lib/health-analysis.mjs`, keep IDs stable but replace their visible definitions with:

```js
const associationDefinitions = Object.freeze([
  {
    id: "prior-night-sleep-score-completion",
    xMetric: "That night's Sleep Score",
    yMetric: "Same-day quest completion",
    alignment: "Sleep is assigned from episode start using the 08:00 cutoff and paired with quest completion on that attributed day.",
    method: "Spearman rho with a deterministic 1,000-iteration bootstrap confidence interval."
  },
  {
    id: "sleep-duration-completion",
    xMetric: "That night's sleep duration",
    yMetric: "Same-day quest completion",
    alignment: "Sleep duration and quest completion are paired on the same attributed sleep day.",
    method: "Spearman rho with a deterministic 1,000-iteration bootstrap confidence interval."
  },
  {
    id: "sleep-regularity-completion",
    xMetric: "That night's sleep regularity",
    yMetric: "Same-day quest completion",
    alignment: "Sleep regularity and quest completion are paired on the same attributed sleep day.",
    method: "Spearman rho with a deterministic 1,000-iteration bootstrap confidence interval."
  },
  {
    id: "exercise-next-sleep-score",
    xMetric: "Exercise minutes",
    yMetric: "That night's Sleep Score",
    alignment: "Exercise and Sleep Score are paired on the same attributed sleep day.",
    method: "Spearman rho with a deterministic 1,000-iteration bootstrap confidence interval."
  },
  {
    id: "quest-completion-next-bedtime-consistency",
    xMetric: "Quest completion",
    yMetric: "That night's bedtime consistency",
    alignment: "Quest completion and bedtime consistency are paired on the same attributed sleep day.",
    method: "Bedtime consistency is circular local-clock distance from the circular mean bedtime; association uses Spearman rho with a deterministic 1,000-iteration bootstrap confidence interval."
  }
]);
```

Replace `exerciseNextSleepPairs` and `questNextBedtimePairs` with:

```js
  const exerciseSleepPairs = records
    .filter((record) => inRange(record.date))
    .map((record) => pairRow(
      record.date,
      finiteNonNegative(record?.exerciseMinutes),
      scoreByDate.get(record.date)?.score
    ))
    .filter(Boolean);
  const questBedtimePairs = validEntries
    .filter((entry) => inRange(entry?.date))
    .map((entry) => pairRow(
      entry.date,
      completionScore(entry),
      bedtimeConsistency.get(entry.date)
    ))
    .filter(Boolean);
```

Return those arrays under the existing IDs.

- [ ] **Step 6: Preserve SRI and timing observation dates from timestamps**

Add:

```js
function localTimestampDate(value) {
  if (typeof value !== "string") return null;
  const match = value.match(/^(\d{4}-\d{2}-\d{2})T/);
  return match && dateOrdinal(match[1]) !== null ? match[1] : null;
}

function sleepObservationDate(record) {
  return localTimestampDate(record?.sleepEnd) ?? record?.date ?? null;
}
```

Change `computeSleepScore` to call:

```js
  const regularity = regularityComponent(history, record);
```

Change `regularityComponent` to:

```js
function regularityComponent(history, record) {
  const details = sleepRegularityDetails(history, sleepObservationDate(record));
  const sri = details?.sri ?? null;
  const points = sri === null ? null : sleepComponentMaximums.regularity * sri / 100;
  return {
    maximum: sleepComponentMaximums.regularity,
    availableMaximum: points === null ? 0 : sleepComponentMaximums.regularity,
    sri,
    validPairs: details?.validPairs ?? null,
    validMinutePairs: details?.validMinutePairs ?? null,
    windowDays: sleepWindowDays,
    points
  };
}
```

Inside `sleepRegularityDetails`, derive each map key with `dateOrdinal(sleepObservationDate(record))` instead of `dateOrdinal(record.date)`. In `timingComponent`, derive `endDate` with:

```js
  const endDate = dateOrdinal(localTimestampDate(record?.sleepEnd));
```

- [ ] **Step 7: Use attributed-day activity while preserving the API key**

Change the recovery call to:

```js
  const previousDayActivity = activityComponent(record, history);
```

Replace `activityComponent` with:

```js
function activityComponent(record, history) {
  const date = dateOrdinal(record?.date) === null ? null : record.date;
  const exerciseMinutes = activityMetric(record, history, "exerciseMinutes", date);
  const activeEnergy = activityMetric(record, history, "activeEnergy", date);
  const deviations = [exerciseMinutes, activeEnergy]
    .filter((metric) => metric.available)
    .map((metric) => metric.nonnegativeDeviation);
  const loadDeviation = deviations.length === 0
    ? null
    : deviations.reduce((sum, value) => sum + value, 0) / deviations.length;

  return {
    weight: recoveryWeights.previousDayActivity,
    date,
    points: loadDeviation === null ? null : round(clamp(75 - 20 * loadDeviation, 25, 75)),
    loadDeviation: loadDeviation === null ? null : round(loadDeviation),
    metrics: { exerciseMinutes, activeEnergy }
  };
}
```

- [ ] **Step 8: Run the analysis suite**

Run:

```bash
node --test tests/health-analysis.test.mjs
```

Expected: all health-analysis tests pass. Existing score weights, medical disclaimers, confidence thresholds, and association IDs remain unchanged.

---

### Task 5: Read-API and Dashboard Integration

**Files:**
- Modify: `lib/app-server.mjs:1-30, 311-316, 527-553, 546-610`
- Modify: `tests/dashboard-api.test.mjs`

**Interfaces:**
- Consumes: `projectHealthRecords(records)` from Tasks 2 and 3.
- `POST /api/health/import` continues to return canonical imported records.
- `GET /api/health/summary` and `GET /api/dashboard` expose projected analytical records.
- One dashboard response uses one projected array for selected health, score, recovery, analysis, and trends.

- [ ] **Step 1: Add a failing API projection and canonical-storage test**

Append to `tests/dashboard-api.test.mjs`:

```js
test("read APIs project sleep to its attributed day without moving activity or rewriting imports", async (t) => {
  const seedHealthRecords = [
    healthRecord("2026-07-10", 0, {
      mainSleepMinutes: null,
      sleepStart: null,
      sleepEnd: null,
      steps: 1_111,
      exerciseMinutes: 11,
      activeEnergy: 211,
      restingHeartRate: 61,
      averageHeartRate: 71
    }),
    healthRecord("2026-07-11", 420, {
      sleepStart: "2026-07-10T23:00:00+08:00",
      sleepEnd: "2026-07-11T06:00:00+08:00",
      steps: 2_222,
      exerciseMinutes: 22,
      activeEnergy: 322,
      restingHeartRate: 62,
      averageHeartRate: 72,
      sleepingHeartRate: 52,
      heartRateVariabilitySDNN: 48
    })
  ];
  const app = await startTestServer({ seedHealthRecords, now: fixedNow, timeZone: "Asia/Singapore" });
  t.after(app.close);
  const healthPath = join(app.dataDir, "health-imports.json");
  const before = await readFile(healthPath, "utf8");

  const summary = await getJson(app, "/api/health/summary?days=2");
  const july10 = summary.records.find((record) => record.date === "2026-07-10");
  const july11 = summary.records.find((record) => record.date === "2026-07-11");
  assert.equal(july10.mainSleepMinutes, 420);
  assert.equal(july10.steps, 1_111);
  assert.equal(july10.sleepingHeartRate, 52);
  assert.equal(july11.mainSleepMinutes, null);
  assert.equal(july11.steps, 2_222);
  assert.equal(july11.restingHeartRate, 62);

  const dashboard = await getJson(app, "/api/dashboard?date=2026-07-10&days=2");
  assert.equal(dashboard.health.record.mainSleepMinutes, 420);
  assert.equal(dashboard.health.record.steps, 1_111);
  assert.equal(dashboard.trends.find((row) => row.date === "2026-07-10").sleepMinutes, 420);
  assert.equal(await readFile(healthPath, "utf8"), before);
});
```

- [ ] **Step 2: Add a failing projection-before-filter boundary test**

Append:

```js
test("health summary projects before applying its oldest visible-date cutoff", async (t) => {
  const app = await startTestServer({
    seedHealthRecords: [healthRecord("2026-07-12", 420, {
      sleepStart: "2026-07-11T23:00:00+08:00",
      sleepEnd: "2026-07-12T06:00:00+08:00"
    })],
    now: fixedNow,
    timeZone: "Asia/Singapore"
  });
  t.after(app.close);

  const summary = await getJson(app, "/api/health/summary?days=1");
  const attributed = summary.records.find((record) => record.date === "2026-07-11");
  assert.equal(attributed.mainSleepMinutes, 420);
});

test("a 120-day read reinterprets existing history without a new import", async (t) => {
  const endDate = "2026-07-11";
  const seedHealthRecords = Array.from({ length: 121 }, (_, index) => {
    const date = addDays(endDate, index - 120);
    return healthRecord(date, 420, {
      sleepStart: `${addDays(date, -1)}T23:00:00+08:00`,
      sleepEnd: `${date}T07:00:00+08:00`,
      steps: 1_000 + index
    });
  });
  const app = await startTestServer({ seedHealthRecords, now: fixedNow, timeZone: "Asia/Singapore" });
  t.after(app.close);

  const summary = await getJson(app, "/api/health/summary?days=120");
  const sampleDate = addDays(endDate, -60);
  const sample = summary.records.find((record) => record.date === sampleDate);
  assert.equal(summary.records.length, 120);
  assert.equal(sample.mainSleepMinutes, 420);
  assert.equal(sample.steps, 1_060);
  assert.equal(summary.records.find((record) => record.date === endDate).mainSleepMinutes, null);
});
```

- [ ] **Step 3: Run dashboard API tests and confirm they fail on canonical date reads**

Run:

```bash
node --test tests/dashboard-api.test.mjs
```

Expected: the three new tests fail because read routes still use canonical `record.date`.

- [ ] **Step 4: Integrate projection into the server's read paths**

Add this import in `lib/app-server.mjs`:

```js
import { projectHealthRecords } from "./sleep-day-attribution.mjs";
```

Change the health summary read route to project before filtering:

```js
      const records = projectHealthRecords(await readHealthRecords(dataDir));
      json(res, 200, { records: records.filter((record) => record.date >= cutoff) });
```

At the top of `buildDashboard`, add:

```js
  const projectedHealthRecords = projectHealthRecords(healthRecords);
```

Use `projectedHealthRecords` for `selectedRecord`, `computeSleepScore`, `computeRecoveryContext`, `analyzeHabitHealth`, and every `trendRow` call. Keep:

```js
    sync: { latestImportedAt: latestImportedAt(healthRecords), serverDate },
```

so sync freshness remains canonical.

- [ ] **Step 5: Verify the import response remains canonical**

Extend the first new API test with:

```js
  const imported = await requestJson(app, "/api/health/import", {
    method: "POST",
    body: healthRecord("2026-07-11", 420, {
      sleepStart: "2026-07-10T23:00:00+08:00",
      sleepEnd: "2026-07-11T06:00:00+08:00"
    })
  });
  assert.equal(imported.status, 200);
  assert.equal(imported.body.records.find((record) => record.date === "2026-07-11").mainSleepMinutes, 420);
```

Read the file after this intentional import and assert its stored record remains dated `2026-07-11`; do not compare it with the pre-import byte string after the write.

- [ ] **Step 6: Run API and projection suites together**

Run:

```bash
node --test tests/sleep-day-attribution.test.mjs tests/dashboard-api.test.mjs
```

Expected: all tests pass with no persisted rewrite during GET requests.

---

### Task 6: User-Facing Copy and Documentation

**Files:**
- Modify: `public/js/views.js:31-37, 143-145, 290-295, 560-565`
- Modify: `tests/frontend-views.test.mjs`
- Modify: `README.md:76-103, 166-196, 206-220`
- Modify: `ios-health-sync/README.md:97-115`

**Interfaces:**
- Existing DOM structure and association IDs remain unchanged.
- Visible copy says `sleep day`, `that night's`, and `Pre-sleep activity`.
- Documentation clearly separates canonical iPhone date from analytical web-app date.

- [ ] **Step 1: Add a failing frontend copy contract**

Append to `tests/frontend-views.test.mjs`:

```js
test("sleep-day copy avoids sleep-ending and previous-day labels", async () => {
  const views = await readFile(new URL("public/js/views.js", root), "utf8");
  assert.match(views, /That night's Sleep Score and same-day quests/);
  assert.match(views, /Score by sleep day/);
  assert.match(views, /Pre-sleep activity/);
  assert.doesNotMatch(views, /sleep-ending date/i);
  assert.doesNotMatch(views, /Previous-day activity/);
  assert.doesNotMatch(views, /Prior-night Sleep Score/);
});
```

- [ ] **Step 2: Add a failing documentation contract**

Append to `tests/sleep-day-attribution.test.mjs` and add the `readFile` import at the top:

```js
test("documentation distinguishes canonical imports from analytical sleep days", async () => {
  const rootReadme = await readFile(new URL("../README.md", import.meta.url), "utf8");
  const syncReadme = await readFile(new URL("../ios-health-sync/README.md", import.meta.url), "utf8");
  for (const text of [rootReadme, syncReadme]) {
    assert.match(text, /08:00/);
    assert.match(text, /canonical/i);
    assert.match(text, /analytical sleep day/i);
  }
  assert.match(rootReadme, /Pre-sleep activity/);
});
```

Use this import:

```js
import { readFile } from "node:fs/promises";
```

- [ ] **Step 3: Run the copy tests and confirm old wording fails**

Run:

```bash
node --test tests/frontend-views.test.mjs tests/sleep-day-attribution.test.mjs
```

Expected: failures identify existing `sleep-ending date`, `Prior-night Sleep Score`, and `Previous-day activity` strings.

- [ ] **Step 4: Update frontend labels without changing IDs**

Use these exact replacements in `public/js/views.js`:

```js
const ASSOCIATION_LABELS = {
  "prior-night-sleep-score-completion": "That night's Sleep Score and same-day quests",
  "sleep-duration-completion": "Sleep duration and same-day quests",
  "sleep-regularity-completion": "Sleep regularity and same-day quests",
  "exercise-next-sleep-score": "Exercise and that night's Sleep Score",
  "quest-completion-next-bedtime-consistency": "Quest completion and bedtime consistency"
};
```

Replace chart subtitles with `Score by sleep day` and `Sleep Score by sleep day`. Replace the recovery component label with:

```js
      ["Pre-sleep activity", scoreData?.components?.previousDayActivity?.points]
```

- [ ] **Step 5: Update root documentation**

In `README.md`:

- Describe duration as total sleep on the analytical sleep day.
- Change the 15% component name and section heading from previous-day activity to `Pre-sleep activity`.
- State that pre-sleep activity uses exercise and energy from the attributed sleep day.
- Preserve the existing evidence weights, formulas, aortic-regurgitation boundaries, and wellness disclaimers.
- Explain that the iPhone still uploads one canonical end-dated record so daily activity remains correct.
- Explain that the web app reconstructs episodes on read and maps starts at or before `08:00` to the previous local date.
- State that naps use their own start time when segments exist and remain canonical when timing is unavailable.

- [ ] **Step 6: Update companion documentation**

In `ios-health-sync/README.md`, retain the 18:00-to-18:00 HealthKit query and end-date canonical transport description, then add:

```text
The uploaded date is the canonical transport date. The web app derives a separate analytical sleep day without rewriting this record: an episode starting at or before 08:00 local time belongs to the previous day, while a later start belongs to the current day. Main sleep and timestamped naps are attributed independently. Calendar-day activity and resting/daily-average heart values remain on the canonical date.
```

- [ ] **Step 7: Run copy, projection, and frontend tests**

Run:

```bash
node --test tests/frontend-views.test.mjs tests/sleep-day-attribution.test.mjs
```

Expected: all tests pass and `rg -n "sleep-ending|Prior-night|Previous-day activity|next sleep-ending" README.md ios-health-sync/README.md public lib` returns no user-facing obsolete claims.

---

### Task 7: Full Verification and Live Deployment

**Files:**
- Verify all modified files above.
- Deploy source to `/Users/jiarong/Documents/habitTracker` only after staging passes.
- Protect `/Users/jiarong/Documents/habitTracker/data/` and `/Users/jiarong/Documents/habitTracker/ios-health-sync/HabitHealthSync.xcodeproj/project.pbxproj`.

**Interfaces:**
- No new interface. This task proves the feature works end to end and preserves live data.

- [ ] **Step 1: Run the complete Node test suite in staging**

Run:

```bash
npm test
```

Expected: every `tests/*.test.mjs` test passes with 0 failures, cancellations, and skips caused by this feature.

- [ ] **Step 2: Run Swift regression binaries**

Run:

```bash
xcrun swiftc -warnings-as-errors ios-health-sync/SleepWindowAnalyzer.swift tests/SleepWindowAnalyzerTests.swift -o /private/tmp/SleepWindowAnalyzerTests
/private/tmp/SleepWindowAnalyzerTests
xcrun swiftc -warnings-as-errors ios-health-sync/HealthSummary.swift tests/HealthSummaryCompatibilityTests.swift -o /private/tmp/HealthSummaryCompatibilityTests
/private/tmp/HealthSummaryCompatibilityTests
```

Expected: both binaries exit 0. No Swift source change is expected.

- [ ] **Step 3: Build the iOS project without signing**

Run:

```bash
xcodebuild -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath /private/tmp/HabitHealthSyncBuild build CODE_SIGNING_ALLOWED=NO SWIFT_STRICT_CONCURRENCY=complete
```

Expected: `** BUILD SUCCEEDED **`.

- [ ] **Step 4: Fingerprint live protected files before deployment**

Run read-only checks against the live project:

```bash
shasum -a 256 /Users/jiarong/Documents/habitTracker/data/* /Users/jiarong/Documents/habitTracker/ios-health-sync/HabitHealthSync.xcodeproj/project.pbxproj
stat -f '%N|%z|%m' /Users/jiarong/Documents/habitTracker/data/* /Users/jiarong/Documents/habitTracker/ios-health-sync/HabitHealthSync.xcodeproj/project.pbxproj
node -e 'const fs=require("fs");const p="/Users/jiarong/Documents/habitTracker/data/health-imports.json";const r=JSON.parse(fs.readFileSync(p,"utf8"));console.log(JSON.stringify({count:r.length,first:r[0]?.date??null,last:r.at(-1)?.date??null}))'
```

Save the output in the execution log. Do not redirect it into the live project.

- [ ] **Step 5: Sync staged source to the live folder with protected exclusions**

Request filesystem escalation, then run:

```bash
rsync -a --exclude 'data/' --exclude 'node_modules/' --exclude '.git/' --exclude '.superpowers/' --exclude 'xcuserdata/' --exclude '*.xcuserstate' --exclude 'DerivedData/' --exclude 'build/' --exclude 'ios-health-sync/HabitHealthSync.xcodeproj/project.pbxproj' /Users/jiarong/Documents/Codex/2026-07-10/is-it/work/habitTracker/ /Users/jiarong/Documents/habitTracker/
```

Expected: source and tests update; live Health JSON and Xcode signing project are untouched. Do not add `--delete`.

- [ ] **Step 6: Re-run Node tests from the live project**

Run:

```bash
npm test
```

with working directory `/Users/jiarong/Documents/habitTracker`.

Expected: the same full pass as staging.

- [ ] **Step 7: Restart the live server cleanly**

Stop the existing server session with Ctrl-C, wait for process exit, then start:

```bash
npm start
```

from `/Users/jiarong/Documents/habitTracker`. Keep the new session running and confirm it reports `http://127.0.0.1:3000` or the next available port.

- [ ] **Step 8: Verify live API behavior using existing Health data**

Read the most recent canonical record's `sleepStart`, compute its expected attributed date with the new pure helper, and request both dates from `/api/dashboard`. Confirm:

- sleep appears on the expected attributed day;
- the source day's steps, exercise, active energy, resting HR, and average HR remain there;
- sleeping HR and HRV appear with main sleep;
- a day without main sleep does not promote a nap;
- trends use the attributed date;
- the server reports no exception.

- [ ] **Step 9: Perform browser verification**

Use the `browser:control-in-app-browser` skill. Check `#today`, `#sleep`, and `#trends` at:

- desktop: `1440x900`;
- mobile: `390x844`.

Confirm no overlap, clipped text, blank charts, stale sleep-ending wording, or console errors. Verify the selected date navigation shows the moved sleep consistently in Today and Sleep. Reset the browser to the working live tab and desktop viewport when finished.

- [ ] **Step 10: Prove live protected data is unchanged**

Repeat the exact checksum, stat, count, and date-range commands from Step 4. Expected: every protected file checksum, size, modification time, record count, first date, and last date matches the pre-deployment values.

- [ ] **Step 11: Final scope review**

Run:

```bash
rg -n "sleep-ending|Prior-night|Previous-day activity|next sleep-ending" README.md ios-health-sync/README.md public lib
```

Expected: no obsolete user-facing claims. Review the final diff with `diff -ru` between staging and live while excluding protected files, because Git diff is unavailable. Confirm no unrelated refactor, dependency, HealthKit source change, or signing change entered the feature.

---

## Completion Criteria

- Existing and future records are interpreted with the inclusive 08:00 start rule.
- Naps remain naps and are attributed independently when timestamped.
- Calendar activity and daily heart fields never move.
- Sleep-period heart fields follow main sleep.
- SRI and timing values do not change merely because the display date changed.
- Recovery and relationship analysis use the attributed pre-sleep day.
- GET APIs expose projection; POST imports and persisted JSON remain canonical.
- All Node tests, Swift runners, the unsigned iOS build, live API checks, and desktop/mobile browser checks pass.
- Live Health JSON and Xcode signing project fingerprints remain identical.
