import test from "node:test";
import assert from "node:assert/strict";
import {
  buildPersonalBaseline,
  buildHabitHealthPairSets,
  computeRecoveryContext,
  computeSleepRegularityIndex,
  computeSleepScore,
  describeBaselineDeviation,
  sleepScoreLabel
} from "../lib/health-analysis.mjs";

const detailedSegments = [
  segment("2026-07-13T23:00:00+08:00", "2026-07-14T03:00:00+08:00", "core"),
  segment("2026-07-14T03:00:00+08:00", "2026-07-14T04:12:00+08:00", "deep"),
  segment("2026-07-14T04:12:00+08:00", "2026-07-14T04:24:00+08:00", "awake"),
  segment("2026-07-14T04:24:00+08:00", "2026-07-14T06:24:00+08:00", "rem"),
  segment("2026-07-14T06:24:00+08:00", "2026-07-14T07:00:00+08:00", "awake")
];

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

test("out-of-range future bedtimes cannot change historical bedtime-consistency pairs", () => {
  const healthRecords = [
    {
      date: "2026-07-09",
      exerciseMinutes: 20,
      mainSleepMinutes: 480,
      awakeMinutes: 0,
      sleepStart: "2026-07-08T23:50:00+08:00",
      sleepEnd: "2026-07-09T07:00:00+08:00",
      longAwakenings: 0
    },
    {
      date: "2026-07-10",
      exerciseMinutes: 30,
      mainSleepMinutes: 480,
      awakeMinutes: 0,
      sleepStart: "2026-07-10T00:10:00+08:00",
      sleepEnd: "2026-07-10T07:00:00+08:00",
      longAwakenings: 0
    }
  ];
  const entries = [{
    date: "2026-07-09",
    completedHabitIds: ["walk"],
    activeHabitIds: ["walk"]
  }];
  const input = {
    entries,
    startDate: "2026-07-09",
    endDate: "2026-07-10",
    sleepTargetMinutes: 480
  };

  const before = buildHabitHealthPairSets({ ...input, healthRecords });
  const after = buildHabitHealthPairSets({
    ...input,
    healthRecords: [...healthRecords, {
      date: "2026-08-01",
      exerciseMinutes: 10_000,
      mainSleepMinutes: 480,
      awakeMinutes: 0,
      sleepStart: "2026-08-01T12:00:00+08:00",
      sleepEnd: "2026-08-01T20:00:00+08:00",
      longAwakenings: 0
    }]
  });

  assert.deepEqual(
    after["quest-completion-next-bedtime-consistency"],
    before["quest-completion-next-bedtime-consistency"]
  );
  assert.deepEqual(after["exercise-next-sleep-score"], before["exercise-next-sleep-score"]);
  assert.equal(before["quest-completion-next-bedtime-consistency"].length, 1);
  assert.equal(before["exercise-next-sleep-score"].length, 2);
});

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

test("SRI requires seven valid consecutive day pairs", () => {
  assert.equal(
    computeSleepRegularityIndex(identicalSleepRecords("2026-07-14", 7), "2026-07-14"),
    null
  );
  assert.equal(
    computeSleepRegularityIndex(identicalSleepRecords("2026-07-14", 8), "2026-07-14"),
    100
  );
});

test("SRI compares every minute with the minute exactly one day later", () => {
  const records = identicalSleepRecords("2026-07-14", 8);
  records.at(-1).sleepStart = "2026-07-14T00:00:00+08:00";
  records.at(-1).sleepEnd = "2026-07-14T08:00:00+08:00";

  const expected = 100 * (6 * 1_440 + 1_320) / (7 * 1_440);
  const result = computeSleepRegularityIndex(records, "2026-07-14");

  assert.ok(Math.abs(result - expected) < 1e-10);
});

test("SRI distinguishes daytime intervals across the former noon boundary", () => {
  const records = daytimeSleepRecords("2026-07-14", 8, "10:00", "15:00");
  records.at(-1).sleepStart = "2026-07-14T13:00:00+08:00";
  records.at(-1).sleepEnd = "2026-07-14T17:00:00+08:00";

  const expected = 100 * (6 * 1_440 + 1_140) / (7 * 1_440);
  const result = computeSleepRegularityIndex(records, "2026-07-14");

  assert.ok(Math.abs(result - expected) < 1e-10);
});

test("SRI preserves seven usable day pairs across an offset transition", () => {
  const records = identicalSleepRecords("2026-07-14", 8);
  for (const record of records.slice(4)) {
    record.sleepStart = record.sleepStart.replace("+08:00", "+09:00");
    record.sleepEnd = record.sleepEnd.replace("+08:00", "+09:00");
  }

  const result = computeSleepRegularityIndex(records, "2026-07-14");

  assert.notEqual(result, null);
  assert.ok(result > 98 && result < 100);
});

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

test("optional-second timestamps preserve timing and SRI after sleep-day relabeling", () => {
  const withoutSeconds = (timestamp) => timestamp.replace(/:00(?=(?:Z|[+-]\d{2}:\d{2})$)/, "");
  const canonical = identicalSleepRecords("2026-07-14", 14).map((record) => ({
    ...record,
    sleepStart: withoutSeconds(record.sleepStart),
    sleepEnd: withoutSeconds(record.sleepEnd)
  }));
  const attributed = canonical.map((record) => ({ ...record, date: addDays(record.date, -1) }));
  const canonicalScore = computeSleepScore(canonical.at(-1), canonical);
  const attributedScore = computeSleepScore(attributed.at(-1), attributed);

  assert.equal(canonicalScore.components.timing.points, 10);
  assert.equal(attributedScore.components.timing.points, 10);
  assert.equal(canonicalScore.components.regularity.sri, 100);
  assert.equal(attributedScore.components.regularity.sri, 100);
  assert.equal(attributedScore.components.regularity.validPairs, canonicalScore.components.regularity.validPairs);
});

test("public SRI helper preserves seven-pair results for attributed target dates", () => {
  const canonical = identicalSleepRecords("2026-07-14", 8);
  const attributed = canonical.map((record) => ({ ...record, date: addDays(record.date, -1) }));

  assert.equal(computeSleepRegularityIndex(canonical, canonical.at(-1).date), 100);
  assert.equal(computeSleepRegularityIndex(attributed, attributed.at(-1).date), 100);
  assert.equal(computeSleepRegularityIndex(canonical, "2026-07-15"), 100);
});

test("malformed sleepEnd values fall back before future history can supply a seventh SRI pair", () => {
  const history = identicalSleepRecords("2026-07-14", 8);
  const malformedSleepEnds = [
    "2026-07-14Tnot-a-time",
    "2026-07-14T25:00:00+08:00",
    "2026-07-14T07:00:00",
    "2026-07-14T07:00:00+24:00",
    "2026-07-14T07:00:00+08:00junk"
  ];

  for (const sleepEnd of malformedSleepEnds) {
    const record = { ...history.at(-2), sleepEnd };
    const result = computeSleepScore(record, history);

    assert.equal(result.components.regularity.sri, null, sleepEnd);
    assert.equal(result.components.regularity.validPairs, null, sleepEnd);
    assert.equal(result.components.timing.points, null, sleepEnd);
  }
});

test("sleepEnd-only records cannot supply the seventh SRI day pair", () => {
  const records = identicalSleepRecords("2026-07-14", 8);
  delete records.at(-1).sleepStart;

  assert.equal(computeSleepRegularityIndex(records, "2026-07-14"), null);
});

test("reversed sleep intervals cannot supply the seventh SRI day pair", () => {
  const records = identicalSleepRecords("2026-07-14", 8);
  records.at(-1).sleepStart = "2026-07-14T08:00:00+08:00";
  records.at(-1).sleepEnd = "2026-07-14T07:00:00+08:00";

  assert.equal(computeSleepRegularityIndex(records, "2026-07-14"), null);
});

test("out-of-window sleep intervals cannot supply the seventh SRI day pair", () => {
  const records = identicalSleepRecords("2026-07-14", 8);
  records.at(-1).sleepStart = "2026-07-14T19:00:00+08:00";
  records.at(-1).sleepEnd = "2026-07-14T20:00:00+08:00";

  assert.equal(computeSleepRegularityIndex(records, "2026-07-14"), null);
});

test("awake burden has exact 20, 40, and 60 minute boundaries", () => {
  const points = (awakeMinutes) => computeSleepScore({
    date: "2026-07-14",
    mainSleepMinutes: 420,
    awakeMinutes,
    sleepStart: "2026-07-13T23:00:00+08:00",
    sleepEnd: "2026-07-14T07:00:00+08:00"
  }, []).components.continuity.awakePoints;

  assert.equal(points(20), 20);
  assert.equal(points(40), 10);
  assert.equal(points(60), 0);
});

test("partial segment coverage stays descriptive without earning awake points", () => {
  const result = computeSleepScore({
    date: "2026-07-14",
    mainSleepMinutes: 420,
    sleepStart: "2026-07-13T23:00:00+08:00",
    sleepEnd: "2026-07-14T07:00:00+08:00",
    sleepSegments: [
      segment("2026-07-13T23:00:00+08:00", "2026-07-14T01:00:00+08:00", "core")
    ]
  }, []);
  const continuity = result.components.continuity;

  assert.equal(continuity.segmentCoverage, null);
  assert.equal(continuity.asleepMinutes, null);
  assert.equal(continuity.unclassifiedMinutes, null);
  assert.equal(continuity.observedContinuity, null);
  assert.equal(continuity.awakePoints, null);
  assert.equal(continuity.method, null);
  assert.equal(continuity.source, null);
  assert.equal(result.analysis.dataQuality.rawSegmentCoverage, 0.25);
});

test("unreliable segments fall back to normalized awake minutes", () => {
  const result = computeSleepScore({
    date: "2026-07-14",
    mainSleepMinutes: 420,
    awakeMinutes: 40,
    sleepStart: "2026-07-13T23:00:00+08:00",
    sleepEnd: "2026-07-14T07:00:00+08:00",
    sleepSegments: [
      segment("2026-07-13T23:00:00+08:00", "2026-07-14T01:00:00+08:00", "core")
    ]
  }, []);
  const continuity = result.components.continuity;

  assert.equal(continuity.segmentCoverage, null);
  assert.equal(continuity.windowMinutes, 480);
  assert.equal(continuity.asleepMinutes, 420);
  assert.equal(continuity.awakeMinutes, 40);
  assert.equal(continuity.unclassifiedMinutes, 20);
  assert.equal(continuity.observedContinuity, 0.875);
  assert.equal(continuity.awakePoints, 10);
  assert.equal(continuity.method, "normalized");
  assert.equal(continuity.source, "normalized");
  assert.equal(result.analysis.dataQuality.rawSegmentCoverage, 0.25);
});

test("inBed-only segments cannot establish awake burden", () => {
  const result = computeSleepScore({
    date: "2026-07-14",
    mainSleepMinutes: 420,
    sleepStart: "2026-07-13T23:00:00+08:00",
    sleepEnd: "2026-07-14T07:00:00+08:00",
    sleepSegments: [
      segment("2026-07-13T23:00:00+08:00", "2026-07-14T07:00:00+08:00", "inBed")
    ]
  }, []);
  const continuity = result.components.continuity;

  assert.equal(continuity.segmentCoverage, null);
  assert.equal(continuity.asleepMinutes, null);
  assert.equal(continuity.awakePoints, null);
  assert.equal(continuity.method, null);
  assert.equal(result.analysis.dataQuality.rawSegmentCoverage, 0);
});

test("normalized awake evidence requires valid timestamp bounds", () => {
  const result = computeSleepScore({
    date: "2026-07-14",
    mainSleepMinutes: 420,
    awakeMinutes: 20
  }, []);

  assert.equal(result.components.continuity.windowMinutes, null);
  assert.equal(result.components.continuity.awakePoints, null);
  assert.equal(result.components.continuity.method, null);
});

test("awake burden stays unavailable without reliable segments or normalized data", () => {
  const result = computeSleepScore({
    date: "2026-07-14",
    mainSleepMinutes: 420,
    sleepStart: "2026-07-13T23:00:00+08:00",
    sleepEnd: "2026-07-14T07:00:00+08:00"
  }, []);

  assert.equal(result.components.continuity.awakeMinutes, null);
  assert.equal(result.components.continuity.awakePoints, null);
  assert.equal(result.components.continuity.method, null);
});

test("sustained-awakening points decrease from zero through four events", () => {
  const points = (longAwakenings) => computeSleepScore({
    date: "2026-07-14",
    mainSleepMinutes: 420,
    longAwakenings
  }, []).components.continuity.awakeningPoints;

  assert.deepEqual([0, 1, 2, 3, 4].map(points), [10, 7.5, 5, 2.5, 0]);
});

test("overlapping segments use awake-first stage priority", () => {
  const result = computeSleepScore({
    date: "2026-07-14",
    mainSleepMinutes: 420,
    sleepStart: "2026-07-13T23:00:00+08:00",
    sleepEnd: "2026-07-14T07:00:00+08:00",
    sleepSegments: [
      segment("2026-07-13T23:00:00+08:00", "2026-07-14T07:00:00+08:00", "core"),
      segment("2026-07-14T02:00:00+08:00", "2026-07-14T03:00:00+08:00", "awake"),
      segment("2026-07-14T02:30:00+08:00", "2026-07-14T04:00:00+08:00", "deep")
    ]
  }, []);

  assert.equal(result.components.continuity.asleepMinutes, 420);
  assert.equal(result.components.continuity.awakeMinutes, 60);
  assert.equal(result.components.continuity.awakePoints, 0);
});

test("invalid and over-24-hour intervals leave interval-based components unavailable", () => {
  const reversed = computeSleepScore({
    date: "2026-07-14",
    mainSleepMinutes: 420,
    awakeMinutes: 20,
    sleepStart: "2026-07-14T08:00:00+08:00",
    sleepEnd: "2026-07-14T07:00:00+08:00"
  }, []);
  const overDay = computeSleepScore({
    date: "2026-07-14",
    mainSleepMinutes: 420,
    awakeMinutes: 20,
    sleepStart: "2026-07-13T00:00:00+08:00",
    sleepEnd: "2026-07-14T01:00:00+08:00"
  }, []);

  assert.equal(reversed.components.timing.points, null);
  assert.equal(overDay.components.timing.points, null);
  assert.equal(reversed.components.continuity.windowMinutes, null);
  assert.equal(overDay.components.continuity.windowMinutes, null);
  assert.equal(reversed.components.continuity.awakePoints, null);
  assert.equal(reversed.components.continuity.method, null);
  assert.equal(overDay.components.continuity.awakePoints, null);
  assert.equal(overDay.components.continuity.method, null);
});

test("timing respects timestamp offsets and midnight crossing", () => {
  const result = computeSleepScore({
    date: "2026-07-14",
    mainSleepMinutes: 420,
    sleepStart: "2026-07-13T23:00:00-04:00",
    sleepEnd: "2026-07-14T07:00:00-04:00"
  }, []);

  assert.equal(result.components.timing.overlapMinutes, 120);
  assert.equal(result.components.timing.points, 10);
});

test("endpoint offset transitions suppress timing and midpoint while retaining local bedtime and wake evidence", () => {
  const cases = [
    ["spring-forward", "2026-03-08T01:30:00-05:00", "2026-03-08T03:30:00-04:00", 90, 210],
    ["fall-back", "2026-11-01T00:30:00-04:00", "2026-11-01T03:30:00-05:00", 30, 210],
    ["travel", "2026-07-13T23:00:00+08:00", "2026-07-14T07:00:00+09:00", 1_380, 420]
  ];

  for (const [label, sleepStart, sleepEnd, bedtimeMinutes, wakeTimeMinutes] of cases) {
    const record = {
      date: sleepEnd.slice(0, 10),
      mainSleepMinutes: 420,
      sleepStart,
      sleepEnd
    };
    const result = computeSleepScore(record, [record]);
    assert.equal(result.components.timing.points, null, label);
    assert.equal(result.components.timing.overlapMinutes, null, label);
    assert.equal(result.components.timing.offsetTransition, true, label);
    assert.deepEqual(result.analysis.schedule.current, {
      bedtimeMinutes,
      wakeTimeMinutes,
      midpointMinutes: null
    }, label);
  }

  const transitionHistory = Array.from({ length: 4 }, (_, index) => {
    const date = addDays("2026-07-14", index - 3);
    return {
      date,
      mainSleepMinutes: 420,
      sleepStart: `${addDays(date, -1)}T23:00:00+08:00`,
      sleepEnd: `${date}T07:00:00+09:00`
    };
  });
  const schedule = computeSleepScore(transitionHistory.at(-1), transitionHistory)
    .analysis.schedule.windows.sevenDay;
  assert.equal(schedule.validNights, 4);
  assert.equal(schedule.bedtimeVariabilityMinutes, 0);
  assert.equal(schedule.wakeTimeVariabilityMinutes, 0);
  assert.equal(schedule.midpointVariabilityMinutes, null);
});

test("overall sleep score requires nightly duration and sixty available points", () => {
  const insufficient = computeSleepScore({
    date: "2026-07-14",
    mainSleepMinutes: 420,
    longAwakenings: 0
  }, []);
  const sufficient = computeSleepScore({
    date: "2026-07-14",
    mainSleepMinutes: 420,
    awakeMinutes: 0,
    longAwakenings: 0,
    sleepStart: "2026-07-13T23:00:00+08:00",
    sleepEnd: "2026-07-14T07:00:00+08:00"
  }, []);

  assert.equal(insufficient.coverage, 30);
  assert.equal(insufficient.score, null);
  assert.equal(sufficient.coverage, 60);
  assert.equal(sufficient.score, 100);
  assert.equal(sufficient.components.duration.maximum, 35);
  assert.equal(sufficient.components.continuity.maximum, 30);
  assert.equal(sufficient.components.regularity.maximum, 25);
  assert.equal(sufficient.components.timing.maximum, 10);
  assert.deepEqual(sufficient.confidence, { score: 40.625, label: "Low" });
});

test("confidence uses finite raw segment coverage even when continuity selects normalized evidence", () => {
  const completeHistory = identicalSleepRecords("2026-07-14", 14);
  const zeroCoverageRecord = {
    ...completeHistory.at(-1),
    awakeMinutes: 0,
    longAwakenings: 0,
    sleepSegments: [segment(
      completeHistory.at(-1).sleepStart,
      completeHistory.at(-1).sleepEnd,
      "inBed"
    )]
  };
  const partialCoverageRecord = {
    ...completeHistory.at(-1),
    awakeMinutes: 0,
    longAwakenings: 0,
    sleepSegments: [segment(
      completeHistory.at(-1).sleepStart,
      "2026-07-14T01:00:00+08:00",
      "core"
    )]
  };
  const offsetlessHistory = identicalSleepRecords("2026-07-14", 12).map((record) => ({
    ...record,
    awakeMinutes: 0,
    sleepStart: record.sleepStart.replace("+08:00", "+0800"),
    sleepEnd: record.sleepEnd.replace("+08:00", "+0800")
  }));
  const mediumRecord = {
    ...offsetlessHistory.at(-1),
    longAwakenings: 0,
    sleepSegments: [segment(
      offsetlessHistory.at(-1).sleepStart,
      offsetlessHistory.at(-1).sleepEnd,
      "inBed"
    )]
  };

  const zeroCoverage = computeSleepScore(zeroCoverageRecord, completeHistory);
  const partialCoverage = computeSleepScore(partialCoverageRecord, completeHistory);
  const medium = computeSleepScore(mediumRecord, offsetlessHistory);

  assert.equal(zeroCoverage.coverage, 100);
  assert.equal(zeroCoverage.components.continuity.source, "normalized");
  assert.equal(zeroCoverage.components.continuity.segmentCoverage, null);
  assert.equal(zeroCoverage.analysis.dataQuality.rawSegmentCoverage, 0);
  assert.deepEqual(zeroCoverage.confidence, { score: 80, label: "High" });
  assert.equal(partialCoverage.components.continuity.source, "normalized");
  assert.equal(partialCoverage.components.continuity.asleepMinutes, 480);
  assert.equal(partialCoverage.components.continuity.awakeMinutes, 0);
  assert.equal(partialCoverage.analysis.dataQuality.rawSegmentCoverage, 0.25);
  assert.deepEqual(partialCoverage.confidence, { score: 85, label: "High" });
  assert.equal(medium.coverage, 65);
  assert.deepEqual(medium.confidence, { score: 62.5, label: "Medium" });
});

test("confidence omits unavailable segment coverage and cannot create a score", () => {
  const result = computeSleepScore({
    date: "2026-07-14",
    awakeMinutes: 0,
    longAwakenings: 0
  }, []);

  assert.equal(result.coverage, 10);
  assert.equal(result.score, null);
  assert.equal(result.analysis.dataQuality.rawSegmentCoverage, null);
  assert.deepEqual(result.confidence, { score: 6.25, label: "Low" });
});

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

test("schedule variability is circular and requires four valid intervals", () => {
  const history = identicalSleepRecords("2026-07-14", 4);
  history[0].sleepStart = "2026-07-10T23:50:00+08:00";
  history[0].sleepEnd = "2026-07-11T07:50:00+08:00";
  history[1].sleepStart = "2026-07-12T00:10:00+08:00";
  history[1].sleepEnd = "2026-07-12T08:10:00+08:00";
  history[2].sleepStart = "2026-07-12T23:55:00+08:00";
  history[2].sleepEnd = "2026-07-13T07:55:00+08:00";
  history[3].sleepStart = "2026-07-14T00:05:00+08:00";
  history[3].sleepEnd = "2026-07-14T08:05:00+08:00";

  const complete = computeSleepScore(history.at(-1), history);
  const insufficient = computeSleepScore(history.at(-1), history.slice(1));

  assert.equal(complete.analysis.schedule.windows.sevenDay.validNights, 4);
  assert.deepEqual(complete.analysis.schedule.current, {
    bedtimeMinutes: 5,
    wakeTimeMinutes: 485,
    midpointMinutes: 245
  });
  assert.ok(complete.analysis.schedule.windows.sevenDay.bedtimeVariabilityMinutes < 20);
  assert.equal(insufficient.analysis.schedule.windows.sevenDay.bedtimeVariabilityMinutes, null);
});

test("schedule variability is exact and midnight-safe across seven and twenty-eight dates", () => {
  const bedtimeOffsets = [
    ...Array(21).fill(0),
    -15, -10, -5, 0, 5, 10, 15
  ];
  const history = bedtimeOffsets.map((offset, index) => sleepRecordAtBedtimeOffset(
    addDays("2026-07-28", index - bedtimeOffsets.length + 1),
    offset
  ));

  const result = computeSleepScore(history.at(-1), history);

  assert.deepEqual(result.analysis.schedule.windows.sevenDay, {
    validNights: 7,
    bedtimeVariabilityMinutes: 10,
    wakeTimeVariabilityMinutes: 10,
    midpointVariabilityMinutes: 10
  });
  assert.deepEqual(result.analysis.schedule.windows.twentyEightDay, {
    validNights: 28,
    bedtimeVariabilityMinutes: 0,
    wakeTimeVariabilityMinutes: 0,
    midpointVariabilityMinutes: 0
  });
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

test("stage medians stay unavailable below five classified nights", () => {
  const result = computeSleepScore(
    stagedSleepRecords("2026-07-14", 4).at(-1),
    stagedSleepRecords("2026-07-14", 4)
  );

  assert.equal(result.analysis.stages.windows.sevenDay.validNights, 4);
  assert.equal(result.analysis.stages.windows.sevenDay.deep.medianMinutes, null);
  assert.equal(result.analysis.stages.current.deep.comparison, null);
});

test("stage windows expose exact seven-day and twenty-eight-day medians", () => {
  const history = stagedSleepRecords("2026-07-28", 28);

  const result = computeSleepScore(history.at(-1), history);

  assert.deepEqual(result.analysis.stages.windows.sevenDay.deep, {
    medianMinutes: 120,
    medianPercentage: 25
  });
  assert.deepEqual(result.analysis.stages.windows.twentyEightDay.deep, {
    medianMinutes: 120,
    medianPercentage: 25
  });
  assert.equal(result.analysis.stages.current.classifiedCoverage, 1);
  assert.equal(result.analysis.stages.current.deep.differencePercentagePoints, 0);
});

test("stage analysis exposes exact percentage-point differences from the available 28-date median", () => {
  const history = stagedSleepRecords("2026-07-28", 28);
  const result = computeSleepScore({
    ...history.at(-1),
    coreSleepMinutes: 216,
    deepSleepMinutes: 144,
    remSleepMinutes: 120
  }, history);

  assert.equal(result.analysis.stages.current.core.differencePercentagePoints, -5);
  assert.equal(result.analysis.stages.current.deep.differencePercentagePoints, 5);
  assert.equal(result.analysis.stages.current.rem.differencePercentagePoints, 0);
  assert.equal(computeSleepScore(
    stagedSleepRecords("2026-07-14", 4).at(-1),
    stagedSleepRecords("2026-07-14", 4)
  ).analysis.stages.current.deep.differencePercentagePoints, null);
});

test("stage comparisons keep minus and plus three percentage points inside the neutral band", () => {
  const history = stagedSleepRecords("2026-07-28", 28);
  const comparisonAt = (percentage) => computeSleepScore({
    ...history.at(-1),
    coreSleepMinutes: 360 - 4.8 * percentage,
    deepSleepMinutes: 4.8 * percentage,
    remSleepMinutes: 120
  }, history).analysis.stages.current.deep.comparison;

  assert.equal(comparisonAt(22), "Near your 28-day median");
  assert.equal(comparisonAt(28), "Near your 28-day median");
  assert.equal(comparisonAt(21.9), "Below your 28-day median");
  assert.equal(comparisonAt(28.1), "Above your 28-day median");
});

test("stage substitutions cannot alter score points", () => {
  const history = stagedSleepRecords("2026-07-14", 8);
  const baseline = computeSleepScore(history.at(-1), history);
  const substituted = computeSleepScore({
    ...history.at(-1),
    coreSleepMinutes: 0,
    deepSleepMinutes: 420,
    remSleepMinutes: 60
  }, history);

  assert.deepEqual(substituted.components, baseline.components);
  assert.equal(substituted.score, baseline.score);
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

test("the production no-sleep sentinel stays missing across score and every sleep association", () => {
  const history = identicalSleepRecords("2026-07-14", 14);
  const sentinel = {
    date: "2026-07-14",
    sleepMinutes: 0,
    mainSleepMinutes: null,
    sleepStart: null,
    sleepEnd: null,
    steps: 8_000,
    exerciseMinutes: 30,
    activeEnergy: 500,
    restingHeartRate: 62,
    averageHeartRate: 72,
    sleepingHeartRate: 54,
    heartRateVariabilitySDNN: 48
  };
  history[history.length - 1] = sentinel;
  const score = computeSleepScore(sentinel, history);

  assert.equal(score.components.duration.totalMinutes, null);
  assert.equal(score.components.duration.nightlyPoints, null);
  assert.equal(score.score, null);
  assert.equal(score.drivers.some((driver) => driver.id === "duration"), false);

  const entries = history.map((record) => ({
    date: record.date,
    activeHabitIds: ["walk"],
    completedHabitIds: ["walk"]
  }));
  const pairs = buildHabitHealthPairSets({
    healthRecords: history,
    entries,
    startDate: history[0].date,
    endDate: sentinel.date
  });
  for (const id of [
    "prior-night-sleep-score-completion",
    "sleep-duration-completion",
    "sleep-regularity-completion",
    "exercise-next-sleep-score",
    "quest-completion-next-bedtime-consistency"
  ]) assert.equal(pairs[id].some((row) => row.date === sentinel.date), false, id);
});

test("zero legacy total falls back to positive main sleep and naps", () => {
  const result = computeSleepScore({
    date: "2026-07-14",
    sleepMinutes: 0,
    mainSleepMinutes: 420,
    napMinutes: 30
  }, []);

  assert.equal(result.components.duration.totalMinutes, 450);
  assert.equal(result.components.duration.nightlyPoints, 20);
});

test("score drivers prioritize observed losses and use neutral evidence", () => {
  const result = computeSleepScore({
    date: "2026-07-14",
    mainSleepMinutes: 372,
    awakeMinutes: 48,
    longAwakenings: 3,
    sleepStart: "2026-07-13T23:00:00+08:00",
    sleepEnd: "2026-07-14T07:00:00+08:00"
  }, []);
  const forbidden = /normal|abnormal|healthy|unhealthy|safe|unsafe|ideal|diagnos/i;

  assert.equal(result.drivers.length, 3);
  assert.deepEqual(result.drivers.map((driver) => driver.id), ["continuity", "duration", "timing"]);
  for (const driver of result.drivers) {
    assert.equal(typeof driver.title, "string");
    assert.equal(typeof driver.message, "string");
    assert.equal(typeof driver.tone, "string");
    assert.equal(Number.isFinite(driver.points), true);
    assert.equal(Number.isFinite(driver.maximum), true);
    assert.equal(Number.isFinite(driver.lostPoints), true);
    assert.doesNotMatch(driver.message, forbidden);
  }
  assert.match(result.drivers[0].message, /48 observed awake minutes/i);
  assert.match(result.drivers[1].message, /6 h 12 min.*7 h duration anchor/i);
});

test("regularity driver rounds only its user-facing SRI to two decimals", () => {
  const history = identicalSleepRecords("2026-07-14", 8);
  history.at(-1).sleepStart = "2026-07-13T23:01:00+08:00";
  history.at(-1).sleepEnd = "2026-07-14T07:01:00+08:00";

  const result = computeSleepScore(history.at(-1), history);
  const driver = result.drivers.find(({ id }) => id === "regularity");

  assert.equal(result.components.regularity.sri, 99.98015873015873);
  assert.equal(result.components.regularity.points, 24.995039682539684);
  assert.equal(driver.message, "SRI 99.98 across 7 valid day pairs.");
});

test("partial-data drivers expose only available maxima and consistent lost points", () => {
  const result = computeSleepScore({
    date: "2026-07-14",
    mainSleepMinutes: 420,
    longAwakenings: 0
  }, []);

  assert.deepEqual(result.drivers.map(({ id, points, maximum, lostPoints }) => ({
    id,
    points,
    maximum,
    lostPoints
  })), [
    { id: "duration", points: 20, maximum: 20, lostPoints: 0 },
    { id: "continuity", points: 10, maximum: 10, lostPoints: 0 }
  ]);
  for (const driver of result.drivers) {
    assert.equal(driver.maximum - driver.points, driver.lostPoints);
  }
  assert.equal(result.components.duration.availableMaximum, 20);
  assert.equal(result.components.continuity.availableMaximum, 10);
  assert.equal(result.components.regularity.availableMaximum, 0);
  assert.equal(result.components.timing.availableMaximum, 0);
});

test("rolling-only duration loss narrates the observed seven-day average", () => {
  const history = identicalSleepRecords("2026-07-14", 7);
  for (const record of history.slice(0, -1)) record.mainSleepMinutes = 350;
  history.at(-1).mainSleepMinutes = 420;

  const result = computeSleepScore(history.at(-1), history);
  const driver = result.drivers.find(({ id }) => id === "duration");

  assert.equal(result.components.duration.nightlyPoints, 20);
  assert.equal(result.components.duration.rollingPoints, 10);
  assert.equal(driver.lostPoints, 5);
  assert.equal(driver.message, "6 h 0 min 7-day average was below the 7 h duration anchor.");
});

test("awakening-only continuity loss narrates the sustained-awakening count", () => {
  const result = computeSleepScore({
    date: "2026-07-14",
    mainSleepMinutes: 420,
    awakeMinutes: 0,
    longAwakenings: 4,
    sleepStart: "2026-07-13T23:00:00+08:00",
    sleepEnd: "2026-07-14T07:00:00+08:00"
  }, []);
  const driver = result.drivers.find(({ id }) => id === "continuity");

  assert.equal(result.components.continuity.awakePoints, 20);
  assert.equal(result.components.continuity.awakeningPoints, 0);
  assert.equal(driver.lostPoints, 10);
  assert.equal(driver.message, "4 sustained awakenings reduced continuity.");
});

test("missing score components produce no penalty drivers", () => {
  const result = computeSleepScore({ date: "2026-07-14" }, []);

  assert.equal(result.score, null);
  assert.deepEqual(result.drivers, []);
});

test("driver narration uses deterministic awake-burden tie handling", () => {
  const result = computeSleepScore({
    date: "2026-07-14",
    mainSleepMinutes: 420,
    awakeMinutes: 40,
    longAwakenings: 4,
    sleepStart: "2026-07-13T23:00:00+08:00",
    sleepEnd: "2026-07-14T07:00:00+08:00"
  }, []);
  const driver = result.drivers.find(({ id }) => id === "continuity");

  assert.equal(driver.lostPoints, 20);
  assert.equal(driver.message, "40 observed awake minutes reduced continuity.");
});

test("conventional efficiency is descriptive only when time in bed is valid", () => {
  const result = computeSleepScore({
    date: "2026-07-14",
    mainSleepMinutes: 420,
    inBedMinutes: 480
  }, []);

  assert.equal(result.components.continuity.conventionalEfficiency, 0.875);
  assert.equal("efficiencyPoints" in result.components.continuity, false);
  assert.equal(result.disclaimer, "Wearable estimate, not a medical assessment.");
});

test("inBedMinutes changes only conventional efficiency across score, recovery, and associations", () => {
  const history = identicalSleepRecords("2026-07-14", 29);
  const baselineRecord = { ...history.at(-1), inBedMinutes: null };
  const changedRecord = { ...baselineRecord, inBedMinutes: 500 };
  const baselineHistory = [...history.slice(0, -1), baselineRecord];
  const changedHistory = [...history.slice(0, -1), changedRecord];
  const baseline = computeSleepScore(baselineRecord, baselineHistory);
  const changed = computeSleepScore(changedRecord, changedHistory);
  const withoutEfficiency = (value) => ({
    ...value,
    components: {
      ...value.components,
      continuity: { ...value.components.continuity, conventionalEfficiency: null }
    }
  });

  assert.deepEqual(withoutEfficiency(changed), withoutEfficiency(baseline));
  assert.notEqual(changed.components.continuity.conventionalEfficiency, baseline.components.continuity.conventionalEfficiency);
  assert.deepEqual(
    computeRecoveryContext(changedRecord, changedHistory, changed),
    computeRecoveryContext(baselineRecord, baselineHistory, baseline)
  );

  const entries = history.map((record) => ({
    date: record.date,
    activeHabitIds: ["walk"],
    completedHabitIds: ["walk"]
  }));
  const associationInput = { entries, startDate: history[0].date, endDate: history.at(-1).date };
  assert.deepEqual(
    buildHabitHealthPairSets({ ...associationInput, healthRecords: changedHistory }),
    buildHabitHealthPairSets({ ...associationInput, healthRecords: baselineHistory })
  );
});

test("sleep score labels honor the documented boundaries", () => {
  assert.equal(sleepScoreLabel(0), "Very Low");
  assert.equal(sleepScoreLabel(40), "Very Low");
  assert.equal(sleepScoreLabel(41), "Low");
  assert.equal(sleepScoreLabel(60), "Low");
  assert.equal(sleepScoreLabel(61), "OK");
  assert.equal(sleepScoreLabel(80), "OK");
  assert.equal(sleepScoreLabel(81), "High");
  assert.equal(sleepScoreLabel(95), "High");
  assert.equal(sleepScoreLabel(96), "Very High");
  assert.equal(sleepScoreLabel(100), "Very High");
});

test("personal baselines use only the previous 28 calendar dates", () => {
  const records = Array.from({ length: 28 }, (_, index) => ({
    date: addDays("2026-07-29", index - 28),
    restingHeartRate: 60 + index
  }));
  records.push(
    { date: "2026-06-30", restingHeartRate: -1_000 },
    { date: "2026-07-29", restingHeartRate: 1_000 },
    { date: "2026-07-30", restingHeartRate: 2_000 },
    { date: "not-a-date", restingHeartRate: 3_000 },
    { date: "2026-07-10", restingHeartRate: Number.POSITIVE_INFINITY }
  );

  const baseline = buildPersonalBaseline(records, "restingHeartRate", "2026-07-29");

  assert.equal(baseline.sampleCount, 28);
  assert.equal(baseline.windowDays, 28);
  assert.equal(baseline.median, 73.5);
  assert.equal(baseline.mad, 7);
  assert.equal(baseline.canScore, true);
});

test("personal baselines accept fourteen dates but duplicates cannot inflate thirteen", () => {
  const fourteenRecords = Array.from({ length: 14 }, (_, index) => ({
    date: addDays("2024-03-01", index - 14),
    restingHeartRate: 60 + index
  }));
  const thirteenRecords = fourteenRecords.slice(1);
  thirteenRecords.push(
    { ...thirteenRecords[0], restingHeartRate: 99 },
    { date: "2024-02-15", restingHeartRate: Number.NaN },
    { date: "2024-02-30", restingHeartRate: 72 },
    { date: "invalid", restingHeartRate: 72 }
  );

  assert.equal(
    buildPersonalBaseline(fourteenRecords, "restingHeartRate", "2024-03-01").sampleCount,
    14
  );
  assert.equal(buildPersonalBaseline(thirteenRecords, "restingHeartRate", "2024-03-01"), null);
  assert.equal(buildPersonalBaseline(fourteenRecords, "restingHeartRate", "invalid"), null);
});

test("personal baseline boundaries span leap February without admitting semantic invalid dates", () => {
  const records = datedHealthRecords("2024-03-01", 28, (index) => ({
    restingHeartRate: 50 + index
  }));
  records.push(
    { date: "2024-02-01", restingHeartRate: -1_000 },
    { date: "2024-02-30", restingHeartRate: 1_000 },
    { date: "2024-03-01", restingHeartRate: 2_000 }
  );

  const baseline = buildPersonalBaseline(records, "restingHeartRate", "2024-03-01");

  assert.equal(records[0].date, "2024-02-02");
  assert.equal(records[27].date, "2024-02-29");
  assert.equal(baseline.sampleCount, 28);
  assert.equal(baseline.median, 63.5);
});

test("zero-MAD baselines remain descriptive but cannot fabricate points", () => {
  const records = datedHealthRecords("2026-07-29", 28, () => ({ restingHeartRate: 64 }));

  const baseline = buildPersonalBaseline(records, "restingHeartRate", "2026-07-29");

  assert.equal(baseline.median, 64);
  assert.equal(baseline.mad, 0);
  assert.equal(baseline.canScore, false);
  assert.equal(baseline.scale, null);
  assert.equal(describeBaselineDeviation(64, baseline), "Near your recent personal baseline.");
});

test("median and MAD resist one large outlier", () => {
  const records = datedHealthRecords("2026-07-29", 28, (index) => ({
    restingHeartRate: index === 27 ? 10_000 : 60 + index
  }));

  const baseline = buildPersonalBaseline(records, "restingHeartRate", "2026-07-29");

  assert.equal(baseline.median, 73.5);
  assert.ok(baseline.mad < 8);
  assert.equal(baseline.canScore, true);
});

test("finite extreme baseline samples never throw or expose non-finite numbers", () => {
  const sameExtreme = datedHealthRecords("2026-07-29", 14, () => ({
    restingHeartRate: Number.MAX_VALUE
  }));
  const wideExtreme = datedHealthRecords("2026-07-29", 14, (index) => ({
    restingHeartRate: index < 7 ? -Number.MAX_VALUE : Number.MAX_VALUE
  }));

  let sameBaseline;
  let wideBaseline;
  assert.doesNotThrow(() => {
    sameBaseline = buildPersonalBaseline(sameExtreme, "restingHeartRate", "2026-07-29");
    wideBaseline = buildPersonalBaseline(wideExtreme, "restingHeartRate", "2026-07-29");
  });

  assert.equal(sameBaseline.canScore, false);
  assert.equal(sameBaseline.scale, null);
  assert.equal(wideBaseline.mad, Number.MAX_VALUE);
  assert.equal(wideBaseline.canScore, false);
  assert.equal(wideBaseline.scale, null);
  assertFiniteNumbers({ sameBaseline, wideBaseline });
});

test("missing daily-average and sleeping heart values have no baseline", () => {
  const records = datedHealthRecords("2026-07-29", 28, (index) => ({
    restingHeartRate: 60 + index
  }));

  assert.equal(buildPersonalBaseline(records, "averageHeartRate", "2026-07-29"), null);
  assert.equal(buildPersonalBaseline(records, "sleepingHeartRate", "2026-07-29"), null);
});

test("baseline descriptions are personal, neutral, and free of forbidden claims", () => {
  const baseline = buildPersonalBaseline(
    datedHealthRecords("2026-07-29", 28, (index) => ({ averageHeartRate: 60 + index })),
    "averageHeartRate",
    "2026-07-29"
  );
  const descriptions = [
    describeBaselineDeviation(40, baseline),
    describeBaselineDeviation(73.5, baseline),
    describeBaselineDeviation(100, baseline)
  ];
  const forbidden = /normal|abnormal|healthy|unhealthy|safe|unsafe|danger|\bgood\b|\bbad\b|cardiovascular|diagnos|clearance|population|valve|severity/i;

  for (const description of descriptions) {
    assert.match(description, /your recent personal baseline/i);
    assert.doesNotMatch(description, forbidden);
  }
});

test("Recovery Context calibrates on 28 distinct prior calendar dates", () => {
  const record = { date: "2026-07-30" };
  const history = datedHealthRecords(record.date, 27, () => ({}));
  history.push({ ...history[0] });

  const calibrating = computeRecoveryContext(record, history, { score: 80 });

  assert.equal(calibrating.status, "calibrating");
  assert.equal(calibrating.daysCollected, 27);
  assert.equal(calibrating.daysRequired, 28);
  assert.equal(calibrating.score, null);

  const ready = computeRecoveryContext(
    record,
    datedHealthRecords(record.date, 28, () => ({})),
    { score: 80 }
  );
  assert.equal(ready.status, "ready");
  assert.equal(ready.daysCollected, 28);
  assert.equal(ready.score, 80);
});

test("Recovery calibration ignores stale dates outside its leap-month rolling window", () => {
  const record = { date: "2024-03-01" };
  const history = datedHealthRecords(record.date, 27, () => ({}));
  history.push(
    { date: "2024-02-01" },
    { date: "2024-02-30" },
    { date: "2024-03-01" }
  );

  const staleResult = computeRecoveryContext(record, history, { score: 80 });

  assert.equal(history[0].date, "2024-02-03");
  assert.equal(history[26].date, "2024-02-29");
  assert.equal(staleResult.status, "calibrating");
  assert.equal(staleResult.daysCollected, 27);
  assert.equal(staleResult.score, null);

  history.push({ date: "2024-02-02" });
  const boundaryResult = computeRecoveryContext(record, history, { score: 80 });
  assert.equal(boundaryResult.status, "ready");
  assert.equal(boundaryResult.daysCollected, 28);
});

test("calibrating Recovery Context still returns available trend-only heart baselines", () => {
  const record = {
    date: "2026-07-30",
    averageHeartRate: 76,
    sleepingHeartRate: 57
  };
  const history = datedHealthRecords(record.date, 27, (index) => ({
    averageHeartRate: 68 + index,
    sleepingHeartRate: 49 + index
  }));

  const result = computeRecoveryContext(record, history, { score: 80 });

  assert.equal(result.status, "calibrating");
  assert.equal(result.daysCollected, 27);
  assert.equal(result.score, null);
  assert.equal(result.heartTrends.averageHeartRate.baseline.sampleCount, 27);
  assert.equal(result.heartTrends.sleepingHeartRate.baseline.sampleCount, 27);
  assert.match(result.heartTrends.averageHeartRate.description, /personal baseline/i);
  assert.match(result.heartTrends.sleepingHeartRate.description, /personal baseline/i);
  assert.equal(result.heartTrends.averageHeartRate.points, null);
  assert.equal(result.heartTrends.sleepingHeartRate.points, null);
  assert.equal("averageHeartRate" in result.components, false);
  assert.equal("sleepingHeartRate" in result.components, false);
});

test("Recovery Context uses only the four configured weighted components", () => {
  const { record, history } = recoveryFixture();

  const result = computeRecoveryContext(record, history, { score: 82 });

  assert.deepEqual(Object.keys(result.components), [
    "sleep",
    "heartRateVariability",
    "restingHeartRate",
    "previousDayActivity"
  ]);
  assert.deepEqual(
    Object.fromEntries(Object.entries(result.components).map(([key, component]) => [key, component.weight])),
    { sleep: 50, heartRateVariability: 20, restingHeartRate: 15, previousDayActivity: 15 }
  );
  assert.equal(result.heartTrends.averageHeartRate.points, null);
  assert.equal(result.heartTrends.sleepingHeartRate.points, null);
  assert.match(result.heartTrends.averageHeartRate.description, /personal baseline/i);
  assert.match(result.heartTrends.sleepingHeartRate.description, /personal baseline/i);
  assert.equal(result.availableWeight, 100);
  assert.equal(result.components.previousDayActivity.date, record.date);
});

test("missing HRV is omitted and the remaining components are reweighted", () => {
  const { record, history } = recoveryFixture();
  delete record.heartRateVariabilitySDNN;

  const result = computeRecoveryContext(record, history, { score: 80 });
  const expected = (
    result.components.sleep.points * 50 +
    result.components.restingHeartRate.points * 15 +
    result.components.previousDayActivity.points * 15
  ) / 80;

  assert.equal(result.components.heartRateVariability.points, null);
  assert.equal(result.availableWeight, 80);
  assert.ok(Math.abs(result.score - expected) < 1e-10);
  assert.notEqual(result.score, 0);
  assert.equal(result.confidence.label, "Medium");
});

test("HRV and resting-heart-rate points use exact robust scaling in opposite directions", () => {
  const { record, history } = recoveryFixture();
  const scale = 1.4826 * 7;
  record.heartRateVariabilitySDNN = 55.5 + scale;
  record.restingHeartRate = 68.5 + scale;

  const result = computeRecoveryContext(record, history, { score: 80 });

  assert.equal(result.components.heartRateVariability.robustZ, 1);
  assert.equal(result.components.heartRateVariability.points, 70);
  assert.equal(result.components.restingHeartRate.robustZ, 1);
  assert.equal(result.components.restingHeartRate.points, 30);
});

test("missing both pre-sleep activity metrics omits the activity component", () => {
  const { record, history } = recoveryFixture();
  delete record.exerciseMinutes;
  delete record.activeEnergy;

  const result = computeRecoveryContext(record, history, { score: 80 });

  assert.equal(result.components.previousDayActivity.points, null);
  assert.equal(result.availableWeight, 85);
});

test("one available pre-sleep activity metric alone determines its deviation", () => {
  const { record, history } = recoveryFixture();
  record.exerciseMinutes = 33 + 1.4826 * 7;
  delete record.activeEnergy;

  const result = computeRecoveryContext(record, history, { score: 80 });

  assert.equal(result.components.previousDayActivity.metrics.exerciseMinutes.available, true);
  assert.equal(result.components.previousDayActivity.metrics.activeEnergy.available, false);
  assert.equal(result.components.previousDayActivity.loadDeviation, 1);
  assert.equal(result.components.previousDayActivity.points, 55);
  assert.equal(result.availableWeight, 100);
});

test("two available activity metrics average only their nonnegative deviations", () => {
  const { record, history } = recoveryFixture();
  record.exerciseMinutes = 33 + 1.4826 * 7;
  record.activeEnergy = 430 + 3 * 1.4826 * 70;

  const result = computeRecoveryContext(record, history, { score: 80 });
  const activity = result.components.previousDayActivity;

  assert.equal(activity.metrics.exerciseMinutes.robustZ, 1);
  assert.equal(activity.metrics.activeEnergy.robustZ, 3);
  assert.equal(activity.loadDeviation, 2);
  assert.equal(activity.points, 35);
});

test("missing a calibration date keeps Recovery Context in calibration", () => {
  const { record, history } = recoveryFixture();
  history.pop();
  history.push({
    date: addDays(record.date, -29),
    exerciseMinutes: 10_000,
    activeEnergy: 100_000
  });

  const result = computeRecoveryContext(record, history, { score: 80 });

  assert.equal(result.status, "calibrating");
  assert.equal(result.daysCollected, 27);
  assert.equal(result.score, null);
  assert.equal(result.components.previousDayActivity.points, null);
});

test("high pre-sleep activity load lowers but floors the activity component", () => {
  const baselineFixture = recoveryFixture();
  const highLoadFixture = recoveryFixture();
  highLoadFixture.record.exerciseMinutes = 10_000;
  highLoadFixture.record.activeEnergy = 100_000;

  const baseline = computeRecoveryContext(baselineFixture.record, baselineFixture.history, { score: 80 });
  const highLoad = computeRecoveryContext(highLoadFixture.record, highLoadFixture.history, { score: 80 });

  assert.equal(baseline.components.previousDayActivity.points, 75);
  assert.equal(highLoad.components.previousDayActivity.points, 25);
  assert.ok(highLoad.score < baseline.score);
});

test("zero-MAD point components are omitted from weight and confidence", () => {
  const { record, history } = recoveryFixture();
  for (const item of history) {
    item.heartRateVariabilitySDNN = 50;
    item.restingHeartRate = 60;
  }
  record.heartRateVariabilitySDNN = 50;
  record.restingHeartRate = 60;

  const result = computeRecoveryContext(record, history, { score: 80 });

  assert.equal(result.components.heartRateVariability.points, null);
  assert.equal(result.components.restingHeartRate.points, null);
  assert.equal(result.availableWeight, 65);
  assert.deepEqual(result.confidence, { score: 65, label: "Medium" });
});

test("Recovery Context confidence thresholds are all reachable", () => {
  const highFixture = recoveryFixture();
  delete highFixture.record.exerciseMinutes;
  delete highFixture.record.activeEnergy;
  const mediumFixture = recoveryFixture();
  delete mediumFixture.record.heartRateVariabilitySDNN;
  delete mediumFixture.record.restingHeartRate;
  const lowFixture = recoveryFixture();
  delete lowFixture.record.heartRateVariabilitySDNN;
  delete lowFixture.record.restingHeartRate;
  delete lowFixture.record.exerciseMinutes;
  delete lowFixture.record.activeEnergy;

  const high = computeRecoveryContext(highFixture.record, highFixture.history, { score: 80 });
  const medium = computeRecoveryContext(mediumFixture.record, mediumFixture.history, { score: 80 });
  const low = computeRecoveryContext(lowFixture.record, lowFixture.history, { score: 80 });

  assert.deepEqual(high.confidence, { score: 85, label: "High" });
  assert.deepEqual(medium.confidence, { score: 65, label: "Medium" });
  assert.deepEqual(low.confidence, { score: 50, label: "Low" });
  assert.equal(high.baselineMaturity, 1);
  assert.match(high.disclaimer, /wellness estimate/i);
  assertFiniteNumbers({ high, medium, low });
});

function identicalSleepRecords(endDate, count) {
  return Array.from({ length: count }, (_, index) => {
    const date = addDays(endDate, index - count + 1);
    const previousDate = addDays(date, -1);
    return {
      date,
      mainSleepMinutes: 480,
      sleepStart: `${previousDate}T23:00:00+08:00`,
      sleepEnd: `${date}T07:00:00+08:00`,
      longAwakenings: 0,
      sleepSegments: []
    };
  });
}

function stagedSleepRecords(endDate, count) {
  return identicalSleepRecords(endDate, count).map((record) => ({
    ...record,
    awakeMinutes: 0,
    coreSleepMinutes: 240,
    deepSleepMinutes: 120,
    remSleepMinutes: 120,
    sleepSegments: [segment(record.sleepStart, record.sleepEnd, "core")]
  }));
}

function sleepRecordAtBedtimeOffset(date, offsetMinutes) {
  const startDate = offsetMinutes < 0 ? addDays(date, -1) : date;
  const startMinutes = (1_440 + offsetMinutes) % 1_440;
  return {
    date,
    mainSleepMinutes: 480,
    sleepStart: `${startDate}T${clockTime(startMinutes)}:00+08:00`,
    sleepEnd: `${date}T${clockTime(offsetMinutes + 480)}:00+08:00`,
    longAwakenings: 0,
    sleepSegments: []
  };
}

function clockTime(minutes) {
  const hours = String(Math.floor(minutes / 60)).padStart(2, "0");
  const remainingMinutes = String(minutes % 60).padStart(2, "0");
  return `${hours}:${remainingMinutes}`;
}

function daytimeSleepRecords(endDate, count, startTime, endTime) {
  return Array.from({ length: count }, (_, index) => {
    const date = addDays(endDate, index - count + 1);
    return {
      date,
      mainSleepMinutes: 300,
      sleepStart: `${date}T${startTime}:00+08:00`,
      sleepEnd: `${date}T${endTime}:00+08:00`,
      longAwakenings: 0,
      sleepSegments: []
    };
  });
}

function datedHealthRecords(targetDate, count, valuesForIndex) {
  return Array.from({ length: count }, (_, index) => ({
    date: addDays(targetDate, index - count),
    ...valuesForIndex(index)
  }));
}

function recoveryFixture() {
  const record = {
    date: "2026-07-30",
    heartRateVariabilitySDNN: 56,
    restingHeartRate: 63,
    averageHeartRate: 76,
    sleepingHeartRate: 57,
    exerciseMinutes: 33,
    activeEnergy: 430
  };
  const history = datedHealthRecords(record.date, 28, (index) => ({
    heartRateVariabilitySDNN: 42 + index,
    restingHeartRate: 55 + index,
    averageHeartRate: 68 + index,
    sleepingHeartRate: 49 + index,
    exerciseMinutes: index === 14 ? 33 : 20 + index,
    activeEnergy: index === 14 ? 430 : 300 + index * 10
  }));
  return { record, history };
}

function assertFiniteNumbers(value, path = "result") {
  if (typeof value === "number") {
    assert.equal(Number.isFinite(value), true, `${path} must be finite`);
    return;
  }
  if (value === null || typeof value !== "object") return;

  for (const [key, nestedValue] of Object.entries(value)) {
    assertFiniteNumbers(nestedValue, `${path}.${key}`);
  }
}

function addDays(date, amount) {
  const value = new Date(`${date}T00:00:00Z`);
  value.setUTCDate(value.getUTCDate() + amount);
  return value.toISOString().slice(0, 10);
}

function segment(start, end, stage) {
  return { start, end, stage };
}
