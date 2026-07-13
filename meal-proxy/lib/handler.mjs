import { randomUUID } from "node:crypto";
import { isAuthorizedBearer } from "./auth.mjs";
import { MEAL_ESTIMATE_SCHEMA_VERSION } from "./meal-schema.mjs";
import { parseMealMultipart } from "./multipart.mjs";
import { logMealRequest } from "./safe-logger.mjs";

const ERROR_DEFINITIONS = Object.freeze({
  AUTH_REQUIRED: [401, "Authentication is required."],
  METHOD_NOT_ALLOWED: [405, "The request method is not allowed."],
  INVALID_CONTENT_TYPE: [415, "The request content type is not supported."],
  INVALID_REQUEST: [400, "The meal request could not be processed."],
  REQUEST_TOO_LARGE: [413, "The meal request is too large."],
  RATE_LIMITED: [429, "Meal analysis is temporarily rate limited."],
  ANALYSIS_REFUSED: [422, "The meal image could not be analyzed."],
  UPSTREAM_TIMEOUT: [504, "The meal analysis service timed out."],
  UPSTREAM_UNAVAILABLE: [503, "The meal analysis service is unavailable."],
  INVALID_MODEL_OUTPUT: [502, "The meal analysis result could not be processed."],
  INTERNAL_ERROR: [500, "The meal request could not be completed."]
});

export function createMealEstimateHandler({
  env = {},
  analyze,
  logger,
  now = Date.now,
  modelIdentifier = configuredModelIdentifier(env)
}) {
  return async function mealEstimateHandler(req, res) {
    const startedAt = Number(now());
    let requestId = randomUUID();
    let image = null;
    let status = 500;
    let responseBytes = 0;

    setNoStore(res);
    try {
      if (req.method !== "POST") {
        res.setHeader("Allow", "POST");
        ({ status, responseBytes } = sendError(res, "METHOD_NOT_ALLOWED"));
        return;
      }
      if (!isAuthorizedBearer(req.headers?.authorization, env.APP_ACCESS_TOKEN)) {
        ({ status, responseBytes } = sendError(res, "AUTH_REQUIRED"));
        return;
      }
      if (!isMultipartContentType(req.headers?.["content-type"])) {
        ({ status, responseBytes } = sendError(res, "INVALID_CONTENT_TYPE"));
        return;
      }

      const input = await parseMealMultipart(req);
      image = input.image;
      requestId = input.requestId;
      if (typeof analyze !== "function") {
        const error = new Error("Analyzer unavailable");
        error.code = "UPSTREAM_UNAVAILABLE";
        throw error;
      }
      const result = await analyze(input);
      ({ status, responseBytes } = sendJson(res, 200, result));
    } catch (error) {
      const code = Object.hasOwn(ERROR_DEFINITIONS, error?.code)
        ? error.code
        : "INTERNAL_ERROR";
      ({ status, responseBytes } = sendError(res, code, error?.retryAfterSeconds));
    } finally {
      if (image) image.fill(0);
      const finishedAt = Number(now());
      const elapsed = Number.isFinite(startedAt) && Number.isFinite(finishedAt)
        ? Math.max(0, Math.round(finishedAt - startedAt))
        : 0;
      logMealRequest(logger, {
        requestId,
        status,
        latencyMs: elapsed,
        responseBytes,
        modelIdentifier
      });
    }
  };
}

function configuredModelIdentifier(env) {
  return typeof env.OPENAI_MODEL === "string" && env.OPENAI_MODEL.length > 0
    ? env.OPENAI_MODEL
    : "unavailable";
}

function isMultipartContentType(contentType) {
  return typeof contentType === "string" && /^multipart\/form-data(?:\s*;|$)/i.test(contentType);
}

function setNoStore(res) {
  res.setHeader("Cache-Control", "no-store");
}

function sendError(res, code, retryAfterSeconds) {
  const [status, message] = ERROR_DEFINITIONS[code];
  const error = { code, message };
  if (code === "RATE_LIMITED"
    && Number.isInteger(retryAfterSeconds)
    && retryAfterSeconds >= 1
    && retryAfterSeconds <= 3_600) {
    error.retryAfterSeconds = retryAfterSeconds;
  }
  return sendJson(res, status, { schemaVersion: MEAL_ESTIMATE_SCHEMA_VERSION, error });
}

function sendJson(res, status, payload) {
  const body = JSON.stringify(payload);
  res.statusCode = status;
  res.setHeader("Content-Type", "application/json; charset=utf-8");
  res.end(body);
  return { status, responseBytes: Buffer.byteLength(body) };
}
