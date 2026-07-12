import test from "node:test";
import assert from "node:assert/strict";
import { startTestServer } from "./helpers.mjs";

test("legacy health import remains compatible", async (t) => {
  const now = () => new Date("2026-07-10T12:00:00.000Z");
  const app = await startTestServer({ now });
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
  const importedBody = await imported.json();
  assert.equal(importedBody.records[0].importedAt, "2026-07-10T12:00:00.000Z");

  const summary = await fetch(`${app.baseUrl}/api/health/summary?days=365`).then((response) => response.json());
  assert.equal(summary.records.length, 1);
  assert.equal(summary.records[0].date, record.date);
  assert.equal(summary.records[0].sleepMinutes, record.sleepMinutes);
  assert.equal(summary.records[0].steps, record.steps);
  assert.equal(summary.records[0].exerciseMinutes, record.exerciseMinutes);
  assert.equal(summary.records[0].activeEnergy, record.activeEnergy);
  assert.equal(summary.records[0].restingHeartRate, record.restingHeartRate);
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

test("health import replaces only matching dates and preserves quest data", async (t) => {
  const older = healthRecord("2026-07-09", 420, 4_000);
  const matching = healthRecord("2026-07-10", 430, 5_000);
  const newer = healthRecord("2026-07-11", 440, 6_000);
  const habits = [{
    id: "walk",
    name: "Morning walk",
    category: "Movement",
    active: true,
    createdAt: "2026-01-01T00:00:00.000Z",
    archivedAt: null
  }];
  const entries = [{
    date: "2026-07-10",
    completedHabitIds: ["walk"],
    activeHabitIds: ["walk"]
  }];
  const profile = {
    sleepTargetMinutes: 500,
    heartContext: "personal-baseline-only",
    browserMigrationCompleted: true
  };
  const app = await startTestServer({
    seedHealthRecords: [older, matching, newer],
    seedHabits: habits,
    seedEntries: entries,
    seedProfile: profile,
    now: () => new Date("2026-07-11T12:00:00.000Z")
  });
  t.after(app.close);

  const before = await fetch(`${app.baseUrl}/api/export`).then((response) => response.json());
  const replacement = {
    ...matching,
    sleepMinutes: 510,
    mainSleepMinutes: 510,
    steps: 9_999
  };
  delete replacement.importedAt;

  const imported = await fetch(`${app.baseUrl}/api/health/import`, {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ records: [replacement] })
  });
  assert.equal(imported.status, 200);

  const after = await fetch(`${app.baseUrl}/api/export`).then((response) => response.json());
  const beforeByDate = new Map(before.healthRecords.map((record) => [record.date, record]));
  const afterByDate = new Map(after.healthRecords.map((record) => [record.date, record]));

  assert.equal(JSON.stringify(afterByDate.get(older.date)), JSON.stringify(beforeByDate.get(older.date)));
  assert.equal(JSON.stringify(afterByDate.get(newer.date)), JSON.stringify(beforeByDate.get(newer.date)));
  assert.notDeepEqual(afterByDate.get(matching.date), beforeByDate.get(matching.date));
  assert.equal(afterByDate.get(matching.date).sleepMinutes, 510);
  assert.equal(afterByDate.get(matching.date).steps, 9_999);
  assert.deepEqual(after.habits, before.habits);
  assert.deepEqual(after.entries, before.entries);
  assert.deepEqual(after.profile, before.profile);
});

test("stage-only Health mutations do not change dashboard sleep or Recovery Context", async (t) => {
  const now = () => new Date("2026-07-11T12:00:00.000Z");
  const records = Array.from({ length: 29 }, (_, index) => (
    healthRecord(addDays("2026-07-11", index - 28), 480, 5_000)
  ));
  const changedRecords = records.map((record) => (
    record.date === "2026-07-11"
      ? { ...record, coreSleepMinutes: 0, deepSleepMinutes: 480, remSleepMinutes: 0 }
      : record
  ));
  const baselineApp = await startTestServer({ seedHealthRecords: records, now });
  const changedApp = await startTestServer({ seedHealthRecords: changedRecords, now });
  t.after(baselineApp.close);
  t.after(changedApp.close);

  const [baseline, changed] = await Promise.all([
    fetch(`${baselineApp.baseUrl}/api/dashboard?date=2026-07-11&days=1`).then((response) => response.json()),
    fetch(`${changedApp.baseUrl}/api/dashboard?date=2026-07-11&days=1`).then((response) => response.json())
  ]);

  assert.equal(changed.health.sleepScore.score, baseline.health.sleepScore.score);
  assert.deepEqual(changed.health.sleepScore.components, baseline.health.sleepScore.components);
  assert.deepEqual(changed.health.recoveryContext, baseline.health.recoveryContext);
  assert.deepEqual(changed.trends[0], baseline.trends[0]);
});

test("inBedMinutes changes only conventional efficiency on the attributed sleep day", async (t) => {
  const now = () => new Date("2026-07-11T12:00:00.000Z");
  const records = Array.from({ length: 29 }, (_, index) => (
    { ...healthRecord(addDays("2026-07-11", index - 28), 480, 5_000), inBedMinutes: null }
  ));
  const changedRecords = records.map((record) => (
    record.date === "2026-07-11" ? { ...record, inBedMinutes: 540 } : record
  ));
  const baselineApp = await startTestServer({ seedHealthRecords: records, now });
  const changedApp = await startTestServer({ seedHealthRecords: changedRecords, now });
  t.after(baselineApp.close);
  t.after(changedApp.close);

  const [baseline, changed] = await Promise.all([
    fetch(`${baselineApp.baseUrl}/api/dashboard?date=2026-07-10&days=29`).then((response) => response.json()),
    fetch(`${changedApp.baseUrl}/api/dashboard?date=2026-07-10&days=29`).then((response) => response.json())
  ]);
  const scoreSurface = (payload) => ({
    score: payload.health.sleepScore.score,
    coverage: payload.health.sleepScore.coverage,
    confidence: payload.health.sleepScore.confidence,
    components: {
      ...payload.health.sleepScore.components,
      continuity: {
        ...payload.health.sleepScore.components.continuity,
        conventionalEfficiency: null
      }
    },
    drivers: payload.health.sleepScore.drivers,
    trends: payload.trends,
    recovery: payload.health.recoveryContext,
    associations: payload.analysis.relationships
  });

  assert.deepEqual(scoreSurface(changed), scoreSurface(baseline));
  assert.equal(baseline.health.sleepScore.components.continuity.conventionalEfficiency, null);
  assert.equal(changed.health.sleepScore.components.continuity.conventionalEfficiency, 480 / 540);
});

function healthRecord(date, sleepMinutes, steps) {
  return {
    date,
    sleepMinutes,
    mainSleepMinutes: sleepMinutes,
    napMinutes: 0,
    inBedMinutes: sleepMinutes + 30,
    awakeMinutes: 30,
    coreSleepMinutes: sleepMinutes - 180,
    deepSleepMinutes: 90,
    remSleepMinutes: 90,
    unspecifiedSleepMinutes: 0,
    sleepStart: `${date}T00:00:00+08:00`,
    sleepEnd: `${date}T08:00:00+08:00`,
    longAwakenings: 1,
    sleepSegments: [],
    steps,
    exerciseMinutes: 30,
    activeEnergy: 450,
    restingHeartRate: 62,
    averageHeartRate: 72,
    sleepingHeartRate: 54,
    heartRateVariabilitySDNN: 48.5,
    source: "healthkit",
    importedAt: "2026-07-11T01:00:00.000Z"
  };
}

function addDays(date, amount) {
  const value = new Date(`${date}T00:00:00.000Z`);
  value.setUTCDate(value.getUTCDate() + amount);
  return value.toISOString().slice(0, 10);
}
