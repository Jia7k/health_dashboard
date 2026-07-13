const ACCEPTED_FIELDS = new Set([
  "note",
  "locale",
  "timeZone",
  "mealTimestamp",
  "requestId"
]);
const REQUIRED_FIELDS = ["locale", "timeZone", "mealTimestamp", "requestId"];
const UUID_PATTERN = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const ISO_TIMESTAMP_PATTERN = /^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2}):(\d{2})(?:\.\d{1,9})?(?:Z|[+-](\d{2}):(\d{2}))$/;

export function requestError(code = "INVALID_REQUEST") {
  const error = new Error(code);
  error.code = code;
  return error;
}

export function isAcceptedTextField(name) {
  return ACCEPTED_FIELDS.has(name);
}

export function validateMealRequestFields(fields) {
  if (REQUIRED_FIELDS.some((name) => typeof fields[name] !== "string")) {
    throw requestError();
  }

  const note = fields.note ?? "";
  if (typeof note !== "string" || Array.from(note).length > 500) {
    throw requestError();
  }
  if (!isValidLocale(fields.locale)
    || !isValidTimeZone(fields.timeZone)
    || !isValidIsoTimestamp(fields.mealTimestamp)
    || !UUID_PATTERN.test(fields.requestId)) {
    throw requestError();
  }

  return {
    note,
    locale: fields.locale,
    timeZone: fields.timeZone,
    mealTimestamp: fields.mealTimestamp,
    requestId: fields.requestId
  };
}

function isValidLocale(locale) {
  try {
    new Intl.Locale(locale);
    return true;
  } catch {
    return false;
  }
}

function isValidTimeZone(timeZone) {
  try {
    new Intl.DateTimeFormat("en", { timeZone });
    return true;
  } catch {
    return false;
  }
}

function isValidIsoTimestamp(value) {
  const match = ISO_TIMESTAMP_PATTERN.exec(value);
  if (!match || !Number.isFinite(Date.parse(value))) return false;

  const [, year, month, day, hour, minute, second, offsetHour, offsetMinute] = match;
  const yearNumber = Number(year);
  const monthNumber = Number(month);
  const dayNumber = Number(day);
  const validDay = monthNumber >= 1
    && monthNumber <= 12
    && dayNumber >= 1
    && dayNumber <= new Date(Date.UTC(yearNumber, monthNumber, 0)).getUTCDate();
  const validTime = Number(hour) <= 23 && Number(minute) <= 59 && Number(second) <= 59;
  const validOffset = offsetHour === undefined
    || (Number(offsetHour) <= 23 && Number(offsetMinute) <= 59);
  return validDay && validTime && validOffset;
}
