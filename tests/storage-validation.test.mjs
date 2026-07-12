import test from "node:test";
import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { mkdtemp, readFile, readdir, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import {
  readJson,
  recoverJsonTransaction,
  writeJsonAtomic,
  writeJsonTransaction
} from "../lib/storage.mjs";
import { normalizeHealthRecord, validatePersistedHealthRecord } from "../lib/validation.mjs";

test("legacy health fields remain compatible", () => {
  const result = normalizeHealthRecord({
    date: "2026-07-10",
    sleepMinutes: 407,
    steps: 6115,
    exerciseMinutes: 13,
    activeEnergy: 466,
    restingHeartRate: 80,
    source: "healthkit"
  }, { now: () => new Date("2026-07-11T00:00:00.000Z") });

  assert.equal(result.date, "2026-07-10");
  assert.equal(result.sleepMinutes, 407);
  assert.equal(result.steps, 6115);
  assert.equal(result.exerciseMinutes, 13);
  assert.equal(result.activeEnergy, 466);
  assert.equal(result.restingHeartRate, 80);
  assert.equal(result.source, "healthkit");
  assert.equal(result.importedAt, "2026-07-11T00:00:00.000Z");
});

test("persisted legacy Health validation is strict and non-mutating while newer fields remain optional", () => {
  const record = {
    date: "2026-07-10",
    sleepMinutes: 407,
    steps: 6115,
    exerciseMinutes: 13,
    activeEnergy: 466,
    source: "healthkit",
    unknownFutureField: { retained: true }
  };
  const before = structuredClone(record);

  assert.equal(validatePersistedHealthRecord(record), true);
  assert.deepEqual(record, before);
});

test("persisted Health validation rejects invalid required, optional, timestamp, segment, and source fields", () => {
  const valid = {
    date: "2026-07-10",
    sleepMinutes: 407,
    steps: 6115,
    exerciseMinutes: 13,
    activeEnergy: 466,
    source: "healthkit"
  };
  const invalidRecords = [
    { ...valid, sleepMinutes: "407" },
    { ...valid, steps: 100_001 },
    { ...valid, restingHeartRate: "80" },
    { ...valid, sleepStart: "not-a-time" },
    { ...valid, sleepSegments: {} },
    { ...valid, sleepSegments: [{
      start: "2026-07-10T01:00:00Z",
      end: "2026-07-10T00:00:00Z",
      stage: "core"
    }] },
    { ...valid, sleepSegments: [{
      start: "2026-07-10T00:00:00Z",
      end: "2026-07-10T01:00:00Z",
      stage: "dreaming"
    }] },
    { ...valid, source: "" },
    { ...valid, source: "   " },
    { ...valid, importedAt: "yesterday" },
    { ...valid, date: "2026-02-30" }
  ];

  for (const record of invalidRecords) {
    assert.throws(() => validatePersistedHealthRecord(record), (error) => error.statusCode === 400);
  }
});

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

test("supplied optional metrics must be numeric", () => {
  assert.throws(() => normalizeHealthRecord({
    date: "2026-07-10",
    sleepMinutes: 407,
    restingHeartRate: "invalid"
  }), (error) => error.statusCode === 400 && /restingHeartRate must be a number/.test(error.message));
});

test("numeric optional metrics are clamped to their supported ranges", () => {
  const result = normalizeHealthRecord({
    date: "2026-07-10",
    sleepMinutes: 407,
    restingHeartRate: 999,
    heartRateVariabilitySDNN: 0
  });

  assert.equal(result.restingHeartRate, 220);
  assert.equal(result.heartRateVariabilitySDNN, 1);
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

  assert.deepEqual(result.sleepSegments, [{
    start: "2026-07-10T00:00:00+08:00",
    end: "2026-07-10T01:00:00+08:00",
    stage: "core"
  }]);
});

test("sleep timestamps require real calendar dates and accept UTC offsets", () => {
  assert.throws(() => normalizeHealthRecord({
    date: "2026-07-10",
    sleepMinutes: 60,
    sleepSegments: [{
      start: "2026-02-30T00:00:00Z",
      end: "2026-03-03T01:00:00Z",
      stage: "core"
    }]
  }), /valid timestamps/);

  const result = normalizeHealthRecord({
    date: "2026-07-10",
    sleepMinutes: 60,
    sleepSegments: [{
      start: "2026-02-28T23:30:00Z",
      end: "2026-03-01T08:30:00+08:00",
      stage: "core"
    }]
  });

  assert.equal(result.sleepSegments[0].start, "2026-02-28T23:30:00Z");
  assert.equal(result.sleepSegments[0].end, "2026-03-01T08:30:00+08:00");
});

test("invalid sleep segments are rejected", () => {
  assert.throws(() => normalizeHealthRecord({
    date: "2026-07-10",
    sleepMinutes: 60,
    sleepSegments: [{
      start: "not-a-timestamp",
      end: "2026-07-10T01:00:00+08:00",
      stage: "core"
    }]
  }), /valid timestamps/);

  assert.throws(() => normalizeHealthRecord({
    date: "2026-07-10",
    sleepMinutes: 60,
    sleepSegments: [{
      start: "2026-07-10T01:00:00+08:00",
      end: "2026-07-10T01:00:00+08:00",
      stage: "core"
    }]
  }), /end after start/);

  assert.throws(() => normalizeHealthRecord({
    date: "2026-07-10",
    sleepMinutes: 60,
    sleepSegments: [{
      start: "2026-07-10T00:00:00+08:00",
      end: "2026-07-10T01:00:00+08:00",
      stage: "dreaming"
    }]
  }), /stage/);

  assert.throws(() => normalizeHealthRecord({
    date: "2026-07-10",
    sleepMinutes: 60,
    sleepSegments: Array.from({ length: 1001 }, () => ({}))
  }), /more than 1,000/);
});

test("atomic JSON writes replace prior contents without leaving a temporary sibling", async (t) => {
  const directory = await mkdtemp(join(tmpdir(), "habit-storage-"));
  const filePath = join(directory, "records.json");
  t.after(() => rm(directory, { recursive: true, force: true }));

  await writeJsonAtomic(filePath, [1]);
  await writeJsonAtomic(filePath, [2]);

  assert.deepEqual(await readJson(filePath, []), [2]);
  assert.deepEqual(await readdir(directory), ["records.json"]);
});

test("multi-file JSON transaction restores exact prior bytes after a mid-commit failure", async (t) => {
  const directory = await mkdtemp(join(tmpdir(), "habit-transaction-"));
  t.after(() => rm(directory, { recursive: true, force: true }));
  const first = join(directory, "first.json");
  const second = join(directory, "second.json");
  const firstRaw = "{\n  \"before\": 1\n}\n";
  const secondRaw = "[\n  \"before\"\n]\n";
  await writeFile(first, firstRaw, "utf8");
  await writeFile(second, secondRaw, "utf8");

  await assert.rejects(writeJsonTransaction(directory, [
    { fileName: "first.json", value: { after: 1 } },
    { fileName: "second.json", value: ["after"] }
  ], {
    allowedFileNames: ["first.json", "second.json"],
    afterTargetWrite({ index }) {
      if (index === 0) throw new Error("injected commit failure");
    }
  }), /injected commit failure/);

  assert.equal(await readFile(first, "utf8"), firstRaw);
  assert.equal(await readFile(second, "utf8"), secondRaw);
  assert.deepEqual((await readdir(directory)).sort(), ["first.json", "second.json"]);
});

test("transaction recovery restores prior bytes from a journal left by an interrupted rollback", async (t) => {
  const directory = await mkdtemp(join(tmpdir(), "habit-recovery-"));
  t.after(() => rm(directory, { recursive: true, force: true }));
  const first = join(directory, "first.json");
  const second = join(directory, "second.json");
  const firstRaw = "{\"before\":1}\n";
  const secondRaw = "{\"before\":2}\n";
  await writeFile(first, firstRaw, "utf8");
  await writeFile(second, secondRaw, "utf8");

  await assert.rejects(writeJsonTransaction(directory, [
    { fileName: "first.json", value: { after: 1 } },
    { fileName: "second.json", value: { after: 2 } }
  ], {
    allowedFileNames: ["first.json", "second.json"],
    afterTargetWrite({ index }) {
      if (index === 0) throw new Error("injected commit failure");
    },
    beforeRollback() {
      throw new Error("injected rollback interruption");
    }
  }), /injected commit failure/);

  assert.notEqual(await readFile(first, "utf8"), firstRaw);
  await recoverJsonTransaction(directory, { allowedFileNames: ["first.json", "second.json"] });
  assert.equal(await readFile(first, "utf8"), firstRaw);
  assert.equal(await readFile(second, "utf8"), secondRaw);
  assert.deepEqual((await readdir(directory)).sort(), ["first.json", "second.json"]);
});

test("transaction recovery rejects an existing blank journal instead of silently replacing it", async (t) => {
  const directory = await mkdtemp(join(tmpdir(), "habit-invalid-journal-"));
  t.after(() => rm(directory, { recursive: true, force: true }));
  await writeFile(join(directory, ".json-transaction-journal.json"), "", "utf8");

  await assert.rejects(
    recoverJsonTransaction(directory, { allowedFileNames: ["first.json", "second.json"] }),
    /journal/i
  );
  assert.equal(await readFile(join(directory, ".json-transaction-journal.json"), "utf8"), "");
});

test("recovery rejects corrupt, ambiguous, and non-allowlisted journals without changing any bytes", async (t) => {
  const allowedFileNames = ["first.json", "second.json"];
  const validFirst = journalSnapshot("first.json", "before-first\n");
  const cases = [
    ["old version", { version: 1, targets: [validFirst] }],
    ["empty targets", { version: 2, targets: [] }],
    ["invalid base64", {
      version: 2,
      targets: [{ ...validFirst, rawBase64: "***=" }]
    }],
    ["checksum mismatch", {
      version: 2,
      targets: [{ ...validFirst, checksum: "0".repeat(64) }]
    }],
    ["duplicate targets", {
      version: 2,
      targets: [validFirst, validFirst]
    }],
    ["unrelated sibling", {
      version: 2,
      targets: [journalSnapshot("unrelated.json", "do-not-touch\n")]
    }],
    ["impossible absent snapshot", {
      version: 2,
      targets: [{ fileName: "second.json", existed: false, rawBase64: "", checksum: null }]
    }]
  ];

  for (const [label, journal] of cases) {
    const directory = await mkdtemp(join(tmpdir(), "habit-corrupt-journal-"));
    t.after(() => rm(directory, { recursive: true, force: true }));
    await writeFile(join(directory, "first.json"), "current-first\n", "utf8");
    await writeFile(join(directory, "second.json"), "current-second\n", "utf8");
    await writeFile(join(directory, "unrelated.json"), "current-unrelated\n", "utf8");
    const journalPath = join(directory, ".json-transaction-journal.json");
    await writeFile(journalPath, `${JSON.stringify(journal)}\n`, "utf8");
    const before = await rawDirectorySnapshot(directory);

    await assert.rejects(
      recoverJsonTransaction(directory, { allowedFileNames }),
      /journal|snapshot|allowlist|checksum|base64|target/i,
      label
    );
    assert.deepEqual(await rawDirectorySnapshot(directory), before, label);
  }
});

test("versioned recovery accepts canonical empty base64 with the matching SHA-256 checksum", async (t) => {
  const directory = await mkdtemp(join(tmpdir(), "habit-empty-snapshot-"));
  t.after(() => rm(directory, { recursive: true, force: true }));
  const journalPath = join(directory, ".json-transaction-journal.json");
  await writeFile(join(directory, "first.json"), "partially-written\n", "utf8");
  await writeFile(journalPath, `${JSON.stringify({
    version: 2,
    targets: [journalSnapshot("first.json", "")]
  })}\n`, "utf8");

  assert.equal(await recoverJsonTransaction(directory, { allowedFileNames: ["first.json"] }), true);
  assert.equal(await readFile(join(directory, "first.json"), "utf8"), "");
  assert.deepEqual(await readdir(directory), ["first.json"]);
});

async function rawDirectorySnapshot(directory) {
  const names = (await readdir(directory)).sort();
  return Object.fromEntries(await Promise.all(names.map(async (name) => [
    name,
    (await readFile(join(directory, name))).toString("base64")
  ])));
}

function journalSnapshot(fileName, raw) {
  const bytes = Buffer.from(raw);
  return {
    fileName,
    existed: true,
    rawBase64: bytes.toString("base64"),
    checksum: createHash("sha256").update(bytes).digest("hex")
  };
}
