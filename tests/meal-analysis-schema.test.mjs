import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import {
  MEAL_ESTIMATE_SCHEMA_VERSION,
  mealEstimateJsonSchema,
  recalculateMealTotals,
  validateMealEstimate
} from "../meal-proxy/lib/meal-schema.mjs";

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
