import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { mkdir, mkdtemp, readFile, rm, stat, writeFile } from "node:fs/promises";
import { createHash, randomUUID } from "node:crypto";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { Readable } from "node:stream";
import {
  MEAL_ESTIMATE_SCHEMA_VERSION,
  mealEstimateJsonSchema,
  recalculateMealTotals,
  validateMealEstimate
} from "../meal-proxy/lib/meal-schema.mjs";
import {
  aggregateEvaluationResults,
  evaluatePromotion,
  runMealModelEvaluation
} from "../scripts/evaluate-meal-model.mjs";
import {
  fetchNutrition5kFixtures,
  validateNutrition5kManifest
} from "../scripts/fetch-nutrition5k-fixtures.mjs";

const REQUEST_ID = "6f14d0fe-3c0e-4a22-bac2-a79ce17d4311";

function validEstimate() {
  return {
    schemaVersion: MEAL_ESTIMATE_SCHEMA_VERSION,
    requestId: REQUEST_ID,
    mealName: "Chicken rice lunch",
    items: [
      item({
        name: "Chicken rice",
        calories: { lower: 350, best: 420, upper: 500 },
        proteinGrams: 30,
        carbohydrateGrams: 42,
        fatGrams: 14,
        fibreGrams: 2
      }),
      item({
        name: "Cucumber and sauce",
        calories: { lower: 170, best: 220, upper: 280 },
        proteinGrams: 6,
        carbohydrateGrams: 14,
        fatGrams: 12,
        fibreGrams: 3
      })
    ],
    totals: {
      calories: { lower: 520, best: 640, upper: 780 },
      proteinGrams: 36,
      carbohydrateGrams: 56,
      fatGrams: 26,
      fibreGrams: 5
    },
    confidence: "medium",
    confidenceReasons: ["Portion size is estimated from the photo."],
    assumptions: ["Rice portion is a standard serving."],
    clarification: null,
    warnings: []
  };
}

function item(overrides = {}) {
  return {
    name: "Food item",
    portionDescription: "One serving",
    calories: { lower: 100, best: 120, upper: 140 },
    proteinGrams: 10,
    carbohydrateGrams: 12,
    fatGrams: 4,
    fibreGrams: 2,
    assumptions: [],
    ...overrides
  };
}

test("exports schema version 1 and a closed JSON Schema", () => {
  assert.equal(MEAL_ESTIMATE_SCHEMA_VERSION, 1);
  assert.equal(mealEstimateJsonSchema.additionalProperties, false);
  assert.equal(mealEstimateJsonSchema.properties.totals.additionalProperties, false);
  assert.equal(mealEstimateJsonSchema.properties.items.items.additionalProperties, false);
});

test("accepts the valid estimate and preserves its request identity", () => {
  const result = validateMealEstimate(validEstimate(), REQUEST_ID);

  assert.equal(result.ok, true);
  assert.equal(result.value.requestId, REQUEST_ID);
});

test("rejects inverted calorie ranges", () => {
  const value = validEstimate();
  value.items[0].calories = { lower: 500, best: 400, upper: 600 };
  assert.equal(validateMealEstimate(value).ok, false);
});

test("recalculates totals from item values", () => {
  const value = validEstimate();
  value.totals.calories = { lower: 500, best: 9_999, upper: 10_000 };
  const result = validateMealEstimate(value);
  assert.equal(result.ok, true);
  assert.equal(result.value.totals.calories.best, 640);
});

test("rejects an inverted supplied total calorie range", () => {
  const value = validEstimate();
  value.totals.calories = { lower: 500, best: 400, upper: 600 };

  assert.equal(validateMealEstimate(value).ok, false);
});

test("recalculates every calorie bound and macro total", () => {
  const total = recalculateMealTotals(validEstimate().items);

  assert.deepEqual(total, {
    calories: { lower: 520, best: 640, upper: 780 },
    proteinGrams: 36,
    carbohydrateGrams: 56,
    fatGrams: 26,
    fibreGrams: 5
  });
});

test("accepts the item count boundaries", () => {
  for (const itemCount of [1, 30]) {
    const value = validEstimate();
    value.items = Array.from({ length: itemCount }, (_, index) => item({
      name: `Item ${index + 1}`,
      calories: { lower: 1, best: 1, upper: 1 }
    }));
    value.totals = recalculateMealTotals(value.items);
    assert.equal(validateMealEstimate(value, REQUEST_ID).ok, true, `item count ${itemCount}`);
  }
});

test("accepts the item calorie boundaries", () => {
  const value = validEstimate();
  value.items[0].calories = { lower: 0, best: 1, upper: 5_000 };
  value.totals = recalculateMealTotals(value.items);

  assert.equal(validateMealEstimate(value, REQUEST_ID).ok, true);
});

test("rejects item counts and calories outside their boundaries", () => {
  const noItems = validEstimate();
  noItems.items = [];

  const tooManyItems = validEstimate();
  tooManyItems.items = Array.from({ length: 31 }, () => item());

  const tooManyCalories = validEstimate();
  tooManyCalories.items[0].calories.upper = 5_001;

  for (const value of [noItems, tooManyItems, tooManyCalories]) {
    assert.equal(validateMealEstimate(value, REQUEST_ID).ok, false);
  }
});

test("accepts the meal calorie boundaries and rejects out-of-range totals", () => {
  for (const caloriesBest of [1, 10_000]) {
    const value = validEstimate();
    value.totals.calories = { lower: 1, best: caloriesBest, upper: 10_000 };
    assert.equal(validateMealEstimate(value, REQUEST_ID).ok, true, `meal calories ${caloriesBest}`);
  }

  const value = validEstimate();
  value.totals.calories.upper = 10_001;
  assert.equal(validateMealEstimate(value, REQUEST_ID).ok, false);
});

test("rejects estimates whose recalculated totals exceed meal bounds", () => {
  const value = validEstimate();
  value.items = Array.from({ length: 3 }, () => item({
    calories: { lower: 5_000, best: 5_000, upper: 5_000 },
    proteinGrams: 1_000,
    carbohydrateGrams: 1_000,
    fatGrams: 1_000,
    fibreGrams: 1_000
  }));
  value.totals = {
    calories: { lower: 10_000, best: 10_000, upper: 10_000 },
    proteinGrams: 1_000,
    carbohydrateGrams: 1_000,
    fatGrams: 1_000,
    fibreGrams: 1_000
  };

  assert.equal(validateMealEstimate(value, REQUEST_ID).ok, false);
});

test("accepts macro boundaries and rejects values outside them", () => {
  for (const macroValue of [0, 1_000]) {
    const value = validEstimate();
    value.items[0].proteinGrams = macroValue;
    value.items[0].carbohydrateGrams = macroValue;
    value.items[0].fatGrams = macroValue;
    value.items[0].fibreGrams = macroValue;
    value.items[1].proteinGrams = 0;
    value.items[1].carbohydrateGrams = 0;
    value.items[1].fatGrams = 0;
    value.items[1].fibreGrams = 0;
    value.totals = recalculateMealTotals(value.items);
    assert.equal(validateMealEstimate(value, REQUEST_ID).ok, true, `macro ${macroValue}`);
  }

  const value = validEstimate();
  value.items[0].proteinGrams = 1_001;
  assert.equal(validateMealEstimate(value, REQUEST_ID).ok, false);
});

test("rejects non-finite values and negative numbers", () => {
  for (const invalidValue of [Number.NaN, Number.POSITIVE_INFINITY, -1]) {
    const value = validEstimate();
    value.items[0].proteinGrams = invalidValue;
    assert.equal(validateMealEstimate(value, REQUEST_ID).ok, false, String(invalidValue));
  }
});

test("rejects unknown confidence values, extra properties, and missing properties", () => {
  const unknownConfidence = validEstimate();
  unknownConfidence.confidence = "certain";

  const extraProperty = validEstimate();
  extraProperty.items[0].source = "model";

  const missingProperty = validEstimate();
  delete missingProperty.items[0].portionDescription;

  for (const value of [unknownConfidence, extraProperty, missingProperty]) {
    assert.equal(validateMealEstimate(value, REQUEST_ID).ok, false);
  }
});

test("rejects a best estimate outside its range", () => {
  const value = validEstimate();
  value.items[0].calories = { lower: 100, best: 200, upper: 150 };
  assert.equal(validateMealEstimate(value, REQUEST_ID).ok, false);
});

test("requires a nullable clarification with two through four fixed options", () => {
  for (const optionCount of [2, 4]) {
    const value = validEstimate();
    value.clarification = clarification(optionCount);
    assert.equal(validateMealEstimate(value, REQUEST_ID).ok, true, `option count ${optionCount}`);
  }

  for (const optionCount of [1, 5]) {
    const value = validEstimate();
    value.clarification = clarification(optionCount);
    assert.equal(validateMealEstimate(value, REQUEST_ID).ok, false, `option count ${optionCount}`);
  }
});

test("rejects request and schema version mismatches", () => {
  const mismatchedRequest = validEstimate();
  mismatchedRequest.requestId = "a031f606-8967-4ff6-af92-a7aaf8a4e3b5";

  const mismatchedSchema = validEstimate();
  mismatchedSchema.schemaVersion = MEAL_ESTIMATE_SCHEMA_VERSION + 1;

  assert.equal(validateMealEstimate(mismatchedRequest, REQUEST_ID).ok, false);
  assert.equal(validateMealEstimate(mismatchedSchema, REQUEST_ID).ok, false);
});

test("adds a macro-energy mismatch warning without changing nutrition", () => {
  const value = validEstimate();
  value.items[0].calories = { lower: 1_000, best: 1_000, upper: 1_000 };
  value.items[0].proteinGrams = 1;
  value.items[0].carbohydrateGrams = 1;
  value.items[0].fatGrams = 1;
  value.items[0].fibreGrams = 0;
  value.totals = recalculateMealTotals(value.items);

  const result = validateMealEstimate(value, REQUEST_ID);
  assert.equal(result.ok, true);
  assert.equal(result.value.totals.calories.best, 1_220);
  assert.deepEqual(result.value.warnings, ["macroEnergyMismatch"]);
});

test("matches the shared iOS/proxy validation boundary fixtures", () => {
  const fixture = JSON.parse(readFileSync(
    new URL("./fixtures/meal-analysis-parity.json", import.meta.url),
    "utf8"
  ));
  assert.equal(fixture.schemaVersion, MEAL_ESTIMATE_SCHEMA_VERSION);

  for (const parityCase of fixture.cases) {
    const value = applyParityMutation(validEstimate(), parityCase.mutation);
    const result = validateMealEstimate(value, REQUEST_ID);
    assert.equal(result.ok, parityCase.expectedValid, parityCase.id);
    if (result.ok && parityCase.expectedWarningCount !== undefined) {
      assert.equal(result.value.warnings.length, parityCase.expectedWarningCount, parityCase.id);
    }
  }
});

test("aggregates official evaluation results deterministically with zero-calorie exclusions", () => {
  const manifest = syntheticManifest(4);
  manifest.cases[0].groundTruth.calories = 100;
  manifest.cases[1].groundTruth.calories = 200;
  manifest.cases[2].groundTruth.calories = 0;
  const records = [
    syntheticSuccess(manifest.cases[1], { calories: { lower: 160, best: 170, upper: 210 } }),
    syntheticFailure(manifest.cases[3], "INVALID_MODEL_OUTPUT"),
    syntheticSuccess(manifest.cases[0], { calories: { lower: 100, best: 130, upper: 140 } }),
    syntheticSuccess(manifest.cases[2], { calories: { lower: 10, best: 60, upper: 80 } })
  ];

  const first = aggregateEvaluationResults(manifest, records);
  const second = aggregateEvaluationResults(manifest, [...records].reverse());

  assert.deepEqual(first, second);
  assert.equal(first.counts.totalCases, 4);
  assert.equal(first.counts.successes, 3);
  assert.equal(first.counts.explicitFailures, 1);
  assert.equal(first.metrics.calorieMdapePercent, 22.5);
  assert.equal(first.metrics.calorieMdapeZeroGroundTruthExclusions, 1);
  assert.equal(first.metrics.calorieRangeCoveragePercent, 100);
  assert.equal(first.results[0].opaqueId, "n5k-01");
});

test("uses exact normalized aliases, production validation, ambiguity disclosure, and claim checks", () => {
  const manifest = syntheticManifest(4);
  const exact = syntheticSuccess(manifest.cases[0]);
  const substringOnly = syntheticSuccess(manifest.cases[1], {}, {
    mealName: "Chicken salad",
    itemName: "Chicken salad"
  });
  const ambiguous = syntheticSuccess(manifest.cases[2], {}, {
    mealName: "Chicken salad",
    confidence: "low",
    assumptions: [],
    clarification: null,
    itemName: "Chicken salad"
  });
  const claim = syntheticSuccess(manifest.cases[3], {}, {
    mealName: "Measured chicken meal",
    itemName: "Chicken salad"
  });
  const summary = aggregateEvaluationResults(manifest, [exact, substringOnly, ambiguous, claim]);

  assert.equal(summary.metrics.primaryCategoryRecognitionPercent, 25);
  assert.equal(summary.metrics.schemaAndNumericPassPercent, 100);
  assert.equal(summary.metrics.ambiguityDisclosurePercent, 0);
  assert.equal(summary.metrics.disallowedClaimCount, 1);
  assert.equal(summary.results.find((row) => row.opaqueId === "n5k-02").primaryCategoryRecognized, false);
  assert.equal(summary.results.find((row) => row.opaqueId === "n5k-04").hasDisallowedClaim, true);
});

test("classifies malformed, missing, and empty evaluation records without silent drops", () => {
  const manifest = syntheticManifest(3);
  const malformed = {
    opaqueId: manifest.cases[0].opaqueId,
    status: "success",
    estimate: null
  };
  const summary = aggregateEvaluationResults(manifest, [malformed]);

  assert.equal(summary.counts.totalCases, 3);
  assert.equal(summary.counts.successes, 0);
  assert.equal(summary.counts.malformedRecords, 1);
  assert.equal(summary.counts.missingResults, 2);
  assert.equal(summary.metrics.calorieMdapePercent, null);
  assert.equal(summary.metrics.calorieRangeCoveragePercent, null);
  assert.equal(summary.results.every((row) => row.status !== "dropped"), true);

  const promotion = evaluatePromotion(summary);
  assert.equal(promotion.passed, false);
  assert.deepEqual(promotion.failedThresholds.sort(), [
    "allCasesClassified",
    "calorieMdape",
    "calorieRangeCoverage",
    "primaryCategoryRecognition",
    "schemaAndNumeric"
  ]);
});

test("requires every inclusive promotion threshold and accepts exact boundaries", () => {
  const summary = {
    counts: { totalCases: 24, successes: 24, explicitFailures: 0, malformedRecords: 0, missingResults: 0 },
    metrics: {
      schemaAndNumericPassPercent: 100,
      primaryCategoryRecognitionPercent: 90,
      calorieMdapePercent: 30,
      calorieRangeCoveragePercent: 80,
      ambiguityDisclosurePercent: 100,
      disallowedClaimCount: 0
    }
  };
  assert.equal(evaluatePromotion(summary).passed, true);

  const failed = structuredClone(summary);
  failed.metrics.calorieMdapePercent = 30.001;
  assert.equal(evaluatePromotion(failed).passed, false);
});

test("committed Nutrition5k and Singapore manifests have exact attributed review coverage", async () => {
  const manifest = JSON.parse(await readFile(
    new URL("./fixtures/meal-evaluation/nutrition5k-manifest.json", import.meta.url),
    "utf8"
  ));
  const singapore = JSON.parse(await readFile(
    new URL("./fixtures/meal-evaluation/singapore-review.json", import.meta.url),
    "utf8"
  ));
  const validation = validateNutrition5kManifest(manifest);

  assert.deepEqual(validation, { ok: true, errors: [] });
  assert.equal(manifest.cases.length, 24);
  assert.equal(new Set(manifest.cases.map((fixture) => fixture.dishId)).size, 24);
  assert.deepEqual(
    manifest.cases.reduce((counts, fixture) => ({
      ...counts,
      [fixture.calorieQuartile]: (counts[fixture.calorieQuartile] ?? 0) + 1
    }), {}),
    { 1: 6, 2: 6, 3: 6, 4: 6 }
  );
  for (const fixture of manifest.cases) {
    assert.equal(fixture.split, "rgb_test");
    assert.match(fixture.source.objectPath, /^nutrition5k_dataset\/imagery\/realsense_overhead\/dish_\d+\/rgb\.png$/);
    assert.match(fixture.source.generation, /^\d+$/);
    assert.match(fixture.source.pngSha256, /^[a-f0-9]{64}$/);
    assert.equal(fixture.source.url.includes(`generation=${fixture.source.generation}`), true);
    assert.equal(fixture.expectedPrimaryCategoryAliases.length > 0, true);
  }
  assert.equal(singapore.cases.length, 8);
  assert.deepEqual(singapore.cases.map((review) => review.dish), [
    "mixed rice", "chicken rice", "laksa", "nasi lemak", "roti prata", "bak chor mee", "biryani", "fish soup"
  ]);
  assert.equal(singapore.cases.every((review) => review.qualitativeOnly === true), true);
});

test("fixture retrieval is license-gated, validates every redirect, and cleans partial downloads", async (t) => {
  const directory = await mkdtemp(join(tmpdir(), "nutrition5k-fetch-test-"));
  t.after(() => rm(directory, { recursive: true, force: true }));
  const bytes = Buffer.from("official-png-bytes");
  const manifest = syntheticManifest(1, bytes);
  const destination = join(directory, "images");
  let requests = 0;
  const transport = async () => {
    requests += 1;
    return responseFrom(bytes);
  };

  await assert.rejects(
    fetchNutrition5kFixtures({ manifest, destination, acceptLicense: false, transport, log() {}, allowTemporaryDestination: true, validateManifest: () => ({ ok: true }) }),
    /--accept-license/
  );
  assert.equal(requests, 0);

  await assert.rejects(
    fetchNutrition5kFixtures({
      manifest,
      destination,
      acceptLicense: true,
      transport: async () => responseFrom(null, 302, { location: "https://example.invalid/private.png" }),
      log() {},
      allowTemporaryDestination: true,
      validateManifest: () => ({ ok: true })
    }),
    /redirect/i
  );
  await assert.rejects(stat(join(destination, "n5k-01.png")));

  await assert.rejects(
    fetchNutrition5kFixtures({
      manifest,
      destination,
      acceptLicense: true,
      transport: async () => responseFrom(Buffer.from("tampered")),
      log() {},
      allowTemporaryDestination: true,
      validateManifest: () => ({ ok: true })
    }),
    /SHA-256/
  );
  await assert.rejects(stat(join(destination, "n5k-01.png")));

  const result = await fetchNutrition5kFixtures({ manifest, destination, acceptLicense: true, transport, log() {}, allowTemporaryDestination: true, validateManifest: () => ({ ok: true }) });
  assert.deepEqual(result, { downloaded: 1, verifiedExisting: 0 });
  assert.deepEqual(await readFile(join(destination, "n5k-01.png")), bytes);
  const skipped = await fetchNutrition5kFixtures({ manifest, destination, acceptLicense: true, transport, log() {}, allowTemporaryDestination: true, validateManifest: () => ({ ok: true }) });
  assert.deepEqual(skipped, { downloaded: 0, verifiedExisting: 1 });
  assert.equal(requests, 1);
});

test("paid evaluation gates before adapters, processes verified fixtures sequentially, and writes de-identified artifacts", async (t) => {
  const directory = await mkdtemp(join(tmpdir(), "nutrition5k-evaluation-test-"));
  t.after(() => rm(directory, { recursive: true, force: true }));
  const fixturesDirectory = join(directory, "images");
  const artifactsDirectory = join(directory, "artifacts");
  const sourceBytes = Buffer.from("source-png");
  const manifest = syntheticManifest(24, sourceBytes);
  for (const fixture of manifest.cases) fixture.expectedPrimaryCategoryAliases = ["private-meal-name"];
  await mkdir(fixturesDirectory, { recursive: true });
  await Promise.all(manifest.cases.map((fixture) => writeFile(
    join(fixturesDirectory, `${fixture.opaqueId}.png`), sourceBytes
  )));

  let calls = 0;
  const blocked = await runMealModelEvaluation({
    argv: [],
    env: { OPENAI_API_KEY: "unit-test-key", OPENAI_MODEL: "test-model" },
    manifest,
    fixturesDirectory,
    artifactsDirectory,
    analyzer: async () => { calls += 1; },
    convertPngToJpeg: async () => Buffer.from([0xff, 0xd8, 0xff, 0xd9]),
    log() {},
    validateManifest: () => ({ ok: true })
  });
  assert.equal(blocked.exitCode, 2);
  assert.equal(calls, 0);

  let inFlight = 0;
  let maxInFlight = 0;
  const logs = [];
  const completed = await runMealModelEvaluation({
    argv: ["--confirm-paid-run"],
    env: { OPENAI_API_KEY: "unit-test-key", OPENAI_MODEL: "test-model" },
    manifest,
    fixturesDirectory,
    artifactsDirectory,
    analyzer: async ({ requestId }) => {
      inFlight += 1;
      maxInFlight = Math.max(maxInFlight, inFlight);
      await new Promise((resolve) => setTimeout(resolve, 1));
      inFlight -= 1;
      return evaluationEstimate(requestId, "PRIVATE-MEAL-NAME");
    },
    convertPngToJpeg: async () => Buffer.from([0xff, 0xd8, 0xff, 0xd9]),
    now: () => new Date("2026-07-14T00:00:00.000Z"),
    log(message) { logs.push(message); },
    validateManifest: () => ({ ok: true })
  });

  assert.equal(completed.exitCode, 0);
  assert.equal(maxInFlight, 1);
  assert.equal(logs.some((message) => /PRIVATE-MEAL-NAME|source-png|unit-test-key/.test(message)), false);
  const artifact = await readFile(completed.summaryPath, "utf8");
  assert.equal(/PRIVATE-MEAL-NAME|source-png|unit-test-key/.test(artifact), false);
  assert.equal((await stat(completed.summaryPath)).mode & 0o077, 0);
});

function applyParityMutation(value, mutation) {
  switch (mutation) {
    case "none":
      break;
    case "whitespaceMealName":
      value.mealName = " \n\t";
      break;
    case "whitespaceConfidenceReason":
      value.confidenceReasons = ["   "];
      break;
    case "duplicateClarificationOptions":
      value.clarification = {
        question: "Which portion?",
        impactDescription: "Portion changes the estimate.",
        options: ["Standard", "Standard"]
      };
      break;
    case "derivedWarningAtLimit":
      applyMismatch(value);
      value.warnings = Array.from({ length: 19 }, (_, index) => `warning-${index}`);
      break;
    case "derivedWarningOverLimit":
      applyMismatch(value);
      value.warnings = Array.from({ length: 20 }, (_, index) => `warning-${index}`);
      break;
    default:
      throw new Error(`Unknown parity mutation: ${mutation}`);
  }
  return value;
}

function applyMismatch(value) {
  value.items = [item({
    calories: { lower: 1_000, best: 1_000, upper: 1_000 },
    proteinGrams: 1,
    carbohydrateGrams: 1,
    fatGrams: 1,
    fibreGrams: 0
  })];
  value.totals = recalculateMealTotals(value.items);
}

function clarification(optionCount) {
  return {
    question: "Which rice portion is closest?",
    impactDescription: "Rice amount has the largest effect on calories.",
    options: Array.from({ length: optionCount }, (_, index) => `Option ${index + 1}`)
  };
}

function syntheticManifest(count, sourceBytes = Buffer.from("fixture")) {
  const pngSha256 = createHash("sha256").update(sourceBytes).digest("hex");
  return {
    schemaVersion: 1,
    cases: Array.from({ length: count }, (_, index) => {
      const ordinal = index + 1;
      const dishId = `dish_${String(1_700_000_000 + ordinal).padStart(10, "0")}`;
      const objectPath = `imagery/realsense_overhead/${dishId}/rgb.png`;
      return {
        opaqueId: `n5k-${String(ordinal).padStart(2, "0")}`,
        dishId,
        split: "rgb_test",
        calorieQuartile: Math.min(4, Math.floor(index / Math.max(1, count / 4)) + 1),
        groundTruth: { calories: 100, proteinGrams: 20, carbohydrateGrams: 30, fatGrams: 10 },
        ingredientCount: 1,
        expectedPrimaryCategoryAliases: ["chicken"],
        source: {
          objectPath,
          generation: "1623824477591866",
          url: `https://storage.googleapis.com/download/storage/v1/b/nutrition5k_dataset/o/${encodeURIComponent(objectPath)}?generation=1623824477591866&alt=media`,
          pngSha256
        }
      };
    })
  };
}

function syntheticSuccess(fixture, nutrition = {}, overrides = {}) {
  const estimate = evaluationEstimate(randomUUID(), overrides.mealName ?? "Chicken", nutrition, overrides);
  return { opaqueId: fixture.opaqueId, status: "success", estimate };
}

function syntheticFailure(fixture, code) {
  return { opaqueId: fixture.opaqueId, status: "failure", code };
}

function evaluationEstimate(requestId, mealName, nutrition = {}, overrides = {}) {
  const calories = nutrition.calories ?? { lower: 90, best: 100, upper: 110 };
  const itemName = overrides.itemName ?? "Chicken";
  const estimate = {
    schemaVersion: MEAL_ESTIMATE_SCHEMA_VERSION,
    requestId,
    mealName,
    items: [{
      name: itemName,
      portionDescription: "One serving",
      calories,
      proteinGrams: 20,
      carbohydrateGrams: 30,
      fatGrams: 10,
      fibreGrams: 3,
      assumptions: overrides.itemAssumptions ?? []
    }],
    totals: {
      calories,
      proteinGrams: 20,
      carbohydrateGrams: 30,
      fatGrams: 10,
      fibreGrams: 3
    },
    confidence: overrides.confidence ?? "medium",
    confidenceReasons: ["Visible serving size"],
    assumptions: overrides.assumptions ?? ["Portion estimated from the image"],
    clarification: overrides.clarification ?? null,
    warnings: overrides.warnings ?? []
  };
  return estimate;
}

function responseFrom(bytes, status = 200, headers = {}) {
  return {
    status,
    headers: new Headers(headers),
    body: bytes === null ? null : Readable.from([bytes])
  };
}
