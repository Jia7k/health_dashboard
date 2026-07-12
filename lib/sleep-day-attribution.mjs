const cutoffMilliseconds = 8 * 60 * 60 * 1_000;
const localTimestampPattern = /^(\d{4}-\d{2}-\d{2})T(\d{2}):(\d{2})(?::(\d{2})(\.\d+)?)?(Z|[+-]\d{2}:?\d{2})$/;
const minuteMilliseconds = 60_000;
const episodeJoinMilliseconds = 90 * minuteMilliseconds;
const minimumNapMilliseconds = 20 * minuteMilliseconds;
const stagePriority = Object.freeze(["awake", "deep", "rem", "core", "unspecified", "inBed"]);
const asleepStages = new Set(["deep", "rem", "core", "unspecified"]);
const sleepFields = Object.freeze([
  "sleepMinutes",
  "mainSleepMinutes",
  "napMinutes",
  "inBedMinutes",
  "awakeMinutes",
  "coreSleepMinutes",
  "deepSleepMinutes",
  "remSleepMinutes",
  "unspecifiedSleepMinutes",
  "sleepStart",
  "sleepEnd",
  "longAwakenings",
  "sleepSegments",
  "sleepingHeartRate",
  "heartRateVariabilitySDNN"
]);

export function attributedSleepDate(timestamp) {
  if (typeof timestamp !== "string") return null;
  const match = timestamp.match(localTimestampPattern);
  if (!match || !Number.isFinite(Date.parse(timestamp))) return null;

  const [, localDate, hoursText, minutesText, secondsText = "0", fractionText = ""] = match;
  if (!isValidDate(localDate)) return null;
  const hours = Number(hoursText);
  const minutes = Number(minutesText);
  const seconds = Number(secondsText);
  const fractionMilliseconds = fractionText === "" ? 0 : Number(`0${fractionText}`) * 1_000;
  if (hours > 23 || minutes > 59 || seconds > 59 || !Number.isFinite(fractionMilliseconds)) return null;

  const localClockMilliseconds = ((hours * 60 + minutes) * 60 + seconds) * 1_000 + fractionMilliseconds;
  return addDays(localDate, localClockMilliseconds <= cutoffMilliseconds ? -1 : 0);
}

export function projectHealthRecords(records) {
  const sourceRecords = Array.isArray(records)
    ? records.filter((record) => record && isValidDate(record.date)).slice().sort((a, b) => a.date.localeCompare(b.date))
    : [];
  const projectedByDate = new Map(sourceRecords.map((record) => [record.date, calendarShell(record)]));
  const buckets = new Map();
  const seenSegments = new Set();

  for (const record of sourceRecords) {
    const {
      candidates,
      hadAttributableAsleepSample,
      hadUniqueSample,
      hadValidSample
    } = detailedCandidates(record, seenSegments);
    const detailedEvidenceAlreadyCovered = hadAttributableAsleepSample
      || (hadValidSample && !hadUniqueSample);
    if (candidates.length > 0 || detailedEvidenceAlreadyCovered) {
      for (const candidate of candidates) addCandidate(buckets, candidate);
      continue;
    }
    addAggregateFallback(buckets, record);
  }

  for (const [date, bucket] of buckets) {
    const target = projectedByDate.get(date) ?? calendarShell({ date, source: "derived" });
    projectedByDate.set(date, Object.assign(target, composeBucket(bucket)));
  }

  return [...projectedByDate.values()].sort((a, b) => a.date.localeCompare(b.date));
}

function calendarShell(record) {
  const result = { ...record };
  for (const field of sleepFields) result[field] = null;
  return result;
}

function bucketFor(buckets, date) {
  const existing = buckets.get(date);
  if (existing) return existing;
  const created = { mainCandidates: [], naps: [], anchoredRecords: [], unknownNapIntervalKeys: new Set() };
  buckets.set(date, created);
  return created;
}

function addCandidate(buckets, candidate) {
  const bucket = bucketFor(buckets, candidate.date);
  const collection = candidate.role === "main" ? bucket.mainCandidates : bucket.naps;
  const intervalKey = candidateIntervalKey(candidate);
  const duplicate = intervalKey === null
    ? bucket.naps.find((existing) => (
      candidate.associatedMainIntervalKey !== undefined
      && existing.associatedMainIntervalKey === candidate.associatedMainIntervalKey
    ))
    : [...bucket.mainCandidates, ...bucket.naps].find(
      (existing) => candidateIntervalKey(existing) === intervalKey
    );

  if (duplicate !== undefined) {
    if (candidate.detailed && !duplicate.detailed) {
      bucket.mainCandidates = bucket.mainCandidates.filter((existing) => existing !== duplicate);
      bucket.naps = bucket.naps.filter((existing) => existing !== duplicate);
      (candidate.role === "main" ? bucket.mainCandidates : bucket.naps).push(candidate);
      return "replaced-aggregate";
    }
    return !candidate.detailed && duplicate.detailed ? "covered-by-detailed" : "duplicate";
  }

  collection.push(candidate);
  return "added";
}

function candidateIntervalKey(candidate) {
  if (candidate.start === null || candidate.end === null) return null;
  return `${candidate.startMilliseconds}|${candidate.endMilliseconds}`;
}

function addAggregateFallback(buckets, record) {
  const mainMinutes = finitePositive(record?.mainSleepMinutes);
  const napMinutes = finiteNonNegative(record?.napMinutes);
  const startMilliseconds = timestampMilliseconds(record?.sleepStart);
  const endMilliseconds = timestampMilliseconds(record?.sleepEnd);
  const validMainInterval = mainMinutes !== null
    && startMilliseconds !== null
    && endMilliseconds !== null
    && endMilliseconds > startMilliseconds;

  if (!validMainInterval) {
    if (finitePositive(record?.sleepMinutes) !== null || mainMinutes !== null || napMinutes > 0) {
      bucketFor(buckets, record.date).anchoredRecords.push(record);
    }
    return;
  }

  const mainDate = attributedSleepDate(record.sleepStart);
  if (mainDate === null) {
    bucketFor(buckets, record.date).anchoredRecords.push(record);
    return;
  }
  const mainIntervalKey = `${startMilliseconds}|${endMilliseconds}`;
  if (napMinutes === null) {
    bucketFor(buckets, mainDate).unknownNapIntervalKeys.add(mainIntervalKey);
  }
  const mainResult = addCandidate(buckets, {
    date: mainDate,
    role: "main",
    detailed: false,
    start: record.sleepStart,
    end: record.sleepEnd,
    startMilliseconds,
    endMilliseconds,
    durationMilliseconds: mainMinutes * minuteMilliseconds,
    segments: [],
    sourceRecord: record,
    aggregateStagesAvailable: napMinutes === 0 || mainDate === record.date
  });
  if (mainResult !== "duplicate" && napMinutes !== null && napMinutes > 0) {
    addCandidate(buckets, {
      date: record.date,
      role: "nap",
      detailed: false,
      start: null,
      end: null,
      startMilliseconds: Number.MAX_SAFE_INTEGER,
      endMilliseconds: Number.MAX_SAFE_INTEGER,
      durationMilliseconds: napMinutes * minuteMilliseconds,
      segments: [],
      sourceRecord: record,
      aggregateStagesAvailable: mainDate === record.date,
      associatedMainIntervalKey: mainIntervalKey
    });
  }
}

function detailedCandidates(record, seenSegments) {
  const {
    segments,
    hadAttributableAsleepSample,
    hadUniqueSample,
    hadValidSample
  } = normalizeSegments(record, seenSegments);
  const episodes = buildEpisodes(segments);
  const evidence = { hadAttributableAsleepSample, hadUniqueSample, hadValidSample };
  if (episodes.length === 0) return { candidates: [], ...evidence };
  const main = [...episodes].sort(preferredEpisode)[0];
  const candidates = episodes
    .filter((episode) => episode === main || episode.durationMilliseconds >= minimumNapMilliseconds)
    .map((episode) => ({
      ...episode,
      date: attributedSleepDate(episode.start),
      role: episode === main ? "main" : "nap",
      detailed: true
    }))
    .filter((candidate) => candidate.date !== null);
  return { candidates, ...evidence };
}

function normalizeSegments(record, seenSegments) {
  const samples = [];
  let hadAttributableAsleepSample = false;
  let hadUniqueSample = false;
  let hadValidSample = false;
  for (const [index, value] of (Array.isArray(record?.sleepSegments) ? record.sleepSegments : []).entries()) {
    const stage = normalizedStage(value?.stage);
    const startMilliseconds = timestampMilliseconds(value?.start);
    const endMilliseconds = timestampMilliseconds(value?.end);
    if (stage === null || startMilliseconds === null || endMilliseconds === null || endMilliseconds <= startMilliseconds) continue;
    hadValidSample = true;
    if (asleepStages.has(stage) && attributedSleepDate(value.start) !== null) {
      hadAttributableAsleepSample = true;
    }
    const key = `${stage}|${startMilliseconds}|${endMilliseconds}`;
    if (seenSegments.has(key)) continue;
    seenSegments.add(key);
    hadUniqueSample = true;
    samples.push({
      stage,
      start: value.start,
      end: value.end,
      startMilliseconds,
      endMilliseconds,
      index,
      sourceRecord: record
    });
  }
  const evidence = { hadAttributableAsleepSample, hadUniqueSample, hadValidSample };
  if (samples.length === 0) return { segments: [], ...evidence };

  const timestampByBoundary = new Map();
  for (const sample of samples) {
    if (!timestampByBoundary.has(sample.startMilliseconds)) timestampByBoundary.set(sample.startMilliseconds, sample.start);
    if (!timestampByBoundary.has(sample.endMilliseconds)) timestampByBoundary.set(sample.endMilliseconds, sample.end);
  }
  const boundaries = [...new Set(samples.flatMap((sample) => [sample.startMilliseconds, sample.endMilliseconds]))]
    .sort((left, right) => left - right);
  const normalized = [];

  for (let index = 0; index < boundaries.length - 1; index += 1) {
    const startMilliseconds = boundaries[index];
    const endMilliseconds = boundaries[index + 1];
    const selected = samples
      .filter((sample) => sample.startMilliseconds < endMilliseconds && sample.endMilliseconds > startMilliseconds)
      .sort((left, right) => {
        const priorityDifference = stagePriority.indexOf(left.stage) - stagePriority.indexOf(right.stage);
        return priorityDifference === 0 ? left.index - right.index : priorityDifference;
      })[0];
    if (!selected) continue;
    const current = {
      stage: selected.stage,
      start: timestampByBoundary.get(startMilliseconds),
      end: timestampByBoundary.get(endMilliseconds),
      startMilliseconds,
      endMilliseconds,
      sourceRecord: record
    };
    const previous = normalized.at(-1);
    if (previous?.stage === current.stage && previous.endMilliseconds === current.startMilliseconds) {
      previous.end = current.end;
      previous.endMilliseconds = current.endMilliseconds;
    } else {
      normalized.push(current);
    }
  }
  return { segments: normalized, ...evidence };
}

function buildEpisodes(segments) {
  const asleep = segments.filter((segment) => asleepStages.has(segment.stage));
  if (asleep.length === 0) return [];
  const groups = [];
  let current = [asleep[0]];
  for (const segment of asleep.slice(1)) {
    if (segment.startMilliseconds - current.at(-1).endMilliseconds <= episodeJoinMilliseconds) {
      current.push(segment);
    } else {
      groups.push(current);
      current = [segment];
    }
  }
  groups.push(current);

  return groups.map((asleepSegments) => {
    const startMilliseconds = asleepSegments[0].startMilliseconds;
    const endMilliseconds = asleepSegments.at(-1).endMilliseconds;
    return {
      start: asleepSegments[0].start,
      end: asleepSegments.at(-1).end,
      startMilliseconds,
      endMilliseconds,
      durationMilliseconds: asleepSegments.reduce(
        (sum, segment) => sum + segment.endMilliseconds - segment.startMilliseconds,
        0
      ),
      segments: segments.filter(
        (segment) => segment.startMilliseconds < endMilliseconds && segment.endMilliseconds > startMilliseconds
      ),
      sourceRecord: asleepSegments[0].sourceRecord
    };
  });
}

function preferredEpisode(left, right) {
  if (left.durationMilliseconds !== right.durationMilliseconds) {
    return right.durationMilliseconds - left.durationMilliseconds;
  }
  if (left.startMilliseconds !== right.startMilliseconds) return left.startMilliseconds - right.startMilliseconds;
  return left.endMilliseconds - right.endMilliseconds;
}

function normalizedStage(value) {
  if (typeof value !== "string") return null;
  const normalized = value.trim().toLowerCase();
  if (normalized === "inbed") return "inBed";
  return stagePriority.includes(normalized) ? normalized : null;
}

function timestampMilliseconds(value) {
  if (typeof value !== "string") return null;
  const milliseconds = Date.parse(value);
  return Number.isFinite(milliseconds) ? milliseconds : null;
}

function composeBucket(bucket) {
  const hasCandidates = bucket.mainCandidates.length > 0 || bucket.naps.length > 0;
  if (!hasCandidates && bucket.anchoredRecords.length === 0) {
    return Object.fromEntries(sleepFields.map((field) => [field, null]));
  }
  if (bucket.anchoredRecords.length > 0 && !hasCandidates) {
    const anchored = [...bucket.anchoredRecords].sort((left, right) => left.date.localeCompare(right.date))[0];
    return Object.fromEntries(sleepFields.map((field) => [field, anchored[field] ?? null]));
  }
  if (bucket.anchoredRecords.length > 0 && hasCandidates) {
    return Object.fromEntries(sleepFields.map((field) => [field, null]));
  }

  const orderedMains = [...bucket.mainCandidates].sort(preferredEpisode);
  const main = orderedMains[0] ?? null;
  const demotedMains = orderedMains.slice(1).filter(
    (episode) => episode.durationMilliseconds >= minimumNapMilliseconds
  );
  const naps = [...bucket.naps, ...demotedMains].sort(preferredEpisode);
  const included = main === null ? naps : [main, ...naps];
  const episodeMinutes = allocateRoundedMinutes([
    main?.durationMilliseconds ?? 0,
    naps.reduce((sum, episode) => sum + episode.durationMilliseconds, 0)
  ]);
  const mainSleepMinutes = main === null ? null : episodeMinutes[0];
  const napMinutes = included.some((episode) => {
    const intervalKey = candidateIntervalKey(episode);
    return intervalKey !== null && bucket.unknownNapIntervalKeys.has(intervalKey);
  })
    ? null
    : episodeMinutes[1];

  const allDetailed = included.length > 0 && included.every((episode) => episode.detailed);
  const oneAggregateSource = included.length > 0
    && included.every((episode) => !episode.detailed && episode.sourceRecord === included[0].sourceRecord);
  const preserveAggregateStages = oneAggregateSource
    && included.every((episode) => episode.aggregateStagesAvailable);
  const aggregateSource = preserveAggregateStages ? included[0].sourceRecord : null;

  const includedSegments = included.flatMap((episode) => episode.segments);
  const observedStages = new Set(includedSegments.map((segment) => segment.stage));
  const stageNames = ["core", "deep", "rem", "unspecified"];
  const stageMilliseconds = stageNames.map((stage) => (
    includedSegments
      .filter((segment) => segment.stage === stage)
      .reduce((sum, segment) => sum + segment.endMilliseconds - segment.startMilliseconds, 0)
  ));
  const stageMinutes = allocateRoundedMinutes(stageMilliseconds);
  const stageValue = (stage, index) => {
    if (allDetailed) return observedStages.has(stage) ? stageMinutes[index] : null;
    return preserveAggregateStages ? finiteNonNegative(aggregateSource?.[`${stage}SleepMinutes`]) : null;
  };

  const mainAwake = main?.segments.filter((segment) => segment.stage === "awake") ?? [];
  const supportsAwakening = main !== null && main.segments.some(
    (segment) => ["awake", "core", "deep", "rem"].includes(segment.stage)
  );
  const detailedAwakeMinutes = supportsAwakening
    ? Math.round(mainAwake.reduce(
      (sum, segment) => sum + segment.endMilliseconds - segment.startMilliseconds,
      0
    ) / minuteMilliseconds)
    : null;
  const detailedLongAwakenings = supportsAwakening
    ? mainAwake.filter(
      (segment) => segment.endMilliseconds - segment.startMilliseconds >= 5 * minuteMilliseconds
    ).length
    : null;
  const outputSegments = allDetailed ? deduplicatedSegments(includedSegments) : [];
  const mainSource = main?.sourceRecord ?? null;

  return {
    sleepMinutes: napMinutes === null ? null : (mainSleepMinutes ?? 0) + napMinutes,
    mainSleepMinutes,
    napMinutes,
    inBedMinutes: finiteNonNegative(mainSource?.inBedMinutes),
    awakeMinutes: main === null
      ? null
      : main.detailed ? detailedAwakeMinutes : finiteNonNegative(mainSource?.awakeMinutes),
    coreSleepMinutes: stageValue("core", 0),
    deepSleepMinutes: stageValue("deep", 1),
    remSleepMinutes: stageValue("rem", 2),
    unspecifiedSleepMinutes: stageValue("unspecified", 3),
    sleepStart: main?.start ?? null,
    sleepEnd: main?.end ?? null,
    longAwakenings: main === null
      ? null
      : main.detailed ? detailedLongAwakenings : finiteNonNegative(mainSource?.longAwakenings),
    sleepSegments: outputSegments.length === 0
      ? null
      : outputSegments.map(({ start, end, stage }) => ({ start, end, stage })),
    sleepingHeartRate: finiteNumber(mainSource?.sleepingHeartRate),
    heartRateVariabilitySDNN: finiteNumber(mainSource?.heartRateVariabilitySDNN)
  };
}

function allocateRoundedMinutes(milliseconds) {
  const exact = milliseconds.map((value) => Math.max(0, value) / minuteMilliseconds);
  const floors = exact.map((value) => Math.floor(value));
  const target = Math.round(exact.reduce((sum, value) => sum + value, 0));
  const additions = target - floors.reduce((sum, value) => sum + value, 0);
  const ranked = exact.map((value, index) => ({ index, remainder: value - floors[index] }))
    .sort((left, right) => right.remainder - left.remainder || left.index - right.index);
  const promoted = new Set(ranked.slice(0, additions).map(({ index }) => index));
  return floors.map((value, index) => value + (promoted.has(index) ? 1 : 0));
}

function deduplicatedSegments(segments) {
  const byKey = new Map();
  for (const segment of segments) {
    const key = `${segment.stage}|${segment.startMilliseconds}|${segment.endMilliseconds}`;
    if (!byKey.has(key)) byKey.set(key, segment);
  }
  return [...byKey.values()].sort(
    (left, right) => left.startMilliseconds - right.startMilliseconds
      || left.endMilliseconds - right.endMilliseconds
      || stagePriority.indexOf(left.stage) - stagePriority.indexOf(right.stage)
  );
}

function finiteNumber(value) {
  return Number.isFinite(value) ? value : null;
}

function finitePositive(value) {
  return Number.isFinite(value) && value > 0 ? value : null;
}

function finiteNonNegative(value) {
  return Number.isFinite(value) && value >= 0 ? value : null;
}

function addDays(date, amount) {
  const value = new Date(`${date}T00:00:00.000Z`);
  value.setUTCDate(value.getUTCDate() + amount);
  return value.toISOString().slice(0, 10);
}

function isValidDate(value) {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(value)) return false;
  const milliseconds = Date.parse(`${value}T00:00:00.000Z`);
  return Number.isFinite(milliseconds) && new Date(milliseconds).toISOString().slice(0, 10) === value;
}
