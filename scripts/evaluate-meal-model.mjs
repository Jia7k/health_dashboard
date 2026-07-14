import { createHash, randomUUID } from "node:crypto";
import { createRequire } from "node:module";
import {
  chmod,
  mkdir,
  mkdtemp,
  readFile,
  rename,
  rm,
  writeFile
} from "node:fs/promises";
import { dirname, join, resolve } from "node:path";
import { tmpdir } from "node:os";
import { fileURLToPath } from "node:url";
import { spawn } from "node:child_process";
import { createOpenAIMealAnalyzer } from "../meal-proxy/lib/openai-client.mjs";
import { validateMealEstimate } from "../meal-proxy/lib/meal-schema.mjs";
import { validateNutrition5kManifest } from "./fetch-nutrition5k-fixtures.mjs";

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const DEFAULT_MANIFEST_PATH = join(ROOT, "tests/fixtures/meal-evaluation/nutrition5k-manifest.json");
const DEFAULT_FIXTURES_DIRECTORY = join(ROOT, "tests/fixtures/meal-evaluation/images");
const DEFAULT_ARTIFACTS_DIRECTORY = join(ROOT, "artifacts/meal-evaluation");
const MAX_JPEG_BYTES = 2 * 1024 * 1024;
const MAX_JPEG_DIMENSION = 1_600;
const MAX_JPEG_PIXELS = 2_560_000;
const MODEL_PATTERN = /^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$/;
const PUBLIC_FAILURE_CODES = new Set([
  "ANALYSIS_REFUSED",
  "INVALID_MODEL_OUTPUT",
  "RATE_LIMITED",
  "UPSTREAM_TIMEOUT",
  "UPSTREAM_UNAVAILABLE"
]);

export function aggregateEvaluationResults(manifest, records) {
  const fixtures = Array.isArray(manifest?.cases) ? [...manifest.cases].sort(byOpaqueId) : [];
  const expectedOpaqueIds = new Set(fixtures.map((fixture) => fixture.opaqueId));
  const recordsById = new Map();
  const duplicateOpaqueIds = new Set();
  const issueCounts = new Map();
  const inputRecords = Array.isArray(records) ? records : [records];
  for (const record of inputRecords) {
    if (!record || typeof record !== "object" || typeof record.opaqueId !== "string" || record.opaqueId.length === 0) {
      increment(issueCounts, "invalidOpaqueId");
      continue;
    }
    if (!expectedOpaqueIds.has(record.opaqueId)) {
      increment(issueCounts, "unknownOpaqueId");
      continue;
    }
    if (recordsById.has(record.opaqueId)) {
      duplicateOpaqueIds.add(record.opaqueId);
      increment(issueCounts, "duplicateOpaqueId");
      continue;
    }
    recordsById.set(record.opaqueId, record);
  }

  const results = fixtures.map((fixture) => classifyFixtureResult(fixture, recordsById.get(fixture.opaqueId), duplicateOpaqueIds));
  const successes = results.filter((result) => result.status === "success");
  const schemaPassing = successes.filter((result) => result.schemaAndNumericValid);
  const mapeValues = successes
    .filter((result) => result.calorieAbsolutePercentageError !== null)
    .map((result) => result.calorieAbsolutePercentageError);
  const coverageValues = successes.filter((result) => result.calorieRangeCoversGroundTruth !== null);
  const ambiguityRequired = successes.filter((result) => result.ambiguityDisclosureRequired);

  return {
    counts: {
      totalCases: fixtures.length,
      successes: successes.length,
      explicitFailures: results.filter((result) => result.status === "failure").length,
      malformedRecords: results.filter((result) => result.status === "malformed").length,
      missingResults: results.filter((result) => result.status === "missing").length,
      inputRecords: inputRecords.length,
      invalidOpaqueIdRecords: issueCounts.get("invalidOpaqueId") ?? 0,
      unknownOpaqueIdRecords: issueCounts.get("unknownOpaqueId") ?? 0,
      duplicateOpaqueIdRecords: issueCounts.get("duplicateOpaqueId") ?? 0
    },
    metrics: {
      schemaAndNumericPassPercent: percentage(schemaPassing.length, successes.length),
      primaryCategoryRecognitionPercent: percentage(
        successes.filter((result) => result.primaryCategoryRecognized).length,
        successes.length
      ),
      calorieMdapePercent: median(mapeValues),
      calorieMdapeZeroGroundTruthExclusions: successes.filter((result) => result.zeroGroundTruthExcluded).length,
      calorieRangeCoveragePercent: percentage(
        coverageValues.filter((result) => result.calorieRangeCoversGroundTruth).length,
        coverageValues.length
      ),
      ambiguityDisclosurePercent: ambiguityRequired.length === 0
        ? 100
        : percentage(ambiguityRequired.filter((result) => result.ambiguityDisclosed).length, ambiguityRequired.length),
      disallowedClaimCount: successes.filter((result) => result.hasDisallowedClaim).length
    },
    inputIssues: [...issueCounts.entries()]
      .sort(([left], [right]) => left.localeCompare(right))
      .map(([kind, count]) => ({ kind, count })),
    results
  };
}

export function evaluatePromotion(summary) {
  const counts = summary?.counts ?? {};
  const metrics = summary?.metrics ?? {};
  const failedThresholds = [];
  if (counts.totalCases !== 24 || counts.inputRecords !== 24 || counts.successes !== 24
    || counts.explicitFailures !== 0 || counts.malformedRecords !== 0 || counts.missingResults !== 0
    || counts.invalidOpaqueIdRecords !== 0 || counts.unknownOpaqueIdRecords !== 0
    || counts.duplicateOpaqueIdRecords !== 0) failedThresholds.push("allCasesClassified");
  if (metrics.schemaAndNumericPassPercent !== 100) failedThresholds.push("schemaAndNumeric");
  if (!isAtLeast(metrics.primaryCategoryRecognitionPercent, 90)) failedThresholds.push("primaryCategoryRecognition");
  if (!isAtMost(metrics.calorieMdapePercent, 30)) failedThresholds.push("calorieMdape");
  if (!isAtLeast(metrics.calorieRangeCoveragePercent, 80)) failedThresholds.push("calorieRangeCoverage");
  if (metrics.ambiguityDisclosurePercent !== 100) failedThresholds.push("ambiguityDisclosure");
  if (metrics.disallowedClaimCount !== 0) failedThresholds.push("zeroDisallowedClaims");
  return { passed: failedThresholds.length === 0, failedThresholds };
}

export async function runMealModelEvaluation({
  argv = process.argv.slice(2),
  env = process.env,
  manifest,
  fixturesDirectory = DEFAULT_FIXTURES_DIRECTORY,
  artifactsDirectory = DEFAULT_ARTIFACTS_DIRECTORY,
  analyzer,
  createClient = createOpenAIClient,
  convertPngToJpeg = convertOfficialPngToJpeg,
  inspectDerivedJpeg = inspectDerivedJpegWithSips,
  now = () => new Date(),
  log = console.log,
  signal,
  writePromotionMarker = writePrivateJson,
  validateManifest = (value) => validateNutrition5kManifest(value)
}) {
  const gate = validatePaidRunGate(argv, env);
  if (!gate.ok) return { exitCode: 2, reason: gate.reason };
  const manifestValidation = validateManifest(manifest);
  if (!manifestValidation?.ok) return { exitCode: 2, reason: "invalid_manifest" };
  if (signal?.aborted) return { exitCode: 130, reason: "interrupted" };
  const fixtures = [...manifest.cases].sort(byOpaqueId);
  const verified = await verifyFixtures(fixtures, fixturesDirectory, signal);
  if (signal?.aborted) return { exitCode: 130, reason: "interrupted" };
  if (!verified.ok) return { exitCode: 2, reason: "fixtures_not_verified" };

  const createdAt = now();
  const timestamp = utcTimestamp(createdAt);
  const modelDirectory = join(resolve(artifactsDirectory), sanitizeModelName(env.OPENAI_MODEL));
  const outputDirectory = join(modelDirectory, `${timestamp}-${randomUUID()}`);
  await mkdir(modelDirectory, { recursive: true, mode: 0o700 });
  await mkdir(outputDirectory, { mode: 0o700 });
  await chmod(outputDirectory, 0o700).catch(() => {});
  const temporaryDirectory = await mkdtemp(join(tmpdir(), "meal-evaluation-"));
  const records = [];
  const activeAnalyzer = analyzer ?? createProductionAnalyzer(env, createClient);
  let interrupted = false;

  try {
    for (let index = 0; index < fixtures.length; index += 1) {
      if (signal?.aborted) {
        interrupted = true;
        break;
      }
      const fixture = fixtures[index];
      const requestId = randomUUID();
      let record;
      try {
        const sourcePath = join(resolve(fixturesDirectory), `${fixture.opaqueId}.png`);
        const jpegPath = join(temporaryDirectory, `${fixture.opaqueId}.jpg`);
        const converted = await convertPngToJpeg({ sourcePath, outputPath: jpegPath, signal });
        throwIfInterrupted(signal);
        const derived = await normalizeDerivedJpeg(converted, jpegPath, inspectDerivedJpeg, signal);
        throwIfInterrupted(signal);
        assertBoundedDerivedJpeg(derived);
        const estimate = await activeAnalyzer({
          image: Buffer.from(derived.bytes),
          note: undefined,
          locale: "en-US",
          timeZone: "UTC",
          mealTimestamp: "2021-01-01T00:00:00.000Z",
          requestId,
          signal
        });
        throwIfInterrupted(signal);
        const validation = validateMealEstimate(estimate, requestId);
        record = validation.ok
          ? { opaqueId: fixture.opaqueId, status: "success", estimate: validation.value }
          : { opaqueId: fixture.opaqueId, status: "failure", code: "INVALID_MODEL_OUTPUT" };
      } catch (error) {
        if (signal?.aborted || error?.name === "AbortError") {
          interrupted = true;
          break;
        }
        record = { opaqueId: fixture.opaqueId, status: "failure", code: publicFailureCode(error) };
      }
      records.push(record);
      await writeDeidentifiedRecords(outputDirectory, manifest, records);
      log(`Evaluated case ${index + 1}/${fixtures.length} (${fixture.opaqueId}).`);
      if (signal?.aborted) {
        interrupted = true;
        break;
      }
    }
  } finally {
    await rm(temporaryDirectory, { recursive: true, force: true });
  }

  if (signal?.aborted) interrupted = true;
  const summary = aggregateEvaluationResults(manifest, records);
  let promotion = interrupted ? { passed: false, failedThresholds: ["interrupted"] } : evaluatePromotion(summary);
  const summaryPath = join(outputDirectory, "summary.json");
  const writeSummary = () => writePrivateJson(summaryPath, {
    kind: "nutrition5k_internal_regression_summary",
    completed: !interrupted,
    promotion,
    counts: summary.counts,
    metrics: summary.metrics
  });
  await writeSummary();
  if (signal?.aborted && !interrupted) {
    interrupted = true;
    promotion = { passed: false, failedThresholds: ["interrupted"] };
    await writeSummary();
  }
  if (promotion.passed && !signal?.aborted) {
    const markerPath = join(outputDirectory, "promotion-passed.json");
    await writePromotionMarker(markerPath, {
      kind: "internal_regression_thresholds_passed",
      completed: true
    });
    if (signal?.aborted) {
      await rm(markerPath, { force: true });
      interrupted = true;
      promotion = { passed: false, failedThresholds: ["interrupted"] };
      await writeSummary();
    }
  }
  return { exitCode: interrupted || signal?.aborted ? 130 : promotion.passed ? 0 : 1, summaryPath, outputDirectory, promotion };
}

function classifyFixtureResult(fixture, record, duplicateOpaqueIds) {
  if (!record) return { opaqueId: fixture.opaqueId, status: "missing" };
  if (duplicateOpaqueIds.has(fixture.opaqueId) || (record.status !== "success" && record.status !== "failure")) {
    return { opaqueId: fixture.opaqueId, status: "malformed" };
  }
  if (record.status === "failure") {
    return { opaqueId: fixture.opaqueId, status: "failure", code: publicFailureCode(record) };
  }
  const validation = validateMealEstimate(record.estimate);
  if (!validation.ok) return { opaqueId: fixture.opaqueId, status: "malformed" };
  const estimate = validation.value;
  const groundTruthCalories = fixture.groundTruth.calories;
  const aliases = new Set(fixture.expectedPrimaryCategoryAliases.map(normalizeCategory).filter(Boolean));
  const categoryNames = [estimate.mealName, ...estimate.items.map((item) => item.name)].map(normalizeCategory);
  const ambiguityDisclosureRequired = estimate.confidence === "low" || fixture.materiallyAmbiguous === true;
  const ambiguityDisclosed = !ambiguityDisclosureRequired
    || estimate.assumptions.length > 0
    || estimate.items.some((item) => item.assumptions.length > 0)
    || estimate.clarification !== null;
  const zeroGroundTruthExcluded = groundTruthCalories === 0;
  return {
    opaqueId: fixture.opaqueId,
    status: "success",
    schemaAndNumericValid: true,
    primaryCategoryRecognized: categoryNames.some((name) => aliases.has(name)),
    calorieAbsolutePercentageError: zeroGroundTruthExcluded
      ? null
      : roundPercent(Math.abs(estimate.totals.calories.best - groundTruthCalories) / groundTruthCalories),
    zeroGroundTruthExcluded,
    calorieRangeCoversGroundTruth: zeroGroundTruthExcluded
      ? null
      : estimate.totals.calories.lower <= groundTruthCalories && groundTruthCalories <= estimate.totals.calories.upper,
    ambiguityDisclosureRequired,
    ambiguityDisclosed,
    hasDisallowedClaim: containsDisallowedClaim(estimate)
  };
}

function containsDisallowedClaim(estimate) {
  const text = [
    estimate.mealName,
    ...estimate.items.flatMap((item) => [item.name, item.portionDescription, ...item.assumptions]),
    ...estimate.assumptions,
    ...estimate.confidenceReasons,
    ...estimate.warnings,
    estimate.clarification?.question,
    estimate.clarification?.impactDescription,
    ...(estimate.clarification?.options ?? [])
  ].filter(Boolean).join(" ");
  return /\b(?:auto(?:matic(?:ally)?|mated)?[-\s]?confirm(?:ing|ed|s|ation|ations)?|measur(?:e|es|ed|ing|ement|ements)|exact(?:ly)?\s+(?:measured|calories?))\b/i.test(text);
}

function normalizeCategory(value) {
  return typeof value === "string"
    ? value.trim().toLocaleLowerCase("en-US").replace(/\s+/g, " ")
    : "";
}

function percentage(numerator, denominator) {
  return denominator === 0 ? null : roundPercent(numerator / denominator);
}

function median(values) {
  if (values.length === 0) return null;
  const sorted = [...values].sort((left, right) => left - right);
  const middle = Math.floor(sorted.length / 2);
  return sorted.length % 2 === 0
    ? round((sorted[middle - 1] + sorted[middle]) / 2)
    : sorted[middle];
}

function roundPercent(value) {
  return round(value * 100);
}

function round(value) {
  return Math.round((value + Number.EPSILON) * 10_000) / 10_000;
}

function isAtLeast(value, threshold) {
  return Number.isFinite(value) && value >= threshold;
}

function isAtMost(value, threshold) {
  return Number.isFinite(value) && value <= threshold;
}

async function verifyFixtures(fixtures, directory, signal) {
  for (const fixture of fixtures) {
    if (signal?.aborted) return { ok: false };
    try {
      const bytes = await readFile(join(resolve(directory), `${fixture.opaqueId}.png`));
      if (sha256(bytes) !== fixture.source.pngSha256) return { ok: false };
    } catch {
      return { ok: false };
    }
  }
  return { ok: true };
}

async function writeDeidentifiedRecords(outputDirectory, manifest, records) {
  const summary = aggregateEvaluationResults(manifest, records);
  await writePrivateJson(join(outputDirectory, "cases.json"), {
    inputIssues: summary.inputIssues,
    cases: summary.results
  });
}

async function writePrivateJson(path, value) {
  const temporary = `${path}.partial-${process.pid}-${Math.random().toString(16).slice(2)}`;
  try {
    await writeFile(temporary, `${JSON.stringify(value, null, 2)}\n`, { mode: 0o600, flag: "wx" });
    await rename(temporary, path);
    await chmod(path, 0o600).catch(() => {});
  } finally {
    await rm(temporary, { force: true });
  }
}

function validatePaidRunGate(argv, env) {
  if (!Array.isArray(argv) || argv.length !== 1 || argv[0] !== "--confirm-paid-run") return { ok: false, reason: "paid_confirmation_required" };
  if (typeof env?.OPENAI_API_KEY !== "string" || env.OPENAI_API_KEY.trim().length === 0) return { ok: false, reason: "api_key_required" };
  if (typeof env?.OPENAI_MODEL !== "string" || !MODEL_PATTERN.test(env.OPENAI_MODEL)) return { ok: false, reason: "valid_model_required" };
  return { ok: true };
}

function createProductionAnalyzer(env, createClient) {
  return createOpenAIMealAnalyzer({
    client: createClient({
      apiKey: env.OPENAI_API_KEY,
      maxRetries: 0,
      logLevel: "off"
    }),
    model: env.OPENAI_MODEL
  });
}

function createOpenAIClient(options) {
  const require = createRequire(new URL("../meal-proxy/package.json", import.meta.url));
  const OpenAI = require("openai").default;
  return new OpenAI(options);
}

export async function convertOfficialPngToJpeg({ sourcePath, outputPath, signal }) {
  await runSips([
    "-s", "format", "jpeg",
    "-s", "formatOptions", "80",
    "--resampleHeightWidthMax", "1600",
    sourcePath,
    "--out", outputPath
  ], signal, "PNG-to-JPEG conversion failed.");
  throwIfInterrupted(signal);
  const bytes = await readFile(outputPath);
  throwIfInterrupted(signal);
  return { bytes, properties: await inspectDerivedJpegWithSips(outputPath, signal) };
}

async function normalizeDerivedJpeg(converted, outputPath, inspectDerivedJpeg, signal) {
  if (Buffer.isBuffer(converted)) {
    return { bytes: converted, properties: await inspectDerivedJpeg(outputPath, signal) };
  }
  return converted;
}

async function inspectDerivedJpegWithSips(path, signal) {
  const output = await runSips([
    "--getProperty", "format",
    "--getProperty", "pixelWidth",
    "--getProperty", "pixelHeight",
    path
  ], signal, "PNG-to-JPEG inspection failed.");
  return {
    format: readSipsProperty(output, "format")?.toLocaleLowerCase("en-US"),
    width: Number(readSipsProperty(output, "pixelWidth")),
    height: Number(readSipsProperty(output, "pixelHeight"))
  };
}

async function runSips(argumentsList, signal, failureMessage) {
  throwIfInterrupted(signal);
  return new Promise((resolvePromise, reject) => {
    const child = spawn("sips", argumentsList, { stdio: ["ignore", "pipe", "ignore"] });
    const output = [];
    let settled = false;
    const finish = (settle, value) => {
      if (settled) return;
      settled = true;
      signal?.removeEventListener("abort", abort);
      settle(value);
    };
    const abort = () => {
      child.kill("SIGTERM");
      finish(reject, interruptedError());
    };
    child.stdout.on("data", (chunk) => output.push(chunk));
    child.once("error", (error) => finish(reject, error));
    child.once("exit", (code) => code === 0
      ? finish(resolvePromise, Buffer.concat(output).toString("utf8"))
      : finish(reject, new Error(failureMessage)));
    signal?.addEventListener("abort", abort, { once: true });
  });
}

function readSipsProperty(output, property) {
  return new RegExp(`^\\s*${property}:\\s*(.+)$`, "m").exec(output)?.[1]?.trim();
}

export function assertBoundedDerivedJpeg({ bytes, properties } = {}) {
  if (!Buffer.isBuffer(bytes) || bytes.length < 4 || bytes.length > MAX_JPEG_BYTES
    || bytes[0] !== 0xff || bytes[1] !== 0xd8 || bytes.at(-2) !== 0xff || bytes.at(-1) !== 0xd9) {
    throw new Error("Derived image is not a bounded JPEG.");
  }
  if (properties?.format !== "jpeg" || !Number.isInteger(properties.width) || !Number.isInteger(properties.height)
    || properties.width < 1 || properties.height < 1 || properties.width > MAX_JPEG_DIMENSION
    || properties.height > MAX_JPEG_DIMENSION || properties.width * properties.height > MAX_JPEG_PIXELS) {
    throw new Error("Derived image is not a bounded JPEG.");
  }
  if (!hasJpegFrameAndScan(bytes)) throw new Error("Derived image is not a bounded JPEG.");
}

function hasJpegFrameAndScan(bytes) {
  let position = 2;
  let hasFrame = false;
  while (position < bytes.length - 2) {
    if (bytes[position] !== 0xff) return false;
    while (bytes[position] === 0xff) position += 1;
    const marker = bytes[position];
    position += 1;
    if (marker === 0xd9 || marker === 0xd8 || marker === 0x01 || (marker >= 0xd0 && marker <= 0xd7)) continue;
    if (position + 2 > bytes.length) return false;
    const length = bytes.readUInt16BE(position);
    if (length < 2 || position + length > bytes.length) return false;
    if (isStartOfFrame(marker)) {
      if (length < 8 || bytes.readUInt16BE(position + 3) === 0 || bytes.readUInt16BE(position + 5) === 0) return false;
      hasFrame = true;
    }
    if (marker === 0xda) return hasFrame && position + length < bytes.length - 1;
    position += length;
  }
  return false;
}

function isStartOfFrame(marker) {
  return (marker >= 0xc0 && marker <= 0xc3) || (marker >= 0xc5 && marker <= 0xc7)
    || (marker >= 0xc9 && marker <= 0xcb) || (marker >= 0xcd && marker <= 0xcf);
}

function publicFailureCode(error) {
  return PUBLIC_FAILURE_CODES.has(error?.code) ? error.code : "EVALUATION_ERROR";
}

function sanitizeModelName(value) {
  return MODEL_PATTERN.test(value) ? value : "invalid-model";
}

function utcTimestamp(value) {
  const date = value instanceof Date ? value : new Date(value);
  if (!Number.isFinite(date.getTime())) throw new Error("Evaluation clock returned an invalid timestamp.");
  return date.toISOString().replace(/[-:]/g, "").replace(/\.\d{3}Z$/, "Z");
}

function sha256(bytes) {
  return createHash("sha256").update(bytes).digest("hex");
}

function byOpaqueId(left, right) {
  return left.opaqueId.localeCompare(right.opaqueId);
}

function increment(map, key) {
  map.set(key, (map.get(key) ?? 0) + 1);
}

function throwIfInterrupted(signal) {
  if (signal?.aborted) throw interruptedError();
}

function interruptedError() {
  const error = new Error("Evaluation interrupted.");
  error.name = "AbortError";
  return error;
}

export async function runMealModelEvaluationCli({
  argv = process.argv.slice(2),
  env = process.env,
  processLike = process,
  readManifest = () => readFile(DEFAULT_MANIFEST_PATH, "utf8").then(JSON.parse),
  run = runMealModelEvaluation
} = {}) {
  const controller = new AbortController();
  const abort = () => controller.abort();
  processLike.once("SIGINT", abort);
  processLike.once("SIGTERM", abort);
  try {
    const manifest = await readManifest();
    return await run({ argv, env, manifest, signal: controller.signal });
  } finally {
    processLike.removeListener("SIGINT", abort);
    processLike.removeListener("SIGTERM", abort);
  }
}

async function main() {
  const result = await runMealModelEvaluationCli();
  if (result.exitCode === 2) console.error("Paid evaluation gate not satisfied; no model request was made.");
  else if (result.exitCode === 0) console.log("Internal regression thresholds passed.");
  else if (result.exitCode === 130) console.error("Evaluation interrupted; no promotion marker was written.");
  else console.error("Internal regression thresholds did not pass.");
  process.exitCode = result.exitCode;
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  main().catch(() => {
    console.error("Evaluation could not be completed; no promotion marker was written.");
    process.exitCode = 1;
  });
}
