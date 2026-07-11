import { ApiError } from "./api.js";

export const STORAGE_KEYS = {
  habits: "habit-health-tracker:habits",
  entries: "habit-health-tracker:entries",
  migration: "habit-health-tracker:server-migration-v1",
  dashboardCache: "habit-health-tracker:dashboard-cache-v1"
};

export class StorageUnavailableError extends Error {
  constructor({ cause } = {}) {
    super("Browser storage is unavailable.", { cause });
    this.name = "StorageUnavailableError";
  }
}

export function createBootstrap({
  api,
  storage = globalThis.localStorage,
  now = () => new Date(),
  maxCacheAgeMs = null
} = {}) {
  let migrationPromise = null;

  function migrate() {
    const marker = readStorage(storage, STORAGE_KEYS.migration);
    if (!marker.available) return Promise.reject(storageUnavailable(marker.error));
    if (marker.value !== null) {
      return Promise.resolve({ status: "skipped" });
    }
    if (migrationPromise) return migrationPromise;

    migrationPromise = migrateOnce({ api, storage }).finally(() => {
      migrationPromise = null;
    });
    return migrationPromise;
  }

  async function loadDashboard(activeDate, days = 60) {
    try {
      const dashboard = await api.getDashboard(activeDate, days);
      writeDashboardCache(storage, { dashboard, activeDate, now });
      return { dashboard, source: "live", status: "live" };
    } catch (error) {
      const cached = readDashboardCache(storage, { activeDate, now, maxCacheAgeMs });
      if (cached) return {
        dashboard: cached.dashboard,
        source: "cached",
        status: "cached",
        cacheAgeMs: cached.ageMs,
        cachedAt: cached.savedAt
      };
      return { dashboard: null, source: "unavailable", status: "error", error };
    }
  }

  async function start({ activeDate, days = 60 } = {}) {
    let migration;
    try {
      migration = await migrate();
    } catch (error) {
      migration = { status: "failed", error };
    }

    const dashboard = await loadDashboard(activeDate, days);
    return { activeDate, days, ...dashboard, migration };
  }

  return { migrate, loadDashboard, start };
}

async function migrateOnce({ api, storage }) {
  const payload = {
    habits: readLegacyValue(storage, STORAGE_KEYS.habits, []),
    entries: readLegacyValue(storage, STORAGE_KEYS.entries, {})
  };

  try {
    await api.migrateBrowserState(payload);
  } catch (error) {
    if (error instanceof ApiError && error.status === 409) {
      writeStorage(storage, STORAGE_KEYS.migration, "true");
      return { status: "already-migrated" };
    }
    throw error;
  }

  writeStorage(storage, STORAGE_KEYS.migration, "true");
  return { status: "migrated" };
}

function readLegacyValue(storage, key, fallback) {
  const result = readStorage(storage, key);
  if (!result.available) throw storageUnavailable(result.error);
  const raw = result.value;
  if (raw === null) return fallback;
  try {
    return JSON.parse(raw);
  } catch {
    return raw;
  }
}

function writeDashboardCache(storage, { dashboard, activeDate, now }) {
  if (!isPlainObject(dashboard)) return;
  const current = clockValue(now);
  writeStorage(storage, STORAGE_KEYS.dashboardCache, JSON.stringify({
    payload: dashboard,
    activeDate,
    savedAt: current.toISOString()
  }));
}

function readDashboardCache(storage, { activeDate, now, maxCacheAgeMs }) {
  const result = readStorage(storage, STORAGE_KEYS.dashboardCache);
  if (!result.available) return null;
  const raw = result.value;
  if (raw === null) return null;

  let cached;
  try {
    cached = JSON.parse(raw);
  } catch {
    return null;
  }
  if (!isPlainObject(cached) || !isPlainObject(cached.payload) || cached.activeDate !== activeDate) return null;

  const savedAt = new Date(cached.savedAt).getTime();
  const age = clockValue(now).getTime() - savedAt;
  if (!Number.isFinite(savedAt) || age < 0) return null;
  if (Number.isFinite(maxCacheAgeMs) && maxCacheAgeMs >= 0 && age > maxCacheAgeMs) return null;
  return { dashboard: cached.payload, ageMs: age, savedAt: cached.savedAt };
}

function readStorage(storage, key) {
  if (!storage || typeof storage.getItem !== "function") {
    return { available: false, error: new Error("Storage read is unavailable.") };
  }
  try {
    return { available: true, value: storage.getItem(key) ?? null };
  } catch (error) {
    return { available: false, error };
  }
}

function storageUnavailable(cause) {
  return new StorageUnavailableError({ cause });
}

function writeStorage(storage, key, value) {
  try {
    storage?.setItem(key, value);
  } catch {
    // Browser privacy settings can deny storage without preventing app startup.
  }
}

function clockValue(now) {
  const value = now();
  return value instanceof Date && Number.isFinite(value.getTime()) ? value : new Date();
}

function isPlainObject(value) {
  return value !== null && typeof value === "object" && !Array.isArray(value);
}
