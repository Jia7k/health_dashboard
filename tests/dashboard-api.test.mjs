import test from "node:test";
import assert from "node:assert/strict";
import { readFile, writeFile } from "node:fs/promises";
import { request as httpRequest } from "node:http";
import { join } from "node:path";
import { readJson } from "../lib/storage.mjs";
import { startTestServer } from "./helpers.mjs";

const fixedNow = () => new Date("2026-07-11T12:00:00.000Z");
const defaultProfile = {
  sleepTargetMinutes: 480,
  heartContext: "personal-baseline-only",
  browserMigrationCompleted: false
};
const associationIds = [
  "prior-night-sleep-score-completion",
  "sleep-duration-completion",
  "sleep-regularity-completion",
  "exercise-next-sleep-score",
  "quest-completion-next-bedtime-consistency"
];

test("habit and profile routes validate input, generate unique IDs, clamp targets, and extend CORS", async (t) => {
  const app = await startTestServer({ now: fixedNow });
  t.after(app.close);

  assert.deepEqual(await getJson(app, "/api/profile"), defaultProfile);
  assert.deepEqual(await getJson(app, "/api/habits"), { habits: [] });

  const first = await requestJson(app, "/api/habits", {
    method: "POST",
    body: { name: "  Morning walk  ", category: " Movement " }
  });
  const second = await requestJson(app, "/api/habits", {
    method: "POST",
    body: { name: "Morning walk", category: "Movement" }
  });
  assert.equal(first.status, 201);
  assert.equal(first.body.habit.name, "Morning walk");
  assert.equal(first.body.habit.category, "Movement");
  assert.notEqual(first.body.habit.id, second.body.habit.id);
  assert.match(first.body.habit.id, /^[a-zA-Z0-9_-]+$/);

  const collision = await requestJson(app, "/api/habits", {
    method: "POST",
    body: { id: first.body.habit.id, name: "Duplicate", category: "Test" }
  });
  assert.equal(collision.status, 409);

  for (const body of [[], {}, { name: "x".repeat(257), category: "Test" }, { name: "Valid", category: "x".repeat(129) }]) {
    const response = await requestJson(app, "/api/habits", { method: "POST", body });
    assert.equal(response.status, 400);
  }

  const low = await requestJson(app, "/api/profile", {
    method: "PATCH",
    body: { sleepTargetMinutes: 1, heartContext: "population-ranges" }
  });
  assert.deepEqual(low.body, { ...defaultProfile, sleepTargetMinutes: 420 });
  const high = await requestJson(app, "/api/profile", {
    method: "PATCH",
    body: { sleepTargetMinutes: 999 }
  });
  assert.equal(high.body.sleepTargetMinutes, 540);
  assert.equal(high.body.heartContext, "personal-baseline-only");

  const options = await fetch(`${app.baseUrl}/api/profile`, {
    method: "OPTIONS",
    headers: { origin: app.baseUrl, "access-control-request-method": "PATCH" }
  });
  assert.equal(options.status, 204);
  assert.equal(options.headers.get("access-control-allow-origin"), app.baseUrl);
  assert.equal(options.headers.get("access-control-allow-methods"), "GET,POST,PATCH,PUT,OPTIONS");
});

test("CORS permits matching same-origin and native clients while rejecting unrelated mutation origins", async (t) => {
  const app = await startTestServer({ seedHabits: [], now: fixedNow });
  t.after(app.close);
  const habitsPath = join(app.dataDir, "habits.json");
  const before = await readFile(habitsPath, "utf8");

  const native = await fetch(`${app.baseUrl}/api/profile`);
  assert.equal(native.status, 200);
  assert.equal(native.headers.get("access-control-allow-origin"), null);

  const sameOrigin = await fetch(`${app.baseUrl}/api/habits`, {
    method: "POST",
    headers: { origin: app.baseUrl, "content-type": "application/json" },
    body: JSON.stringify({ name: "Walk", category: "Movement" })
  });
  assert.equal(sameOrigin.status, 201);
  assert.equal(sameOrigin.headers.get("access-control-allow-origin"), app.baseUrl);
  assert.notEqual(await readFile(habitsPath, "utf8"), before);

  const afterSameOrigin = await readFile(habitsPath, "utf8");
  const crossOrigin = await fetch(`${app.baseUrl}/api/habits`, {
    method: "POST",
    headers: { origin: "https://unrelated.example", "content-type": "application/json" },
    body: JSON.stringify({ name: "Read", category: "Focus" })
  });
  assert.equal(crossOrigin.status, 403);
  assert.equal(crossOrigin.headers.get("access-control-allow-origin"), null);
  assert.equal(await readFile(habitsPath, "utf8"), afterSameOrigin);

  const nullPreflight = await fetch(`${app.baseUrl}/api/reset`, {
    method: "OPTIONS",
    headers: { origin: "null", "access-control-request-method": "POST" }
  });
  assert.equal(nullPreflight.status, 403);
});

test("matching attacker Host and Origin headers are rejected before mutation writes", async (t) => {
  const app = await startTestServer({ seedHabits: [], now: fixedNow });
  t.after(app.close);
  const habitsPath = join(app.dataDir, "habits.json");
  const before = await readFile(habitsPath, "utf8");

  const response = await rawJsonRequest(app, "/api/habits", {
    host: "attacker.example",
    origin: "http://attacker.example",
    body: { name: "Injected", category: "Test" }
  });

  assert.equal(response.status, 403);
  assert.equal(await readFile(habitsPath, "utf8"), before);
});

test("an unfinished mutation body times out without holding the data queue or writing", async (t) => {
  const app = await startTestServer({
    seedHabits: [],
    now: fixedNow,
    requestBodyTimeoutMs: 120
  });
  t.after(app.close);
  const habitsPath = join(app.dataDir, "habits.json");
  const before = await readFile(habitsPath, "utf8");
  const slow = startUnfinishedJsonRequest(app, "/api/habits");
  t.after(slow.close);
  await slow.started;

  const profileResult = await Promise.race([
    getJson(app, "/api/profile").then(() => "profile"),
    delay(60).then(() => "blocked")
  ]);
  assert.equal(profileResult, "profile");

  const slowResponse = await slow.response;
  assert.equal(slowResponse.status, 408);
  assert.deepEqual(slowResponse.body, { error: "Request body timed out." });
  assert.equal(await readFile(habitsPath, "utf8"), before);
});

test("nonempty mutation bodies require application/json before any store changes", async (t) => {
  const cases = [
    ["/api/health/import", "health-imports.json", JSON.stringify(healthRecord("2026-07-11", 480))],
    ["/api/migrations/browser-state", "profile.json", JSON.stringify({ habits: [], entries: {} })],
    ["/api/reset", "habits.json", JSON.stringify({ scope: "quests", confirmation: "RESET QUESTS" })]
  ];

  for (const [path, fileName, body] of cases) {
    const app = await startTestServer({
      seedHealthRecords: [],
      seedHabits: [],
      seedEntries: [],
      seedProfile: defaultProfile,
      now: fixedNow
    });
    t.after(app.close);
    const target = join(app.dataDir, fileName);
    const before = await readFile(target, "utf8");
    const response = await fetch(`${app.baseUrl}${path}`, {
      method: "POST",
      headers: { "content-type": "text/plain" },
      body
    });
    assert.equal(response.status, 415, path);
    assert.equal(await readFile(target, "utf8"), before, path);
  }
});

test("completion PUT is explicit and idempotent, snapshots active quests, and preserves archived history", async (t) => {
  const habits = [habit("walk"), habit("read")];
  const app = await startTestServer({ seedHabits: habits, seedEntries: [], now: fixedNow });
  t.after(app.close);

  for (let attempt = 0; attempt < 2; attempt += 1) {
    const response = await requestJson(app, "/api/completions/2026-07-10/walk", {
      method: "PUT",
      body: { completed: true }
    });
    assert.equal(response.status, 200);
  }
  assert.deepEqual(await readJson(join(app.dataDir, "habit-entries.json"), []), [{
    date: "2026-07-10",
    completedHabitIds: ["walk"],
    activeHabitIds: ["walk", "read"]
  }]);

  const dashboard = await getJson(app, "/api/dashboard?date=2026-07-10&days=1");
  assert.equal(dashboard.quests.find((quest) => quest.id === "walk").completed, true);
  assert.deepEqual(dashboard.quests.find((quest) => quest.id === "walk").streak, { current: 1, best: 1 });
  assert.equal(dashboard.progress.totalXP, 25);

  const archive = await requestJson(app, "/api/habits/read", {
    method: "PATCH",
    body: { active: false }
  });
  assert.equal(archive.status, 200);
  assert.equal(archive.body.habit.active, false);
  assert.equal(archive.body.habit.archivedAt, "2026-07-11T12:00:00.000Z");

  await requestJson(app, "/api/completions/2026-07-11/walk", {
    method: "PUT",
    body: { completed: true }
  });
  const entriesAfterArchive = await readJson(join(app.dataDir, "habit-entries.json"), []);
  assert.deepEqual(entriesAfterArchive[0].activeHabitIds, ["walk", "read"]);
  assert.deepEqual(entriesAfterArchive[1].activeHabitIds, ["walk"]);

  for (let attempt = 0; attempt < 2; attempt += 1) {
    await requestJson(app, "/api/completions/2026-07-10/walk", {
      method: "PUT",
      body: { completed: false }
    });
  }
  const undone = await readJson(join(app.dataDir, "habit-entries.json"), []);
  assert.deepEqual(undone[0], {
    date: "2026-07-10",
    completedHabitIds: [],
    activeHabitIds: ["walk", "read"]
  });

  assert.equal((await requestJson(app, "/api/completions/2026-02-30/walk", {
    method: "PUT", body: { completed: true }
  })).status, 400);
  assert.equal((await requestJson(app, "/api/completions/2026-07-10/unknown", {
    method: "PUT", body: { completed: true }
  })).status, 404);
  for (const body of [{}, { completed: 1 }, []]) {
    assert.equal((await requestJson(app, "/api/completions/2026-07-10/walk", {
      method: "PUT", body
    })).status, 400);
  }
});

test("concurrent completion mutations retain updates for different habits", async (t) => {
  const app = await startTestServer({
    seedHabits: [habit("walk"), habit("read")],
    seedEntries: [],
    now: fixedNow
  });
  t.after(app.close);

  const responses = await Promise.all(["walk", "read"].map((habitId) => requestJson(
    app,
    `/api/completions/2026-07-11/${habitId}`,
    { method: "PUT", body: { completed: true } }
  )));

  assert.deepEqual(responses.map((response) => response.status), [200, 200]);
  assert.deepEqual(await readJson(join(app.dataDir, "habit-entries.json"), []), [{
    date: "2026-07-11",
    completedHabitIds: ["walk", "read"],
    activeHabitIds: ["walk", "read"]
  }]);
});

test("browser migration accepts legacy state once and never overwrites nonempty quest state", async (t) => {
  const legacy = {
    habits: [{ id: "walk", name: "Walk", category: "Movement" }],
    entries: { "2026-07-10": { walk: true } }
  };
  const app = await startTestServer({ now: fixedNow });
  t.after(app.close);

  const migrated = await requestJson(app, "/api/migrations/browser-state", {
    method: "POST",
    body: { browserState: legacy }
  });
  assert.equal(migrated.status, 200);
  assert.deepEqual(migrated.body.habits.map((item) => item.id), ["walk"]);
  assert.deepEqual(migrated.body.entries[0].completedHabitIds, ["walk"]);
  assert.equal((await getJson(app, "/api/profile")).browserMigrationCompleted, true);

  const repeated = await requestJson(app, "/api/migrations/browser-state", {
    method: "POST",
    body: legacy
  });
  assert.equal(repeated.status, 409);

  const occupied = await startTestServer({ seedHabits: [habit("existing")], seedEntries: [], now: fixedNow });
  t.after(occupied.close);
  const before = await readFile(join(occupied.dataDir, "habits.json"), "utf8");
  const conflict = await requestJson(occupied, "/api/migrations/browser-state", {
    method: "POST",
    body: legacy
  });
  assert.equal(conflict.status, 409);
  assert.equal(await readFile(join(occupied.dataDir, "habits.json"), "utf8"), before);
});

test("malformed legacy JSON strings and wrong collection shapes return 400 without setting migration state", async (t) => {
  const payloads = [
    { habits: "{not-json", entries: "{}" },
    { habits: "{}", entries: {} },
    { habits: [], entries: "[]" },
    { browserState: [] }
  ];

  for (const body of payloads) {
    const app = await startTestServer({
      seedHabits: [],
      seedEntries: [],
      seedProfile: defaultProfile,
      now: fixedNow
    });
    t.after(app.close);
    const files = ["habits.json", "habit-entries.json", "profile.json"];
    const before = await Promise.all(files.map((file) => readFile(join(app.dataDir, file), "utf8")));
    const response = await requestJson(app, "/api/migrations/browser-state", { method: "POST", body });
    assert.equal(response.status, 400, JSON.stringify(body));
    assert.deepEqual(await Promise.all(files.map((file) => readFile(join(app.dataDir, file), "utf8"))), before);
  }
});

test("malformed legacy habit and entry records return 400 without importing or setting the marker", async (t) => {
  const validHabit = { id: "walk", name: "Walk", category: "Movement" };
  const payloads = [
    { habits: [{ name: "Missing ID", category: "Test" }], entries: {} },
    { habits: [{ ...validHabit, name: 42 }], entries: {} },
    { habits: [{ ...validHabit, active: "yes" }], entries: {} },
    { habits: [{ ...validHabit, createdAt: "not-a-time" }], entries: {} },
    { habits: [{ ...validHabit, archivedAt: "not-a-time" }], entries: {} },
    { habits: [null], entries: {} },
    { habits: [validHabit], entries: { "not-a-date": { walk: true } } },
    { habits: [validHabit], entries: { "2026-07-10": [] } }
  ];

  for (const body of payloads) {
    const app = await startTestServer({
      seedHabits: [],
      seedEntries: [],
      seedProfile: defaultProfile,
      now: fixedNow
    });
    t.after(app.close);
    const files = ["habits.json", "habit-entries.json", "profile.json"];
    const before = await Promise.all(files.map((file) => readFile(join(app.dataDir, file), "utf8")));

    const response = await requestJson(app, "/api/migrations/browser-state", { method: "POST", body });
    assert.equal(response.status, 400, JSON.stringify(body));
    assert.deepEqual(await Promise.all(files.map((file) => readFile(join(app.dataDir, file), "utf8"))), before);
    assert.equal((await getJson(app, "/api/profile")).browserMigrationCompleted, false);
  }
});

test("migration preserves Task 6 JSON truthiness for legacy completion-map values", async (t) => {
  const ids = [
    "truthy-string", "truthy-number", "truthy-array", "truthy-object",
    "falsy-string", "falsy-number", "falsy-boolean", "falsy-null"
  ];
  const app = await startTestServer({ now: fixedNow });
  t.after(app.close);

  const response = await requestJson(app, "/api/migrations/browser-state", {
    method: "POST",
    body: {
      habits: ids.map((id) => ({ id, name: id, category: "Test" })),
      entries: {
        "2026-07-10": {
          "truthy-string": "yes",
          "truthy-number": 1,
          "truthy-array": [],
          "truthy-object": {},
          "falsy-string": "",
          "falsy-number": 0,
          "falsy-boolean": false,
          "falsy-null": null
        }
      }
    }
  });

  assert.equal(response.status, 200);
  assert.deepEqual(response.body.entries[0].completedHabitIds, [
    "truthy-string", "truthy-number", "truthy-array", "truthy-object"
  ]);
  assert.equal((await getJson(app, "/api/profile")).browserMigrationCompleted, true);
});

test("migration preserves deterministic first-record behavior for duplicate valid legacy habit IDs", async (t) => {
  const app = await startTestServer({ now: fixedNow });
  t.after(app.close);
  const response = await requestJson(app, "/api/migrations/browser-state", {
    method: "POST",
    body: {
      habits: [
        { id: "walk", name: "First", category: "Movement" },
        { id: "walk", name: "Second", category: "Other" }
      ],
      entries: {}
    }
  });

  assert.equal(response.status, 200);
  assert.equal(response.body.habits.length, 1);
  assert.equal(response.body.habits[0].name, "First");
});

test("migration permits an explicitly empty or field-absent legacy state exactly once", async (t) => {
  for (const body of [{}, { habits: "[]", entries: "{}" }]) {
    const app = await startTestServer({ now: fixedNow });
    t.after(app.close);
    const response = await requestJson(app, "/api/migrations/browser-state", { method: "POST", body });
    assert.equal(response.status, 200);
    assert.deepEqual(response.body, { habits: [], entries: [] });
    assert.equal((await getJson(app, "/api/profile")).browserMigrationCompleted, true);
  }
});

test("concurrent browser migrations produce exactly one success and one conflict", async (t) => {
  const app = await startTestServer({ now: fixedNow });
  t.after(app.close);
  const legacy = {
    habits: [{ id: "walk", name: "Walk", category: "Movement" }],
    entries: { "2026-07-10": { walk: true } }
  };

  const responses = await Promise.all([1, 2].map(() => requestJson(
    app,
    "/api/migrations/browser-state",
    { method: "POST", body: legacy }
  )));

  assert.deepEqual(responses.map((response) => response.status).sort(), [200, 409]);
  assert.deepEqual((await getJson(app, "/api/habits")).habits.map((item) => item.id), ["walk"]);
  assert.equal((await getJson(app, "/api/profile")).browserMigrationCompleted, true);
});

test("migration failure after its first target write restores quest files and profile marker", async (t) => {
  const app = await startTestServer({
    seedHabits: [],
    seedEntries: [],
    seedProfile: defaultProfile,
    now: fixedNow,
    transactionHooks: {
      afterTargetWrite({ index }) {
        if (index === 0) throw new Error(`/private/internal/migration-failure-${index}`);
      }
    }
  });
  t.after(app.close);
  const files = ["habits.json", "habit-entries.json", "profile.json"];
  const before = await Promise.all(files.map((file) => readFile(join(app.dataDir, file), "utf8")));

  const response = await requestJson(app, "/api/migrations/browser-state", {
    method: "POST",
    body: { habits: [{ id: "walk", name: "Walk", category: "Movement" }], entries: {} }
  });

  assert.equal(response.status, 500);
  assert.deepEqual(response.body, { error: "Unexpected server error." });
  assert.deepEqual(await Promise.all(files.map((file) => readFile(join(app.dataDir, file), "utf8"))), before);
});

test("all-data reset failure after its first target write restores every store byte-for-byte", async (t) => {
  const app = await startTestServer({
    seedHealthRecords: [healthRecord("2026-07-10", 480)],
    seedHabits: [habit("walk")],
    seedEntries: [{ date: "2026-07-10", completedHabitIds: ["walk"], activeHabitIds: ["walk"] }],
    seedProfile: { ...defaultProfile, browserMigrationCompleted: true },
    now: fixedNow,
    transactionHooks: {
      afterTargetWrite({ index }) {
        if (index === 0) throw new Error(`/private/internal/reset-failure-${index}`);
      }
    }
  });
  t.after(app.close);
  const files = ["health-imports.json", "habits.json", "habit-entries.json", "profile.json"];
  const before = await Promise.all(files.map((file) => readFile(join(app.dataDir, file), "utf8")));

  const response = await requestJson(app, "/api/reset", {
    method: "POST",
    body: { scope: "all", confirmation: "RESET ALL DATA" }
  });

  assert.equal(response.status, 500);
  assert.deepEqual(response.body, { error: "Unexpected server error." });
  assert.deepEqual(await Promise.all(files.map((file) => readFile(join(app.dataDir, file), "utf8"))), before);
});

test("export and exact reset scopes preserve data on mismatch and clear only their intended stores", async (t) => {
  const healthRecords = [healthRecord("2026-07-10", 480, { importedAt: "2026-07-11T01:00:00.000Z" })];
  const profile = { ...defaultProfile, sleepTargetMinutes: 500, browserMigrationCompleted: true };
  const entries = [{ date: "2026-07-10", completedHabitIds: ["walk"], activeHabitIds: ["walk"] }];
  const app = await startTestServer({
    seedHealthRecords: healthRecords,
    seedHabits: [habit("walk")],
    seedEntries: entries,
    seedProfile: profile,
    now: fixedNow
  });
  t.after(app.close);

  const exported = await getJson(app, "/api/export");
  assert.deepEqual(Object.keys(exported), ["exportedAt", "healthRecords", "habits", "entries", "profile"]);
  assert.equal(exported.exportedAt, "2026-07-11T12:00:00.000Z");
  assert.deepEqual(exported.healthRecords, healthRecords);
  assert.deepEqual(exported.entries, entries);

  const files = ["health-imports.json", "habits.json", "habit-entries.json", "profile.json"];
  const before = await Promise.all(files.map((file) => readFile(join(app.dataDir, file), "utf8")));
  const profileBeforeQuestReset = before[3];
  const mismatch = await requestJson(app, "/api/reset", {
    method: "POST",
    body: { scope: "all", confirmation: "RESET ALL DATA " }
  });
  assert.equal(mismatch.status, 400);
  assert.deepEqual(await Promise.all(files.map((file) => readFile(join(app.dataDir, file), "utf8"))), before);

  const questsReset = await requestJson(app, "/api/reset", {
    method: "POST",
    body: { scope: "quests", confirmation: "RESET QUESTS" }
  });
  assert.equal(questsReset.status, 200);
  assert.deepEqual(await readJson(join(app.dataDir, "health-imports.json"), []), healthRecords);
  assert.deepEqual(await readJson(join(app.dataDir, "habits.json"), null), []);
  assert.deepEqual(await readJson(join(app.dataDir, "habit-entries.json"), null), []);
  assert.deepEqual(await readJson(join(app.dataDir, "profile.json"), null), profile);
  assert.equal(await readFile(join(app.dataDir, "profile.json"), "utf8"), profileBeforeQuestReset);

  const allReset = await requestJson(app, "/api/reset", {
    method: "POST",
    body: { scope: "all", confirmation: "RESET ALL DATA" }
  });
  assert.equal(allReset.status, 200);
  assert.deepEqual(await readJson(join(app.dataDir, "health-imports.json"), null), []);
  assert.deepEqual(await readJson(join(app.dataDir, "habits.json"), null), []);
  assert.deepEqual(await readJson(join(app.dataDir, "habit-entries.json"), null), []);
  assert.deepEqual(await readJson(join(app.dataDir, "profile.json"), null), defaultProfile);
});

test("persisted null, missing, blank, and invalid sleep targets normalize to the exact default", async (t) => {
  const profiles = [
    { ...defaultProfile, sleepTargetMinutes: null },
    { heartContext: "personal-baseline-only", browserMigrationCompleted: false },
    { ...defaultProfile, sleepTargetMinutes: "" },
    { ...defaultProfile, sleepTargetMinutes: "invalid" }
  ];
  for (const seedProfile of profiles) {
    const app = await startTestServer({ seedProfile, now: fixedNow });
    t.after(app.close);
    assert.equal((await getJson(app, "/api/profile")).sleepTargetMinutes, 480);
  }
});

test("future completion dates are rejected without changing entry bytes", async (t) => {
  const app = await startTestServer({ seedHabits: [habit("walk")], seedEntries: [], now: fixedNow });
  t.after(app.close);
  const entriesPath = join(app.dataDir, "habit-entries.json");
  const before = await readFile(entriesPath, "utf8");
  const response = await requestJson(app, "/api/completions/2026-07-12/walk", {
    method: "PUT",
    body: { completed: true }
  });
  assert.equal(response.status, 400);
  assert.equal(await readFile(entriesPath, "utf8"), before);
});

test("server date uses the injected timezone consistently near local midnight", async (t) => {
  const nearMidnight = () => new Date("2026-07-10T16:30:00.000Z");
  const app = await startTestServer({
    seedHealthRecords: [
      healthRecord("2026-07-10", 420),
      healthRecord("2026-07-11", 480)
    ],
    seedHabits: [habit("walk")],
    seedEntries: [],
    now: nearMidnight,
    timeZone: "Asia/Singapore"
  });
  t.after(app.close);

  const dashboard = await getJson(app, "/api/dashboard?days=1");
  assert.equal(dashboard.activeDate, "2026-07-11");
  assert.equal(dashboard.sync.serverDate, "2026-07-11");

  const summary = await getJson(app, "/api/health/summary?days=1");
  assert.deepEqual(summary.records.map((record) => record.date), ["2026-07-11"]);

  const allowed = await requestJson(app, "/api/completions/2026-07-11/walk", {
    method: "PUT",
    body: { completed: true }
  });
  assert.equal(allowed.status, 200);

  const rejected = await requestJson(app, "/api/completions/2026-07-12/walk", {
    method: "PUT",
    body: { completed: true }
  });
  assert.equal(rejected.status, 400);
});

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

  const imported = await requestJson(app, "/api/health/import", {
    method: "POST",
    body: healthRecord("2026-07-11", 420, {
      sleepStart: "2026-07-10T23:00:00+08:00",
      sleepEnd: "2026-07-11T06:00:00+08:00"
    })
  });
  assert.equal(imported.status, 200);
  assert.equal(imported.body.records.find((record) => record.date === "2026-07-11").mainSleepMinutes, 420);
  const stored = JSON.parse(await readFile(healthPath, "utf8"));
  assert.equal(stored.find((record) => record.date === "2026-07-11").mainSleepMinutes, 420);
});

test("health analysis projects sleep before pairing it with attributed-day entries", async (t) => {
  const app = await startTestServer({
    seedHealthRecords: [healthRecord("2026-07-11", 420, {
      sleepStart: "2026-07-11T04:00:00+08:00",
      sleepEnd: "2026-07-11T11:00:00+08:00"
    })],
    seedEntries: [{
      date: "2026-07-10",
      completedHabitIds: ["walk"],
      activeHabitIds: ["walk"]
    }],
    now: () => new Date("2026-07-11T12:00:00.000Z"),
    timeZone: "Asia/Singapore"
  });
  t.after(app.close);

  const analysis = await getJson(app, "/api/health/analysis?days=2");
  const duration = analysis.relationships.find((item) => item.id === "sleep-duration-completion");

  assert.equal(duration.sampleCount, 1);
  assert.deepEqual(duration.supportingDates, ["2026-07-10"]);
});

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

test("dashboard returns the exact aggregate shape, bounded dated trends, active quest rows, and latest valid sync", async (t) => {
  const healthRecords = Array.from({ length: 35 }, (_, index) => {
    const date = addDays("2026-07-12", index - 34);
    return healthRecord(date, 430 + index, {
      importedAt: index === 34 ? null : `2026-07-11T${String(index % 24).padStart(2, "0")}:00:00.000Z`,
      exerciseMinutes: index
    });
  });
  const entries = [{ date: "2026-07-11", completedHabitIds: ["walk"], activeHabitIds: ["walk", "read"] }];
  const app = await startTestServer({
    seedHealthRecords: healthRecords,
    seedHabits: [habit("walk"), habit("read"), habit("old", { active: false, archivedAt: "2026-07-01T00:00:00.000Z" })],
    seedEntries: entries,
    now: fixedNow
  });
  t.after(app.close);

  const payload = await getJson(app, "/api/dashboard?date=2026-07-11&days=5");
  assert.deepEqual(Object.keys(payload).sort(), [
    "activeDate", "analysis", "health", "insights", "profile", "progress", "quests", "sync", "trends"
  ]);
  assert.equal(payload.activeDate, "2026-07-11");
  assert.equal(payload.health.record.date, "2026-07-11");
  assert.equal("coverage" in payload.health.sleepScore, true);
  assert.deepEqual(Object.keys(payload.health.sleepScore.components), [
    "duration",
    "continuity",
    "regularity",
    "timing"
  ]);
  assert.equal(payload.health.sleepScore.components.duration.maximum, 35);
  assert.equal(payload.health.sleepScore.components.continuity.maximum, 30);
  assert.equal(payload.health.sleepScore.components.regularity.maximum, 25);
  assert.equal(payload.health.sleepScore.components.timing.maximum, 10);
  assert.equal(payload.health.sleepScore.components.duration.availableMaximum, 35);
  assert.equal(payload.health.sleepScore.components.continuity.availableMaximum, 10);
  assert.equal(payload.health.sleepScore.components.regularity.availableMaximum, 25);
  assert.equal(payload.health.sleepScore.components.timing.availableMaximum, 10);
  assert.match(payload.health.sleepScore.disclaimer, /not a medical assessment/i);
  assert.equal(Array.isArray(payload.health.sleepScore.drivers), true);
  assert.equal(typeof payload.health.sleepScore.analysis.dataQuality, "object");
  assert.deepEqual(payload.health.sleepScore.analysis.schedule.current, {
    bedtimeMinutes: 1_380,
    wakeTimeMinutes: 420,
    midpointMinutes: 180
  });
  assert.equal(payload.health.recoveryContext.status, "ready");
  assert.deepEqual(payload.quests.map((quest) => quest.id), ["walk", "read"]);
  assert.equal(payload.quests[0].completed, true);
  assert.deepEqual(payload.quests[0].streak, { current: 1, best: 1 });
  assert.equal(payload.progress.totalXP, 25);
  assert.equal(payload.trends.length, 5);
  assert.deepEqual(payload.trends.map((row) => row.date), [
    "2026-07-07", "2026-07-08", "2026-07-09", "2026-07-10", "2026-07-11"
  ]);
  assert.equal("sleepScore" in payload.trends[0], true);
  assert.equal("questCompletion" in payload.trends[0], true);
  assert.equal(payload.analysis.relationships.length, 5);
  assert.ok(payload.insights.length <= 3);
  assert.equal(payload.sync.latestImportedAt, "2026-07-11T23:00:00.000Z");
  assert.equal(payload.sync.serverDate, "2026-07-11");
  assertFiniteNumbers(payload);
  assert.doesNotMatch(JSON.stringify(payload), /\bcaused?\b|diagnos|medical advice/i);

  assert.equal((await getJson(app, "/api/dashboard?date=2026-07-11&days=999")).trends.length, 365);
  assert.equal((await getJson(app, "/api/dashboard?date=2026-07-11&days=0")).trends.length, 1);
  assert.equal((await getJson(app, "/api/dashboard?date=2026-07-11&days=invalid")).trends.length, 60);
  assert.equal((await fetch(`${app.baseUrl}/api/dashboard?date=2026-02-30`)).status, 400);
});

test("dashboard exposes selected local schedule clocks but suppresses midpoint across offset transitions", async (t) => {
  const record = healthRecord("2026-07-11", 420, {
    sleepStart: "2026-07-10T23:00:00+08:00",
    sleepEnd: "2026-07-11T07:00:00+09:00"
  });
  const app = await startTestServer({ seedHealthRecords: [record], now: fixedNow });
  t.after(app.close);

  const payload = await getJson(app, "/api/dashboard?date=2026-07-10&days=1");
  assert.deepEqual(payload.health.sleepScore.analysis.schedule.current, {
    bedtimeMinutes: 1_380,
    wakeTimeMinutes: 420,
    midpointMinutes: null
  });
});

test("dashboard leaves a missing Health date unavailable across sleep and Recovery Context", async (t) => {
  const app = await startTestServer({
    seedHealthRecords: Array.from({ length: 28 }, (_, index) => (
      healthRecord(addDays("2026-07-11", index - 28), 480)
    )),
    now: fixedNow
  });
  t.after(app.close);

  const payload = await getJson(app, "/api/dashboard?date=2026-07-11&days=2");
  const missingTrend = payload.trends.find((row) => row.date === "2026-07-11");

  assert.equal(payload.health.record, null);
  assert.equal(payload.health.sleepScore.score, null);
  assert.equal(missingTrend.sleepScore, null);
  assert.equal(missingTrend.sleepCoverage, null);
  assert.equal(missingTrend.sleepMinutes, null);
  assert.equal(missingTrend.recoveryContext, null);
  assert.equal(payload.health.recoveryContext.components.sleep.points, null);
  assert.equal(payload.health.recoveryContext.availableWeight, 0);
});

test("dashboard treats the production activity-only no-sleep sentinel as missing everywhere", async (t) => {
  const records = Array.from({ length: 29 }, (_, index) => (
    healthRecord(addDays("2026-07-11", index - 28), 480, {
      awakeMinutes: 20,
      heartRateVariabilitySDNN: 48,
      restingHeartRate: 62
    })
  ));
  records[records.length - 1] = {
    ...records.at(-1),
    sleepMinutes: 0,
    mainSleepMinutes: null,
    sleepStart: null,
    sleepEnd: null,
    awakeMinutes: null,
    longAwakenings: null
  };
  const entries = records.map((record) => ({
    date: record.date,
    activeHabitIds: ["walk"],
    completedHabitIds: ["walk"]
  }));
  const app = await startTestServer({ seedHealthRecords: records, seedEntries: entries, now: fixedNow });
  t.after(app.close);

  const payload = await getJson(app, "/api/dashboard?date=2026-07-11&days=2");
  const trend = payload.trends.find((row) => row.date === "2026-07-11");
  assert.equal(payload.health.sleepScore.components.duration.points, null);
  assert.equal(payload.health.sleepScore.score, null);
  assert.equal(trend.sleepScore, null);
  assert.equal(trend.sleepCoverage, null);
  assert.equal(trend.sleepMinutes, null);
  assert.equal(payload.health.recoveryContext.components.sleep.points, null);
  assert.equal(trend.recoveryContext, payload.health.recoveryContext.score);
  const relationships = new Map(payload.analysis.relationships.map((relationship) => [relationship.id, relationship]));
  for (const id of [
    "prior-night-sleep-score-completion",
    "sleep-duration-completion",
    "sleep-regularity-completion"
  ]) assert.equal(relationships.get(id).supportingDates.includes("2026-07-11"), false, id);
  for (const id of [
    "exercise-next-sleep-score",
    "quest-completion-next-bedtime-consistency"
  ]) assert.equal(relationships.get(id).supportingDates.includes("2026-07-10"), false, id);
});

test("historical dashboard quests use the selected entry snapshot including now-archived habits", async (t) => {
  const app = await startTestServer({
    seedHabits: [
      habit("current"),
      habit("archived", { active: false, archivedAt: "2026-07-10T00:00:00.000Z" })
    ],
    seedEntries: [{
      date: "2026-07-09",
      completedHabitIds: ["archived"],
      activeHabitIds: ["archived"]
    }],
    now: fixedNow
  });
  t.after(app.close);

  const historical = await getJson(app, "/api/dashboard?date=2026-07-09&days=1");
  assert.deepEqual(historical.quests.map((quest) => quest.id), ["archived"]);
  assert.equal(historical.quests[0].completed, true);
  assert.equal(historical.quests[0].active, false);

  const current = await getJson(app, "/api/dashboard?date=2026-07-11&days=1");
  assert.deepEqual(current.quests.map((quest) => quest.id), ["current"]);
});

test("health schema advertises every optional bridge field while retaining legacy fields", async (t) => {
  const app = await startTestServer({ now: fixedNow });
  t.after(app.close);
  const schema = await getJson(app, "/api/health/schema");
  assert.deepEqual(schema, {
    date: "YYYY-MM-DD",
    sleepMinutes: "number",
    mainSleepMinutes: "number|null (optional)",
    napMinutes: "number|null (optional)",
    inBedMinutes: "number|null (optional)",
    awakeMinutes: "number|null (optional)",
    coreSleepMinutes: "number|null (optional)",
    deepSleepMinutes: "number|null (optional)",
    remSleepMinutes: "number|null (optional)",
    unspecifiedSleepMinutes: "number|null (optional)",
    sleepStart: "ISO-8601 timestamp|null (optional)",
    sleepEnd: "ISO-8601 timestamp|null (optional)",
    longAwakenings: "number|null (optional)",
    sleepSegments: "array (optional)",
    steps: "number",
    exerciseMinutes: "number",
    activeEnergy: "number",
    restingHeartRate: "number|null (optional)",
    averageHeartRate: "number|null (optional)",
    sleepingHeartRate: "number|null (optional)",
    heartRateVariabilitySDNN: "number|null (optional)",
    source: "string",
    importedAt: "ISO-8601 timestamp|null (optional)"
  });
});

test("analysis exposes only five approved questions and requires 28 paired dates before association copy", async (t) => {
  const twentySeven = associationFixture(27);
  const shortApp = await startTestServer({ ...twentySeven, now: fixedNow });
  t.after(shortApp.close);
  const shortAnalysis = await getJson(shortApp, "/api/health/analysis?days=365");
  assert.deepEqual(shortAnalysis.relationships.map((item) => item.id), associationIds);
  const shortDuration = shortAnalysis.relationships.find((item) => item.id === "sleep-duration-completion");
  assert.equal(shortDuration.sampleCount, 27);
  assert.equal(shortDuration.message, "No clear pattern yet.");
  assert.equal(shortDuration.rho, null);
  assert.equal(shortDuration.confidenceInterval, null);

  const twentyEight = associationFixture(28);
  const fullApp = await startTestServer({ ...twentyEight, now: fixedNow });
  t.after(fullApp.close);
  const first = await getJson(fullApp, "/api/health/analysis?days=365");
  const second = await getJson(fullApp, "/api/health/analysis?days=365");
  assert.deepEqual(first, second);
  const relationship = first.relationships.find((item) => item.id === "sleep-duration-completion");
  assert.equal(relationship.sampleCount, 28);
  assert.equal(Number.isFinite(relationship.rho), true);
  assert.equal(Number.isFinite(relationship.confidenceInterval.low), true);
  assert.equal(Number.isFinite(relationship.confidenceInterval.high), true);
  assert.equal(relationship.confidenceInterval.low > 0 || relationship.confidenceInterval.high < 0, true);
  assert.match(relationship.message, /associated/i);
  assert.doesNotMatch(relationship.message, /caused?|causes/i);
  assert.equal(relationship.supportingDates.length, 28);
  assert.match(
    first.relationships.find((item) => item.id === "exercise-next-sleep-score").alignment,
    /same attributed sleep day/i
  );
  assert.match(
    first.relationships.find((item) => item.id === "quest-completion-next-bedtime-consistency").method,
    /circular|local clock/i
  );
  assertFiniteNumbers(first);
});

test("dashboard pairs exercise and sleep score on the same attributed day across 28 mature dates", async (t) => {
  const fixture = attributedDayAssociationFixture();
  const app = await startTestServer({
    seedHealthRecords: fixture.seedHealthRecords,
    now: fixedNow
  });
  t.after(app.close);

  const dashboard = await getJson(app, `/api/dashboard?date=${fixture.activeDate}&days=28`);
  const relationship = dashboard.analysis.relationships.find((item) => item.id === "exercise-next-sleep-score");

  assert.equal(dashboard.trends.every((row) => row.sleepCoverage === 100), true);
  assert.equal(relationship.sampleCount, 28);
  assert.equal(relationship.rho, 1);
  assert.deepEqual(relationship.supportingDates, [
    "2026-06-13", "2026-06-14", "2026-06-15", "2026-06-16", "2026-06-17", "2026-06-18",
    "2026-06-19", "2026-06-20", "2026-06-21", "2026-06-22", "2026-06-23", "2026-06-24",
    "2026-06-25", "2026-06-26", "2026-06-27", "2026-06-28", "2026-06-29", "2026-06-30",
    "2026-07-01", "2026-07-02", "2026-07-03", "2026-07-04", "2026-07-05", "2026-07-06",
    "2026-07-07", "2026-07-08", "2026-07-09", "2026-07-10"
  ]);
});

test("constant and missing association data never leak null correlations as relationship insights", async (t) => {
  const constant = associationFixture(30, { constant: true });
  const app = await startTestServer({ ...constant, now: fixedNow });
  t.after(app.close);
  const analysis = await getJson(app, "/api/health/analysis?days=60");
  assert.equal(analysis.relationships.length, 5);
  for (const relationship of analysis.relationships) {
    assert.equal(relationship.message, "No clear pattern yet.");
    assert.equal(relationship.rho, null);
    assert.equal(relationship.confidenceInterval, null);
  }
  assertFiniteNumbers(analysis);

  const missing = await startTestServer({ seedHealthRecords: [], seedHabits: [], seedEntries: [], now: fixedNow });
  t.after(missing.close);
  const missingAnalysis = await getJson(missing, "/api/health/analysis");
  assert.deepEqual(missingAnalysis.relationships.map((item) => item.id), associationIds);
  assert.ok(missingAnalysis.relationships.every((item) => item.message === "No clear pattern yet."));
  assertFiniteNumbers(missingAnalysis);
});

test("malformed bodies, oversized bodies, unsupported API methods, and static files fail safely", async (t) => {
  const app = await startTestServer({
    seedHealthRecords: [healthRecord("2026-07-11", 480)],
    seedHabits: [habit("valid")],
    seedEntries: [],
    seedProfile: defaultProfile,
    now: fixedNow
  });
  t.after(app.close);

  const malformed = await fetch(`${app.baseUrl}/api/habits`, {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: "{"
  });
  assert.equal(malformed.status, 400);
  assert.match((await malformed.json()).error, /valid JSON/i);

  const prefixedDate = await requestJson(app, "/api/health/import", {
    method: "POST",
    body: { date: "2026-07-10-extra", sleepMinutes: 480 }
  });
  assert.equal(prefixedDate.status, 400);

  const oversized = await fetch(`${app.baseUrl}/api/habits`, {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ name: "x".repeat(1_050_000), category: "Test" })
  });
  assert.equal(oversized.status, 413);

  const unsupported = await fetch(`${app.baseUrl}/api/habits`, { method: "DELETE" });
  assert.equal(unsupported.status, 404);
  assert.match((await unsupported.json()).error, /not found/i);

  const exported = await getJson(app, "/api/export");
  assert.deepEqual(exported.habits.map((item) => item.id), ["valid"]);
  assert.deepEqual(exported.entries, []);
  assert.deepEqual(exported.profile, defaultProfile);
  assertFiniteNumbers(exported);

  const staticResponse = await fetch(`${app.baseUrl}/`);
  assert.equal(staticResponse.status, 200);
  assert.match(staticResponse.headers.get("content-type"), /text\/html/);
});

test("syntax-invalid and partially malformed persisted quest state fails closed without changing raw files", async (t) => {
  const app = await startTestServer({
    seedHabits: [habit("valid")],
    seedEntries: [{ date: "2026-07-10", completedHabitIds: [], activeHabitIds: ["valid"] }],
    now: fixedNow
  });
  t.after(app.close);
  const habitsPath = join(app.dataDir, "habits.json");
  await writeFile(habitsPath, `${JSON.stringify([habit("valid"), { id: "broken" }])}\n`, "utf8");
  const malformedRaw = await readFile(habitsPath, "utf8");

  for (const request of [
    () => fetch(`${app.baseUrl}/api/habits`),
    () => fetch(`${app.baseUrl}/api/habits`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ name: "New", category: "Test" })
    })
  ]) {
    const response = await request();
    assert.equal(response.status, 500);
    assert.deepEqual(await response.json(), { error: "Stored data is invalid." });
    assert.equal(await readFile(habitsPath, "utf8"), malformedRaw);
  }

  await writeFile(habitsPath, "{not-json", "utf8");
  const syntaxRaw = await readFile(habitsPath, "utf8");
  const response = await fetch(`${app.baseUrl}/api/habits/valid`, {
    method: "PATCH",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ name: "Renamed" })
  });
  assert.equal(response.status, 500);
  assert.deepEqual(await response.json(), { error: "Stored data is invalid." });
  assert.equal(await readFile(habitsPath, "utf8"), syntaxRaw);
});

test("malformed persisted entries block completion without changing their raw bytes", async (t) => {
  const app = await startTestServer({ seedHabits: [habit("walk")], seedEntries: [], now: fixedNow });
  t.after(app.close);
  const entriesPath = join(app.dataDir, "habit-entries.json");
  await writeFile(entriesPath, `${JSON.stringify([
    { date: "2026-07-10", completedHabitIds: [], activeHabitIds: ["walk"] },
    { date: "not-a-date", completedHabitIds: [], activeHabitIds: [] }
  ])}\n`, "utf8");
  const before = await readFile(entriesPath, "utf8");

  const response = await requestJson(app, "/api/completions/2026-07-11/walk", {
    method: "PUT",
    body: { completed: true }
  });
  assert.equal(response.status, 500);
  assert.deepEqual(response.body, { error: "Stored data is invalid." });
  assert.equal(await readFile(entriesPath, "utf8"), before);
});

test("partially malformed persisted health state blocks imports without changing raw bytes", async (t) => {
  const app = await startTestServer({ seedHealthRecords: [], now: fixedNow });
  t.after(app.close);
  const healthPath = join(app.dataDir, "health-imports.json");
  await writeFile(healthPath, `${JSON.stringify([healthRecord("2026-07-10", 480), null])}\n`, "utf8");
  const before = await readFile(healthPath, "utf8");

  const response = await requestJson(app, "/api/health/import", {
    method: "POST",
    body: healthRecord("2026-07-11", 480)
  });
  assert.equal(response.status, 500);
  assert.deepEqual(response.body, { error: "Stored data is invalid." });
  assert.equal(await readFile(healthPath, "utf8"), before);
});

test("reset fails closed when a target store is malformed and preserves every byte", async (t) => {
  const app = await startTestServer({
    seedHealthRecords: [healthRecord("2026-07-10", 480)],
    seedHabits: [habit("walk")],
    seedEntries: [],
    seedProfile: defaultProfile,
    now: fixedNow
  });
  t.after(app.close);
  const files = ["health-imports.json", "habits.json", "habit-entries.json", "profile.json"];
  await writeFile(join(app.dataDir, "habits.json"), "{malformed", "utf8");
  const before = await Promise.all(files.map((file) => readFile(join(app.dataDir, file), "utf8")));

  const response = await requestJson(app, "/api/reset", {
    method: "POST",
    body: { scope: "all", confirmation: "RESET ALL DATA" }
  });
  assert.equal(response.status, 500);
  assert.deepEqual(response.body, { error: "Stored data is invalid." });
  assert.deepEqual(await Promise.all(files.map((file) => readFile(join(app.dataDir, file), "utf8"))), before);
});

test("field-level malformed persisted Health records block reads and all-data reset without byte changes", async (t) => {
  const invalidRecords = [
    healthRecord("2026-07-10", "480"),
    healthRecord("2026-07-10", 480, { sleepSegments: {} }),
    healthRecord("2026-07-10", 480, { sleepSegments: [{
      start: "2026-07-09T23:00:00+08:00",
      end: "2026-07-10T07:00:00+08:00",
      stage: "invalid"
    }] })
  ];

  for (const record of invalidRecords) {
    const app = await startTestServer({
      seedHealthRecords: [record],
      seedHabits: [],
      seedEntries: [],
      seedProfile: defaultProfile,
      now: fixedNow
    });
    t.after(app.close);
    const files = ["health-imports.json", "habits.json", "habit-entries.json", "profile.json"];
    const before = await Promise.all(files.map((file) => readFile(join(app.dataDir, file), "utf8")));

    const summary = await fetch(`${app.baseUrl}/api/health/summary`);
    assert.equal(summary.status, 500);
    assert.deepEqual(await summary.json(), { error: "Stored data is invalid." });
    const reset = await requestJson(app, "/api/reset", {
      method: "POST",
      body: { scope: "all", confirmation: "RESET ALL DATA" }
    });
    assert.equal(reset.status, 500);
    assert.deepEqual(reset.body, { error: "Stored data is invalid." });
    assert.deepEqual(await Promise.all(files.map((file) => readFile(join(app.dataDir, file), "utf8"))), before);
  }
});

function associationFixture(count, { constant = false } = {}) {
  const ids = Array.from({ length: 30 }, (_, index) => `quest-${index + 1}`);
  const seedHabits = ids.map((id) => habit(id));
  const seedEntries = [];
  const seedHealthRecords = [];
  for (let index = 0; index < count; index += 1) {
    const date = addDays("2026-07-11", index - count + 1);
    const completedCount = constant ? 15 : index + 1;
    seedEntries.push({
      date: addDays(date, -1),
      completedHabitIds: ids.slice(0, completedCount),
      activeHabitIds: ids
    });
    seedHealthRecords.push(healthRecord(date, constant ? 480 : 360 + index * 4, {
      exerciseMinutes: constant ? 30 : index,
      sleepStart: `${addDays(date, -1)}T${constant ? "23:00" : `${String(22 + Math.floor(index / 20)).padStart(2, "0")}:${String(index % 60).padStart(2, "0")}`}:00+08:00`,
      sleepEnd: `${date}T07:00:00+08:00`,
      importedAt: "2026-07-11T12:00:00.000Z"
    }));
  }
  return { seedHealthRecords, seedHabits, seedEntries };
}

function attributedDayAssociationFixture() {
  const activeDate = "2026-07-10";
  const firstLeftDate = "2026-06-13";
  const scoreRanks = [
    1, 28, 2, 27, 3, 26, 4, 25, 5, 24, 6, 23, 7, 22,
    8, 21, 9, 20, 10, 19, 11, 18, 12, 17, 13, 16, 14, 15
  ];
  const supportingDates = Array.from({ length: 28 }, (_, index) => addDays(firstLeftDate, index));
  const exerciseByDate = new Map(supportingDates.map((date, index) => [date, scoreRanks[index]]));
  const scoreRankByDate = new Map(supportingDates.map((date, index) => [date, scoreRanks[index]]));
  const seedHealthRecords = Array.from({ length: 42 }, (_, index) => {
    const date = addDays(firstLeftDate, index - 13);
    const scoreRank = scoreRankByDate.get(addDays(date, -1));
    return healthRecord(date, 480, {
      awakeMinutes: scoreRank === undefined ? 20 : 48 - scoreRank,
      exerciseMinutes: exerciseByDate.get(date) ?? 0
    });
  });
  return { activeDate, seedHealthRecords };
}

function habit(id, overrides = {}) {
  return {
    id,
    name: id,
    category: "Test",
    active: true,
    createdAt: "2026-01-01T00:00:00.000Z",
    archivedAt: null,
    ...overrides
  };
}

function healthRecord(date, mainSleepMinutes, overrides = {}) {
  return {
    date,
    sleepMinutes: mainSleepMinutes,
    mainSleepMinutes,
    sleepStart: `${addDays(date, -1)}T23:00:00+08:00`,
    sleepEnd: `${date}T07:00:00+08:00`,
    longAwakenings: 0,
    steps: 5000,
    exerciseMinutes: 20,
    activeEnergy: 300,
    source: "healthkit",
    importedAt: "2026-07-11T00:00:00.000Z",
    ...overrides
  };
}

async function getJson(app, path) {
  const response = await fetch(`${app.baseUrl}${path}`);
  assert.equal(response.status, 200, `${path} returned ${response.status}`);
  return response.json();
}

async function requestJson(app, path, { method, body }) {
  const response = await fetch(`${app.baseUrl}${path}`, {
    method,
    headers: { "content-type": "application/json" },
    body: JSON.stringify(body)
  });
  return { status: response.status, body: await response.json() };
}

function assertFiniteNumbers(value, path = "result") {
  if (typeof value === "number") {
    assert.equal(Number.isFinite(value), true, `${path} must be finite`);
    return;
  }
  if (value === null || typeof value !== "object") return;
  for (const [key, nested] of Object.entries(value)) assertFiniteNumbers(nested, `${path}.${key}`);
}

function addDays(date, amount) {
  const value = new Date(`${date}T00:00:00.000Z`);
  value.setUTCDate(value.getUTCDate() + amount);
  return value.toISOString().slice(0, 10);
}

function startUnfinishedJsonRequest(app, path) {
  const url = new URL(app.baseUrl);
  let request;
  let markStarted;
  const started = new Promise((resolve) => { markStarted = resolve; });
  const response = new Promise((resolve) => {
    request = httpRequest({
      hostname: url.hostname,
      port: url.port,
      path,
      method: "POST",
      headers: {
        "content-type": "application/json",
        "content-length": "100"
      }
    }, (incoming) => {
      let raw = "";
      incoming.setEncoding("utf8");
      incoming.on("data", (chunk) => { raw += chunk; });
      incoming.on("end", () => {
        resolve({ status: incoming.statusCode, body: raw ? JSON.parse(raw) : null });
      });
    });
    request.on("error", (error) => resolve({ status: null, error }));
    request.on("socket", (socket) => {
      const writePartialBody = () => {
        request.write('{"name":"Slow');
        markStarted();
      };
      if (socket.connecting) socket.once("connect", writePartialBody);
      else writePartialBody();
    });
  });
  const abortTimer = setTimeout(() => request.destroy(), 300);
  return {
    started,
    response,
    close() {
      clearTimeout(abortTimer);
      request?.destroy();
    }
  };
}

function delay(milliseconds) {
  return new Promise((resolve) => setTimeout(resolve, milliseconds));
}

function rawJsonRequest(app, path, { host, origin, body }) {
  const url = new URL(app.baseUrl);
  const raw = JSON.stringify(body);
  return new Promise((resolve, reject) => {
    const request = httpRequest({
      hostname: url.hostname,
      port: url.port,
      path,
      method: "POST",
      headers: {
        host,
        origin,
        "content-type": "application/json",
        "content-length": Buffer.byteLength(raw)
      }
    }, (incoming) => {
      let responseRaw = "";
      incoming.setEncoding("utf8");
      incoming.on("data", (chunk) => { responseRaw += chunk; });
      incoming.on("end", () => resolve({
        status: incoming.statusCode,
        body: responseRaw ? JSON.parse(responseRaw) : null
      }));
    });
    request.on("error", reject);
    request.end(raw);
  });
}
