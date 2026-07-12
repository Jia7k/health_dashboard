import test from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";

import {
  buildBarSeries,
  buildRingModel,
  buildStageTimeline,
  clampSleepTarget,
  createDashboardRequestGate,
  dashboardForDate,
  formatCacheAge,
  isFutureDate,
  markDateRestoreStale,
  resetPhraseForScope,
  sleepComponentRows,
  sleepContinuityRow,
  sleepDriverRows,
  sleepPointsText,
  sleepStageRows,
  shiftISODate,
  supportingDaysLabel
} from "../public/js/ui-model.js";
import {
  renderQuests,
  renderSettings,
  renderSleep,
  renderToday,
  renderTrends,
  healthSummaryRows,
  sleepDetailRows,
  sleepAnalysisRows
} from "../public/js/views.js";

const root = new URL("../", import.meta.url);

test("ring model preserves missing values and clamps finite progress", () => {
  assert.deepEqual(buildRingModel(null), { value: null, percent: 0, label: "No data" });
  assert.deepEqual(buildRingModel(73.4), { value: 73, percent: 73.4, label: "73" });
  assert.deepEqual(buildRingModel(140), { value: 100, percent: 100, label: "100" });
  assert.deepEqual(buildRingModel(-10), { value: 0, percent: 0, label: "0" });
});

test("sleep presentation uses the evidence-model component maxima", () => {
  const rows = sleepComponentRows({
    components: {
      duration: { points: 30, availableMaximum: 35, maximum: 35 },
      continuity: { points: 24, availableMaximum: 30, maximum: 30 },
      regularity: { points: 20, availableMaximum: 25, maximum: 25 },
      timing: { points: null, availableMaximum: 0, maximum: 10 }
    }
  });

  assert.deepEqual(rows, [
    { id: "duration", label: "Duration", points: 30, availableMaximum: 35, maximum: 35 },
    { id: "continuity", label: "Continuity", points: 24, availableMaximum: 30, maximum: 30 },
    { id: "regularity", label: "Regularity", points: 20, availableMaximum: 25, maximum: 25 },
    { id: "timing", label: "Timing", points: null, availableMaximum: 0, maximum: 10 }
  ]);
});

test("sleep component point copy keeps a finite maximum when points are missing", () => {
  assert.equal(sleepPointsText(null, 35), "No data / 35 points");
  assert.equal(sleepPointsText(30, 35), "30 / 35 points");
  assert.equal(sleepPointsText(20, 35, 20), "20 / 20 available, 35 max");
  assert.equal(sleepPointsText(null, null), "No data");
});

test("sleep details use backend duration fallback and embedded timestamp clocks", () => {
  const rows = sleepDetailRows({
    sleepMinutes: 0,
    mainSleepMinutes: 420,
    napMinutes: 30,
    sleepStart: "2026-07-10T23:15:00+09:00",
    sleepEnd: "2026-07-11T07:05:00+09:00"
  }, {
    analysis: { duration: { totalMinutes: 450 } },
    components: { continuity: {} }
  });

  assert.deepEqual(rows.find(([label]) => label === "Total sleep"), ["Total sleep", "7h 30m"]);
  assert.deepEqual(rows.find(([label]) => label === "Sleep start"), ["Sleep start", "11:15 PM"]);
  assert.deepEqual(rows.find(([label]) => label === "Sleep end"), ["Sleep end", "7:05 AM"]);
});

test("Today health summary renders the backend sleep total instead of the transport sentinel", async () => {
  const activityOnlyRecord = {
    sleepMinutes: 0,
    mainSleepMinutes: null,
    sleepStart: null,
    sleepEnd: null,
    steps: 8_000,
    exerciseMinutes: 30,
    activeEnergy: 500
  };
  const missingRows = healthSummaryRows(activityOnlyRecord, {
    analysis: { duration: { totalMinutes: null } }
  });
  const observedZeroRows = healthSummaryRows(activityOnlyRecord, {
    analysis: { duration: { totalMinutes: 0 } }
  });

  assert.deepEqual(missingRows.find(([label]) => label === "Sleep"), ["Sleep", "No data", "sleep"]);
  assert.deepEqual(observedZeroRows.find(([label]) => label === "Sleep"), ["Sleep", "0h 00m", "sleep"]);

  const views = await readFile(new URL("public/js/views.js", root), "utf8");
  assert.match(views, /healthMetricGrid\(record,\s*health\.sleepScore\)/);
});

test("sleep continuity presentation uses efficiency only when backend data is present", () => {
  assert.deepEqual(sleepContinuityRow({
    components: { continuity: { conventionalEfficiency: 0.92, observedContinuity: 0.88 } }
  }), { label: "Efficiency", value: 0.92 });

  assert.deepEqual(sleepContinuityRow({
    components: { continuity: { observedContinuity: 0.88 } }
  }), { label: "Observed continuity", value: 0.88 });

  assert.deepEqual(sleepContinuityRow({
    components: { continuity: {} }
  }), { label: "Observed continuity", value: null });
});

test("sleep driver presentation keeps the first three backend messages unchanged", () => {
  const drivers = [
    { id: "duration", message: "Backend duration message." },
    { id: "continuity", message: "Backend continuity message." },
    { id: "regularity", message: "Backend regularity message." },
    { id: "timing", message: "Backend timing message." }
  ];

  const rows = sleepDriverRows({ drivers });

  assert.deepEqual(rows, drivers.slice(0, 3));
  assert.equal(rows[0], drivers[0]);
  assert.deepEqual(rows.map((row) => row.message), [
    "Backend duration message.",
    "Backend continuity message.",
    "Backend regularity message."
  ]);
});

test("sleep stage presentation preserves backend comparisons without deriving them", () => {
  const rows = sleepStageRows({
    analysis: {
      stages: {
        current: {
          core: { minutes: 255, comparison: "Near your 28-day median" },
          deep: { minutes: 78, comparison: null },
          rem: { minutes: 101 }
        }
      }
    }
  });

  assert.deepEqual(rows, [
    { id: "core", label: "Core", minutes: 255, comparison: "Near your 28-day median" },
    { id: "deep", label: "Deep", minutes: 78, comparison: null },
    { id: "rem", label: "REM", minutes: 101, comparison: null }
  ]);
});

test("sleep analysis presents SRI on its native zero-to-one-hundred scale", () => {
  const rows = sleepAnalysisRows({
    components: { regularity: { sri: 85.8275 } }
  });

  assert.deepEqual(
    rows.find(([label]) => label === "SRI (0-100)"),
    ["SRI (0-100)", "85.83"]
  );
});

test("sleep analysis shows nightly and seven-day sleep shortfall", () => {
  const rows = sleepAnalysisRows({
    analysis: {
      duration: {
        shortfallMinutes: 45,
        rollingShortfallMinutes: 180
      }
    }
  });

  assert.deepEqual(rows.filter(([label]) => /shortfall/.test(label)), [
    ["Nightly shortfall", "0h 45m"],
    ["7-day shortfall", "3h 00m"]
  ]);
});

test("sleep analysis formats the selected local midpoint and preserves missing transitions", () => {
  const rows = sleepAnalysisRows({
    analysis: { schedule: { current: { midpointMinutes: 180 } } }
  });
  const transitionRows = sleepAnalysisRows({
    analysis: { schedule: { current: { midpointMinutes: null } } }
  });

  assert.deepEqual(rows.find(([label]) => label === "Selected midpoint"), ["Selected midpoint", "3:00 AM"]);
  assert.deepEqual(
    transitionRows.find(([label]) => label === "Selected midpoint"),
    ["Selected midpoint", "No data"]
  );
});

test("stage timeline keeps only valid intervals and uses proportional offsets", () => {
  const segments = buildStageTimeline([
    { start: "2026-07-10T22:00:00.000Z", end: "2026-07-10T23:00:00.000Z", stage: "core" },
    { start: "2026-07-10T23:00:00.000Z", end: "2026-07-11T00:30:00.000Z", stage: "deep" },
    { start: "bad", end: "2026-07-11T01:00:00.000Z", stage: "rem" },
    { start: "2026-07-11T02:00:00.000Z", end: "2026-07-11T01:00:00.000Z", stage: "awake" }
  ]);

  assert.equal(segments.length, 2);
  assert.deepEqual(segments.map(({ stage, durationMinutes }) => ({ stage, durationMinutes })), [
    { stage: "core", durationMinutes: 60 },
    { stage: "deep", durationMinutes: 90 }
  ]);
  assert.equal(segments[0].startPercent, 0);
  assert.equal(segments[0].widthPercent, 40);
  assert.equal(segments[1].startPercent, 40);
  assert.equal(segments[1].widthPercent, 60);
});

test("stage timeline preserves original offset timestamp strings for presentation", () => {
  const start = "2026-07-10T23:00:00+09:00";
  const end = "2026-07-11T01:00:00+09:00";
  const [segment] = buildStageTimeline([{ start, end, stage: "core" }]);

  assert.equal(segment.start, start);
  assert.equal(segment.end, end);
  assert.equal(segment.durationMinutes, 120);
});

test("bar series supports fixed score domains while exercise remains data-derived", () => {
  assert.deepEqual(buildBarSeries([{ value: 0 }, { value: 50 }, { value: null }], "value", { maximum: 100 }), [
    { value: 0, percent: 0 },
    { value: 50, percent: 50 },
    { value: null, percent: 0 }
  ]);
  assert.deepEqual(buildBarSeries([{ value: 20 }, { value: 50 }]), [
    { value: 20, percent: 40 },
    { value: 50, percent: 100 }
  ]);
});

test("request gate rejects stale, wrong-date, and mismatched dashboard responses", () => {
  const gate = createDashboardRequestGate();
  const requestA = gate.begin("2026-07-10");
  const requestB = gate.begin("2026-07-11");

  assert.equal(gate.accepts(requestB, "2026-07-11", { activeDate: "2026-07-11" }), true);
  assert.equal(gate.accepts(requestA, "2026-07-11", { activeDate: "2026-07-10" }), false);
  assert.equal(gate.accepts(requestB, "2026-07-10", { activeDate: "2026-07-11" }), false);
  assert.equal(gate.accepts(requestB, "2026-07-11", { activeDate: "2026-07-10" }), false);
  assert.equal(dashboardForDate({ activeDate: "2026-07-10" }, "2026-07-11"), null);
});

test("cache age formatting remains human-readable", () => {
  assert.equal(formatCacheAge(0), "just now");
  assert.equal(formatCacheAge(90_000), "1 minute old");
  assert.equal(formatCacheAge(3_900_000), "1 hour old");
  assert.equal(formatCacheAge(172_800_000), "2 days old");
  assert.equal(formatCacheAge(null), "age unavailable");
});

test("restored date snapshots are marked stale without changing their matched content", () => {
  const snapshot = {
    activeDate: "2026-07-10",
    dashboard: { activeDate: "2026-07-10" },
    source: "live",
    staleReason: null
  };

  assert.deepEqual(markDateRestoreStale(snapshot), {
    ...snapshot,
    source: "stale",
    staleReason: "Selected date unavailable offline"
  });
  assert.equal(snapshot.source, "live");
});

test("supporting-day labels use correct singular and plural forms", () => {
  assert.equal(supportingDaysLabel(1), "1 supporting day");
  assert.equal(supportingDaysLabel(2), "2 supporting days");
  assert.equal(supportingDaysLabel(0), "Supporting days unavailable");
});

test("date, target, and reset helpers enforce UI boundaries", () => {
  assert.equal(shiftISODate("2026-07-11", -1), "2026-07-10");
  assert.equal(shiftISODate("2026-02-30", 1), null);
  assert.equal(isFutureDate("2026-07-12", "2026-07-11"), true);
  assert.equal(isFutureDate("2026-07-11", "2026-07-11"), false);
  assert.equal(clampSleepTarget(1), 420);
  assert.equal(clampSleepTarget(999), 540);
  assert.equal(clampSleepTarget("480"), 480);
  assert.equal(resetPhraseForScope("quests"), "RESET QUESTS");
  assert.equal(resetPhraseForScope("all"), "RESET ALL DATA");
});

test("views module exports all five renderers", () => {
  for (const renderer of [renderToday, renderQuests, renderSleep, renderTrends, renderSettings]) {
    assert.equal(typeof renderer, "function");
  }
});

test("static shell includes required landmarks, navigation, dialogs, and polite status", async () => {
  const html = await readFile(new URL("public/index.html", root), "utf8");
  for (const required of [
    'href="#viewRoot"',
    '<aside',
    '<header',
    '<main id="viewRoot"',
    'data-view="today"',
    'data-view="quests"',
    'data-view="sleep"',
    'data-view="trends"',
    'data-view="settings"',
    '<dialog id="questDialog"',
    '<dialog id="confirmDialog"',
    'aria-live="polite"'
  ]) assert.match(html, new RegExp(required.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")));

  assert.doesNotMatch(html, /https?:\/\//i);
  const scripts = html.match(/<script\b[^>]*>/gi) ?? [];
  assert.equal(scripts.length, 1);
  assert.match(scripts[0], /src="\/app\.js"/i);
  assert.match(scripts[0], /type="module"/i);
});

test("score panel options keep Today components and hide detailed Sleep duplicates", async () => {
  const views = await readFile(new URL("public/js/views.js", root), "utf8");

  assert.match(views, /scorePanel\("Sleep Score",\s*health\.sleepScore,\s*"sleep",\s*\{ showComponents: true \}\)/);
  assert.match(views, /scorePanel\("Sleep Score",\s*score,\s*"sleep",\s*\{ showComponents: false \}\)/);
  assert.match(views, /function scorePanel\(title, scoreData = \{\}, kind, \{ showComponents = true \} = \{\}\)/);
  assert.match(views, /if \(showComponents\)\s+detail\.append\(componentList/);
});

test("frontend source keeps user content out of HTML strings and includes accessible state contracts", async () => {
  const [views, app, css] = await Promise.all([
    readFile(new URL("public/js/views.js", root), "utf8"),
    readFile(new URL("public/app.js", root), "utf8"),
    readFile(new URL("public/styles.css", root), "utf8")
  ]);

  assert.doesNotMatch(views, /innerHTML\s*=/);
  assert.match(views, /textContent\s*=/);
  assert.match(views, /aria-pressed/);
  assert.match(views, /<details>|createElement\("details"\)|el\("details"/);
  assert.doesNotMatch(views, /mainSleepMinutes\s*\?\?\s*record\.sleepMinutes/);
  assert.doesNotMatch(app, /\+25 XP/);
  assert.match(app, /source\s*=\s*"stale"/);
  assert.match(views, /saveTargetButton\.type\s*=\s*"submit"/);
  assert.match(views, /saveTargetButton\.dataset\.focusKey\s*=\s*"save-target"/);
  assert.match(views, /resetQuestsButton\.dataset\.focusKey\s*=\s*"reset-quests"/);
  assert.match(views, /resetAllButton\.dataset\.focusKey\s*=\s*"reset-all"/);
  assert.match(app, /focusKey:\s*"save-target"/);
  assert.match(app, /focusKey:\s*`reset-\$\{resetScope\}`/);
  assert.match(app, /data-focus-key/);
  assert.match(views, /Observed continuity/);
  assert.match(views, /Why this score/);
  assert.match(views, /Data confidence/);
  assert.match(views, /sleepAnalysisRows\(score\)/);
  assert.doesNotMatch(views, /\["SRI(?: \(0-100\))?",\s*percentage\(/);
  assert.doesNotMatch(views, /\["Efficiency",\s*pointsText/);
  assert.doesNotMatch(views, /ideal\s+(?:Deep|REM)|(?:Deep|REM)\s+ideal/i);
  assert.match(css, /grid-template-columns:\s*150px\s+minmax\(0,\s*1fr\)/);
  assert.match(css, /@media\s*\(max-width:\s*760px\)/);
  assert.match(css, /@media\s*\(max-width:\s*520px\)/);
  assert.match(css, /prefers-reduced-motion/);
  assert.match(css, /outline:\s*3px/);
  assert.match(css, /\.trend-pair,\s*\.trend-pair\s*>\s*\.chart-panel\s*\{[^}]*min-width:\s*0;/s);
  assert.match(css, /\.bar-chart\s*\{(?=[^}]*width:\s*100%;)(?=[^}]*min-width:\s*0;)(?=[^}]*overflow-x:\s*auto;)[^}]*\}/s);
  assert.doesNotMatch(css, /background-image\s*:/i);
  assert.doesNotMatch(css, /linear-gradient|radial-gradient/i);
});

test("sleep-day copy avoids sleep-ending and previous-day labels", async () => {
  const views = await readFile(new URL("public/js/views.js", root), "utf8");
  assert.match(views, /That night's Sleep Score and same-day quests/);
  assert.match(views, /Score by sleep day/);
  assert.match(views, /Pre-sleep activity/);
  assert.doesNotMatch(views, /sleep-ending date/i);
  assert.doesNotMatch(views, /Previous-day activity/);
  assert.doesNotMatch(views, /Prior-night Sleep Score/);
});
