import OpenAI from "openai";
import { createMealEstimateHandler } from "../lib/handler.mjs";
import {
  createOpenAIMealAnalyzer,
  DEFAULT_OPENAI_MODEL
} from "../lib/openai-client.mjs";

async function unavailableAnalyzer() {
  const error = new Error("Production analyzer is not installed.");
  error.code = "UPSTREAM_UNAVAILABLE";
  throw error;
}

export function createMealEstimateApiHandler({
  env = process.env,
  client,
  createClient = createOpenAIClient,
  logger = console,
  now = Date.now
} = {}) {
  const apiKey = configuredValue(env.OPENAI_API_KEY);
  const model = configuredValue(env.OPENAI_MODEL) ?? DEFAULT_OPENAI_MODEL;
  const analyze = apiKey === undefined
    ? unavailableAnalyzer
    : createOpenAIMealAnalyzer({
      client: client ?? createClient({
        apiKey,
        maxRetries: 0,
        logLevel: "off"
      }),
      model
    });

  return createMealEstimateHandler({
    env,
    analyze,
    logger,
    now,
    modelIdentifier: apiKey === undefined ? "unavailable" : model
  });
}

function createOpenAIClient(options) {
  return new OpenAI(options);
}

function configuredValue(value) {
  if (typeof value !== "string") return undefined;
  const trimmed = value.trim();
  return trimmed.length > 0 ? trimmed : undefined;
}

const handler = createMealEstimateApiHandler();

export default handler;
