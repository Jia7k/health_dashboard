import { formatNumber } from "./format.js";

const VALID_STAGES = new Set(["inBed", "awake", "core", "deep", "rem", "unspecified"]);

export function buildRingModel(input) {
  if (!Number.isFinite(input)) return { value: null, percent: 0, label: "No data" };
  const value = Math.max(0, Math.min(100, input));
  return { value: Math.round(value), percent: value, label: String(Math.round(value)) };
}

export function buildStageTimeline(input) {
  const valid = (Array.isArray(input) ? input : []).flatMap((segment) => {
    const start = Date.parse(segment?.start);
    const end = Date.parse(segment?.end);
    if (!Number.isFinite(start) || !Number.isFinite(end) || end <= start || !VALID_STAGES.has(segment?.stage)) return [];
    return [{ stage: segment.stage, start, end, startTimestamp: segment.start, endTimestamp: segment.end }];
  }).sort((left, right) => left.start - right.start);

  if (!valid.length) return [];
  const rangeStart = Math.min(...valid.map((segment) => segment.start));
  const rangeEnd = Math.max(...valid.map((segment) => segment.end));
  const range = rangeEnd - rangeStart;

  return valid.map((segment) => ({
    stage: segment.stage,
    start: segment.startTimestamp,
    end: segment.endTimestamp,
    durationMinutes: Math.round((segment.end - segment.start) / 60000),
    startPercent: roundPercent(100 * (segment.start - rangeStart) / range),
    widthPercent: roundPercent(100 * (segment.end - segment.start) / range)
  }));
}

export function buildBarSeries(items, valueKey = "value", { maximum } = {}) {
  const values = (Array.isArray(items) ? items : []).map((item) => Number.isFinite(item?.[valueKey]) ? item[valueKey] : null);
  const domainMaximum = Number.isFinite(maximum) && maximum > 0
    ? maximum
    : Math.max(0, ...values.filter(Number.isFinite));
  return values.map((value) => ({
    value,
    percent: value === null || domainMaximum === 0
      ? 0
      : roundPercent(Math.max(0, Math.min(100, 100 * value / domainMaximum)))
  }));
}

export function sleepComponentRows(score) {
  const components = score?.components ?? {};
  return [
    ["duration", "Duration"],
    ["continuity", "Continuity"],
    ["regularity", "Regularity"],
    ["timing", "Timing"]
  ].map(([id, label]) => ({
    id,
    label,
    points: Number.isFinite(components[id]?.points) ? components[id].points : null,
    availableMaximum: Number.isFinite(components[id]?.availableMaximum)
      ? components[id].availableMaximum
      : null,
    maximum: Number.isFinite(components[id]?.maximum) ? components[id].maximum : null
  }));
}

export function sleepContinuityRow(score) {
  const continuity = score?.components?.continuity ?? {};
  if (Number.isFinite(continuity.conventionalEfficiency)) {
    return { label: "Efficiency", value: continuity.conventionalEfficiency };
  }
  return {
    label: "Observed continuity",
    value: Number.isFinite(continuity.observedContinuity) ? continuity.observedContinuity : null
  };
}

export function sleepDriverRows(score) {
  return Array.isArray(score?.drivers) ? score.drivers.slice(0, 3) : [];
}

export function sleepPointsText(points, maximum, availableMaximum = maximum) {
  if (!Number.isFinite(maximum)) return "No data";
  const value = Number.isFinite(points) ? formatNumber(points) : "No data";
  if (Number.isFinite(points) && Number.isFinite(availableMaximum) && availableMaximum < maximum) {
    return `${value} / ${formatNumber(availableMaximum)} available, ${formatNumber(maximum)} max`;
  }
  return `${value} / ${formatNumber(maximum)} points`;
}

export function sleepStageRows(score) {
  const stages = score?.analysis?.stages?.current ?? {};
  return [
    ["core", "Core"],
    ["deep", "Deep"],
    ["rem", "REM"]
  ].map(([id, label]) => ({
    id,
    label,
    minutes: Number.isFinite(stages[id]?.minutes) ? stages[id].minutes : null,
    comparison: typeof stages[id]?.comparison === "string" ? stages[id].comparison : null
  }));
}

export function createDashboardRequestGate() {
  let sequence = 0;
  return {
    begin(date) {
      sequence += 1;
      return { sequence, date };
    },
    isCurrent(request, currentDate) {
      return request?.sequence === sequence && request?.date === currentDate;
    },
    accepts(request, currentDate, dashboard) {
      return this.isCurrent(request, currentDate)
        && dashboardForDate(dashboard, request.date) !== null;
    }
  };
}

export function dashboardForDate(dashboard, date) {
  return dashboard && dashboard.activeDate === date ? dashboard : null;
}

export function formatCacheAge(ageMs) {
  if (!Number.isFinite(ageMs) || ageMs < 0) return "age unavailable";
  if (ageMs < 60_000) return "just now";
  if (ageMs < 3_600_000) {
    const minutes = Math.floor(ageMs / 60_000);
    return `${minutes} minute${minutes === 1 ? "" : "s"} old`;
  }
  if (ageMs < 86_400_000) {
    const hours = Math.floor(ageMs / 3_600_000);
    return `${hours} hour${hours === 1 ? "" : "s"} old`;
  }
  const days = Math.floor(ageMs / 86_400_000);
  return `${days} day${days === 1 ? "" : "s"} old`;
}

export function markDateRestoreStale(snapshot, reason = "Selected date unavailable offline") {
  return {
    ...snapshot,
    source: "stale",
    staleReason: reason
  };
}

export function supportingDaysLabel(count) {
  if (!Number.isSafeInteger(count) || count < 1) return "Supporting days unavailable";
  return `${count} supporting day${count === 1 ? "" : "s"}`;
}

export function clampSleepTarget(value) {
  const numeric = Number(value);
  if (!Number.isFinite(numeric)) return 480;
  return Math.max(420, Math.min(540, Math.round(numeric)));
}

export function shiftISODate(value, amount) {
  if (!isISODate(value) || !Number.isInteger(amount)) return null;
  const date = new Date(`${value}T00:00:00.000Z`);
  date.setUTCDate(date.getUTCDate() + amount);
  return date.toISOString().slice(0, 10);
}

export function isFutureDate(value, today) {
  return isISODate(value) && isISODate(today) && value > today;
}

export function resetPhraseForScope(scope) {
  return scope === "quests" ? "RESET QUESTS" : scope === "all" ? "RESET ALL DATA" : "";
}

function isISODate(value) {
  if (typeof value !== "string" || !/^\d{4}-\d{2}-\d{2}$/.test(value)) return false;
  const date = new Date(`${value}T00:00:00.000Z`);
  return Number.isFinite(date.getTime()) && date.toISOString().slice(0, 10) === value;
}

function roundPercent(value) {
  return Math.round(value * 100) / 100;
}
