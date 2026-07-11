const NO_DATA = "No data";

const numberFormatter = new Intl.NumberFormat("en-US", {
  maximumFractionDigits: 2
});

const dateFormatter = new Intl.DateTimeFormat("en-US", {
  timeZone: "UTC",
  month: "short",
  day: "numeric",
  year: "numeric"
});

export function formatDuration(minutes) {
  if (!Number.isFinite(minutes) || minutes < 0) return NO_DATA;

  const totalMinutes = Math.round(minutes);
  const hours = Math.floor(totalMinutes / 60);
  const remainder = totalMinutes % 60;
  return `${hours}h ${String(remainder).padStart(2, "0")}m`;
}

export function formatNumber(value) {
  if (!Number.isFinite(value)) return NO_DATA;
  return numberFormatter.format(value);
}

export function formatDateLabel(value) {
  if (typeof value !== "string") return NO_DATA;

  const match = value.match(/^(\d{4})-(\d{2})-(\d{2})$/);
  if (!match) return NO_DATA;

  const year = Number(match[1]);
  const month = Number(match[2]);
  const day = Number(match[3]);
  const date = new Date(Date.UTC(year, month - 1, day));
  if (
    date.getUTCFullYear() !== year
    || date.getUTCMonth() !== month - 1
    || date.getUTCDate() !== day
  ) {
    return NO_DATA;
  }

  return dateFormatter.format(date);
}

export function formatTimestampClock(value) {
  if (typeof value !== "string" || !Number.isFinite(Date.parse(value))) return "No data";
  const match = value.match(/T(\d{2}):(\d{2})(?::\d{2}(?:\.\d+)?)?(?:Z|[+-]\d{2}:?\d{2})$/);
  if (!match) return "No data";
  const hour = Number(match[1]);
  const minute = Number(match[2]);
  if (hour > 23 || minute > 59) return "No data";
  const period = hour < 12 ? "AM" : "PM";
  const displayHour = hour % 12 || 12;
  return `${displayHour}:${String(minute).padStart(2, "0")} ${period}`;
}

export function formatClockMinutes(value) {
  if (!Number.isFinite(value) || value < 0 || value >= 24 * 60) return NO_DATA;
  const wholeMinutes = Math.round(value) % (24 * 60);
  const hour = Math.floor(wholeMinutes / 60);
  const minute = wholeMinutes % 60;
  const period = hour < 12 ? "AM" : "PM";
  const displayHour = hour % 12 || 12;
  return `${displayHour}:${String(minute).padStart(2, "0")} ${period}`;
}

export function escapeText(value) {
  return String(value).replace(/[&<>"']/g, (character) => ({
    "&": "&amp;",
    "<": "&lt;",
    ">": "&gt;",
    "\"": "&quot;",
    "'": "&#039;"
  })[character]);
}
