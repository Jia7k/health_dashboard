import Ajv from "ajv";

export const MEAL_ESTIMATE_SCHEMA_VERSION = 1;

const MAX_ITEMS = 30;
const MAX_ITEM_CALORIES = 5_000;
const MAX_MEAL_CALORIES = 10_000;
const MAX_MACRO_GRAMS = 1_000;
const UUID_PATTERN = "^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$";

const boundedString = (maxLength) => ({
  type: "string",
  minLength: 1,
  maxLength,
  pattern: "\\S"
});

const calorieRangeSchema = (maximum) => ({
  type: "object",
  additionalProperties: false,
  required: ["lower", "best", "upper"],
  properties: {
    lower: { type: "integer", minimum: 0, maximum },
    best: { type: "integer", minimum: 1, maximum },
    upper: { type: "integer", minimum: 1, maximum }
  }
});

const macroProperties = {
  proteinGrams: { type: "number", minimum: 0, maximum: MAX_MACRO_GRAMS },
  carbohydrateGrams: { type: "number", minimum: 0, maximum: MAX_MACRO_GRAMS },
  fatGrams: { type: "number", minimum: 0, maximum: MAX_MACRO_GRAMS },
  fibreGrams: { type: "number", minimum: 0, maximum: MAX_MACRO_GRAMS }
};

const itemSchema = {
  type: "object",
  additionalProperties: false,
  required: [
    "name",
    "portionDescription",
    "calories",
    "proteinGrams",
    "carbohydrateGrams",
    "fatGrams",
    "fibreGrams",
    "assumptions"
  ],
  properties: {
    name: boundedString(200),
    portionDescription: boundedString(500),
    calories: calorieRangeSchema(MAX_ITEM_CALORIES),
    ...macroProperties,
    assumptions: {
      type: "array",
      maxItems: 20,
      items: boundedString(500)
    }
  }
};

const totalsSchema = {
  type: "object",
  additionalProperties: false,
  required: ["calories", "proteinGrams", "carbohydrateGrams", "fatGrams", "fibreGrams"],
  properties: {
    calories: calorieRangeSchema(MAX_MEAL_CALORIES),
    ...macroProperties
  }
};

const clarificationSchema = {
  type: "object",
  additionalProperties: false,
  required: ["question", "impactDescription", "options"],
  properties: {
    question: boundedString(500),
    impactDescription: boundedString(500),
    options: {
      type: "array",
      minItems: 2,
      maxItems: 4,
      uniqueItems: true,
      items: boundedString(200)
    }
  }
};

export const mealEstimateJsonSchema = {
  $id: "https://habit-health.example/schemas/meal-estimate-v1.json",
  type: "object",
  additionalProperties: false,
  required: [
    "schemaVersion",
    "requestId",
    "mealName",
    "items",
    "totals",
    "confidence",
    "confidenceReasons",
    "assumptions",
    "clarification",
    "warnings"
  ],
  properties: {
    schemaVersion: { const: MEAL_ESTIMATE_SCHEMA_VERSION },
    requestId: { type: "string", pattern: UUID_PATTERN },
    mealName: boundedString(200),
    items: {
      type: "array",
      minItems: 1,
      maxItems: MAX_ITEMS,
      items: itemSchema
    },
    totals: totalsSchema,
    confidence: { enum: ["high", "medium", "low"] },
    confidenceReasons: {
      type: "array",
      minItems: 1,
      maxItems: 20,
      items: boundedString(500)
    },
    assumptions: {
      type: "array",
      maxItems: 20,
      items: boundedString(500)
    },
    clarification: {
      anyOf: [{ type: "null" }, clarificationSchema]
    },
    warnings: {
      type: "array",
      maxItems: 20,
      items: boundedString(100)
    }
  }
};

const OPENAI_UNSUPPORTED_SCHEMA_KEYWORDS = new Set([
  "$id",
  "minLength",
  "maxLength",
  "uniqueItems"
]);

export const mealEstimateOpenAIJsonSchema = stripUnsupportedOpenAIKeywords(
  mealEstimateJsonSchema
);

function stripUnsupportedOpenAIKeywords(value) {
  if (Array.isArray(value)) {
    return value.map(stripUnsupportedOpenAIKeywords);
  }
  if (value === null || typeof value !== "object") {
    return value;
  }
  return Object.fromEntries(
    Object.entries(value)
      .filter(([key]) => !OPENAI_UNSUPPORTED_SCHEMA_KEYWORDS.has(key))
      .map(([key, child]) => [key, stripUnsupportedOpenAIKeywords(child)])
  );
}

const ajv = new Ajv({ allErrors: true, strict: true });
const validateSchema = ajv.compile(mealEstimateJsonSchema);

export function recalculateMealTotals(items) {
  return items.reduce((totals, item) => ({
    calories: {
      lower: totals.calories.lower + item.calories.lower,
      best: totals.calories.best + item.calories.best,
      upper: totals.calories.upper + item.calories.upper
    },
    proteinGrams: totals.proteinGrams + item.proteinGrams,
    carbohydrateGrams: totals.carbohydrateGrams + item.carbohydrateGrams,
    fatGrams: totals.fatGrams + item.fatGrams,
    fibreGrams: totals.fibreGrams + item.fibreGrams
  }), {
    calories: { lower: 0, best: 0, upper: 0 },
    proteinGrams: 0,
    carbohydrateGrams: 0,
    fatGrams: 0,
    fibreGrams: 0
  });
}

export function validateMealEstimate(candidate, expectedRequestId) {
  if (!validateSchema(candidate)) {
    return { ok: false, errors: validateSchema.errors };
  }

  if (expectedRequestId !== undefined && candidate.requestId !== expectedRequestId) {
    return { ok: false, errors: [{ message: "requestId does not match the request" }] };
  }

  if (!candidate.items.every(hasOrderedCalories)) {
    return { ok: false, errors: [{ message: "item calorie ranges must be ordered" }] };
  }

  if (!hasOrderedCalories(candidate.totals)) {
    return { ok: false, errors: [{ message: "meal calorie range must be ordered" }] };
  }

  const value = structuredClone(candidate);
  value.totals = recalculateMealTotals(value.items);
  if (!hasBoundedTotals(value.totals)) {
    return { ok: false, errors: [{ message: "recalculated totals exceed meal bounds" }] };
  }
  if (hasMacroEnergyMismatch(value.totals) && !value.warnings.includes("macroEnergyMismatch")) {
    value.warnings.push("macroEnergyMismatch");
  }

  if (!validateSchema(value)) {
    return { ok: false, errors: validateSchema.errors };
  }

  return { ok: true, value };
}

function hasOrderedCalories(value) {
  const { lower, best, upper } = value.calories;
  return lower <= best && best <= upper;
}

function hasBoundedTotals(totals) {
  const { lower, best, upper } = totals.calories;
  return lower >= 0
    && lower <= MAX_MEAL_CALORIES
    && best >= 1
    && best <= MAX_MEAL_CALORIES
    && upper >= 1
    && upper <= MAX_MEAL_CALORIES
    && totals.proteinGrams <= MAX_MACRO_GRAMS
    && totals.carbohydrateGrams <= MAX_MACRO_GRAMS
    && totals.fatGrams <= MAX_MACRO_GRAMS
    && totals.fibreGrams <= MAX_MACRO_GRAMS;
}

function hasMacroEnergyMismatch(totals) {
  const macroEnergy = (4 * totals.proteinGrams)
    + (4 * totals.carbohydrateGrams)
    + (9 * totals.fatGrams);
  return Math.abs(totals.calories.best - macroEnergy) / totals.calories.best > 0.35;
}
