const optionalMetricRanges = {
  mainSleepMinutes: [0, 1440],
  napMinutes: [0, 1440],
  inBedMinutes: [0, 1440],
  awakeMinutes: [0, 1440],
  coreSleepMinutes: [0, 1440],
  deepSleepMinutes: [0, 1440],
  remSleepMinutes: [0, 1440],
  unspecifiedSleepMinutes: [0, 1440],
  longAwakenings: [0, 100],
  restingHeartRate: [20, 220],
  averageHeartRate: [20, 240],
  sleepingHeartRate: [20, 220],
  heartRateVariabilitySDNN: [1, 500]
};
const requiredLegacyMetricRanges = {
  sleepMinutes: [0, 1440],
  steps: [0, 100000],
  exerciseMinutes: [0, 1440],
  activeEnergy: [0, 10000]
};

const sleepStages = new Set(["inBed", "awake", "core", "deep", "rem", "unspecified"]);
const isoTimestampPattern = /^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2})(?::(\d{2})(?:\.\d+)?)?(Z|[+-]\d{2}:\d{2})$/;
const habitIdPattern = /^[A-Za-z0-9_-]{1,128}$/;

export function normalizeHealthRecord(input, { now = () => new Date() } = {}) {
  if (!input || typeof input !== "object" || Array.isArray(input)) {
    throw badRequest("Each record must be an object.");
  }

  const date = String(input.date || "");
  if (!isValidDate(date)) {
    throw badRequest("Each health record needs a YYYY-MM-DD date.");
  }

  const optionalMetrics = Object.fromEntries(
    Object.entries(optionalMetricRanges).map(([name, range]) => [name, optionalNumber(input[name], name, ...range)])
  );

  return {
    date,
    sleepMinutes: clampNumber(input.sleepMinutes, 0, 1440),
    ...optionalMetrics,
    sleepStart: optionalTimestamp(input.sleepStart, "sleep start"),
    sleepEnd: optionalTimestamp(input.sleepEnd, "sleep end"),
    sleepSegments: normalizeSleepSegments(input.sleepSegments),
    steps: clampNumber(input.steps, 0, 100000),
    exerciseMinutes: clampNumber(input.exerciseMinutes, 0, 1440),
    activeEnergy: clampNumber(input.activeEnergy, 0, 10000),
    source: String(input.source || "manual-import").slice(0, 64),
    importedAt: now().toISOString()
  };
}

export function validatePersistedHealthRecord(input) {
  requirePlainObject(input, "Persisted health record");
  if (!isValidDate(input.date)) throw badRequest("Persisted health record date is invalid.");

  for (const [name, [minimum, maximum]] of Object.entries(requiredLegacyMetricRanges)) {
    strictStoredNumber(input[name], name, minimum, maximum, false);
  }
  for (const [name, [minimum, maximum]] of Object.entries(optionalMetricRanges)) {
    if (Object.hasOwn(input, name)) strictStoredNumber(input[name], name, minimum, maximum, true);
  }
  for (const name of ["sleepStart", "sleepEnd"]) {
    if (Object.hasOwn(input, name) && input[name] !== null && !isValidTimestamp(input[name])) {
      throw badRequest(`Persisted ${name} is invalid.`);
    }
  }
  if (Object.hasOwn(input, "sleepSegments")) {
    if (!Array.isArray(input.sleepSegments)) throw badRequest("Persisted sleepSegments must be an array.");
    normalizeSleepSegments(input.sleepSegments);
  }
  if (typeof input.source !== "string" || !input.source.trim() || input.source.length > 64) {
    throw badRequest("Persisted health source is invalid.");
  }
  if (Object.hasOwn(input, "importedAt")
    && input.importedAt !== null
    && !isValidTimestamp(input.importedAt)) {
    throw badRequest("Persisted importedAt is invalid.");
  }
  return true;
}

export function normalizeHabitCreate(input) {
  requirePlainObject(input, "Habit");
  return {
    id: input.id === undefined || input.id === null || input.id === "" ? null : habitId(input.id),
    name: boundedText(input.name, "Habit name", 256),
    category: boundedText(input.category, "Habit category", 128)
  };
}

export function normalizeHabitPatch(input) {
  requirePlainObject(input, "Habit patch");
  const patch = {};
  if (Object.hasOwn(input, "name")) patch.name = boundedText(input.name, "Habit name", 256);
  if (Object.hasOwn(input, "category")) patch.category = boundedText(input.category, "Habit category", 128);
  if (Object.hasOwn(input, "active")) {
    if (typeof input.active !== "boolean") throw badRequest("Habit active status must be true or false.");
    patch.active = input.active;
  }
  if (Object.hasOwn(input, "archived")) {
    if (typeof input.archived !== "boolean") throw badRequest("Habit archived status must be true or false.");
    patch.active = !input.archived;
  }
  if (Object.keys(patch).length === 0) throw badRequest("Habit patch must include name, category, active, or archived.");
  return patch;
}

export function normalizeCompletionBody(input) {
  requirePlainObject(input, "Completion body");
  if (typeof input.completed !== "boolean") throw badRequest("completed must explicitly be true or false.");
  return { completed: input.completed };
}

export function normalizeProfilePatch(input) {
  requirePlainObject(input, "Profile patch");
  const patch = {};
  if (Object.hasOwn(input, "sleepTargetMinutes")) {
    const value = Number(input.sleepTargetMinutes);
    if (!Number.isFinite(value)) throw badRequest("sleepTargetMinutes must be a finite number.");
    patch.sleepTargetMinutes = Math.min(540, Math.max(420, Math.round(value)));
  }
  if (Object.hasOwn(input, "heartContext") && typeof input.heartContext !== "string") {
    throw badRequest("heartContext must be a string.");
  }
  if (Object.keys(patch).length === 0 && !Object.hasOwn(input, "heartContext")) {
    throw badRequest("Profile patch must include sleepTargetMinutes or heartContext.");
  }
  return patch;
}

export function normalizeResetRequest(input) {
  requirePlainObject(input, "Reset request");
  const matchesQuests = input.scope === "quests" && input.confirmation === "RESET QUESTS";
  const matchesAll = input.scope === "all" && input.confirmation === "RESET ALL DATA";
  if (!matchesQuests && !matchesAll) throw badRequest("Reset scope and confirmation do not match.");
  return { scope: input.scope };
}

export function isValidDate(value) {
  if (typeof value !== "string" || !/^\d{4}-\d{2}-\d{2}$/.test(value)) return false;
  const milliseconds = Date.parse(`${value}T00:00:00.000Z`);
  return Number.isFinite(milliseconds) && new Date(milliseconds).toISOString().slice(0, 10) === value;
}

function normalizeSleepSegments(input) {
  if (input === undefined || input === null) return [];
  if (!Array.isArray(input)) throw badRequest("Sleep segments must be an array.");
  if (input.length > 1000) throw badRequest("A health record cannot contain more than 1,000 sleep segments.");

  return input.map((segment) => {
    if (!segment || typeof segment !== "object" || Array.isArray(segment)) {
      throw badRequest("Each sleep segment must be an object.");
    }

    const { start, end, stage } = segment;
    if (!isValidTimestamp(start) || !isValidTimestamp(end)) {
      throw badRequest("Sleep segments need valid timestamps.");
    }
    if (new Date(end) <= new Date(start)) {
      throw badRequest("Each sleep segment must end after start.");
    }
    if (!sleepStages.has(stage)) {
      throw badRequest("Each sleep segment needs a recognized stage.");
    }

    return { start, end, stage };
  });
}

function optionalNumber(value, name, min, max) {
  if (value === undefined || value === null || (typeof value === "string" && value.trim() === "")) return null;
  if (typeof value !== "number" && typeof value !== "string") {
    throw badRequest(`${name} must be a number.`);
  }

  const number = Number(value);
  if (!Number.isFinite(number)) throw badRequest(`${name} must be a number.`);
  return clampNumber(number, min, max);
}

function strictStoredNumber(value, name, minimum, maximum, nullable) {
  if (nullable && value === null) return;
  if (typeof value !== "number" || !Number.isFinite(value) || value < minimum || value > maximum) {
    throw badRequest(`Persisted ${name} is invalid.`);
  }
}

function optionalTimestamp(value, label) {
  if (value === undefined || value === null || value === "") return null;
  if (!isValidTimestamp(value)) throw badRequest(`Each health record needs a valid ${label} timestamp.`);
  return value;
}

export function isValidTimestamp(value) {
  if (typeof value !== "string") return false;

  const match = value.match(isoTimestampPattern);
  if (!match) return false;

  const [, yearText, monthText, dayText, hourText, minuteText, secondText, timezone] = match;
  const year = Number(yearText);
  const month = Number(monthText);
  const day = Number(dayText);
  const hour = Number(hourText);
  const minute = Number(minuteText);
  const second = secondText === undefined ? 0 : Number(secondText);

  if (month < 1 || month > 12 || day < 1 || day > daysInMonth(year, month)) return false;
  if (hour > 23 || minute > 59 || second > 59) return false;

  if (timezone !== "Z") {
    const [offsetHour, offsetMinute] = timezone.slice(1).split(":").map(Number);
    if (offsetHour > 23 || offsetMinute > 59) return false;
  }

  return Number.isFinite(Date.parse(value));
}

function requirePlainObject(value, label) {
  if (!value || typeof value !== "object" || Array.isArray(value) || Object.getPrototypeOf(value) !== Object.prototype) {
    throw badRequest(`${label} must be a plain object.`);
  }
}

function habitId(value) {
  if (typeof value !== "string" || !habitIdPattern.test(value)) {
    throw badRequest("Habit ID must use 1-128 letters, numbers, underscores, or hyphens.");
  }
  return value;
}

function boundedText(value, label, maximumLength) {
  if (typeof value !== "string") throw badRequest(`${label} must be a string.`);
  const text = value.trim();
  if (!text || text.length > maximumLength) {
    throw badRequest(`${label} must be 1-${maximumLength} characters after trimming.`);
  }
  return text;
}

function daysInMonth(year, month) {
  if (month === 2) return year % 4 === 0 && (year % 100 !== 0 || year % 400 === 0) ? 29 : 28;
  return [4, 6, 9, 11].includes(month) ? 30 : 31;
}

function clampNumber(value, min, max) {
  const number = Number(value || 0);
  if (!Number.isFinite(number)) return 0;
  return Math.min(max, Math.max(min, Math.round(number)));
}

function badRequest(message) {
  return Object.assign(new Error(message), { statusCode: 400 });
}
