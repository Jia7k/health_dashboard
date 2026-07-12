import { randomUUID } from "node:crypto";
import { createServer } from "node:http";
import { readFile } from "node:fs/promises";
import { networkInterfaces } from "node:os";
import { extname, join, normalize } from "node:path";
import {
  calculateProgress,
  convertLegacyBrowserState,
  normalizeHabit,
  normalizeHabitEntry,
  streakForHabit
} from "./gamification.mjs";
import {
  analyzeHabitHealth,
  computeRecoveryContext,
  computeSleepScore
} from "./health-analysis.mjs";
import { projectHealthRecords } from "./sleep-day-attribution.mjs";
import {
  readJson,
  recoverJsonTransaction,
  writeJsonAtomic,
  writeJsonTransaction
} from "./storage.mjs";
import {
  isValidDate,
  isValidTimestamp,
  normalizeCompletionBody,
  normalizeHabitCreate,
  normalizeHabitPatch,
  normalizeHealthRecord,
  normalizeProfilePatch,
  normalizeResetRequest,
  validatePersistedHealthRecord
} from "./validation.mjs";

const maximumBodyBytes = 1_048_576;
const defaultBodyTimeoutMs = 10_000;
const dataDirQueues = new Map();
const defaultProfile = Object.freeze({
  sleepTargetMinutes: 480,
  heartContext: "personal-baseline-only",
  browserMigrationCompleted: false
});
const dataFiles = Object.freeze({
  health: "health-imports.json",
  habits: "habits.json",
  entries: "habit-entries.json",
  profile: "profile.json"
});
const dataFileAllowlist = Object.freeze(Object.values(dataFiles));
const mimeTypes = new Map([
  [".html", "text/html; charset=utf-8"],
  [".css", "text/css; charset=utf-8"],
  [".js", "text/javascript; charset=utf-8"],
  [".json", "application/json; charset=utf-8"],
  [".svg", "image/svg+xml"]
]);

export function createAppServer({
  publicDir,
  dataDir,
  now = () => new Date(),
  timeZone = Intl.DateTimeFormat().resolvedOptions().timeZone,
  transactionHooks,
  allowedHosts,
  requestBodyTimeoutMs = defaultBodyTimeoutMs
} = {}) {
  const trustedHosts = buildAllowedHosts(allowedHosts);
  const bodyTimeoutMs = normalizeBodyTimeout(requestBodyTimeoutMs);
  const serverTimeZone = normalizeTimeZone(timeZone);
  return createServer((req, res) => {
    void dispatchRequest(req, res, {
      publicDir,
      dataDir,
      now,
      timeZone: serverTimeZone,
      transactionHooks,
      trustedHosts,
      bodyTimeoutMs
    });
  });
}

async function dispatchRequest(req, res, context) {
  try {
    configureCors(req, res, context.trustedHosts);
    if (req.method === "OPTIONS") {
      json(res, 204, null);
      return;
    }
    const url = new URL(req.url, `http://${req.headers.host}`);
    const body = ["POST", "PATCH", "PUT"].includes(req.method)
      ? await parseBody(req, context.bodyTimeoutMs)
      : null;
    if (url.pathname.startsWith("/api/")) {
      await withDataDirQueue(context.dataDir, () => handleRequest(req, res, { ...context, url, body }));
      return;
    }
    await serveStatic(req, res, context.publicDir);
  } catch (error) {
    respondError(res, error);
  }
}

function withDataDirQueue(dataDir, operation) {
  const previous = dataDirQueues.get(dataDir) ?? Promise.resolve();
  const result = previous.catch(() => {}).then(operation);
  const settled = result.then(() => undefined, () => undefined);
  dataDirQueues.set(dataDir, settled);
  void settled.then(() => {
    if (dataDirQueues.get(dataDir) === settled) dataDirQueues.delete(dataDir);
  });
  return result;
}

function json(res, status, body) {
  res.writeHead(status, {
    "content-type": "application/json; charset=utf-8"
  });
  res.end(status === 204 ? undefined : JSON.stringify(finiteJson(body), null, 2));
}

async function parseBody(req, timeoutMs) {
  const declaredLength = Number(req.headers["content-length"]);
  if (Number.isFinite(declaredLength) && declaredLength > maximumBodyBytes) {
    throw httpError(413, "Request body is too large.");
  }

  const raw = await readRequestBody(req, timeoutMs);
  if (!raw.trim()) return {};
  const mediaType = String(req.headers["content-type"] || "").split(";", 1)[0].trim().toLowerCase();
  if (mediaType !== "application/json") {
    throw httpError(415, "Nonempty request bodies must use application/json.");
  }
  try {
    return JSON.parse(raw);
  } catch {
    throw httpError(400, "Request body must be valid JSON.");
  }
}

function readRequestBody(req, timeoutMs) {
  return new Promise((resolve, reject) => {
    const chunks = [];
    let bytes = 0;
    let settled = false;
    const timer = setTimeout(() => fail(httpError(408, "Request body timed out.")), timeoutMs);

    const cleanup = () => {
      clearTimeout(timer);
      req.off("data", onData);
      req.off("end", onEnd);
      req.off("error", onError);
      req.off("aborted", onAborted);
    };
    const finish = (value) => {
      if (settled) return;
      settled = true;
      cleanup();
      resolve(value);
    };
    const fail = (error) => {
      if (settled) return;
      settled = true;
      cleanup();
      req.resume();
      reject(error);
    };
    const onData = (chunk) => {
      bytes += chunk.length;
      if (bytes > maximumBodyBytes) {
        fail(httpError(413, "Request body is too large."));
        return;
      }
      chunks.push(chunk);
    };
    const onEnd = () => finish(Buffer.concat(chunks).toString("utf8"));
    const onError = () => fail(new Error("Request stream failed."));
    const onAborted = () => fail(httpError(400, "Request body was aborted."));

    req.on("data", onData);
    req.on("end", onEnd);
    req.on("error", onError);
    req.on("aborted", onAborted);
  });
}

async function readHealthRecords(dataDir) {
  const parsed = await readStoredJson(filePath(dataDir, "health"), []);
  if (!Array.isArray(parsed)) throw storedDataError();

  const byDate = new Map();
  for (const record of parsed) {
    try {
      validatePersistedHealthRecord(record);
    } catch {
      throw storedDataError();
    }
    if (!hasOnlyFiniteJsonNumbers(record)) throw storedDataError();
    if (byDate.has(record.date)) throw storedDataError();
    byDate.set(record.date, finiteJson(record));
  }
  return [...byDate.values()].sort((a, b) => a.date.localeCompare(b.date));
}

async function saveHealthRecords(dataDir, records) {
  await writeJsonAtomic(filePath(dataDir, "health"), finiteJson(records));
}

async function readHabits(dataDir) {
  const parsed = await readStoredJson(filePath(dataDir, "habits"), []);
  if (!Array.isArray(parsed)) throw storedDataError();

  const habits = [];
  const ids = new Set();
  for (const value of parsed) {
    try {
      const habit = normalizeHabit(value);
      if (ids.has(habit.id)) throw storedDataError();
      ids.add(habit.id);
      habits.push(habit);
    } catch {
      throw storedDataError();
    }
  }
  return habits;
}

async function saveHabits(dataDir, habits) {
  await writeJsonAtomic(filePath(dataDir, "habits"), habits.map(normalizeHabit));
}

async function readEntries(dataDir) {
  const parsed = await readStoredJson(filePath(dataDir, "entries"), []);
  if (!Array.isArray(parsed)) throw storedDataError();

  const byDate = new Map();
  for (const value of parsed) {
    try {
      const entry = normalizeHabitEntry(value);
      if (byDate.has(entry.date)) throw storedDataError();
      byDate.set(entry.date, entry);
    } catch {
      throw storedDataError();
    }
  }
  return [...byDate.values()].sort((a, b) => a.date.localeCompare(b.date));
}

async function saveEntries(dataDir, entries) {
  const normalized = entries.map(normalizeHabitEntry).sort((a, b) => a.date.localeCompare(b.date));
  await writeJsonAtomic(filePath(dataDir, "entries"), normalized);
}

async function readProfile(dataDir) {
  const parsed = await readStoredJson(filePath(dataDir, "profile"), defaultProfile);
  if (!isPlainObject(parsed)) throw storedDataError();
  const rawTarget = parsed.sleepTargetMinutes;
  const target = typeof rawTarget === "number"
    || (typeof rawTarget === "string" && rawTarget.trim() !== "")
    ? Number(rawTarget)
    : Number.NaN;
  return {
    sleepTargetMinutes: Number.isFinite(target)
      ? Math.min(540, Math.max(420, Math.round(target)))
      : defaultProfile.sleepTargetMinutes,
    heartContext: defaultProfile.heartContext,
    browserMigrationCompleted: parsed.browserMigrationCompleted === true
  };
}

async function saveProfile(dataDir, profile) {
  await writeJsonAtomic(filePath(dataDir, "profile"), {
    sleepTargetMinutes: Math.min(540, Math.max(420, Math.round(profile.sleepTargetMinutes))),
    heartContext: defaultProfile.heartContext,
    browserMigrationCompleted: profile.browserMigrationCompleted === true
  });
}

async function serveStatic(req, res, publicDir) {
  const url = new URL(req.url, `http://${req.headers.host || "localhost"}`);
  let requested;
  try {
    requested = url.pathname === "/" ? "/index.html" : decodeURIComponent(url.pathname);
  } catch {
    throw httpError(400, "Request path is malformed.");
  }
  const normalized = normalize(requested).replace(/^(\.\.[/\\])+/, "");
  const file = join(publicDir, normalized);

  if (!file.startsWith(publicDir)) {
    res.writeHead(403);
    res.end("Forbidden");
    return;
  }

  try {
    const body = await readFile(file);
    res.writeHead(200, { "content-type": mimeTypes.get(extname(file)) || "application/octet-stream" });
    res.end(body);
  } catch {
    res.writeHead(404, { "content-type": "text/plain; charset=utf-8" });
    res.end("Not found");
  }
}

async function handleRequest(req, res, { dataDir, now, timeZone, transactionHooks, url, body }) {
  try {
    await recoverJsonTransaction(dataDir, { allowedFileNames: dataFileAllowlist });

    if (url.pathname === "/api/health/summary" && req.method === "GET") {
      const days = boundedDays(url.searchParams.get("days"), 45);
      const cutoff = addDays(currentDate(now, timeZone), -days + 1);
      const records = projectHealthRecords(await readHealthRecords(dataDir));
      json(res, 200, { records: records.filter((record) => record.date >= cutoff) });
      return;
    }

    if (url.pathname === "/api/health/import" && req.method === "POST") {
      const incoming = Array.isArray(body?.records) ? body.records : [body];
      const normalized = incoming.map((record) => normalizeHealthRecord(record, { now }));
      const existing = await readHealthRecords(dataDir);
      const byDate = new Map(existing.map((record) => [record.date, record]));
      normalized.forEach((record) => byDate.set(record.date, record));
      const records = [...byDate.values()].sort((a, b) => a.date.localeCompare(b.date));
      await saveHealthRecords(dataDir, records);
      json(res, 200, { imported: normalized.length, records });
      return;
    }

    if (url.pathname === "/api/health/schema" && req.method === "GET") {
      json(res, 200, {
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
      return;
    }

    if (url.pathname === "/api/health/analysis" && req.method === "GET") {
      const days = boundedDays(url.searchParams.get("days"), 60);
      const endDate = currentDate(now, timeZone);
      const [healthRecords, entries, profile] = await Promise.all([
        readHealthRecords(dataDir),
        readEntries(dataDir),
        readProfile(dataDir)
      ]);
      json(res, 200, analyzeHabitHealth({
        healthRecords: projectHealthRecords(healthRecords),
        entries,
        startDate: addDays(endDate, -days + 1),
        endDate,
        sleepTargetMinutes: profile.sleepTargetMinutes
      }));
      return;
    }

    if (url.pathname === "/api/habits" && req.method === "GET") {
      json(res, 200, { habits: await readHabits(dataDir) });
      return;
    }

    if (url.pathname === "/api/habits" && req.method === "POST") {
      const input = normalizeHabitCreate(body);
      const habits = await readHabits(dataDir);
      let id = input.id;
      if (id !== null && habits.some((habit) => habit.id === id)) throw httpError(409, "Habit ID already exists.");
      if (id === null) {
        do id = randomUUID(); while (habits.some((habit) => habit.id === id));
      }
      const habit = normalizeHabit({
        id,
        name: input.name,
        category: input.category,
        active: true,
        createdAt: now().toISOString(),
        archivedAt: null
      });
      await saveHabits(dataDir, [...habits, habit]);
      json(res, 201, { habit });
      return;
    }

    const habitMatch = url.pathname.match(/^\/api\/habits\/([^/]+)$/);
    if (habitMatch && req.method === "PATCH") {
      const id = decodedSegment(habitMatch[1]);
      const patch = normalizeHabitPatch(body);
      const habits = await readHabits(dataDir);
      const index = habits.findIndex((habit) => habit.id === id);
      if (index === -1) throw httpError(404, "Habit not found.");
      const existing = habits[index];
      const active = patch.active ?? existing.active;
      const habit = normalizeHabit({
        ...existing,
        ...patch,
        active,
        archivedAt: active ? null : existing.archivedAt ?? now().toISOString()
      });
      habits[index] = habit;
      await saveHabits(dataDir, habits);
      json(res, 200, { habit });
      return;
    }

    const completionMatch = url.pathname.match(/^\/api\/completions\/([^/]+)\/([^/]+)$/);
    if (completionMatch && req.method === "PUT") {
      const date = decodedSegment(completionMatch[1]);
      const habitId = decodedSegment(completionMatch[2]);
      if (!isValidDate(date)) throw httpError(400, "Completion date must be a valid YYYY-MM-DD date.");
      if (date > currentDate(now, timeZone)) throw httpError(400, "Completion date cannot be in the future.");
      const { completed } = normalizeCompletionBody(body);
      const [habits, entries] = await Promise.all([readHabits(dataDir), readEntries(dataDir)]);
      if (!habits.some((habit) => habit.id === habitId)) throw httpError(404, "Habit not found.");

      let entry = entries.find((value) => value.date === date);
      if (!entry) {
        entry = {
          date,
          completedHabitIds: [],
          activeHabitIds: habits.filter(isActiveHabit).map((habit) => habit.id)
        };
        entries.push(entry);
      }
      if (completed && !entry.activeHabitIds.includes(habitId)) {
        throw httpError(409, "Habit was not active in this date's quest snapshot.");
      }
      const completedIds = new Set(entry.completedHabitIds);
      if (completed) completedIds.add(habitId);
      else completedIds.delete(habitId);
      entry.completedHabitIds = entry.activeHabitIds.filter((id) => completedIds.has(id));
      await saveEntries(dataDir, entries);
      json(res, 200, { entry: normalizeHabitEntry(entry) });
      return;
    }

    if (url.pathname === "/api/migrations/browser-state" && req.method === "POST") {
      const [habits, entries, profile] = await Promise.all([
        readHabits(dataDir),
        readEntries(dataDir),
        readProfile(dataDir)
      ]);
      if (profile.browserMigrationCompleted || habits.length > 0 || entries.length > 0) {
        throw httpError(409, "Browser state migration has already been completed or server quest state is not empty.");
      }
      const converted = convertLegacyBrowserState(extractBrowserState(body));
      await writeJsonTransaction(dataDir, [
        { fileName: dataFiles.habits, value: converted.habits.map(normalizeHabit) },
        { fileName: dataFiles.entries, value: converted.entries.map(normalizeHabitEntry) },
        {
          fileName: dataFiles.profile,
          value: { ...profile, browserMigrationCompleted: true }
        }
      ], transactionOptions(transactionHooks));
      json(res, 200, converted);
      return;
    }

    if (url.pathname === "/api/profile" && req.method === "GET") {
      json(res, 200, await readProfile(dataDir));
      return;
    }

    if (url.pathname === "/api/profile" && req.method === "PATCH") {
      const patch = normalizeProfilePatch(body);
      const profile = { ...await readProfile(dataDir), ...patch, heartContext: defaultProfile.heartContext };
      await saveProfile(dataDir, profile);
      json(res, 200, profile);
      return;
    }

    if (url.pathname === "/api/export" && req.method === "GET") {
      const [healthRecords, habits, entries, profile] = await Promise.all([
        readHealthRecords(dataDir), readHabits(dataDir), readEntries(dataDir), readProfile(dataDir)
      ]);
      json(res, 200, { exportedAt: now().toISOString(), healthRecords, habits, entries, profile });
      return;
    }

    if (url.pathname === "/api/reset" && req.method === "POST") {
      const { scope } = normalizeResetRequest(body);
      if (scope === "quests") {
        await Promise.all([readHabits(dataDir), readEntries(dataDir)]);
        await writeJsonTransaction(dataDir, [
          { fileName: dataFiles.habits, value: [] },
          { fileName: dataFiles.entries, value: [] }
        ], transactionOptions(transactionHooks));
      } else {
        await Promise.all([
          readHealthRecords(dataDir),
          readHabits(dataDir),
          readEntries(dataDir),
          readProfile(dataDir)
        ]);
        await writeJsonTransaction(dataDir, [
          { fileName: dataFiles.health, value: [] },
          { fileName: dataFiles.habits, value: [] },
          { fileName: dataFiles.entries, value: [] },
          { fileName: dataFiles.profile, value: defaultProfile }
        ], transactionOptions(transactionHooks));
      }
      json(res, 200, { scope, reset: true });
      return;
    }

    if (url.pathname === "/api/dashboard" && req.method === "GET") {
      const serverDate = currentDate(now, timeZone);
      const activeDate = url.searchParams.get("date") || serverDate;
      if (!isValidDate(activeDate)) throw httpError(400, "Dashboard date must be a valid YYYY-MM-DD date.");
      const days = boundedDays(url.searchParams.get("days"), 60);
      const [healthRecords, habits, entries, profile] = await Promise.all([
        readHealthRecords(dataDir), readHabits(dataDir), readEntries(dataDir), readProfile(dataDir)
      ]);
      json(res, 200, buildDashboard({ activeDate, serverDate, days, healthRecords, habits, entries, profile }));
      return;
    }

    if (url.pathname.startsWith("/api/")) {
      json(res, 404, { error: "API route not found." });
      return;
    }
  } catch (error) {
    respondError(res, error);
  }
}

function buildDashboard({ activeDate, serverDate, days, healthRecords, habits, entries, profile }) {
  const projectedHealthRecords = projectHealthRecords(healthRecords);
  const selectedEntry = entries.find((entry) => entry.date === activeDate) ?? null;
  const habitById = new Map(habits.map((habit) => [habit.id, habit]));
  const displayedHabits = selectedEntry === null
    ? habits.filter(isActiveHabit)
    : selectedEntry.activeHabitIds.map((id) => habitById.get(id)).filter(Boolean);
  const selectedRecord = projectedHealthRecords.find((record) => record.date === activeDate) ?? null;
  const selectedSleepScore = computeSleepScore(selectedRecord ?? { date: activeDate }, projectedHealthRecords, {
    sleepTargetMinutes: profile.sleepTargetMinutes
  });
  const selectedRecovery = computeRecoveryContext(
    selectedRecord ?? { date: activeDate },
    projectedHealthRecords,
    selectedSleepScore
  );
  const startDate = addDays(activeDate, -days + 1);
  const analysis = analyzeHabitHealth({
    healthRecords: projectedHealthRecords,
    entries,
    startDate,
    endDate: activeDate,
    sleepTargetMinutes: profile.sleepTargetMinutes
  });
  const relationshipInsights = analysis.relationships
    .filter((relationship) => relationship.message !== "No clear pattern yet.")
    .slice(0, 3);
  const insights = relationshipInsights.length > 0
    ? relationshipInsights
    : [{ id: "no-clear-pattern", message: "No clear pattern yet." }];

  return {
    activeDate,
    analysis,
    health: {
      record: selectedRecord,
      sleepScore: selectedSleepScore,
      recoveryContext: selectedRecovery
    },
    insights,
    profile,
    progress: calculateProgress(habits, entries, activeDate),
    quests: displayedHabits.map((habit) => ({
      ...habit,
      completed: selectedEntry?.completedHabitIds.includes(habit.id) ?? false,
      streak: streakForHabit(entries, habit.id, activeDate)
    })),
    sync: { latestImportedAt: latestImportedAt(healthRecords), serverDate },
    trends: dateRange(startDate, activeDate).map((date) => trendRow(
      date,
      projectedHealthRecords,
      entries,
      profile.sleepTargetMinutes
    ))
  };
}

function trendRow(date, healthRecords, entries, sleepTargetMinutes) {
  const record = healthRecords.find((value) => value.date === date) ?? null;
  const entry = entries.find((value) => value.date === date) ?? null;
  const sleepScore = computeSleepScore(record ?? { date }, healthRecords, { sleepTargetMinutes });
  const recovery = computeRecoveryContext(record ?? { date }, healthRecords, sleepScore);
  return {
    date,
    sleepScore: sleepScore.score,
    sleepCoverage: sleepScore.score === null ? null : sleepScore.coverage,
    recoveryContext: recovery.score,
    questCompletion: completionPercentage(entry),
    sleepMinutes: sleepScore.analysis.duration.totalMinutes,
    steps: finiteNumber(record?.steps),
    exerciseMinutes: finiteNumber(record?.exerciseMinutes)
  };
}

function completionPercentage(entry) {
  if (!entry || entry.activeHabitIds.length === 0) return null;
  const active = new Set(entry.activeHabitIds);
  const completed = new Set(entry.completedHabitIds.filter((id) => active.has(id)));
  return Math.round(1000 * completed.size / active.size) / 10;
}

function extractBrowserState(body) {
  if (!isPlainObject(body)) throw httpError(400, "Browser state must be a plain object.");
  let source = body;
  if (Object.hasOwn(body, "browserState")) source = body.browserState;
  else if (Object.hasOwn(body, "state")) source = body.state;
  if (!isPlainObject(source)) throw httpError(400, "Browser state must be a plain object.");

  const legacyHabits = parseLegacyCollection(
    source["habit-health-tracker:habits"] ?? source.habits,
    [],
    "habits",
    Array.isArray
  );
  const legacyEntries = parseLegacyCollection(
    source["habit-health-tracker:entries"] ?? source.entries,
    {},
    "entries",
    isPlainObject
  );
  validateLegacyRecords(legacyHabits, legacyEntries);
  return {
    habits: legacyHabits,
    entries: legacyEntries
  };
}

function validateLegacyRecords(habits, entries) {
  for (const habit of habits) {
    if (!isPlainObject(habit)) throw httpError(400, "Legacy habits must contain objects.");
    validateLegacyText(habit.id, "habit ID", 128);
    validateLegacyText(habit.name, "habit name", 256);
    validateLegacyText(habit.category, "habit category", 128);
    if (Object.hasOwn(habit, "active") && typeof habit.active !== "boolean") {
      throw httpError(400, "Legacy habit active status must be boolean.");
    }
    if (Object.hasOwn(habit, "createdAt") && !isValidTimestamp(habit.createdAt)) {
      throw httpError(400, "Legacy habit createdAt must be a valid timestamp.");
    }
    if (Object.hasOwn(habit, "archivedAt")
      && habit.archivedAt !== null
      && !isValidTimestamp(habit.archivedAt)) {
      throw httpError(400, "Legacy habit archivedAt must be null or a valid timestamp.");
    }
  }

  for (const [date, completions] of Object.entries(entries)) {
    if (!isValidDate(date) || !isPlainObject(completions)) {
      throw httpError(400, "Legacy entries must use valid dates and completion objects.");
    }
    for (const id of Object.keys(completions)) {
      validateLegacyText(id, "completion habit ID", 128);
    }
  }
}

function validateLegacyText(value, label, maximumLength) {
  if (typeof value !== "string" || !value.trim() || value.length > maximumLength) {
    throw httpError(400, `Legacy ${label} is invalid.`);
  }
}

function parseLegacyCollection(value, fallback, label, predicate) {
  if (value === undefined) return fallback;
  let parsed = value;
  if (typeof value === "string") {
    try {
      parsed = JSON.parse(value);
    } catch {
      throw httpError(400, `Legacy ${label} must be valid JSON.`);
    }
  }
  if (!predicate(parsed)) throw httpError(400, `Legacy ${label} have the wrong collection shape.`);
  return parsed;
}

function latestImportedAt(records) {
  const timestamps = records
    .map((record) => record?.importedAt)
    .filter(isValidTimestamp)
    .sort((a, b) => Date.parse(a) - Date.parse(b));
  return timestamps.at(-1) ?? null;
}

function boundedDays(value, fallback) {
  if (value === null || value === "") return fallback;
  const number = Number(value);
  if (!Number.isFinite(number)) return fallback;
  return Math.min(365, Math.max(1, Math.floor(number)));
}

function dateRange(startDate, endDate) {
  const dates = [];
  for (let date = startDate; date <= endDate; date = addDays(date, 1)) dates.push(date);
  return dates;
}

function addDays(date, amount) {
  const value = new Date(`${date}T00:00:00.000Z`);
  value.setUTCDate(value.getUTCDate() + amount);
  return value.toISOString().slice(0, 10);
}

function currentDate(now, timeZone) {
  const value = now();
  if (!(value instanceof Date) || !Number.isFinite(value.getTime())) throw new Error("Server clock returned an invalid date.");
  const parts = new Intl.DateTimeFormat("en-CA", {
    timeZone,
    year: "numeric",
    month: "2-digit",
    day: "2-digit"
  }).formatToParts(value);
  const byType = Object.fromEntries(parts.map((part) => [part.type, part.value]));
  return `${byType.year}-${byType.month}-${byType.day}`;
}

function normalizeTimeZone(value) {
  const timeZone = typeof value === "string" && value.trim()
    ? value
    : Intl.DateTimeFormat().resolvedOptions().timeZone;
  try {
    new Intl.DateTimeFormat("en-US", { timeZone }).format(new Date(0));
    return timeZone;
  } catch {
    throw new TypeError("timeZone must be a valid IANA timezone.");
  }
}

function decodedSegment(value) {
  try {
    return decodeURIComponent(value);
  } catch {
    throw httpError(400, "Request path is malformed.");
  }
}

function filePath(dataDir, key) {
  return join(dataDir, dataFiles[key]);
}

async function readStoredJson(path, fallback) {
  try {
    return await readJson(path, fallback);
  } catch {
    throw storedDataError();
  }
}

function configureCors(req, res, trustedHosts) {
  const requestOrigin = trustedRequestOrigin(req, trustedHosts);
  const origin = req.headers.origin;
  const mutating = ["POST", "PATCH", "PUT"].includes(req.method);
  const preflight = req.method === "OPTIONS";
  if (origin === undefined) return;

  let matchingOrigin = null;
  try {
    const suppliedOrigin = new URL(origin).origin;
    if (origin !== "null" && suppliedOrigin === requestOrigin) matchingOrigin = suppliedOrigin;
  } catch {
    matchingOrigin = null;
  }
  if (matchingOrigin === null) {
    if (mutating || preflight) throw httpError(403, "Cross-origin mutation is not allowed.");
    return;
  }
  res.setHeader("access-control-allow-origin", matchingOrigin);
  res.setHeader("vary", "Origin");
  res.setHeader("access-control-allow-methods", "GET,POST,PATCH,PUT,OPTIONS");
  res.setHeader("access-control-allow-headers", "content-type");
}

function trustedRequestOrigin(req, trustedHosts) {
  const host = req.headers.host;
  if (typeof host !== "string" || !host) throw httpError(403, "Request Host is not allowed.");
  let parsed;
  try {
    parsed = new URL(`http://${host}`);
  } catch {
    throw httpError(403, "Request Host is not allowed.");
  }
  if (!trustedHosts.has(normalizeHostName(parsed.hostname))) {
    throw httpError(403, "Request Host is not allowed.");
  }
  return parsed.origin;
}

function buildAllowedHosts(configuredHosts) {
  const hosts = new Set(["localhost", "127.0.0.1", "::1"]);
  for (const interfaces of Object.values(networkInterfaces())) {
    for (const details of interfaces ?? []) hosts.add(normalizeHostName(details.address));
  }
  if (configuredHosts !== undefined) {
    if (!configuredHosts || typeof configuredHosts[Symbol.iterator] !== "function") {
      throw new TypeError("allowedHosts must be iterable.");
    }
    for (const host of configuredHosts) hosts.add(normalizeConfiguredHost(host));
  }
  return hosts;
}

function normalizeConfiguredHost(value) {
  if (typeof value !== "string" || !value.trim()) throw new TypeError("allowedHosts contains an invalid host.");
  const text = value.trim();
  try {
    const bracketed = text.includes(":") && !text.startsWith("[") && text.split(":").length > 2
      ? `[${text}]`
      : text;
    return normalizeHostName(new URL(`http://${bracketed}`).hostname);
  } catch {
    throw new TypeError("allowedHosts contains an invalid host.");
  }
}

function normalizeHostName(value) {
  return String(value).toLowerCase().replace(/^\[/, "").replace(/\]$/, "");
}

function normalizeBodyTimeout(value) {
  if (!Number.isFinite(value) || value < 1) throw new TypeError("requestBodyTimeoutMs must be positive.");
  return Math.floor(value);
}

function respondError(res, error) {
  if (res.headersSent) {
    res.end();
    return;
  }
  const status = error.statusCode || 500;
  if (status === 408) res.setHeader("connection", "close");
  json(res, status, {
    error: error.publicMessage || (status >= 500 ? "Unexpected server error." : error.message || "Request failed.")
  });
}

function isActiveHabit(habit) {
  return habit.active && habit.archivedAt === null;
}

function isPlainObject(value) {
  return Boolean(value) && typeof value === "object" && !Array.isArray(value)
    && Object.getPrototypeOf(value) === Object.prototype;
}

function finiteNumber(value) {
  return Number.isFinite(value) ? value : null;
}

function finiteJson(value) {
  if (typeof value === "number") return Number.isFinite(value) ? value : null;
  if (value === undefined) return null;
  if (Array.isArray(value)) return value.map(finiteJson);
  if (!value || typeof value !== "object") return value;
  return Object.fromEntries(Object.entries(value).map(([key, nested]) => [key, finiteJson(nested)]));
}

function hasOnlyFiniteJsonNumbers(value) {
  if (typeof value === "number") return Number.isFinite(value);
  if (value === null || typeof value !== "object") return true;
  if (Array.isArray(value)) return value.every(hasOnlyFiniteJsonNumbers);
  return Object.values(value).every(hasOnlyFiniteJsonNumbers);
}

function httpError(statusCode, message) {
  return Object.assign(new Error(message), { statusCode });
}

function storedDataError() {
  return Object.assign(new Error("Stored data is invalid."), {
    statusCode: 500,
    publicMessage: "Stored data is invalid."
  });
}

function transactionOptions(hooks) {
  return { ...hooks, allowedFileNames: dataFileAllowlist };
}
