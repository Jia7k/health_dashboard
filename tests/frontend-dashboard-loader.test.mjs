import test from "node:test";
import assert from "node:assert/strict";
import { createDashboardLoader } from "../public/js/dashboard-loader.js";
import { markDateRestoreStale } from "../public/js/ui-model.js";

function deferred() {
  let resolve;
  let reject;
  const promise = new Promise((yes, no) => {
    resolve = yes;
    reject = no;
  });
  return { promise, resolve, reject };
}

test("rapid A then B installs B and ignores A when responses resolve B then A", async () => {
  const requests = new Map();
  const state = { activeDate: "2026-07-10", dashboard: null };
  const installs = [];
  const loader = createDashboardLoader({
    getActiveDate: () => state.activeDate,
    loadDashboard(date) {
      const pending = deferred();
      requests.set(date, pending);
      return pending.promise;
    },
    install(result) {
      state.dashboard = result.dashboard;
      installs.push(result.dashboard.activeDate);
    },
    restore() {},
    unavailable() {}
  });

  const loadA = loader.request("2026-07-10");
  state.activeDate = "2026-07-11";
  const loadB = loader.request("2026-07-11");
  requests.get("2026-07-11").resolve({ dashboard: { activeDate: "2026-07-11" }, source: "live" });
  assert.equal((await loadB).status, "installed");
  requests.get("2026-07-10").resolve({ dashboard: { activeDate: "2026-07-10" }, source: "live" });
  assert.equal((await loadA).status, "stale");

  assert.deepEqual(installs, ["2026-07-11"]);
  assert.equal(state.dashboard.activeDate, "2026-07-11");
});

test("failed B restores the previous matching A snapshot", async () => {
  const snapshotA = { activeDate: "2026-07-10", dashboard: { activeDate: "2026-07-10" }, source: "live" };
  const state = { ...snapshotA, activeDate: "2026-07-11" };
  let restored = null;
  const loader = createDashboardLoader({
    getActiveDate: () => state.activeDate,
    async loadDashboard() {
      return { dashboard: null, source: "unavailable", status: "error" };
    },
    install() {},
    restore(snapshot) {
      restored = snapshot;
      Object.assign(state, snapshot);
    },
    unavailable() {}
  });

  const result = await loader.request("2026-07-11", { previousState: snapshotA, restoreOnFailure: true });

  assert.equal(result.status, "restored");
  assert.deepEqual(restored, snapshotA);
  assert.equal(state.activeDate, "2026-07-10");
  assert.equal(state.dashboard.activeDate, "2026-07-10");
});

test("app-level date rollback converts the loader-restored snapshot to persistent stale state", async () => {
  const stable = { activeDate: "2026-07-10", dashboard: { activeDate: "2026-07-10" }, source: "live" };
  const state = { ...stable, activeDate: "2026-07-11" };
  let stableSnapshot = stable;
  const loader = createDashboardLoader({
    getActiveDate: () => state.activeDate,
    async loadDashboard() {
      return { dashboard: null, source: "unavailable", status: "error" };
    },
    install() {},
    restore(snapshot) {
      Object.assign(state, snapshot);
      stableSnapshot = snapshot;
    },
    unavailable() {}
  });

  const result = await loader.request("2026-07-11", { previousState: stable, restoreOnFailure: true });
  if (result.status === "restored") {
    stableSnapshot = markDateRestoreStale(stableSnapshot);
    Object.assign(state, stableSnapshot);
  }

  assert.equal(state.activeDate, "2026-07-10");
  assert.equal(state.dashboard.activeDate, "2026-07-10");
  assert.equal(state.source, "stale");
  assert.equal(state.staleReason, "Selected date unavailable offline");
  assert.equal(stableSnapshot.source, "stale");
});

test("a mismatched dashboard is never installed", async () => {
  const state = { activeDate: "2026-07-11" };
  let unavailable = 0;
  const loader = createDashboardLoader({
    getActiveDate: () => state.activeDate,
    async loadDashboard() {
      return { dashboard: { activeDate: "2026-07-10" }, source: "live" };
    },
    install() {
      throw new Error("must not install");
    },
    restore() {},
    unavailable() {
      unavailable += 1;
    }
  });

  const result = await loader.request("2026-07-11");
  assert.equal(result.status, "unavailable");
  assert.equal(unavailable, 1);
});
