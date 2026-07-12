import {
  bootstrapSpearman,
  median,
  medianAbsoluteDeviation,
  spearmanCorrelation
} from "./statistics.mjs";

const minuteMilliseconds = 60_000;
const dayMinutes = 1_440;
const dayMilliseconds = dayMinutes * minuteMilliseconds;
const sleepWindowDays = 14;
const minimumRegularityPairs = 7;
const adultMinimumSleepMinutes = 420;
const durationFloorMinutes = 240;
const durationWindowDays = 7;
const minimumDurationWindowSamples = 4;
const scheduleWindowDays = Object.freeze([7, 28]);
const minimumScheduleSamples = 4;
const minimumStageSamples = 5;
const classifiedStageNames = Object.freeze(["core", "deep", "rem"]);
const timingWindowStartMinutes = 2 * 60;
const timingWindowEndMinutes = 4 * 60;
const scoreMinimumCoverage = 60;
const minimumClassifiedSegmentCoverage = 0.80;
const sleepComponentMaximums = Object.freeze({
  duration: 35,
  continuity: 30,
  regularity: 25,
  timing: 10
});
const stagePriority = Object.freeze(["awake", "deep", "rem", "core", "unspecified", "inBed"]);
const asleepStages = new Set(["core", "deep", "rem", "unspecified"]);
const baselineWindowDays = 28;
const minimumBaselineSamples = 14;
const madConsistencyScale = 1.4826;
const disclaimer = "Wearable estimate, not a medical assessment.";
const recoveryDisclaimer = "Recovery Context is a wellness estimate, not a medical assessment.";
const recoveryWeights = Object.freeze({
  sleep: 50,
  heartRateVariability: 20,
  restingHeartRate: 15,
  previousDayActivity: 15
});
const minimumAssociationPairs = 28;
const noPatternMessage = "No clear pattern yet.";
const associationDefinitions = Object.freeze([
  {
    id: "prior-night-sleep-score-completion",
    xMetric: "That night's Sleep Score",
    yMetric: "Same-day quest completion",
    alignment: "Sleep is assigned from episode start using the 08:00 cutoff and paired with quest completion on that attributed day.",
    method: "Spearman rho with a deterministic 1,000-iteration bootstrap confidence interval."
  },
  {
    id: "sleep-duration-completion",
    xMetric: "That night's sleep duration",
    yMetric: "Same-day quest completion",
    alignment: "Sleep duration and quest completion are paired on the same attributed sleep day.",
    method: "Spearman rho with a deterministic 1,000-iteration bootstrap confidence interval."
  },
  {
    id: "sleep-regularity-completion",
    xMetric: "That night's sleep regularity",
    yMetric: "Same-day quest completion",
    alignment: "Sleep regularity and quest completion are paired on the same attributed sleep day.",
    method: "Spearman rho with a deterministic 1,000-iteration bootstrap confidence interval."
  },
  {
    id: "exercise-next-sleep-score",
    xMetric: "Exercise minutes",
    yMetric: "That night's Sleep Score",
    alignment: "Exercise and Sleep Score are paired on the same attributed sleep day.",
    method: "Spearman rho with a deterministic 1,000-iteration bootstrap confidence interval."
  },
  {
    id: "quest-completion-next-bedtime-consistency",
    xMetric: "Quest completion",
    yMetric: "That night's bedtime consistency",
    alignment: "Quest completion and bedtime consistency are paired on the same attributed sleep day.",
    method: "Bedtime consistency is circular local-clock distance from the circular mean bedtime; association uses Spearman rho with a deterministic 1,000-iteration bootstrap confidence interval."
  }
]);

export function analyzeHabitHealth({
  healthRecords,
  entries,
  startDate,
  endDate,
  sleepTargetMinutes = 480
}) {
  const pairSets = buildHabitHealthPairSets({
    healthRecords,
    entries,
    startDate,
    endDate,
    sleepTargetMinutes
  });
  return {
    relationships: associationDefinitions.map((definition, index) => (
      associationResult(definition, pairSets[definition.id], index + 1)
    ))
  };
}

export function buildHabitHealthPairSets({
  healthRecords,
  entries,
  startDate,
  endDate,
  sleepTargetMinutes = 480
}) {
  const records = Array.isArray(healthRecords)
    ? healthRecords.filter((record) => dateOrdinal(record?.date) !== null).sort((a, b) => a.date.localeCompare(b.date))
    : [];
  const validEntries = Array.isArray(entries) ? entries : [];
  const firstDay = dateOrdinal(startDate);
  const lastDay = dateOrdinal(endDate);
  const inRange = (date) => {
    const day = dateOrdinal(date);
    return day !== null && firstDay !== null && lastDay !== null && day >= firstDay && day <= lastDay;
  };
  const entryByDate = new Map(validEntries
    .filter((entry) => dateOrdinal(entry?.date) !== null)
    .map((entry) => [entry.date, entry]));
  const scoreByDate = new Map(records.map((record) => [
    record.date,
    computeSleepScore(record, records, { sleepTargetMinutes })
  ]));
  const bedtimeConsistency = bedtimeConsistencyByDate(records.filter((record) => inRange(record.date)));
  const sameDatePairs = (metric) => records
    .filter((record) => inRange(record.date))
    .map((record) => pairRow(record.date, metric(record, scoreByDate.get(record.date)), completionScore(entryByDate.get(record.date))))
    .filter(Boolean);
  const exerciseSleepPairs = records
    .filter((record) => inRange(record.date))
    .map((record) => pairRow(
      record.date,
      finiteNonNegative(record?.exerciseMinutes),
      scoreByDate.get(record.date)?.score
    ))
    .filter(Boolean);
  const questBedtimePairs = validEntries
    .filter((entry) => inRange(entry?.date))
    .map((entry) => pairRow(
      entry.date,
      completionScore(entry),
      bedtimeConsistency.get(entry.date)
    ))
    .filter(Boolean);

  return {
    "prior-night-sleep-score-completion": sameDatePairs((record, score) => score?.score),
    "sleep-duration-completion": sameDatePairs((record) => totalSleepMinutes(record)),
    "sleep-regularity-completion": sameDatePairs((record, score) => (
      totalSleepMinutes(record) === null ? null : score?.components?.regularity?.sri
    )),
    "exercise-next-sleep-score": exerciseSleepPairs,
    "quest-completion-next-bedtime-consistency": questBedtimePairs
  };
}

function associationResult(definition, rows, seed) {
  const sampleCount = rows.length;
  if (sampleCount < minimumAssociationPairs) return unavailableAssociation(definition, sampleCount, rows);

  const pairs = rows.map((row) => [row.x, row.y]);
  const rho = spearmanCorrelation(...transposePairs(pairs));
  const confidenceInterval = rho === null ? null : bootstrapSpearman(pairs, { iterations: 1000, seed });
  const hasRelationship = confidenceInterval !== null
    && Number.isFinite(rho)
    && Number.isFinite(confidenceInterval.low)
    && Number.isFinite(confidenceInterval.high)
    && (confidenceInterval.low > 0 || confidenceInterval.high < 0);
  if (!hasRelationship) return unavailableAssociation(definition, sampleCount, rows);

  return {
    ...definition,
    sampleCount,
    rho: round(rho),
    confidenceInterval: {
      low: round(confidenceInterval.low),
      high: round(confidenceInterval.high)
    },
    message: `${definition.xMetric} was associated with ${definition.yMetric} across ${sampleCount} paired dates.`,
    supportingDates: rows.map((row) => row.date)
  };
}

function unavailableAssociation(definition, sampleCount, rows) {
  return {
    ...definition,
    sampleCount,
    rho: null,
    confidenceInterval: null,
    message: noPatternMessage,
    supportingDates: rows.map((row) => row.date)
  };
}

function pairRow(date, x, y) {
  return Number.isFinite(x) && Number.isFinite(y) ? { date, x, y } : null;
}

function completionScore(entry) {
  if (!entry || !Array.isArray(entry.activeHabitIds) || entry.activeHabitIds.length === 0) return null;
  const active = new Set(entry.activeHabitIds.filter((id) => typeof id === "string"));
  if (active.size === 0) return null;
  const completed = new Set((Array.isArray(entry.completedHabitIds) ? entry.completedHabitIds : [])
    .filter((id) => active.has(id)));
  return 100 * completed.size / active.size;
}

function bedtimeConsistencyByDate(records) {
  const bedtimes = records
    .map((record) => [record.date, localClockMinutes(record?.sleepStart)])
    .filter(([, minutes]) => minutes !== null);
  if (bedtimes.length === 0) return new Map();

  const radians = bedtimes.map(([, minutes]) => 2 * Math.PI * minutes / dayMinutes);
  const sine = radians.reduce((sum, value) => sum + Math.sin(value), 0) / radians.length;
  const cosine = radians.reduce((sum, value) => sum + Math.cos(value), 0) / radians.length;
  if (Math.abs(sine) < Number.EPSILON && Math.abs(cosine) < Number.EPSILON) return new Map();
  const centerRadians = Math.atan2(sine, cosine);
  const centerMinutes = ((centerRadians * dayMinutes / (2 * Math.PI)) + dayMinutes) % dayMinutes;
  return new Map(bedtimes.map(([date, minutes]) => {
    const difference = Math.abs(minutes - centerMinutes);
    const circularDistance = Math.min(difference, dayMinutes - difference);
    return [date, round(100 * (1 - circularDistance / (dayMinutes / 2)))];
  }));
}

function localClockMinutes(timestamp) {
  if (typeof timestamp !== "string") return null;
  const match = timestamp.match(/T(\d{2}):(\d{2})(?::\d{2}(?:\.\d+)?)?(?:Z|[+-]\d{2}:\d{2})$/);
  if (!match) return null;
  const hours = Number(match[1]);
  const minutes = Number(match[2]);
  return hours <= 23 && minutes <= 59 ? hours * 60 + minutes : null;
}

function localTimestampDate(value) {
  if (typeof value !== "string") return null;
  const match = value.match(
    /^(\d{4}-\d{2}-\d{2})T(\d{2}):(\d{2})(?::(\d{2})(?:\.\d+)?)?(?:Z|[+-]\d{2}:\d{2})$/
  );
  if (!match || dateOrdinal(match[1]) === null) return null;

  const [, date, hours, minutes, seconds = "0"] = match;
  if (Number(hours) > 23 || Number(minutes) > 59 || Number(seconds) > 59) return null;
  if (timestampOffsetMinutes(value) === null || timestampMilliseconds(value) === null) return null;
  return date;
}

function sleepObservationDate(record) {
  return localTimestampDate(record?.sleepEnd) ?? record?.date ?? null;
}

function transposePairs(pairs) {
  return [pairs.map(([x]) => x), pairs.map(([, y]) => y)];
}

function sleepRegularityDetails(records, endDate) {
  if (!Array.isArray(records)) return null;

  const endDay = dateOrdinal(endDate);
  if (endDay === null) return null;

  const firstDay = endDay - sleepWindowDays + 1;
  const windowsByDay = new Map();

  for (const record of records) {
    const day = dateOrdinal(sleepObservationDate(record));
    if (day === null || day < firstDay || day > endDay) continue;

    const window = sleepDayWindow(record, day);
    if (window !== null) windowsByDay.set(day, window);
  }

  let validDayPairs = 0;
  for (let day = firstDay; day < endDay; day += 1) {
    const current = windowsByDay.get(day);
    const next = windowsByDay.get(day + 1);
    if (current && next && windowsOverlapAfterOneDay(current, next)) validDayPairs += 1;
  }
  if (validDayPairs < minimumRegularityPairs) return null;

  const minuteStates = buildMinuteStates(windowsByDay.values());
  let matchingPairs = 0;
  let validPairs = 0;
  for (const [minute, state] of minuteStates) {
    const nextState = minuteStates.get(minute + dayMinutes);
    if (nextState === undefined) continue;

    if (state === nextState) matchingPairs += 1;
    validPairs += 1;
  }

  if (validPairs === 0) return null;
  return {
    sri: 100 * matchingPairs / validPairs,
    validPairs: validDayPairs,
    validMinutePairs: validPairs,
    windowDays: sleepWindowDays
  };
}

export function computeSleepRegularityIndex(records, endDate) {
  const targetRecord = Array.isArray(records)
    ? records.find((record) => record?.date === endDate)
    : null;
  const observationEndDate = targetRecord ? sleepObservationDate(targetRecord) : endDate;
  return sleepRegularityDetails(records, observationEndDate)?.sri ?? null;
}

export function computeSleepScore(record, history, { sleepTargetMinutes = 480 } = {}) {
  const duration = durationComponent(record, history, finitePositive(sleepTargetMinutes));
  const continuity = continuityComponent(record);
  const regularity = regularityComponent(history, record);
  const timing = timingComponent(record);
  const availableMaximum = duration.availableMaximum + continuity.availableMaximum +
    regularity.availableMaximum + timing.availableMaximum;
  const earnedPoints = sumAvailable([
    duration.points,
    continuity.points,
    regularity.points,
    timing.points
  ]);
  const score = duration.nightlyPoints === null || availableMaximum < scoreMinimumCoverage || earnedPoints === null
    ? null
    : round(100 * earnedPoints / availableMaximum);
  const validSleepDatesInLast14 = countValidSleepDates(record, history);
  const rawSegmentCoverage = resolvedSleepIntervals(record)?.segmentCoverage ?? null;
  const confidence = sleepConfidence({
    componentCoverage: availableMaximum,
    validSleepDatesInLast14,
    segmentCoverage: rawSegmentCoverage
  });
  const analysis = sleepAnalysis(record, history, {
    duration,
    continuity,
    validSleepDatesInLast14,
    rawSegmentCoverage
  });
  const drivers = scoreDrivers({ duration, continuity, regularity, timing });

  return {
    score,
    coverage: availableMaximum,
    label: score === null ? null : sleepScoreLabel(score),
    confidence,
    components: {
      duration,
      continuity,
      regularity,
      timing
    },
    analysis,
    drivers,
    disclaimer
  };
}

function durationAdequacy(minutes) {
  return minutes === null
    ? null
    : clamp((minutes - durationFloorMinutes) /
      (adultMinimumSleepMinutes - durationFloorMinutes), 0, 1);
}

function totalSleepMinutes(record) {
  const total = finiteNonNegative(record?.sleepMinutes);
  if (total !== null && total > 0) return total;
  const main = finiteNonNegative(record?.mainSleepMinutes);
  const naps = finiteNonNegative(record?.napMinutes);
  if (main !== null && main > 0) return naps === null ? main : main + naps;
  return total === 0 && hasObservedZeroSleepEvidence(record) ? 0 : null;
}

function hasObservedZeroSleepEvidence(record) {
  if (sleepInterval(record) === null) return false;
  const classifiedMinutes = ["core", "deep", "rem", "unspecified"]
    .map((stage) => finiteNonNegative(record?.[`${stage}SleepMinutes`]))
    .filter((minutes) => minutes !== null)
    .reduce((sum, minutes) => sum + minutes, 0);
  if (classifiedMinutes > 0) return true;
  return resolvedSleepIntervals(record)?.asleepMinutes > 0;
}

function sleepHistoryThroughDate(record, history) {
  const target = dateOrdinal(record?.date);
  if (target === null) return [];
  const byDate = new Map((Array.isArray(history) ? history : [])
    .filter((value) => {
      const day = dateOrdinal(value?.date);
      return day !== null && day <= target;
    })
    .map((value) => [value.date, value]));
  byDate.set(record.date, record);
  return [...byDate.values()].sort((a, b) => a.date.localeCompare(b.date));
}

function durationComponent(record, history, targetMinutes) {
  const totalMinutes = totalSleepMinutes(record);
  const nightlyAdequacy = durationAdequacy(totalMinutes);
  const targetDay = dateOrdinal(record?.date);
  const totalsByDay = new Map(sleepHistoryThroughDate(record, history)
    .map((value) => [dateOrdinal(value.date), totalSleepMinutes(value)]));
  const rollingTotals = targetDay === null
    ? []
    : Array.from({ length: durationWindowDays }, (_, index) => (
      totalsByDay.get(targetDay - durationWindowDays + index + 1)
    )).filter((minutes) => minutes !== null && Number.isFinite(minutes));
  const rollingValidDays = rollingTotals.length;
  const rollingAverageMinutes = rollingValidDays === 0
    ? null
    : rollingTotals.reduce((sum, minutes) => sum + minutes, 0) / rollingValidDays;
  const rollingAdequacy = totalMinutes === null || rollingValidDays < minimumDurationWindowSamples
    ? null
    : durationAdequacy(rollingAverageMinutes);
  const nightlyPoints = nightlyAdequacy === null ? null : 20 * nightlyAdequacy;
  const rollingPoints = rollingAdequacy === null ? null : 15 * rollingAdequacy;

  return {
    maximum: sleepComponentMaximums.duration,
    availableMaximum: (nightlyPoints === null ? 0 : 20) + (rollingPoints === null ? 0 : 15),
    totalMinutes,
    minutes: totalMinutes,
    targetMinutes,
    nightlyAdequacy,
    nightlyPoints,
    rollingValidDays,
    rollingAverageMinutes,
    rollingAdequacy,
    rollingPoints,
    shortfallMinutes: totalMinutes === null ? null : Math.max(0, adultMinimumSleepMinutes - totalMinutes),
    rollingShortfallMinutes: rollingValidDays === 0
      ? null
      : rollingTotals.reduce((sum, minutes) => sum + Math.max(0, adultMinimumSleepMinutes - minutes), 0),
    points: sumAvailable([nightlyPoints, rollingPoints])
  };
}

function resolvedSleepIntervals(record) {
  const interval = sleepInterval(record);
  if (interval === null || !Array.isArray(record?.sleepSegments)) return null;
  const segments = record.sleepSegments.map((segment) => {
    const stage = normalizedSleepStage(segment?.stage);
    const start = timestampMilliseconds(segment?.start);
    const end = timestampMilliseconds(segment?.end);
    if (stage === null || start === null || end === null || end <= start) return null;
    const clippedStart = Math.max(start, interval.start);
    const clippedEnd = Math.min(end, interval.end);
    return clippedEnd > clippedStart ? { stage, start: clippedStart, end: clippedEnd } : null;
  }).filter(Boolean);
  if (segments.length === 0) return null;

  const boundaries = [...new Set(segments.flatMap(({ start, end }) => [start, end]))].sort((a, b) => a - b);
  const durations = Object.fromEntries(stagePriority.map((stage) => [stage, 0]));
  for (let index = 0; index < boundaries.length - 1; index += 1) {
    const start = boundaries[index];
    const end = boundaries[index + 1];
    const active = segments
      .filter((segment) => segment.start <= start && segment.end >= end)
      .sort((a, b) => stagePriority.indexOf(a.stage) - stagePriority.indexOf(b.stage))[0];
    if (active) durations[active.stage] += end - start;
  }

  const asleepMilliseconds = [...asleepStages].reduce((sum, stage) => sum + durations[stage], 0);
  const awakeMilliseconds = durations.awake;
  const windowMilliseconds = interval.end - interval.start;
  return {
    windowMinutes: windowMilliseconds / minuteMilliseconds,
    asleepMinutes: asleepMilliseconds / minuteMilliseconds,
    awakeMinutes: awakeMilliseconds / minuteMilliseconds,
    unclassifiedMinutes: Math.max(0, windowMilliseconds - asleepMilliseconds - awakeMilliseconds) / minuteMilliseconds,
    segmentCoverage: clamp((asleepMilliseconds + awakeMilliseconds) / windowMilliseconds, 0, 1),
    observedContinuity: clamp(asleepMilliseconds / windowMilliseconds, 0, 1)
  };
}

function continuityComponent(record) {
  const segments = resolvedSleepIntervals(record);
  const interval = sleepInterval(record);
  const normalizedMainSleepMinutes = finiteNonNegative(record?.mainSleepMinutes);
  const normalizedAwakeMinutes = finiteNonNegative(record?.awakeMinutes);
  const reliableSegments = segments !== null &&
    segments.segmentCoverage >= minimumClassifiedSegmentCoverage &&
    segments.asleepMinutes > 0;
  const normalizedEvidence = interval !== null &&
    normalizedMainSleepMinutes !== null && normalizedMainSleepMinutes > 0 &&
    normalizedAwakeMinutes !== null
    ? {
        windowMinutes: interval.minutes,
        asleepMinutes: normalizedMainSleepMinutes,
        awakeMinutes: normalizedAwakeMinutes,
        unclassifiedMinutes: Math.max(0, interval.minutes - normalizedMainSleepMinutes - normalizedAwakeMinutes),
        observedContinuity: clamp(normalizedMainSleepMinutes / interval.minutes, 0, 1)
      }
    : null;
  const method = reliableSegments
    ? "segments"
    : normalizedEvidence === null ? null : "normalized";
  const selected = reliableSegments ? segments : normalizedEvidence;
  const asleepMinutes = selected?.asleepMinutes ?? null;
  const awakeMinutes = selected?.awakeMinutes ?? null;
  const windowMinutes = selected?.windowMinutes ?? null;
  const observedContinuity = selected?.observedContinuity ?? null;
  const awakePoints = awakeMinutes === null
    ? null
    : 20 * clamp((60 - awakeMinutes) / 40, 0, 1);
  const longAwakenings = finiteNonNegative(record?.longAwakenings);
  const awakeningPoints = longAwakenings === null
    ? null
    : 10 * clamp(1 - longAwakenings / 4, 0, 1);
  const inBedMinutes = finitePositive(record?.inBedMinutes);
  const conventionalEfficiency = normalizedMainSleepMinutes === null || inBedMinutes === null
    ? null
    : normalizedMainSleepMinutes / inBedMinutes;

  return {
    maximum: sleepComponentMaximums.continuity,
    availableMaximum: (awakePoints === null ? 0 : 20) + (awakeningPoints === null ? 0 : 10),
    method,
    source: method,
    windowMinutes,
    asleepMinutes,
    awakeMinutes,
    unclassifiedMinutes: selected?.unclassifiedMinutes ?? null,
    segmentCoverage: reliableSegments ? segments.segmentCoverage : null,
    observedContinuity,
    awakePoints,
    longAwakenings,
    awakeningPoints,
    conventionalEfficiency: conventionalEfficiency !== null && conventionalEfficiency <= 1
      ? conventionalEfficiency
      : null,
    points: sumAvailable([awakePoints, awakeningPoints])
  };
}

function countValidSleepDates(record, history) {
  const targetDay = dateOrdinal(record?.date);
  if (targetDay === null) return 0;
  const firstDay = targetDay - sleepWindowDays + 1;
  return sleepHistoryThroughDate(record, history).filter((value) => {
    const day = dateOrdinal(value?.date);
    return day !== null && day >= firstDay &&
      finitePositive(value?.mainSleepMinutes) !== null &&
      sleepInterval(value) !== null;
  }).length;
}

function sleepConfidence({ componentCoverage, validSleepDatesInLast14, segmentCoverage }) {
  const inputs = [
    { value: componentCoverage, weight: 0.50 },
    { value: 100 * clamp(validSleepDatesInLast14 / 12, 0, 1), weight: 0.30 }
  ];
  if (Number.isFinite(segmentCoverage)) {
    inputs.push({ value: 100 * clamp(segmentCoverage, 0, 1), weight: 0.20 });
  }
  const totalWeight = inputs.reduce((sum, input) => sum + input.weight, 0);
  const score = round(inputs.reduce(
    (sum, input) => sum + input.value * input.weight,
    0
  ) / totalWeight);
  return {
    score,
    label: score >= 80 ? "High" : score >= 60 ? "Medium" : "Low"
  };
}

function sleepAnalysis(record, history, {
  duration,
  continuity,
  validSleepDatesInLast14,
  rawSegmentCoverage
}) {
  const records = sleepHistoryThroughDate(record, history);
  const stages = stageAnalysis(record, records);
  return {
    duration: {
      totalMinutes: duration.totalMinutes,
      mainSleepMinutes: finiteNonNegative(record?.mainSleepMinutes),
      rollingValidDays: duration.rollingValidDays,
      rollingAverageMinutes: duration.totalMinutes === null ? null : duration.rollingAverageMinutes,
      shortfallMinutes: duration.shortfallMinutes,
      rollingShortfallMinutes: duration.rollingShortfallMinutes
    },
    schedule: {
      current: scheduleObservation(record) ?? {
        bedtimeMinutes: null,
        wakeTimeMinutes: null,
        midpointMinutes: null
      },
      windows: Object.fromEntries(scheduleWindowDays.map((days) => [
        days === 7 ? "sevenDay" : "twentyEightDay",
        scheduleWindow(records, record?.date, days)
      ]))
    },
    stages,
    dataQuality: {
      validSleepDatesInLast14,
      segmentCoverage: continuity.segmentCoverage,
      rawSegmentCoverage,
      continuitySource: continuity.source,
      classifiedStageCoverage: stages.current.classifiedCoverage
    }
  };
}

function scheduleWindow(records, targetDate, days) {
  const observations = recordsInWindow(records, targetDate, days)
    .map(scheduleObservation)
    .filter(Boolean);
  const bedtimes = observations.map((observation) => observation.bedtimeMinutes).filter(Number.isFinite);
  const wakeTimes = observations.map((observation) => observation.wakeTimeMinutes).filter(Number.isFinite);
  const midpoints = observations.map((observation) => observation.midpointMinutes).filter(Number.isFinite);
  return {
    validNights: observations.length,
    bedtimeVariabilityMinutes: bedtimes.length >= minimumScheduleSamples ? circularVariabilityMinutes(bedtimes) : null,
    wakeTimeVariabilityMinutes: wakeTimes.length >= minimumScheduleSamples ? circularVariabilityMinutes(wakeTimes) : null,
    midpointVariabilityMinutes: midpoints.length >= minimumScheduleSamples ? circularVariabilityMinutes(midpoints) : null
  };
}

function scheduleObservation(record) {
  const interval = sleepInterval(record);
  const bedtimeMinutes = localClockMinutes(record?.sleepStart);
  const wakeTimeMinutes = localClockMinutes(record?.sleepEnd);
  if (interval === null || bedtimeMinutes === null || wakeTimeMinutes === null) return null;
  return {
    bedtimeMinutes,
    wakeTimeMinutes,
    midpointMinutes: endpointOffsetsMatch(record)
      ? (bedtimeMinutes + interval.minutes / 2) % dayMinutes
      : null
  };
}

function circularCenterMinutes(values) {
  if (!Array.isArray(values) || values.length === 0) return null;
  const radians = values.map((value) => 2 * Math.PI * value / dayMinutes);
  const sine = radians.reduce((sum, value) => sum + Math.sin(value), 0) / radians.length;
  const cosine = radians.reduce((sum, value) => sum + Math.cos(value), 0) / radians.length;
  if (Math.abs(sine) < Number.EPSILON && Math.abs(cosine) < Number.EPSILON) return null;
  return ((Math.atan2(sine, cosine) * dayMinutes / (2 * Math.PI)) + dayMinutes) % dayMinutes;
}

function circularVariabilityMinutes(values) {
  const center = circularCenterMinutes(values);
  if (center === null) return null;
  const distances = values.map((value) => shortestCircularDistance(value, center));
  return round(median(distances));
}

function shortestCircularDistance(first, second) {
  const difference = Math.abs(first - second);
  return Math.min(difference, dayMinutes - difference);
}

function stageAnalysis(record, records) {
  const windows = Object.fromEntries(scheduleWindowDays.map((days) => [
    days === 7 ? "sevenDay" : "twentyEightDay",
    stageWindow(records, record?.date, days)
  ]));
  const current = classifiedStages(record);
  const comparisonMedians = windows.twentyEightDay;
  return {
    current: {
      classifiedMinutes: current?.classifiedMinutes ?? null,
      classifiedCoverage: current?.classifiedCoverage ?? null,
      ...Object.fromEntries(classifiedStageNames.map((stage) => [stage, {
        minutes: current?.[stage].minutes ?? null,
        percentage: current?.[stage].percentage ?? null,
        differencePercentagePoints: stageDifference(
          current?.[stage].percentage,
          comparisonMedians[stage].medianPercentage
        ),
        comparison: stageComparison(current?.[stage].percentage, comparisonMedians[stage].medianPercentage)
      }]))
    },
    windows
  };
}

function stageWindow(records, targetDate, days) {
  const nights = recordsInWindow(records, targetDate, days)
    .map(classifiedStages)
    .filter(Boolean);
  const hasMinimumSamples = nights.length >= minimumStageSamples;
  return {
    validNights: nights.length,
    ...Object.fromEntries(classifiedStageNames.map((stage) => [
      stage,
      {
        medianMinutes: hasMinimumSamples ? round(median(nights.map((night) => night[stage].minutes))) : null,
        medianPercentage: hasMinimumSamples ? round(median(nights.map((night) => night[stage].percentage))) : null
      }
    ]))
  };
}

function classifiedStages(record) {
  const minutes = Object.fromEntries(classifiedStageNames.map((stage) => [
    stage,
    finiteNonNegative(record?.[`${stage}SleepMinutes`])
  ]));
  if (Object.values(minutes).some((value) => value === null)) return null;
  const classifiedMinutes = Object.values(minutes).reduce((sum, value) => sum + value, 0);
  if (classifiedMinutes <= 0) return null;
  const mainSleepMinutes = finitePositive(record?.mainSleepMinutes);
  return {
    classifiedMinutes,
    classifiedCoverage: mainSleepMinutes === null ? null : clamp(classifiedMinutes / mainSleepMinutes, 0, 1),
    ...Object.fromEntries(classifiedStageNames.map((stage) => [stage, {
      minutes: minutes[stage],
      percentage: 100 * minutes[stage] / classifiedMinutes
    }]))
  };
}

function stageComparison(currentPercent, medianPercent) {
  if (!Number.isFinite(currentPercent) || !Number.isFinite(medianPercent)) return null;
  const difference = currentPercent - medianPercent;
  if (Math.abs(difference) <= 3) return "Near your 28-day median";
  return difference > 0 ? "Above your 28-day median" : "Below your 28-day median";
}

function stageDifference(currentPercent, medianPercent) {
  return Number.isFinite(currentPercent) && Number.isFinite(medianPercent)
    ? round(currentPercent - medianPercent)
    : null;
}

function recordsInWindow(records, targetDate, days) {
  const targetDay = dateOrdinal(targetDate);
  if (targetDay === null) return [];
  const firstDay = targetDay - days + 1;
  return records.filter((record) => {
    const day = dateOrdinal(record?.date);
    return day !== null && day >= firstDay && day <= targetDay;
  });
}

function scoreDrivers({ duration, continuity, regularity, timing }) {
  const candidates = [
    componentDriver("duration", "Duration", duration, duration.availableMaximum, durationMessage),
    componentDriver("continuity", "Continuity", continuity, continuity.availableMaximum, continuityMessage),
    componentDriver("regularity", "Regularity", regularity, regularity.availableMaximum, regularityMessage),
    componentDriver("timing", "Timing", timing, timing.availableMaximum, timingMessage)
  ];
  const available = candidates.filter((candidate) => candidate.available);
  const losses = available
    .filter((candidate) => candidate.lostPoints > 1)
    .sort((first, second) => second.lostPoints - first.lostPoints);
  const selected = losses.slice(0, 3);
  const selectedIds = new Set(selected.map((candidate) => candidate.id));
  const positives = available
    .filter((candidate) => !selectedIds.has(candidate.id))
    .sort((first, second) => second.points - first.points);
  return [...selected, ...positives].slice(0, 3).map(({ available, ...driver }) => driver);
}

function componentDriver(id, title, component, availableMaximum, messageFor) {
  const points = component.points;
  const available = Number.isFinite(points) && availableMaximum > 0;
  const lostPoints = available ? availableMaximum - points : 0;
  return {
    id,
    title,
    message: messageFor(component),
    tone: !available ? "neutral" : lostPoints > 1 ? "caution" : "positive",
    points: points ?? 0,
    maximum: availableMaximum,
    lostPoints,
    available
  };
}

function durationMessage(component) {
  const nightlyLoss = component.nightlyPoints === null ? null : 20 - component.nightlyPoints;
  const rollingLoss = component.rollingPoints === null ? null : 15 - component.rollingPoints;
  if (rollingLoss !== null && (nightlyLoss === null || rollingLoss > nightlyLoss)) {
    const relation = component.rollingAverageMinutes < adultMinimumSleepMinutes ? "below" : "at or above";
    return `${formatMinutes(component.rollingAverageMinutes)} 7-day average was ${relation} the 7 h duration anchor.`;
  }
  if (component.totalMinutes === null) return "Duration data was unavailable.";
  const anchor = `${formatMinutes(component.totalMinutes)} was ${component.shortfallMinutes > 0 ? "below" : "at or above"} the 7 h duration anchor`;
  return `${anchor}.`;
}

function continuityMessage(component) {
  const awakeLoss = component.awakePoints === null ? null : 20 - component.awakePoints;
  const awakeningLoss = component.awakeningPoints === null ? null : 10 - component.awakeningPoints;
  if (awakeningLoss !== null && (awakeLoss === null || awakeningLoss > awakeLoss)) {
    const count = round(component.longAwakenings);
    const label = count === 1 ? "sustained awakening" : "sustained awakenings";
    return `${count} ${label} ${awakeningLoss > 0 ? "reduced" : "supported"} continuity.`;
  }
  if (component.awakeMinutes !== null) {
    return `${round(component.awakeMinutes)} observed awake minutes ${component.awakePoints !== null && component.awakePoints < 20 ? "reduced" : "supported"} continuity.`;
  }
  if (component.longAwakenings !== null) return `${round(component.longAwakenings)} sustained awakenings were observed.`;
  return "Continuity data was unavailable.";
}

function regularityMessage(component) {
  if (component.sri === null) return "Regularity data was unavailable.";
  const displaySri = Math.round(component.sri * 100) / 100;
  return `SRI ${displaySri} across ${component.validPairs} valid day pairs.`;
}

function timingMessage(component) {
  return component.overlapMinutes === null
    ? "Timing data was unavailable."
    : `${round(component.overlapMinutes)} of 120 nighttime minutes overlapped sleep.`;
}

function formatMinutes(minutes) {
  const wholeMinutes = Math.round(minutes);
  return `${Math.floor(wholeMinutes / 60)} h ${wholeMinutes % 60} min`;
}

function regularityComponent(history, record) {
  const details = sleepRegularityDetails(history, sleepObservationDate(record));
  const sri = details?.sri ?? null;
  const points = sri === null ? null : sleepComponentMaximums.regularity * sri / 100;
  return {
    maximum: sleepComponentMaximums.regularity,
    availableMaximum: points === null ? 0 : sleepComponentMaximums.regularity,
    sri,
    validPairs: details?.validPairs ?? null,
    validMinutePairs: details?.validMinutePairs ?? null,
    windowDays: sleepWindowDays,
    points
  };
}

function timingComponent(record) {
  const interval = sleepInterval(record);
  const endDate = dateOrdinal(localTimestampDate(record?.sleepEnd));
  const offsetMinutes = timestampOffsetMinutes(record?.sleepEnd);
  const offsetTransition = interval !== null && !endpointOffsetsMatch(record);
  if (interval === null || endDate === null || offsetMinutes === null || offsetTransition) {
    return {
      maximum: sleepComponentMaximums.timing,
      availableMaximum: 0,
      offsetMinutes: offsetMinutes ?? null,
      offsetTransition,
      overlapMinutes: null,
      points: null
    };
  }

  const localDayStart = endDate * dayMilliseconds - offsetMinutes * minuteMilliseconds;
  const windowStart = localDayStart + timingWindowStartMinutes * minuteMilliseconds;
  const windowEnd = localDayStart + timingWindowEndMinutes * minuteMilliseconds;
  const overlapMilliseconds = Math.max(0, Math.min(interval.end, windowEnd) - Math.max(interval.start, windowStart));
  const overlapMinutes = overlapMilliseconds / minuteMilliseconds;
  return {
    maximum: sleepComponentMaximums.timing,
    availableMaximum: sleepComponentMaximums.timing,
    offsetMinutes,
    offsetTransition: false,
    overlapMinutes,
    points: sleepComponentMaximums.timing * clamp(
      overlapMinutes / (timingWindowEndMinutes - timingWindowStartMinutes),
      0,
      1
    )
  };
}

function endpointOffsetsMatch(record) {
  const startOffset = timestampOffsetMinutes(record?.sleepStart);
  const endOffset = timestampOffsetMinutes(record?.sleepEnd);
  return startOffset !== null && endOffset !== null && startOffset === endOffset;
}

export function sleepScoreLabel(score) {
  const boundedScore = Number.isFinite(score) ? clamp(score, 0, 100) : 0;
  if (boundedScore <= 40) return "Very Low";
  if (boundedScore <= 60) return "Low";
  if (boundedScore <= 80) return "OK";
  if (boundedScore <= 95) return "High";
  return "Very High";
}

export function buildPersonalBaseline(records, field, date) {
  if (!Array.isArray(records) || typeof field !== "string") return null;

  const targetDay = dateOrdinal(date);
  if (targetDay === null) return null;

  const firstDay = targetDay - baselineWindowDays;
  const valuesByDay = new Map();
  for (const record of records) {
    const day = dateOrdinal(record?.date);
    const value = record?.[field];
    if (day === null || day < firstDay || day >= targetDay || !Number.isFinite(value)) continue;
    valuesByDay.set(day, value);
  }

  const values = [...valuesByDay.values()];
  if (values.length < minimumBaselineSamples) return null;

  const center = median(values);
  const mad = medianAbsoluteDeviation(values);
  const scale = madConsistencyScale * mad;
  const canScore = mad > 0 && Number.isFinite(scale);
  return {
    field,
    targetDate: date,
    windowDays: baselineWindowDays,
    sampleCount: values.length,
    median: center,
    mad,
    scale: canScore ? scale : null,
    canScore
  };
}

export function describeBaselineDeviation(value, baseline) {
  if (!Number.isFinite(value) || !isBaseline(baseline)) {
    return "Personal baseline comparison unavailable.";
  }

  const zScore = baselineRobustZ(value, baseline);
  if (zScore !== null) {
    if (zScore > 1) return "Above your recent personal baseline.";
    if (zScore < -1) return "Below your recent personal baseline.";
    return "Near your recent personal baseline.";
  }

  if (value > baseline.median) return "Above your recent personal baseline.";
  if (value < baseline.median) return "Below your recent personal baseline.";
  return "Near your recent personal baseline.";
}

export function computeRecoveryContext(record, history, sleepScore) {
  const daysCollected = calibrationDays(history, record?.date);
  const baselineMaturity = round(Math.min(daysCollected / baselineWindowDays, 1));
  const sleepPoints = sleepScoreValue(sleepScore);

  if (daysCollected < baselineWindowDays) {
    return {
      status: "calibrating",
      daysCollected,
      daysRequired: baselineWindowDays,
      score: null,
      availableWeight: 0,
      baselineMaturity,
      confidence: { score: null, label: null },
      components: {
        sleep: { weight: recoveryWeights.sleep, points: sleepPoints },
        heartRateVariability: { weight: recoveryWeights.heartRateVariability, points: null },
        restingHeartRate: { weight: recoveryWeights.restingHeartRate, points: null },
        previousDayActivity: { weight: recoveryWeights.previousDayActivity, points: null }
      },
      heartTrends: {
        averageHeartRate: heartTrend(record, history, "averageHeartRate"),
        sleepingHeartRate: heartTrend(record, history, "sleepingHeartRate")
      },
      disclaimer: recoveryDisclaimer
    };
  }

  const hrv = heartComponent(
    record?.heartRateVariabilitySDNN,
    buildPersonalBaseline(history, "heartRateVariabilitySDNN", record?.date),
    1,
    recoveryWeights.heartRateVariability
  );
  const restingHeartRate = heartComponent(
    record?.restingHeartRate,
    buildPersonalBaseline(history, "restingHeartRate", record?.date),
    -1,
    recoveryWeights.restingHeartRate
  );
  const previousDayActivity = activityComponent(record, history);
  const components = {
    sleep: { weight: recoveryWeights.sleep, points: sleepPoints },
    heartRateVariability: hrv,
    restingHeartRate,
    previousDayActivity
  };
  const availableWeight = Object.values(components).reduce(
    (sum, component) => sum + (component.points === null ? 0 : component.weight),
    0
  );
  const weightedPoints = Object.values(components).reduce(
    (sum, component) => sum + (component.points === null ? 0 : component.points * component.weight),
    0
  );
  const score = availableWeight === 0 ? null : round(weightedPoints / availableWeight);
  const confidenceScore = round(availableWeight * baselineMaturity);

  return {
    status: "ready",
    daysCollected,
    daysRequired: baselineWindowDays,
    score,
    availableWeight,
    baselineMaturity,
    confidence: {
      score: confidenceScore,
      label: confidenceLabel(confidenceScore)
    },
    components,
    heartTrends: {
      averageHeartRate: heartTrend(record, history, "averageHeartRate"),
      sleepingHeartRate: heartTrend(record, history, "sleepingHeartRate")
    },
    disclaimer: recoveryDisclaimer
  };
}

function sleepDayWindow(record, day) {
  const offsetMinutes = timestampOffsetMinutes(record?.sleepEnd) ?? timestampOffsetMinutes(record?.sleepStart);
  if (offsetMinutes === null) return null;

  const windowEnd = day * dayMinutes + 18 * 60 - offsetMinutes;
  const windowStart = windowEnd - dayMinutes;
  const sleepStart = timestampMilliseconds(record?.sleepStart);
  const sleepEnd = timestampMilliseconds(record?.sleepEnd);
  const hasValidSleepInterval = sleepStart !== null && sleepEnd !== null &&
    sleepEnd > sleepStart && sleepEnd - sleepStart <= dayMilliseconds;
  if (!hasValidSleepInterval) return null;

  const firstSleepMinute = Math.max(windowStart, Math.floor(sleepStart / minuteMilliseconds));
  const lastSleepMinute = Math.min(windowEnd, Math.ceil(sleepEnd / minuteMilliseconds));
  if (firstSleepMinute >= lastSleepMinute) return null;

  return {
    windowStart,
    windowEnd,
    sleepStart,
    sleepEnd
  };
}

function calibrationDays(records, targetDate) {
  const targetDay = dateOrdinal(targetDate);
  if (!Array.isArray(records) || targetDay === null) return 0;

  const firstDay = targetDay - baselineWindowDays;
  const dates = new Set();
  for (const record of records) {
    const day = dateOrdinal(record?.date);
    if (day !== null && day >= firstDay && day < targetDay) dates.add(day);
  }
  return Math.min(dates.size, baselineWindowDays);
}

function heartComponent(value, baseline, direction, weight) {
  const zScore = baselineRobustZ(value, baseline);
  return {
    weight,
    value: Number.isFinite(value) ? value : null,
    baseline,
    robustZ: zScore,
    points: zScore === null ? null : round(clamp(50 + direction * 20 * zScore, 0, 100)),
    description: Number.isFinite(value) && baseline
      ? describeBaselineDeviation(value, baseline)
      : "Personal baseline comparison unavailable."
  };
}

function heartTrend(record, history, field) {
  const value = Number.isFinite(record?.[field]) ? record[field] : null;
  const baseline = buildPersonalBaseline(history, field, record?.date);
  return {
    value,
    baseline,
    points: null,
    description: value === null || baseline === null
      ? "Personal baseline comparison unavailable."
      : describeBaselineDeviation(value, baseline)
  };
}

function activityComponent(record, history) {
  const date = dateOrdinal(record?.date) === null ? null : record.date;
  const exerciseMinutes = activityMetric(record, history, "exerciseMinutes", date);
  const activeEnergy = activityMetric(record, history, "activeEnergy", date);
  const deviations = [exerciseMinutes, activeEnergy]
    .filter((metric) => metric.available)
    .map((metric) => metric.nonnegativeDeviation);
  const loadDeviation = deviations.length === 0
    ? null
    : deviations.reduce((sum, value) => sum + value, 0) / deviations.length;

  return {
    weight: recoveryWeights.previousDayActivity,
    date,
    points: loadDeviation === null ? null : round(clamp(75 - 20 * loadDeviation, 25, 75)),
    loadDeviation: loadDeviation === null ? null : round(loadDeviation),
    metrics: { exerciseMinutes, activeEnergy }
  };
}

function activityMetric(record, history, field, date) {
  const value = finiteNonNegative(record?.[field]);
  const baseline = date === null ? null : buildPersonalBaseline(history, field, date);
  const zScore = baselineRobustZ(value, baseline);
  return {
    value,
    baseline,
    robustZ: zScore,
    nonnegativeDeviation: zScore === null ? null : round(Math.max(zScore, 0)),
    available: zScore !== null
  };
}

function baselineRobustZ(value, baseline) {
  if (!Number.isFinite(value) || !isBaseline(baseline) || !baseline.canScore) return null;
  const zScore = (value - baseline.median) / baseline.scale;
  return Number.isFinite(zScore) ? round(zScore) : null;
}

function isBaseline(value) {
  return value !== null && typeof value === "object" && Number.isFinite(value.median) && Number.isFinite(value.mad);
}

function sleepScoreValue(value) {
  const score = Number.isFinite(value) ? value : value?.score;
  return Number.isFinite(score) && score >= 0 && score <= 100 ? score : null;
}

function confidenceLabel(score) {
  if (score < 60) return "Low";
  if (score < 85) return "Medium";
  return "High";
}

function ordinalDate(ordinal) {
  return new Date(ordinal * dayMilliseconds).toISOString().slice(0, 10);
}

function windowsOverlapAfterOneDay(current, next) {
  const shiftedStart = current.windowStart + dayMinutes;
  const shiftedEnd = current.windowEnd + dayMinutes;
  return Math.max(shiftedStart, next.windowStart) < Math.min(shiftedEnd, next.windowEnd);
}

function buildMinuteStates(windows) {
  const minuteStates = new Map();
  const validWindows = [...windows];

  for (const { windowStart, windowEnd } of validWindows) {
    for (let minute = windowStart; minute < windowEnd; minute += 1) {
      if (!minuteStates.has(minute)) minuteStates.set(minute, 0);
    }
  }

  for (const { windowStart, windowEnd, sleepStart, sleepEnd } of validWindows) {
    if (sleepStart === null || sleepEnd === null) continue;

    const firstSleepMinute = Math.max(windowStart, Math.floor(sleepStart / minuteMilliseconds));
    const lastSleepMinute = Math.min(windowEnd, Math.ceil(sleepEnd / minuteMilliseconds));
    for (let minute = firstSleepMinute; minute < lastSleepMinute; minute += 1) {
      minuteStates.set(minute, 1);
    }
  }

  return minuteStates;
}

function sleepInterval(record) {
  const start = timestampMilliseconds(record?.sleepStart);
  const end = timestampMilliseconds(record?.sleepEnd);
  if (start === null || end === null || end <= start) return null;

  const minutes = (end - start) / minuteMilliseconds;
  return minutes <= dayMinutes ? { start, end, minutes } : null;
}

function normalizedSleepStage(value) {
  if (typeof value !== "string") return null;
  const normalized = value.trim().toLowerCase();
  if (normalized === "inbed") return "inBed";
  return stagePriority.includes(normalized) ? normalized : null;
}

function dateOrdinal(value) {
  if (typeof value !== "string" || !/^\d{4}-\d{2}-\d{2}$/.test(value)) return null;
  const milliseconds = Date.parse(`${value}T00:00:00Z`);
  if (!Number.isFinite(milliseconds) || new Date(milliseconds).toISOString().slice(0, 10) !== value) return null;
  return milliseconds / dayMilliseconds;
}

function timestampMilliseconds(value) {
  if (typeof value !== "string") return null;
  const milliseconds = Date.parse(value);
  return Number.isFinite(milliseconds) ? milliseconds : null;
}

function timestampOffsetMinutes(value) {
  if (typeof value !== "string") return null;
  if (value.endsWith("Z")) return 0;

  const match = value.match(/([+-])(\d{2}):(\d{2})$/);
  if (!match) return null;
  const [, sign, hours, minutes] = match;
  const hourValue = Number(hours);
  const minuteValue = Number(minutes);
  if (hourValue > 23 || minuteValue > 59) return null;

  const offset = hourValue * 60 + minuteValue;
  return sign === "+" ? offset : -offset;
}

function finiteNonNegative(value) {
  return Number.isFinite(value) && value >= 0 ? value : null;
}

function finitePositive(value) {
  return Number.isFinite(value) && value > 0 ? value : null;
}

function sumAvailable(values) {
  const available = values.filter((value) => value !== null);
  return available.length === 0 ? null : available.reduce((sum, value) => sum + value, 0);
}

function clamp(value, minimum, maximum) {
  return Math.min(maximum, Math.max(minimum, value));
}

function round(value) {
  return Math.round(value * 1e10) / 1e10;
}
