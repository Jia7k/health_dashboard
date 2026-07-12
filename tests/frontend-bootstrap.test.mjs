import test from "node:test";
import assert from "node:assert/strict";
import { ApiError } from "../public/js/api.js";
import { createBootstrap, STORAGE_KEYS, StorageUnavailableError } from "../public/js/bootstrap.js";

function memoryStorage(initial = {}) {
  const values = new Map(Object.entries(initial));
  return {
    getItem(key) {
      return values.has(key) ? values.get(key) : null;
    },
    setItem(key, value) {
      values.set(key, String(value));
    },
    dump(key) {
      return values.get(key);
    }
  };
}

const fixedNow = () => new Date("2026-07-11T12:00:00.000Z");
const legacyState = {
  habits: [{ id: "walk", name: "Walk", category: "Movement" }],
  entries: { "2026-07-10": { walk: true } }
};

function legacyStorage() {
  return memoryStorage({
    [STORAGE_KEYS.habits]: JSON.stringify(legacyState.habits),
    [STORAGE_KEYS.entries]: JSON.stringify(legacyState.entries)
  });
}

test("migration posts legacy state once, marks success, and leaves legacy keys unchanged", async () => {
  const storage = legacyStorage();
  const beforeHabits = storage.dump(STORAGE_KEYS.habits);
  const beforeEntries = storage.dump(STORAGE_KEYS.entries);
  const calls = [];
  const bootstrap = createBootstrap({
    storage,
    now: fixedNow,
    api: {
      async migrateBrowserState(payload) {
        calls.push(payload);
      }
    }
  });

  const result = await bootstrap.migrate();

  assert.equal(result.status, "migrated");
  assert.deepEqual(calls, [legacyState]);
  assert.equal(storage.dump(STORAGE_KEYS.migration), "true");
  assert.equal(storage.dump(STORAGE_KEYS.habits), beforeHabits);
  assert.equal(storage.dump(STORAGE_KEYS.entries), beforeEntries);
});

test("migration treats an ApiError 409 as complete", async () => {
  const storage = legacyStorage();
  const bootstrap = createBootstrap({
    storage,
    now: fixedNow,
    api: {
      async migrateBrowserState() {
        throw new ApiError(409, "Already migrated.");
      }
    }
  });

  const result = await bootstrap.migrate();

  assert.equal(result.status, "already-migrated");
  assert.equal(storage.dump(STORAGE_KEYS.migration), "true");
});

test("migration failures do not set the marker", async () => {
  for (const error of [
    new ApiError(400, "Legacy state is invalid."),
    new ApiError(500, "Request failed."),
    new TypeError("offline")
  ]) {
    const storage = legacyStorage();
    const bootstrap = createBootstrap({
      storage,
      now: fixedNow,
      api: { async migrateBrowserState() { throw error; } }
    });

    await assert.rejects(bootstrap.migrate(), (actual) => actual === error);
    assert.equal(storage.dump(STORAGE_KEYS.migration), undefined);
  }
});

test("missing legacy storage values migrate as empty state", async () => {
  const storage = memoryStorage();
  const calls = [];
  const bootstrap = createBootstrap({
    storage,
    now: fixedNow,
    api: { async migrateBrowserState(payload) { calls.push(payload); } }
  });

  await bootstrap.migrate();

  assert.deepEqual(calls, [{ habits: [], entries: {} }]);
  assert.equal(storage.dump(STORAGE_KEYS.migration), "true");
});

test("migration does not post or mark when reading any required storage key fails", async () => {
  for (const failedKey of [STORAGE_KEYS.migration, STORAGE_KEYS.habits, STORAGE_KEYS.entries]) {
    const storage = legacyStorage();
    const originalGetItem = storage.getItem;
    let posts = 0;
    storage.getItem = (key) => {
      if (key === failedKey) throw new Error(`blocked ${key}`);
      return originalGetItem(key);
    };
    const bootstrap = createBootstrap({
      storage,
      now: fixedNow,
      api: { async migrateBrowserState() { posts += 1; } }
    });

    await assert.rejects(bootstrap.migrate(), (error) => error instanceof StorageUnavailableError);
    assert.equal(posts, 0, failedKey);
    assert.equal(storage.dump(STORAGE_KEYS.migration), undefined, failedKey);
  }
});

test("a transient storage read failure rejects safely and a later migration retry succeeds", async () => {
  const storage = legacyStorage();
  const originalGetItem = storage.getItem;
  let markerReads = 0;
  let posts = 0;
  storage.getItem = (key) => {
    if (key === STORAGE_KEYS.migration && markerReads++ === 0) throw new Error("blocked once");
    return originalGetItem(key);
  };
  const bootstrap = createBootstrap({
    storage,
    now: fixedNow,
    api: { async migrateBrowserState() { posts += 1; } }
  });

  await assert.rejects(bootstrap.migrate(), (error) => error instanceof StorageUnavailableError);
  assert.equal(posts, 0);
  assert.deepEqual(await bootstrap.migrate(), { status: "migrated" });
  assert.equal(posts, 1);
  assert.equal(storage.dump(STORAGE_KEYS.migration), "true");
});

test("migration shares one concurrent post but retries after the failed attempt settles", async () => {
  const storage = legacyStorage();
  let rejectMigration;
  let attempts = 0;
  const bootstrap = createBootstrap({
    storage,
    now: fixedNow,
    api: {
      migrateBrowserState() {
        attempts += 1;
        if (attempts === 1) return new Promise((resolve, reject) => { rejectMigration = reject; });
      }
    }
  });

  const first = bootstrap.migrate();
  const second = bootstrap.migrate();
  assert.equal(attempts, 1);
  const offline = new TypeError("offline");
  rejectMigration(offline);

  await assert.rejects(first, (error) => error === offline);
  await assert.rejects(second, (error) => error === offline);
  assert.equal(attempts, 1);

  assert.deepEqual(await bootstrap.migrate(), { status: "migrated" });
  assert.equal(attempts, 2);
});

test("a successful dashboard fetch caches date and freshness metadata", async () => {
  const storage = memoryStorage();
  const dashboard = { health: { date: "2026-07-11" } };
  const bootstrap = createBootstrap({
    storage,
    now: fixedNow,
    api: { async getDashboard() { return dashboard; } }
  });

  const result = await bootstrap.loadDashboard("2026-07-11", 60);
  const cached = JSON.parse(storage.dump(STORAGE_KEYS.dashboardCache));

  assert.deepEqual(result, { dashboard, source: "live", status: "live" });
  assert.deepEqual(cached.payload, dashboard);
  assert.equal(cached.activeDate, "2026-07-11");
  assert.equal(cached.savedAt, "2026-07-11T12:00:00.000Z");
});

test("initial dashboard failure returns a matching cache with age metadata without default expiry", async () => {
  const freshDashboard = { health: { date: "2026-07-11" } };
  const storage = memoryStorage({
    [STORAGE_KEYS.dashboardCache]: JSON.stringify({
      payload: freshDashboard,
      activeDate: "2026-07-11",
      savedAt: "2026-07-11T11:59:00.000Z"
    })
  });
  const offline = new ApiError(0, "Unable to reach the server.");
  const bootstrap = createBootstrap({
    storage,
    now: fixedNow,
    api: { async getDashboard() { throw offline; } }
  });

  assert.deepEqual(await bootstrap.loadDashboard("2026-07-11", 60), {
    dashboard: freshDashboard,
    source: "cached",
    status: "cached",
    cacheAgeMs: 60_000,
    cachedAt: "2026-07-11T11:59:00.000Z"
  });

  for (const cache of [
    { payload: freshDashboard, activeDate: "2026-07-10", savedAt: "2026-07-11T11:59:00.000Z" },
    { payload: null, activeDate: "2026-07-11", savedAt: "2026-07-11T11:59:00.000Z" }
  ]) {
    const invalidStorage = memoryStorage({ [STORAGE_KEYS.dashboardCache]: JSON.stringify(cache) });
    const invalidBootstrap = createBootstrap({
      storage: invalidStorage,
      now: fixedNow,
      maxCacheAgeMs: 5 * 60 * 1000,
      api: { async getDashboard() { throw offline; } }
    });
    const result = await invalidBootstrap.loadDashboard("2026-07-11", 60);
    assert.equal(result.dashboard, null);
    assert.equal(result.source, "unavailable");
    assert.equal(result.status, "error");
  }
});

test("an explicit cache maximum still rejects an older matching cache", async () => {
  const storage = memoryStorage({
    [STORAGE_KEYS.dashboardCache]: JSON.stringify({
      payload: { activeDate: "2026-07-11" },
      activeDate: "2026-07-11",
      savedAt: "2026-07-11T11:00:00.000Z"
    })
  });
  const bootstrap = createBootstrap({
    storage,
    now: fixedNow,
    maxCacheAgeMs: 5 * 60 * 1000,
    api: { async getDashboard() { throw new ApiError(0, "Offline"); } }
  });

  const result = await bootstrap.loadDashboard("2026-07-11", 60);
  assert.equal(result.dashboard, null);
  assert.equal(result.source, "unavailable");
});

test("dashboard errors never overwrite an existing cache and storage failure lets startup continue", async () => {
  const savedCache = JSON.stringify({
    payload: { health: { date: "2026-07-11" } },
    activeDate: "2026-07-11",
    savedAt: "2026-07-11T11:59:00.000Z"
  });
  const storage = memoryStorage({ [STORAGE_KEYS.dashboardCache]: savedCache });
  const bootstrap = createBootstrap({
    storage,
    now: fixedNow,
    api: { async getDashboard() { throw new ApiError(500, "Request failed."); } }
  });
  await bootstrap.loadDashboard("2026-07-10", 60);
  assert.equal(storage.dump(STORAGE_KEYS.dashboardCache), savedCache);

  const unavailableStorage = {
    getItem() { throw new Error("blocked"); },
    setItem() { throw new Error("blocked"); }
  };
  const safeBootstrap = createBootstrap({
    storage: unavailableStorage,
    now: fixedNow,
    api: {
      async migrateBrowserState() {},
      async getDashboard() { return { ok: true }; }
    }
  });
  await assert.rejects(safeBootstrap.migrate(), (error) => error instanceof StorageUnavailableError);
  const startup = await safeBootstrap.start({ activeDate: "2026-07-11", days: 60 });
  assert.equal(startup.migration.status, "failed");
  assert.equal(startup.source, "live");
});

test("startup migrates before loading the initial dashboard and publishes one state object", async () => {
  const calls = [];
  const bootstrap = createBootstrap({
    storage: legacyStorage(),
    now: fixedNow,
    api: {
      async migrateBrowserState() { calls.push("migrate"); },
      async getDashboard(date, days) {
        calls.push(`dashboard:${date}:${days}`);
        return { activeDate: date };
      }
    }
  });

  assert.deepEqual(await bootstrap.start({ activeDate: "2026-07-11", days: 14 }), {
    activeDate: "2026-07-11",
    days: 14,
    dashboard: { activeDate: "2026-07-11" },
    source: "live",
    status: "live",
    migration: { status: "migrated" }
  });
  assert.deepEqual(calls, ["migrate", "dashboard:2026-07-11:14"]);
});
