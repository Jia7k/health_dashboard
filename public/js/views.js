import {
  formatClockMinutes,
  formatDateLabel,
  formatDuration,
  formatNumber,
  formatTimestampClock
} from "./format.js";
import {
  buildBarSeries,
  buildRingModel,
  buildStageTimeline,
  formatCacheAge,
  isFutureDate,
  sleepComponentRows,
  sleepContinuityRow,
  sleepDriverRows,
  sleepPointsText,
  sleepStageRows,
  supportingDaysLabel
} from "./ui-model.js";

const STAGE_LABELS = {
  inBed: "In bed",
  awake: "Awake",
  core: "Core",
  deep: "Deep",
  rem: "REM",
  unspecified: "Unspecified"
};

const ASSOCIATION_LABELS = {
  "prior-night-sleep-score-completion": "Prior-night Sleep Score and same-day quests",
  "sleep-duration-completion": "Sleep duration and same-day quests",
  "sleep-regularity-completion": "Sleep regularity and same-day quests",
  "exercise-next-sleep-score": "Exercise and that night's Sleep Score",
  "quest-completion-next-bedtime-consistency": "Quest completion and bedtime consistency"
};

export function renderToday(root, context, actions = {}) {
  const { dashboard } = context;
  root.replaceChildren();
  root.append(viewHeader("Today", "Guild board", "Your selected day, at a glance."));
  root.append(dateToolbar(context, actions));
  if (!dashboard) return root.append(emptyState("The guild board is unavailable", "Refresh when the local server is reachable.", actions.onRefresh));

  const health = dashboard.health ?? {};
  const record = health.record;
  root.append(progressStrip(dashboard.progress));

  const scores = el("section", { className: "score-grid", ariaLabel: "Daily scores" });
  scores.append(
    scorePanel("Recovery Context", health.recoveryContext, "recovery"),
    scorePanel("Sleep Score", health.sleepScore, "sleep", { showComponents: true })
  );
  root.append(scores);

  root.append(healthMetricGrid(record, health.sleepScore));
  root.append(questBoard(dashboard.quests, { ...context, compact: true }, actions));
  root.append(insightPanel(dashboard.insights?.[0], actions));
  root.append(chartPanel("14-day rhythm", "Sleep Score, quest completion, and exercise", dashboard.trends?.slice(-14) ?? []));
}

export function renderQuests(root, context, actions = {}) {
  const { dashboard, activeDate, today, dateBoundaryReady } = context;
  const historical = Boolean(dateBoundaryReady && today && activeDate !== today);
  root.replaceChildren();
  const heading = viewHeader("Quests", "Quest ledger", `Completions and streaks for ${formatDateLabel(activeDate)}.`);
  const add = iconButton("+", "Add quest", actions.onAddQuest, "icon-button button-primary");
  add.dataset.focusKey = "add-quest";
  heading.append(add);
  root.append(heading);

  if (!dashboard) return root.append(emptyState("Quest data is unavailable", "Refresh when the local server is reachable.", actions.onRefresh));
  const quests = Array.isArray(dashboard.quests) ? dashboard.quests : [];
  const future = !dateBoundaryReady || isFutureDate(activeDate, today);
  const section = el("section", { className: "quest-ledger", ariaLabelledby: "questListHeading" });
  const boardTitle = historical ? "Board snapshot" : "Current board";
  const boardContext = !dateBoundaryReady
    ? "Checking the server date before completion is enabled."
    : future
      ? "Future dates can be planned, but not completed."
      : `${quests.filter((quest) => quest.completed).length} of ${quests.length} completed`;
  section.append(sectionHeading(boardTitle, boardContext, "questListHeading"));

  if (!quests.length) {
    section.append(emptyState("No active quests", "Create a small, intentional quest to begin this board.", actions.onAddQuest, "Add quest"));
  } else {
    const list = el("div", { className: "quest-list" });
    quests.forEach((quest) => list.append(questRow(quest, { ...context, future, historical }, actions, false)));
    section.append(list);
  }
  root.append(section);
}

export function renderSleep(root, context) {
  const { dashboard } = context;
  root.replaceChildren();
  root.append(viewHeader("Sleep", "Night record", "Sleep Score components and wearable-estimated stages."));
  if (!dashboard) return root.append(emptyState("Sleep data is unavailable", "Choose another date or refresh the dashboard."));

  const record = dashboard.health?.record;
  const score = dashboard.health?.sleepScore;
  if (!record) {
    root.append(emptyState("No sleep record for this date", "Health imports remain missing rather than being shown as zero."));
    root.append(sleepTrendSection(dashboard.trends ?? []));
    return;
  }

  const overview = el("section", { className: "sleep-overview" });
  overview.append(scorePanel("Sleep Score", score, "sleep", { showComponents: false }));
  const breakdown = el("section", { className: "surface score-breakdown" });
  breakdown.append(sectionHeading("Score breakdown", coverageText(score?.coverage)));
  breakdown.append(definitionGrid(
    sleepComponentRows(score).map(({ label, points, availableMaximum, maximum }) => [
      label,
      sleepPointsText(points, maximum, availableMaximum)
    ]),
    "component-grid"
  ));
  overview.append(breakdown);
  root.append(overview);

  root.append(scoreExplanation(score));
  root.append(sleepAnalysis(score));

  const details = el("section", { className: "surface" });
  details.append(sectionHeading("Sleep details", "Values reported by the selected Health record"));
  details.append(definitionGrid(sleepDetailRows(record, score), "detail-grid"));
  root.append(details);
  root.append(stageSection(record, score));
  root.append(wearableNote(score?.disclaimer));
  root.append(sleepTrendSection(dashboard.trends ?? []));
}

export function renderTrends(root, context, actions = {}) {
  const { dashboard, trendDays } = context;
  root.replaceChildren();
  const heading = viewHeader("Trends", "Rhythm archive", "Personal history only, with no population comparisons.");
  heading.append(segmentedControl([14, 28, 60], trendDays, actions.onTrendDays));
  root.append(heading);
  if (!dashboard) return root.append(emptyState("Trend data is unavailable", "Refresh when the local server is reachable.", actions.onRefresh));

  const rows = (dashboard.trends ?? []).slice(-trendDays);
  root.append(chartPanel(`${trendDays}-day Sleep Score`, "Score by sleep-ending date", rows, "sleepScore", "Sleep Score"));
  root.append(chartPanel(`${trendDays}-day quest completion`, "Intentional quest completion only", rows, "questCompletion", "Quest completion", "%"));
  root.append(chartPanel(`${trendDays}-day exercise`, "Minutes recorded by Apple Health", rows, "exerciseMinutes", "Exercise", " min"));
  root.append(heartTrendSection(dashboard));
  root.append(associationSection(dashboard.analysis?.relationships ?? []));
}

export function renderSettings(root, context, actions = {}) {
  const { dashboard } = context;
  root.replaceChildren();
  root.append(viewHeader("Settings", "Guild provisions", "Local preferences, sync details, and data controls."));
  if (!dashboard) return root.append(emptyState("Settings are unavailable", "Refresh when the local server is reachable.", actions.onRefresh));

  const preferences = el("section", { className: "surface settings-section" });
  preferences.append(sectionHeading("Sleep target", "Personal planning target; the evidence score reaches duration adequacy at 7 hours."));
  const form = el("form", { className: "settings-form" });
  form.addEventListener("submit", (event) => {
    event.preventDefault();
    actions.onSaveTarget?.(new FormData(form).get("sleepTargetMinutes"), form.querySelector("button"));
  });
  const label = el("label", { className: "field" });
  label.append(el("span", { text: "Target minutes (420-540)" }));
  label.append(el("input", {
    name: "sleepTargetMinutes",
    type: "number",
    min: "420",
    max: "540",
    step: "5",
    value: String(dashboard.profile?.sleepTargetMinutes ?? 480),
    required: true
  }));
  const saveTargetButton = actionButton("Save target", null, "button-primary");
  saveTargetButton.type = "submit";
  saveTargetButton.dataset.focusKey = "save-target";
  form.append(label, saveTargetButton);
  preferences.append(form);
  root.append(preferences);

  const heart = el("section", { className: "surface settings-section" });
  heart.append(sectionHeading("Personal heart context", "Trend interpretation only"));
  heart.append(el("p", { className: "body-copy", text: "Resting, daily average, and sleeping heart rate are described only against your own recent baseline. This dashboard does not infer diagnosis, severity, risk, or exercise safety." }));
  root.append(heart);

  const sync = el("section", { className: "surface settings-section" });
  sync.append(sectionHeading("Health sync", sourceLabel(context)));
  sync.append(definitionGrid([
    ["Import endpoint", "/api/health/import"],
    ["Latest successful import", formatDateTime(dashboard.sync?.latestImportedAt)],
    ["Dashboard source", sourceLabel(context)],
    ["Cached snapshot", context.source === "cached" ? formatCacheAge(context.cacheAgeMs) : "Not in use"]
  ], "settings-details"));
  sync.append(actionButton("Refresh dashboard", actions.onRefresh, "button-secondary"));
  root.append(sync);

  const data = el("section", { className: "surface settings-section" });
  data.append(sectionHeading("Your data", "Export a local JSON snapshot"));
  data.append(actionButton("Export JSON", actions.onExport, "button-secondary"));
  root.append(data);

  const danger = el("section", { className: "surface settings-section danger-zone" });
  danger.append(sectionHeading("Danger zone", "Each reset requires an exact confirmation phrase"));
  const row = el("div", { className: "button-row" });
  const resetQuestsButton = actionButton("Reset quests", (event) => actions.onReset?.("quests", event.currentTarget), "button-danger-secondary");
  resetQuestsButton.dataset.focusKey = "reset-quests";
  const resetAllButton = actionButton("Reset all data", (event) => actions.onReset?.("all", event.currentTarget), "button-danger");
  resetAllButton.dataset.focusKey = "reset-all";
  row.append(resetQuestsButton, resetAllButton);
  danger.append(row);
  root.append(danger);
}

function dateToolbar(context, actions) {
  const { activeDate, today, source, loading, mutating, dateBoundaryReady } = context;
  const section = el("section", { className: "date-toolbar", ariaLabel: "Selected date and sync controls" });
  const dates = el("div", { className: "date-picker" });
  const previous = iconButton("‹", "Previous day", () => actions.onDateShift?.(-1));
  previous.disabled = !dateBoundaryReady || loading || mutating;
  dates.append(previous);
  const label = el("label", { className: "date-field" });
  label.append(el("span", { className: "sr-only", text: "Selected date" }));
  const input = el("input", { type: "date", value: activeDate, max: today, ariaLabel: "Selected date" });
  input.disabled = !dateBoundaryReady || loading || mutating;
  input.addEventListener("change", () => actions.onDateSelect?.(input.value));
  label.append(input);
  dates.append(label);
  const next = iconButton("›", "Next day", () => actions.onDateShift?.(1));
  next.disabled = !dateBoundaryReady || loading || mutating || activeDate >= today;
  dates.append(next);
  if (today && activeDate !== today) {
    const todayButton = actionButton("Today", () => actions.onDateSelect?.(today), "button-quiet");
    todayButton.disabled = !dateBoundaryReady || loading || mutating;
    dates.append(todayButton);
  }
  section.append(dates);
  const sync = el("div", { className: "sync-cluster" });
  sync.append(statusBadge(sourceLabel(context), source));
  sync.append(iconButton("↻", "Refresh dashboard", actions.onRefresh));
  section.append(sync);
  return section;
}

function progressStrip(progress = {}) {
  const section = el("section", { className: "surface progress-strip", ariaLabel: "Guild progress" });
  const title = el("div", { className: "progress-title" });
  title.append(el("span", { className: "guild-kicker", text: progress.rank ?? "Newcomer" }));
  title.append(el("strong", { text: `Level ${formatNumber(progress.level)}` }));
  const numbers = el("div", { className: "progress-numbers" });
  numbers.append(el("strong", { text: `${formatNumber(progress.totalXP)} XP` }));
  numbers.append(el("span", { text: `${formatNumber(progress.xpToNextLevel)} to next level` }));
  const percent = Number.isFinite(progress.xpIntoLevel) ? Math.max(0, Math.min(100, progress.xpIntoLevel / 15)) : 0;
  const track = el("div", { className: "progress-track", role: "progressbar", ariaLabel: "Level progress", ariaValueMin: "0", ariaValueMax: "1500", ariaValueNow: String(progress.xpIntoLevel ?? 0) });
  const fill = el("span", { className: "progress-fill" });
  fill.style.setProperty("--progress", `${percent}%`);
  track.append(fill);
  section.append(title, numbers, track);
  return section;
}

function scorePanel(title, scoreData = {}, kind, { showComponents = true } = {}) {
  const ring = buildRingModel(scoreData?.score);
  const section = el("section", { className: `surface score-panel score-${kind}` });
  section.append(sectionHeading(title, scoreSubtitle(scoreData)));
  const body = el("div", { className: "score-body" });
  const visual = el("div", {
    className: "score-ring",
    role: "img",
    ariaLabel: `${title}: ${ring.label}`
  });
  visual.style.setProperty("--score", `${ring.percent * 3.6}deg`);
  visual.append(el("strong", { text: ring.label }), el("span", { text: ring.value === null ? "" : "/ 100" }));
  body.append(visual);
  const detail = el("div", { className: "score-detail" });
  if (title === "Sleep Score") {
    detail.append(el("strong", { text: scoreData?.label ?? "Awaiting data" }));
    const confidence = el("p", { className: "confidence-line" });
    confidence.append(
      el("span", { text: coverageText(scoreData?.coverage) }),
      el("span", { text: confidenceText(scoreData?.confidence) })
    );
    detail.append(confidence);
    if (showComponents) detail.append(componentList(sleepComponentRows(scoreData).map(({ label, points, availableMaximum, maximum }) => (
      [label, sleepPointsText(points, maximum, availableMaximum)]
    ))));
  } else {
    detail.append(el("strong", { text: scoreData?.status === "calibrating" ? `Calibrating ${scoreData.daysCollected ?? 0}/${scoreData.daysRequired ?? 28} days` : `${scoreData?.confidence?.label ?? "No"} confidence` }));
    detail.append(el("span", { text: scoreData?.status === "calibrating" ? "A score appears after baseline calibration." : `${formatNumber(scoreData?.confidence?.score)}% confidence` }));
    detail.append(componentList([
      ["Sleep", scoreData?.components?.sleep?.points],
      ["HRV baseline", scoreData?.components?.heartRateVariability?.points],
      ["Resting HR baseline", scoreData?.components?.restingHeartRate?.points],
      ["Previous-day activity", scoreData?.components?.previousDayActivity?.points]
    ]));
  }
  body.append(detail);
  section.append(body);
  return section;
}

function scoreSubtitle(scoreData) {
  if (scoreData?.status === "calibrating") return "Personal baseline calibration";
  if (Number.isFinite(scoreData?.coverage)) return `${scoreData.coverage}% coverage`;
  return "Selected date";
}

function componentList(items) {
  const list = el("ul", { className: "component-list" });
  items.forEach(([label, value]) => {
    const item = el("li");
    item.append(el("span", { text: label }), el("strong", { text: typeof value === "string" ? value : Number.isFinite(value) ? formatNumber(value) : "Unavailable" }));
    list.append(item);
  });
  return list;
}

function scoreExplanation(score) {
  const section = el("section", { className: "sleep-score-explanation", ariaLabelledby: "scoreExplanationHeading" });
  section.append(sectionHeading("Why this score", "Observed inputs and their contribution", "scoreExplanationHeading"));
  const drivers = sleepDriverRows(score);
  if (!drivers.length) {
    section.append(el("p", { className: "body-copy", text: "No score drivers are available for this date." }));
    return section;
  }
  const list = el("div", { className: "score-driver-list" });
  drivers.forEach((driver) => {
    const row = el("article", { className: "score-driver" });
    row.dataset.tone = driver?.tone ?? "neutral";
    const copy = el("div");
    copy.append(el("h3", { text: driver?.title ?? "Score input" }), el("p", { text: driver?.message }));
    row.append(copy, el("strong", { text: sleepPointsText(driver?.points, driver?.maximum) }));
    list.append(row);
  });
  section.append(list);
  return section;
}

function sleepAnalysis(score) {
  const section = el("section", { className: "sleep-analysis", ariaLabelledby: "sleepAnalysisHeading" });
  section.append(sectionHeading("Sleep analysis", "Descriptive observations from the selected record and recent history", "sleepAnalysisHeading"));
  section.append(definitionGrid(sleepAnalysisRows(score), "sleep-analysis-grid"));
  return section;
}

export function sleepAnalysisRows(score) {
  const components = score?.components ?? {};
  const analysis = score?.analysis ?? {};
  const schedule = analysis.schedule?.windows?.twentyEightDay ?? {};
  return [
    ["7-day average", formatDuration(analysis.duration?.rollingAverageMinutes)],
    ["Nightly shortfall", formatDuration(analysis.duration?.shortfallMinutes)],
    ["7-day shortfall", formatDuration(analysis.duration?.rollingShortfallMinutes)],
    ["SRI (0-100)", formatNumber(components.regularity?.sri)],
    ["Valid pairs", formatNumber(components.regularity?.validPairs)],
    ["Observed awake time", formatDuration(components.continuity?.awakeMinutes)],
    ["Observed continuity", percentage(components.continuity?.observedContinuity)],
    ["Nighttime overlap", formatDuration(components.timing?.overlapMinutes)],
    ["Selected midpoint", formatClockMinutes(analysis.schedule?.current?.midpointMinutes)],
    ["28-day bedtime variability", formatDuration(schedule.bedtimeVariabilityMinutes)],
    ["28-day wake variability", formatDuration(schedule.wakeTimeVariabilityMinutes)]
  ];
}

function healthMetricGrid(record, sleepScore) {
  const section = el("section", { className: "health-section", ariaLabelledby: "healthHeading" });
  section.append(sectionHeading("Health summary", record ? "Selected Health record" : "No Health record for this date", "healthHeading"));
  const grid = el("div", { className: "health-grid" });
  healthSummaryRows(record, sleepScore).forEach(([label, value, tone]) => {
    const item = el("article", { className: "surface health-metric" });
    item.dataset.tone = tone;
    item.append(el("span", { text: label }), el("strong", { text: value }));
    grid.append(item);
  });
  section.append(grid);
  return section;
}

export function healthSummaryRows(record, sleepScore) {
  return [
    ["Sleep", formatDuration(sleepScore?.analysis?.duration?.totalMinutes), "sleep"],
    ["Steps", formatNumber(record?.steps), "steps"],
    ["Exercise", unit(record?.exerciseMinutes, "min"), "exercise"],
    ["Active energy", unit(record?.activeEnergy, "kcal"), "energy"],
    ["Resting HR", unit(record?.restingHeartRate, "bpm"), "heart"],
    ["Daily average HR", unit(record?.averageHeartRate, "bpm"), "heart"],
    ["Sleeping HR", unit(record?.sleepingHeartRate, "bpm"), "heart"],
    ["HRV SDNN", unit(record?.heartRateVariabilitySDNN, "ms"), "hrv"]
  ];
}

function questBoard(quests = [], context, actions) {
  const section = el("section", { className: "quest-board", ariaLabelledby: "todayQuestsHeading" });
  const heading = sectionHeading("Active quests", `${quests.filter((quest) => quest.completed).length} of ${quests.length} completed`, "todayQuestsHeading");
  const openAll = actionButton("View all", () => actions.onView?.("quests"), "button-quiet");
  heading.append(openAll);
  section.append(heading);
  if (!quests.length) return section.append(emptyState("No active quests", "Add a quest from the Quest ledger.", () => actions.onView?.("quests"), "Open Quests")), section;
  const list = el("div", { className: "quest-list compact" });
  quests.forEach((quest) => list.append(questRow(quest, context, actions, true)));
  section.append(list);
  return section;
}

function questRow(quest, context, actions, compact) {
  const row = el("article", { className: `quest-row${quest.completed ? " is-complete" : ""}` });
  row.dataset.category = quest.category ?? "Other";
  const completion = actionButton(quest.completed ? "✓" : "", (event) => actions.onToggleQuest?.(quest, event.currentTarget), "quest-toggle");
  completion.setAttribute("aria-pressed", String(Boolean(quest.completed)));
  completion.setAttribute("aria-label", `${quest.completed ? "Undo" : "Complete"} ${quest.name}`);
  completion.title = `${quest.completed ? "Undo" : "Complete"} quest`;
  completion.dataset.focusKey = `quest-toggle-${quest.id}`;
  completion.disabled = Boolean(!context.dateBoundaryReady || context.future || context.mutating);
  const copy = el("div", { className: "quest-copy" });
  copy.append(el("strong", { text: quest.name }));
  const metadata = el("span", { text: `${quest.category} · 25 XP` });
  if (quest.active === false) {
    metadata.append(" · ", el("b", { className: "archived-badge", text: "Archived" }));
  }
  copy.append(metadata);
  const streak = el("div", { className: "quest-streak" });
  streak.append(el("strong", { text: `${quest.streak?.current ?? 0}` }), el("span", { text: compact ? "day streak" : `current · ${quest.streak?.best ?? 0} best` }));
  row.append(completion, copy, streak);
  if (!compact && !context.historical && quest.active !== false) {
    const menu = el("div", { className: "quest-actions" });
    const edit = actionButton("Edit", (event) => actions.onEditQuest?.(quest, event.currentTarget), "button-quiet");
    edit.dataset.focusKey = `quest-edit-${quest.id}`;
    const archive = actionButton("Archive", (event) => actions.onArchiveQuest?.(quest, event.currentTarget), "button-quiet");
    archive.dataset.focusKey = `quest-archive-${quest.id}`;
    menu.append(edit, archive);
    row.append(menu);
  }
  return row;
}

function insightPanel(insight, actions) {
  const section = el("section", { className: "surface insight-panel" });
  section.append(sectionHeading("Association insight", "Personal observations, not causation"));
  section.append(el("p", { className: "body-copy", text: insight?.message ?? "No clear pattern yet." }));
  section.append(supportingDatesDetails(insight?.supportingDates));
  section.append(actionButton("Open Trends", () => actions.onView?.("trends"), "button-secondary"));
  return section;
}

function chartPanel(title, subtitle, rows, valueKey, valueLabel, suffix = "") {
  const section = el("section", { className: "surface chart-panel" });
  section.append(sectionHeading(title, subtitle));
  const keys = valueKey ? [{ key: valueKey, label: valueLabel, suffix }] : [
    { key: "sleepScore", label: "Sleep Score", suffix: "" },
    { key: "questCompletion", label: "Quest completion", suffix: "%" },
    { key: "exerciseMinutes", label: "Exercise", suffix: " min" }
  ];
  const legend = el("div", { className: "chart-legend", ariaLabel: "Chart legend" });
  keys.forEach(({ key, label }) => {
    const item = el("span");
    item.dataset.series = key;
    item.append(el("i", { ariaHidden: "true" }), el("span", { text: label }));
    legend.append(item);
  });
  section.append(legend);
  if (!rows.length || !rows.some((row) => keys.some(({ key }) => Number.isFinite(row?.[key])))) {
    section.append(emptyState("No chart data yet", "Imported values will appear here without inventing zeroes."));
    return section;
  }

  const chart = el("div", { className: `bar-chart${keys.length > 1 ? " multi-series" : ""}`, role: "group", ariaLabel: `${title} chart` });
  const seriesModels = new Map(keys.map(({ key }) => [
    key,
    buildBarSeries(rows, key, { maximum: ["sleepScore", "questCompletion"].includes(key) ? 100 : undefined })
  ]));
  rows.forEach((row, index) => {
    const day = el("div", { className: "bar-day" });
    const bars = el("div", { className: "bar-cluster" });
    keys.forEach(({ key, label, suffix: keySuffix }) => {
      const model = seriesModels.get(key)[index];
      const bar = el("span", {
        className: "chart-bar",
        tabIndex: "0",
        ariaLabel: `${formatDateLabel(row.date)}: ${label} ${model.value === null ? "No data" : `${formatNumber(model.value)}${keySuffix}`}`,
        title: `${formatDateLabel(row.date)} · ${label}: ${model.value === null ? "No data" : `${formatNumber(model.value)}${keySuffix}`}`
      });
      bar.dataset.series = key;
      bar.style.setProperty("--bar-height", `${model.percent}%`);
      if (model.value === null) bar.classList.add("is-missing");
      bars.append(bar);
    });
    day.append(bars, el("span", { className: "bar-label", text: shortDate(row.date) }));
    chart.append(day);
  });
  section.append(chart);
  const latest = [...rows].reverse().find((row) => keys.some(({ key }) => Number.isFinite(row?.[key])));
  const summary = latest
    ? keys.map(({ key, label, suffix: keySuffix }) => `${label}: ${Number.isFinite(latest[key]) ? `${formatNumber(latest[key])}${keySuffix}` : "No data"}`).join("; ")
    : "No values available.";
  section.append(el("p", { className: "chart-summary", text: `Latest available (${formatDateLabel(latest?.date)}): ${summary}` }));
  return section;
}

function stageSection(record, score) {
  const section = el("section", { className: "surface stage-section" });
  section.append(sectionHeading("Sleep stages", "Semantic proportional timeline"));
  const timeline = buildStageTimeline(record.sleepSegments);
  const legend = el("div", { className: "stage-legend" });
  Object.entries(STAGE_LABELS).forEach(([stage, label]) => {
    const item = el("span");
    item.dataset.stage = stage;
    item.append(el("i", { ariaHidden: "true" }), el("span", { text: label }));
    legend.append(item);
  });
  section.append(legend);
  if (timeline.length) {
    const track = el("div", { className: "stage-track", role: "group", ariaLabel: "Proportional sleep stage timeline" });
    timeline.forEach((segment) => {
      const part = el("span", {
        className: "stage-segment",
        tabIndex: "0",
        ariaLabel: `${STAGE_LABELS[segment.stage]}, ${formatDuration(segment.durationMinutes)}, ${formatTimestampClock(segment.start)} to ${formatTimestampClock(segment.end)}`,
        title: `${STAGE_LABELS[segment.stage]} · ${formatDuration(segment.durationMinutes)}`
      });
      part.dataset.stage = segment.stage;
      part.style.setProperty("--stage-left", `${segment.startPercent}%`);
      part.style.setProperty("--stage-width", `${segment.widthPercent}%`);
      track.append(part);
    });
    section.append(track);
  } else {
    section.append(emptyState("No interval timeline", "Stage totals can still be reviewed below when available."));
  }
  section.append(stageTotalGrid(record, score));
  return section;
}

function stageTotalGrid(record, score) {
  const comparisons = new Map(sleepStageRows(score).map((row) => [row.id, row]));
  const rows = [
    ["awake", "Awake", record.awakeMinutes],
    ["core", "Core", record.coreSleepMinutes],
    ["deep", "Deep", record.deepSleepMinutes],
    ["rem", "REM", record.remSleepMinutes],
    ["unspecified", "Unspecified", record.unspecifiedSleepMinutes]
  ];
  const list = el("dl", { className: "stage-totals" });
  rows.forEach(([id, label, minutes]) => {
    const item = el("div");
    const value = el("dd", { text: formatDuration(minutes) });
    const comparison = comparisons.get(id)?.comparison;
    if (comparison) value.append(el("span", { className: "stage-comparison", text: comparison }));
    item.append(el("dt", { text: label }), value);
    list.append(item);
  });
  return list;
}

function wearableNote(disclaimer) {
  const aside = el("aside", { className: "context-note" });
  aside.append(el("strong", { text: "Wearable estimate" }), el("p", { text: disclaimer ?? "Sleep stages are descriptive wearable estimates and do not contribute points to Sleep Score." }));
  return aside;
}

function sleepTrendSection(rows) {
  const section = el("section", { className: "trend-pair" });
  section.append(
    chartPanel("14-day sleep trend", "Sleep Score by sleep-ending date", rows.slice(-14), "sleepScore", "Sleep Score"),
    chartPanel("28-day sleep trend", "Sleep Score by sleep-ending date", rows.slice(-28), "sleepScore", "Sleep Score")
  );
  return section;
}

function heartTrendSection(dashboard) {
  const section = el("section", { className: "heart-section", ariaLabelledby: "heartTrendHeading" });
  section.append(sectionHeading("Personal heart trends", "Compared only with your recent personal baseline", "heartTrendHeading"));
  const record = dashboard.health?.record;
  const recovery = dashboard.health?.recoveryContext;
  const items = [
    ["Resting HR", record?.restingHeartRate, recovery?.components?.restingHeartRate?.description],
    ["Daily average HR", record?.averageHeartRate, recovery?.heartTrends?.averageHeartRate?.description],
    ["Sleeping HR", record?.sleepingHeartRate, recovery?.heartTrends?.sleepingHeartRate?.description],
    ["HRV SDNN", record?.heartRateVariabilitySDNN, recovery?.components?.heartRateVariability?.description]
  ];
  const grid = el("div", { className: "heart-grid" });
  items.forEach(([label, value, description]) => {
    const article = el("article", { className: "surface heart-card" });
    article.append(el("span", { text: label }), el("strong", { text: unit(value, label.includes("HRV") ? "ms" : "bpm") }), el("p", { text: description ?? "Personal baseline comparison unavailable." }));
    grid.append(article);
  });
  section.append(grid);
  return section;
}

function associationSection(relationships) {
  const section = el("section", { className: "surface associations" });
  section.append(sectionHeading("Five predeclared associations", "Spearman relationships, never causal claims"));
  const list = el("div", { className: "association-list" });
  relationships.forEach((relationship) => {
    const article = el("article", { className: "association-row" });
    article.append(el("h3", { text: ASSOCIATION_LABELS[relationship.id] ?? relationship.id }));
    article.append(el("p", { text: relationship.message || "No clear pattern yet." }));
    const stats = el("dl", { className: "association-stats" });
    addDefinition(stats, "n", formatNumber(relationship.sampleCount));
    addDefinition(stats, "rho", Number.isFinite(relationship.rho) ? formatNumber(relationship.rho) : "Unavailable");
    addDefinition(stats, "95% CI", relationship.confidenceInterval ? `${formatNumber(relationship.confidenceInterval.low)} to ${formatNumber(relationship.confidenceInterval.high)}` : "Unavailable");
    article.append(stats);
    article.append(supportingDatesDetails(relationship.supportingDates));
    list.append(article);
  });
  if (!relationships.length) list.append(emptyState("No association analysis yet", "Keep tracking to build paired-day evidence."));
  section.append(list);
  return section;
}

function segmentedControl(values, selected, onChange) {
  const group = el("div", { className: "segmented", role: "group", ariaLabel: "Trend range" });
  values.forEach((value) => {
    const button = actionButton(`${value} days`, () => onChange?.(value), "segment-button");
    button.setAttribute("aria-pressed", String(value === selected));
    group.append(button);
  });
  return group;
}

function viewHeader(title, guildTitle, description) {
  const header = el("header", { className: "view-header" });
  const copy = el("div");
  copy.append(el("p", { className: "guild-kicker", text: guildTitle }));
  const heading = el("h1", { text: title, tabIndex: "-1" });
  heading.dataset.viewHeading = "true";
  copy.append(heading, el("p", { className: "view-description", text: description }));
  header.append(copy);
  return header;
}

function sectionHeading(title, subtitle, id) {
  const header = el("header", { className: "section-heading" });
  const copy = el("div");
  copy.append(el("h2", { text: title, id }), el("p", { text: subtitle }));
  header.append(copy);
  return header;
}

function definitionGrid(items, className) {
  const list = el("dl", { className });
  items.forEach(([term, value]) => addDefinition(list, term, value));
  return list;
}

function addDefinition(list, term, value) {
  const item = el("div");
  item.append(el("dt", { text: term }), el("dd", { text: value }));
  list.append(item);
}

function emptyState(title, body, action, actionLabel = "Refresh") {
  const state = el("div", { className: "empty-state" });
  state.append(el("strong", { text: title }), el("p", { text: body }));
  if (action) state.append(actionButton(actionLabel, action, "button-secondary"));
  return state;
}

function statusBadge(label, source) {
  const badge = el("span", { className: "status-badge", text: label });
  badge.dataset.source = source ?? "unavailable";
  return badge;
}

function actionButton(text, onClick, className = "") {
  const button = el("button", { type: "button", className, text });
  if (onClick) button.addEventListener("click", onClick);
  return button;
}

function iconButton(symbol, label, onClick, className = "icon-button") {
  const button = actionButton(symbol, onClick, className);
  button.setAttribute("aria-label", label);
  button.title = label;
  return button;
}

function el(tag, options = {}) {
  const node = document.createElement(tag);
  const attributes = {
    className: "class",
    ariaLabel: "aria-label",
    ariaLabelledby: "aria-labelledby",
    ariaHidden: "aria-hidden",
    ariaValueMin: "aria-valuemin",
    ariaValueMax: "aria-valuemax",
    ariaValueNow: "aria-valuenow",
    tabIndex: "tabindex"
  };
  for (const [key, value] of Object.entries(options)) {
    if (value === undefined || value === null) continue;
    if (key === "text") node.textContent = String(value);
    else if (key === "value") node.value = value;
    else if (key in attributes) node.setAttribute(attributes[key], String(value));
    else if (key in node) node[key] = value;
    else node.setAttribute(key, String(value));
  }
  return node;
}

function confidenceText(confidence) {
  if (!Number.isFinite(confidence?.score)) return "Data confidence: No data";
  return `Data confidence: ${confidence.label ?? "Unknown"} (${formatNumber(confidence.score)}%)`;
}

function percentage(value) {
  return Number.isFinite(value) ? `${formatNumber(value * 100)}%` : "No data";
}

function unit(value, suffix) {
  return Number.isFinite(value) ? `${formatNumber(value)} ${suffix}` : "No data";
}

export function sleepDetailRows(record = {}, score = {}) {
  const continuity = sleepContinuityRow(score);
  return [
    ["Total sleep", formatDuration(score?.analysis?.duration?.totalMinutes)],
    ["Main sleep", formatDuration(record.mainSleepMinutes)],
    ["Naps", formatDuration(record.napMinutes)],
    ["Time in bed", formatDuration(record.inBedMinutes)],
    [continuity.label, percentage(continuity.value)],
    ["Sleep start", formatTimestampClock(record.sleepStart)],
    ["Sleep end", formatTimestampClock(record.sleepEnd)],
    ["Long awakenings", formatNumber(record.longAwakenings)]
  ];
}

function formatDateTime(value) {
  if (typeof value !== "string") return "No successful import yet";
  const date = new Date(value);
  if (!Number.isFinite(date.getTime())) return "No successful import yet";
  return new Intl.DateTimeFormat("en-US", { dateStyle: "medium", timeStyle: "short" }).format(date);
}

function shortDate(value) {
  if (typeof value !== "string") return "--";
  const parts = value.split("-");
  return parts.length === 3 ? `${Number(parts[1])}/${Number(parts[2])}` : "--";
}

function sourceLabel({ source, loading, dateBoundaryReady, cacheAgeMs, staleReason }) {
  if (loading) return "Refreshing";
  if (!dateBoundaryReady) return "Checking server date";
  if (source === "live") return "Live";
  if (source === "cached") return `Cached · offline · ${formatCacheAge(cacheAgeMs)}`;
  if (source === "stale") return `Stale · ${staleReason ?? "refresh needed"}`;
  return "Unavailable";
}

function coverageText(coverage) {
  return Number.isFinite(coverage) ? `${formatNumber(coverage)}% data coverage` : "Coverage unavailable";
}

function supportingDatesDetails(dates) {
  const details = el("details", { className: "supporting-dates" });
  const values = Array.isArray(dates) ? dates.filter((date) => typeof date === "string") : [];
  details.append(el("summary", { text: supportingDaysLabel(values.length) }));
  if (values.length) {
    const list = el("ul");
    values.forEach((date) => list.append(el("li", { text: formatDateLabel(date) })));
    details.append(list);
  }
  return details;
}
