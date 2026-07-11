import test from "node:test";
import assert from "node:assert/strict";
import { ApiError, createApi, request } from "../public/js/api.js";

function jsonResponse(body, { status = 200 } = {}) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json" }
  });
}

test("request returns JSON", async () => {
  const fetchImpl = async () => jsonResponse({ ok: true });

  assert.deepEqual(await request("/api/example", {}, { fetchImpl }), { ok: true });
});

test("request permits empty 200 and 204 responses", async () => {
  const responses = [new Response("", { status: 200 }), new Response(null, { status: 204 })];
  const fetchImpl = async () => responses.shift();

  assert.equal(await request("/api/example", {}, { fetchImpl }), undefined);
  assert.equal(await request("/api/example", {}, { fetchImpl }), undefined);
});

test("request reports server JSON errors and safe fallbacks for invalid error bodies", async () => {
  const serverError = async () => jsonResponse({ error: "Habit not found." }, { status: 404 });
  await assert.rejects(
    request("/api/example", {}, { fetchImpl: serverError }),
    (error) => error instanceof ApiError && error.status === 404 && error.message === "Habit not found."
  );

  const invalidError = async () => new Response("<html>broken", { status: 502 });
  await assert.rejects(
    request("/api/example", {}, { fetchImpl: invalidError }),
    (error) => error instanceof ApiError && error.status === 502 && error.message === "Request failed."
  );

  const emptyError = async () => new Response("", { status: 500 });
  await assert.rejects(
    request("/api/example", {}, { fetchImpl: emptyError }),
    (error) => error instanceof ApiError && error.status === 500 && error.message === "Request failed."
  );
});

test("request wraps network failures with status zero and preserves the original cause", async () => {
  const cause = new TypeError("socket unavailable");
  await assert.rejects(
    request("/api/example", {}, { fetchImpl: async () => { throw cause; } }),
    (error) => error instanceof ApiError
      && error.status === 0
      && error.message === "Unable to reach the server."
      && error.cause === cause
  );
});

test("request wraps an abort while reading a response body with status zero and its cause", async () => {
  const cause = new DOMException("The operation was aborted.", "AbortError");
  const response = {
    ok: true,
    status: 200,
    async text() { throw cause; }
  };

  await assert.rejects(
    request("/api/example", {}, { fetchImpl: async () => response }),
    (error) => error instanceof ApiError
      && error.status === 0
      && error.message === "Unable to reach the server."
      && error.cause === cause
  );
});

test("request rejects invalid JSON in a nonempty successful response", async () => {
  await assert.rejects(
    request("/api/example", {}, { fetchImpl: async () => new Response("not json", { status: 200 }) }),
    (error) => error instanceof ApiError
      && error.status === 200
      && error.message === "Invalid server response."
  );
});

test("request sends JSON defaults and forwards AbortSignal", async () => {
  const controller = new AbortController();
  let call;
  const fetchImpl = async (path, options) => {
    call = { path, options };
    return jsonResponse({ ok: true });
  };

  await request("/api/example", {
    method: "PATCH",
    body: { name: "Walk" },
    signal: controller.signal
  }, { fetchImpl });

  assert.equal(call.path, "/api/example");
  assert.equal(call.options.method, "PATCH");
  assert.equal(call.options.headers.Accept, "application/json");
  assert.equal(call.options.headers["Content-Type"], "application/json");
  assert.equal(call.options.body, JSON.stringify({ name: "Walk" }));
  assert.equal(call.options.signal, controller.signal);
});

test("API helpers encode routes and send the Task 7 JSON body shapes", async () => {
  const calls = [];
  const fetchImpl = async (path, options) => {
    calls.push({ path, options });
    return jsonResponse({ ok: true });
  };
  const api = createApi({ fetchImpl });

  await api.getDashboard("2026-07-11", 60);
  await api.migrateBrowserState({ habits: [], entries: {} });
  await api.setCompletion("2026-07-11", "walk/one", true);
  await api.createHabit({ name: "Walk", category: "Movement" });
  await api.updateHabit("walk/one", { active: false });
  await api.updateProfile({ sleepTargetMinutes: 480 });
  await api.getHabits();
  await api.getProfile();
  await api.getExport();
  await api.reset({ scope: "quests", confirmation: "RESET QUESTS" });

  assert.equal(calls[0].path, "/api/dashboard?date=2026-07-11&days=60");
  assert.equal(calls[1].path, "/api/migrations/browser-state");
  assert.equal(calls[2].path, "/api/completions/2026-07-11/walk%2Fone");
  assert.equal(calls[4].path, "/api/habits/walk%2Fone");
  assert.deepEqual(JSON.parse(calls[1].options.body), { habits: [], entries: {} });
  assert.deepEqual(JSON.parse(calls[2].options.body), { completed: true });
  assert.deepEqual(JSON.parse(calls[3].options.body), { name: "Walk", category: "Movement" });
  assert.deepEqual(JSON.parse(calls[4].options.body), { active: false });
  assert.deepEqual(JSON.parse(calls[5].options.body), { sleepTargetMinutes: 480 });
  assert.deepEqual(JSON.parse(calls[9].options.body), { scope: "quests", confirmation: "RESET QUESTS" });
  assert.deepEqual(calls.map((call) => call.options.method), [
    "GET", "POST", "PUT", "POST", "PATCH", "PATCH", "GET", "GET", "GET", "POST"
  ]);
});

test("getHealthAnalysis sends the server's days query parameter", async () => {
  let path;
  const api = createApi({
    fetchImpl: async (receivedPath) => {
      path = receivedPath;
      return jsonResponse({ associations: [] });
    }
  });

  await api.getHealthAnalysis(28);

  assert.equal(path, "/api/health/analysis?days=28");
});
