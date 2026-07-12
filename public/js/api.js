const FALLBACK_ERROR_MESSAGE = "Request failed.";
const NETWORK_ERROR_MESSAGE = "Unable to reach the server.";

export class ApiError extends Error {
  constructor(status, message = FALLBACK_ERROR_MESSAGE, { cause } = {}) {
    super(typeof message === "string" && message.trim() ? message : FALLBACK_ERROR_MESSAGE, { cause });
    this.name = "ApiError";
    this.status = Number.isFinite(status) ? status : 0;
  }
}

export async function request(path, {
  method = "GET",
  body,
  headers,
  signal
} = {}, {
  fetchImpl = globalThis.fetch
} = {}) {
  const requestHeaders = normalizedHeaders(headers, body !== undefined);
  const options = {
    method,
    headers: requestHeaders,
    signal
  };
  if (body !== undefined) options.body = JSON.stringify(body);

  let response;
  try {
    response = await fetchImpl(path, options);
  } catch (error) {
    if (error instanceof ApiError) throw error;
    throw new ApiError(0, NETWORK_ERROR_MESSAGE, { cause: error });
  }

  let text;
  try {
    text = await response.text();
  } catch (error) {
    throw new ApiError(0, NETWORK_ERROR_MESSAGE, { cause: error });
  }
  if (!response.ok) {
    const parsed = parseJson(text);
    const message = parsed.valid && isPlainObject(parsed.value) && typeof parsed.value.error === "string"
      ? parsed.value.error
      : FALLBACK_ERROR_MESSAGE;
    throw new ApiError(response.status, message);
  }

  if (response.status === 204 || !text) return undefined;

  const parsed = parseJson(text);
  if (!parsed.valid) throw new ApiError(response.status, "Invalid server response.");
  return parsed.value;
}

export function createApi({ fetchImpl } = {}) {
  const call = (path, options) => request(path, options, { fetchImpl });

  return {
    getDashboard(date, days = 60) {
      return call(`/api/dashboard?${new URLSearchParams({ date: String(date), days: String(days) })}`);
    },
    migrateBrowserState(payload) {
      return call("/api/migrations/browser-state", { method: "POST", body: payload });
    },
    setCompletion(date, habitId, completed) {
      return call(`/api/completions/${encodeURIComponent(date)}/${encodeURIComponent(habitId)}`, {
        method: "PUT",
        body: { completed }
      });
    },
    getHabits() {
      return call("/api/habits");
    },
    createHabit(input) {
      return call("/api/habits", { method: "POST", body: input });
    },
    updateHabit(id, patch) {
      return call(`/api/habits/${encodeURIComponent(id)}`, { method: "PATCH", body: patch });
    },
    getProfile() {
      return call("/api/profile");
    },
    updateProfile(patch) {
      return call("/api/profile", { method: "PATCH", body: patch });
    },
    getHealthSummary(days = 60) {
      return call(`/api/health/summary?${new URLSearchParams({ days: String(days) })}`);
    },
    getHealthAnalysis(days = 60) {
      return call(`/api/health/analysis?${new URLSearchParams({ days: String(days) })}`);
    },
    getExport() {
      return call("/api/export");
    },
    reset(input) {
      return call("/api/reset", { method: "POST", body: input });
    }
  };
}

export const api = createApi();

function normalizedHeaders(headers, hasBody) {
  const result = headers instanceof Headers ? Object.fromEntries(headers.entries()) : { ...headers };
  if (!hasHeader(result, "accept")) result.Accept = "application/json";
  if (hasBody && !hasHeader(result, "content-type")) result["Content-Type"] = "application/json";
  return result;
}

function hasHeader(headers, expected) {
  return Object.keys(headers).some((name) => name.toLowerCase() === expected);
}

function parseJson(text) {
  try {
    return { valid: true, value: JSON.parse(text) };
  } catch {
    return { valid: false };
  }
}

function isPlainObject(value) {
  return value !== null && typeof value === "object" && !Array.isArray(value);
}
