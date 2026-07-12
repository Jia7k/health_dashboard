import test from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";

import { calculateProgress, streakForHabit } from "../lib/gamification.mjs";
import { computeRecoveryContext, computeSleepScore } from "../lib/health-analysis.mjs";
import { projectHealthRecords } from "../lib/sleep-day-attribution.mjs";

const fixturePath = new URL("./fixtures/dashboard-parity.json", import.meta.url);

test("dashboard parity fixture remains the behavior oracle", async () => {
  const fixture = JSON.parse(await readFile(fixturePath, "utf8"));
  const expectedRootKeys = ["schemaVersion", "statistics", "sleepScores", "recovery", "gamification"].sort();
  assert.deepEqual(Object.keys(fixture).sort(), expectedRootKeys);
  assert.equal(fixture.schemaVersion, 1);

  const caseIds = [
    ...fixture.statistics,
    ...fixture.sleepScores,
    ...fixture.recovery,
    ...fixture.gamification
  ].map(({ id }) => id);
  const expectedCaseIds = [
    "complete-night",
    "duration-only",
    "missing-duration",
    "partial-continuity",
    "regularity-midnight",
    "calibrating-recovery",
    "mature-recovery",
    "full-board-xp",
    "archived-streak"
  ].sort();
  assert.equal(caseIds.length, expectedCaseIds.length);
  assert.equal(new Set(caseIds).size, 9);
  assert.deepEqual([...caseIds].sort(), expectedCaseIds);

  for (const item of fixture.statistics) {
    assert.deepEqual(projectHealthRecords(item.records).map(selectProjectedRecord), item.expected, item.id);
  }

  for (const item of fixture.sleepScores) {
    const score = computeSleepScore(item.record, item.history);
    assert.deepEqual(selectSleepScore(item.id, score), item.expected, item.id);
  }

  for (const item of fixture.recovery) {
    const recovery = computeRecoveryContext(item.record, item.history, item.sleepScore);
    assert.deepEqual(selectRecovery(recovery), item.expected, item.id);
  }

  for (const item of fixture.gamification) {
    assert.deepEqual(calculateProgress(item.habits, item.entries, item.date), item.expectedProgress, item.id);
    if (item.expectedStreak) {
      assert.deepEqual(streakForHabit(item.entries, item.habitId, item.date), item.expectedStreak, item.id);
    }
  }
});

function selectProjectedRecord(record) {
  const { date, sleepMinutes, mainSleepMinutes, napMinutes, sleepStart, sleepEnd, longAwakenings } = record;
  return { date, sleepMinutes, mainSleepMinutes, napMinutes, sleepStart, sleepEnd, longAwakenings };
}

function selectSleepScore(id, score) {
  if (id === "partial-continuity") {
    const { method, asleepMinutes, segmentCoverage, awakePoints } = score.components.continuity;
    return {
      score: score.score,
      continuity: { method, asleepMinutes, segmentCoverage, awakePoints },
      rawSegmentCoverage: score.analysis.dataQuality.rawSegmentCoverage
    };
  }
  if (id === "regularity-midnight") {
    const { sri, validPairs, points } = score.components.regularity;
    const driver = score.drivers.find(({ id: driverId }) => driverId === "regularity");
    return {
      score: score.score,
      regularity: { sri, validPairs, points },
      regularityDriver: { message: driver?.message ?? null, lostPoints: driver?.lostPoints ?? null }
    };
  }

  const { totalMinutes, nightlyPoints, rollingValidDays, rollingPoints, points } = score.components.duration;
  return {
    score: score.score,
    duration: { totalMinutes, nightlyPoints, rollingValidDays, rollingPoints, points },
    confidence: score.confidence
  };
}

function selectRecovery(recovery) {
  const { status, daysCollected, daysRequired, score, availableWeight, baselineMaturity, confidence } = recovery;
  return { status, daysCollected, daysRequired, score, availableWeight, baselineMaturity, confidence };
}
