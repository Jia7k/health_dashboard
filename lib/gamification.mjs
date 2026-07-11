import { isValidTimestamp } from "./validation.mjs";

const MAX_ID_LENGTH = 128;
const MAX_NAME_LENGTH = 256;
const MAX_CATEGORY_LENGTH = 128;
const MAX_IDS_PER_ENTRY = 1_000;
const LEGACY_CREATED_AT = "1970-01-01T00:00:00.000Z";

export function normalizeHabit(input) {
  requirePlainObject(input, "Habit");

  return {
    id: requiredString(input.id, "Habit ID", MAX_ID_LENGTH),
    name: requiredString(input.name, "Habit name", MAX_NAME_LENGTH),
    category: requiredString(input.category, "Habit category", MAX_CATEGORY_LENGTH),
    active: requiredBoolean(input.active, "Habit active status"),
    createdAt: requiredTimestamp(input.createdAt, "Habit createdAt"),
    archivedAt: optionalTimestamp(input.archivedAt, "Habit archivedAt")
  };
}

export function normalizeHabitEntry(input) {
  requirePlainObject(input, "Habit entry");

  return {
    date: requiredDate(input.date),
    completedHabitIds: uniqueIds(input.completedHabitIds, "Completed habit IDs"),
    activeHabitIds: uniqueIds(input.activeHabitIds, "Active habit IDs")
  };
}

export function calculateProgress(habits, entries, activeDate) {
  if (!Array.isArray(habits) || !Array.isArray(entries)) {
    throw badRequest("Habits and entries must be arrays.");
  }

  const knownIds = new Set(habits.map(normalizeHabit).map((habit) => habit.id));
  const totalXP = uniqueEntriesByDate(entries.map(normalizeHabitEntry))
    .filter((entry) => entry.date <= requiredDate(activeDate))
    .reduce((total, entry) => total + xpForEntry(entry, knownIds), 0);

  return progressFromXP(totalXP);
}

export function progressFromXP(totalXP) {
  if (!Number.isSafeInteger(totalXP) || totalXP < 0) {
    throw badRequest("Total XP must be a nonnegative integer.");
  }

  const level = Math.floor(totalXP / 1500) + 1;
  const xpIntoLevel = totalXP % 1500;

  return {
    totalXP,
    level,
    xpIntoLevel,
    xpToNextLevel: 1500 - xpIntoLevel,
    rank: rankForLevel(level)
  };
}

export function streakForHabit(entries, habitId, activeDate) {
  if (!Array.isArray(entries)) throw badRequest("Entries must be an array.");
  const id = requiredString(habitId, "Habit ID", MAX_ID_LENGTH);
  const date = requiredDate(activeDate);
  const completionDates = uniqueEntriesByDate(entries.map(normalizeHabitEntry))
    .filter((entry) => entry.date <= date
      && entry.completedHabitIds.includes(id)
      && entry.activeHabitIds.includes(id))
    .map((entry) => entry.date)
    .sort();
  const completed = new Set(completionDates);

  let current = 0;
  for (let cursor = date; completed.has(cursor); cursor = previousDate(cursor)) current += 1;

  let best = 0;
  let run = 0;
  let previous = null;
  for (const completionDate of completionDates) {
    run = previous && completionDate === nextDate(previous) ? run + 1 : 1;
    best = Math.max(best, run);
    previous = completionDate;
  }

  return { current, best };
}

export function convertLegacyBrowserState(input) {
  const source = isPlainObject(input) ? input : {};
  const habits = [];
  const knownIds = new Set();

  for (const legacyHabit of Array.isArray(source.habits) ? source.habits : []) {
    try {
      if (!isPlainObject(legacyHabit)) throw badRequest("Legacy habit must be a plain object.");
      const createdAt = isValidTimestamp(legacyHabit.createdAt) ? legacyHabit.createdAt : LEGACY_CREATED_AT;
      const archivedAt = isValidTimestamp(legacyHabit.archivedAt) ? legacyHabit.archivedAt : null;
      const habit = normalizeHabit({
        id: legacyHabit.id,
        name: legacyHabit.name,
        category: legacyHabit.category,
        active: archivedAt === null && legacyHabit.active !== false,
        createdAt,
        archivedAt
      });
      if (!knownIds.has(habit.id)) {
        knownIds.add(habit.id);
        habits.push(habit);
      }
    } catch {
      // Ignore malformed local browser records while retaining the recoverable history.
    }
  }

  const activeHabitIds = habits.filter((habit) => habit.active && habit.archivedAt === null).map((habit) => habit.id);
  const activeHabitIdSet = new Set(activeHabitIds);
  const entries = isPlainObject(source.entries)
    ? Object.entries(source.entries)
      .filter(([date, completions]) => isValidLegacyDate(date) && isPlainObject(completions))
      .sort(([leftDate], [rightDate]) => leftDate.localeCompare(rightDate))
      .map(([date, completions]) => normalizeHabitEntry({
        date,
        completedHabitIds: Object.entries(completions)
          .filter(([id, completed]) => activeHabitIdSet.has(id) && Boolean(completed))
          .map(([id]) => id),
        activeHabitIds
      }))
    : [];

  return { habits, entries };
}

function requirePlainObject(value, label) {
  if (!isPlainObject(value)) {
    throw badRequest(`${label} must be a plain object.`);
  }
}

function isPlainObject(value) {
  return Boolean(value)
    && typeof value === "object"
    && !Array.isArray(value)
    && Object.getPrototypeOf(value) === Object.prototype;
}

function requiredString(value, label, maximumLength) {
  if (typeof value !== "string" || !value.trim() || value.length > maximumLength) {
    throw badRequest(`${label} must be a nonempty string up to ${maximumLength} characters.`);
  }
  return value;
}

function requiredBoolean(value, label) {
  if (typeof value !== "boolean") throw badRequest(`${label} must be true or false.`);
  return value;
}

function requiredTimestamp(value, label) {
  if (!isValidTimestamp(value)) throw badRequest(`${label} must be a valid ISO timestamp.`);
  return value;
}

function optionalTimestamp(value, label) {
  if (value === null) return null;
  return requiredTimestamp(value, label);
}

function requiredDate(value) {
  if (typeof value !== "string" || !/^\d{4}-\d{2}-\d{2}$/.test(value) || !isValidTimestamp(`${value}T00:00:00Z`)) {
    throw badRequest("Habit entry date must be a valid YYYY-MM-DD date.");
  }
  return value;
}

function uniqueIds(values, label) {
  if (!Array.isArray(values)) throw badRequest(`${label} must be an array.`);
  if (values.length > MAX_IDS_PER_ENTRY) throw badRequest(`${label} cannot contain more than 1,000 IDs.`);

  const ids = [];
  const seen = new Set();
  for (const value of values) {
    const id = requiredString(value, label.slice(0, -1), MAX_ID_LENGTH);
    if (!seen.has(id)) {
      seen.add(id);
      ids.push(id);
    }
  }
  return ids;
}

function xpForEntry(entry, knownIds) {
  const activeIds = entry.activeHabitIds.filter((id) => knownIds.has(id));
  const activeIdSet = new Set(activeIds);
  const completedIds = entry.completedHabitIds.filter((id) => activeIdSet.has(id));
  const completionXP = completedIds.length * 25;
  const fullBoard = entry.activeHabitIds.length > 0
    && activeIds.length === entry.activeHabitIds.length
    && completedIds.length === entry.activeHabitIds.length;
  return completionXP + (fullBoard ? 25 : 0);
}

function uniqueEntriesByDate(entries) {
  const byDate = new Map();
  for (const entry of entries) {
    if (!byDate.has(entry.date)) byDate.set(entry.date, entry);
  }
  return [...byDate.values()];
}

function previousDate(date) {
  return shiftDate(date, -1);
}

function nextDate(date) {
  return shiftDate(date, 1);
}

function shiftDate(date, offset) {
  const cursor = new Date(`${date}T00:00:00.000Z`);
  cursor.setUTCDate(cursor.getUTCDate() + offset);
  return cursor.toISOString().slice(0, 10);
}

function isValidLegacyDate(value) {
  try {
    requiredDate(value);
    return true;
  } catch {
    return false;
  }
}

function rankForLevel(level) {
  if (level <= 4) return "Newcomer";
  if (level <= 9) return "Steady Pathfinder";
  if (level <= 14) return "Guild Keeper";
  return "Master of Rhythm";
}

function badRequest(message) {
  return Object.assign(new Error(message), { statusCode: 400 });
}
