import test from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";

import { attributedSleepDate, projectHealthRecords } from "../lib/sleep-day-attribution.mjs";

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

test("valid non-asleep segments fall back to the aggregate main interval", () => {
  const projected = projectHealthRecords([healthRecord("2026-07-11", {
    sleepMinutes: 420,
    mainSleepMinutes: 420,
    napMinutes: 0,
    sleepStart: "2026-07-11T04:00:00+08:00",
    sleepEnd: "2026-07-11T11:00:00+08:00",
    sleepingHeartRate: 53,
    heartRateVariabilitySDNN: 47,
    sleepSegments: [
      segment("2026-07-11T04:00:00+08:00", "2026-07-11T11:00:00+08:00", "inBed")
    ]
  })]);
  const july10 = projected.find((record) => record.date === "2026-07-10");

  assert.ok(july10);
  assert.equal(july10.mainSleepMinutes, 420);
  assert.equal(july10.napMinutes, 0);
  assert.equal(july10.sleepingHeartRate, 53);
  assert.equal(july10.heartRateVariabilitySDNN, 47);
});

test("duplicate-only later records do not resurrect aggregate sleep on another date", () => {
  const repeated = segment(
    "2026-07-10T23:00:00+08:00",
    "2026-07-11T06:00:00+08:00",
    "core"
  );
  const projected = projectHealthRecords([
    healthRecord("2026-07-11", {
      sleepMinutes: 420,
      mainSleepMinutes: 420,
      napMinutes: 0,
      sleepStart: repeated.start,
      sleepEnd: repeated.end,
      sleepSegments: [repeated]
    }),
    healthRecord("2026-07-12", {
      sleepMinutes: 420,
      mainSleepMinutes: 420,
      napMinutes: 0,
      sleepStart: null,
      sleepEnd: null,
      sleepSegments: [repeated]
    })
  ]);

  assert.equal(projected.filter((record) => record.mainSleepMinutes > 0).length, 1);
  assert.equal(projected.find((record) => record.date === "2026-07-10").mainSleepMinutes, 420);
  assert.equal(projected.find((record) => record.date === "2026-07-12").mainSleepMinutes, null);
});

test("projection creates a sleep-only destination and leaves inputs deeply unchanged", () => {
  const records = [healthRecord("2026-07-11", {
    sleepMinutes: 420,
    mainSleepMinutes: 420,
    napMinutes: 30,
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

test("duplicate aggregate intervals are counted once", () => {
  const first = {
    sleepMinutes: 420,
    mainSleepMinutes: 420,
    napMinutes: 30,
    sleepStart: "2026-07-10T23:00:00+08:00",
    sleepEnd: "2026-07-11T06:00:00+08:00",
    sleepSegments: null
  };
  const records = [
    healthRecord("2026-07-11", first),
    healthRecord("2026-07-11", { ...first })
  ];

  const projected = projectHealthRecords(records);
  const july10 = projected.find((record) => record.date === "2026-07-10");
  const july11 = projected.find((record) => record.date === "2026-07-11");
  assert.equal(july10.mainSleepMinutes, 420);
  assert.equal(july10.sleepMinutes, 420);
  assert.equal(july11.napMinutes, 30);
  assert.equal(july11.sleepMinutes, 30);
});

test("detailed evidence replaces an aggregate representation of the same interval", () => {
  const start = "2026-07-10T23:00:00+08:00";
  const end = "2026-07-11T06:00:00+08:00";
  const records = [
    healthRecord("2026-07-11", {
      sleepMinutes: 420,
      mainSleepMinutes: 420,
      napMinutes: 0,
      sleepStart: start,
      sleepEnd: end,
      sleepSegments: null
    }),
    healthRecord("2026-07-12", {
      sleepSegments: [segment(start, end, "core")]
    })
  ];

  const july10 = projectHealthRecords(records).find((record) => record.date === "2026-07-10");
  assert.equal(july10.mainSleepMinutes, 420);
  assert.equal(july10.napMinutes, 0);
  assert.equal(july10.sleepMinutes, 420);
  assert.equal(july10.coreSleepMinutes, 420);
  assert.deepEqual(july10.sleepSegments, [segment(start, end, "core")]);
});

test("unknown aggregate nap amount remains unknown beside a known main sleep", () => {
  const records = [healthRecord("2026-07-11", {
    sleepMinutes: 450,
    mainSleepMinutes: 420,
    napMinutes: null,
    sleepStart: "2026-07-10T23:00:00+08:00",
    sleepEnd: "2026-07-11T06:00:00+08:00",
    sleepSegments: null
  })];

  const july10 = projectHealthRecords(records).find((record) => record.date === "2026-07-10");
  assert.equal(july10.mainSleepMinutes, 420);
  assert.equal(july10.napMinutes, null);
  assert.equal(july10.sleepMinutes, null);
});

test("cross-role detailed nap replaces an aggregate main for the same interval in either input order", () => {
  const sharedDate = "2026-07-11";
  const duplicateStart = "2026-07-10T10:00:00+08:00";
  const duplicateEnd = "2026-07-10T17:00:00+08:00";
  const aggregate = healthRecord(sharedDate, {
    sleepMinutes: 420,
    mainSleepMinutes: 420,
    napMinutes: 0,
    sleepStart: duplicateStart,
    sleepEnd: duplicateEnd,
    sleepSegments: null
  });
  const detailed = healthRecord(sharedDate, {
    sleepSegments: [
      segment(duplicateStart, duplicateEnd, "core"),
      segment("2026-07-10T20:00:00+08:00", "2026-07-11T06:00:00+08:00", "rem")
    ]
  });

  for (const records of [[aggregate, detailed], [detailed, aggregate]]) {
    const projected = projectHealthRecords(records);
    const july10 = projected.find((record) => record.date === "2026-07-10");
    const july11 = projected.find((record) => record.date === sharedDate);

    assert.equal(july10.mainSleepMinutes, 600);
    assert.equal(july10.napMinutes, 420);
    assert.equal(july10.sleepMinutes, 1_020);
    assert.deepEqual(july10.sleepSegments, detailed.sleepSegments);
    assert.equal(july11.mainSleepMinutes, null);
    assert.equal(july11.napMinutes, null);
    assert.equal(july11.sleepMinutes, null);
  }
});

test("detailed main replacement preserves its aggregate source's untimed nap in either input order", () => {
  const sharedDate = "2026-07-11";
  const start = "2026-07-10T23:00:00+08:00";
  const end = "2026-07-11T06:00:00+08:00";
  const aggregate = healthRecord(sharedDate, {
    sleepMinutes: 450,
    mainSleepMinutes: 420,
    napMinutes: 30,
    sleepStart: start,
    sleepEnd: end,
    sleepSegments: null
  });
  const detailed = healthRecord(sharedDate, {
    sleepSegments: [segment(start, end, "deep")]
  });

  for (const records of [[aggregate, detailed], [detailed, aggregate]]) {
    const projected = projectHealthRecords(records);
    const july10 = projected.find((record) => record.date === "2026-07-10");
    const july11 = projected.find((record) => record.date === sharedDate);

    assert.equal(july10.mainSleepMinutes, 420);
    assert.equal(july10.napMinutes, 0);
    assert.equal(july10.sleepMinutes, 420);
    assert.deepEqual(july10.sleepSegments, detailed.sleepSegments);
    assert.equal(july11.mainSleepMinutes, null);
    assert.equal(july11.napMinutes, 30);
    assert.equal(july11.sleepMinutes, 30);
  }
});

test("detailed main replacement preserves unknown aggregate nap state in either input order", () => {
  const sharedDate = "2026-07-11";
  const start = "2026-07-10T23:00:00+08:00";
  const end = "2026-07-11T06:00:00+08:00";
  const aggregate = healthRecord(sharedDate, {
    sleepMinutes: 450,
    mainSleepMinutes: 420,
    napMinutes: null,
    sleepStart: start,
    sleepEnd: end,
    sleepSegments: null
  });
  const detailed = healthRecord(sharedDate, {
    sleepSegments: [segment(start, end, "deep")]
  });

  for (const records of [[aggregate, detailed], [detailed, aggregate]]) {
    const july10 = projectHealthRecords(records).find((record) => record.date === "2026-07-10");

    assert.equal(july10.mainSleepMinutes, 420);
    assert.equal(july10.napMinutes, null);
    assert.equal(july10.sleepMinutes, null);
  }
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

test("documentation protects canonical transport and analytical sleep-day rules", async () => {
  const rootReadme = await readFile(new URL("../README.md", import.meta.url), "utf8");
  const syncReadme = await readFile(new URL("../ios-health-sync/README.md", import.meta.url), "utf8");

  const contracts = [
    [
      "README.md",
      rootReadme,
      [
        /iPhone uploads one canonical end-dated record/i,
        /web app reconstructs sleep episodes on read/i,
        /derives a separate analytical sleep day/i,
        /without rewriting the raw imported record/i,
        /episode starting at or before 08:00 local time belongs to the previous local date/i,
        /a later start belongs to the current local date/i,
        /Timestamped naps use their own start time/i,
        /naps with unavailable timing remain on their canonical date/i,
        /calendar-day activity remains correct/i,
        /Pre-sleep activity/i,
        /local sleep-end observation date/i,
        /can differ from (?:the )?analytical sleep day/i
      ]
    ],
    [
      "ios-health-sync/README.md",
      syncReadme,
      [
        /final record is assigned to the calendar date on which the main sleep episode ends/i,
        /uploaded date is the canonical transport date/i,
        /web app derives a separate analytical sleep day without rewriting this record/i,
        /episode starting at or before 08:00 local time belongs to the previous day/i,
        /a later start belongs to the current day/i,
        /Main sleep and timestamped naps are attributed independently/i,
        /Untimed naps remain on their canonical date/i,
        /Calendar-day activity and resting\/daily-average heart values remain on the canonical date/i
      ]
    ]
  ];

  for (const [name, text, patterns] of contracts) {
    for (const pattern of patterns) {
      assert.match(text, pattern, `${name} is missing ${pattern}`);
    }
  }
});
