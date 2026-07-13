import { createMealEstimateHandler } from "../lib/handler.mjs";

async function unavailableAnalyzer() {
  const error = new Error("Production analyzer is not installed.");
  error.code = "UPSTREAM_UNAVAILABLE";
  throw error;
}

const handler = createMealEstimateHandler({
  env: process.env,
  analyze: unavailableAnalyzer,
  logger: console,
  now: Date.now
});

export default handler;
