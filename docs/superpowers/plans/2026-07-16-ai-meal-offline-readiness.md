# AI Meal Offline Readiness Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make the existing Good Day Guild photo-analysis code safe to connect to OpenAI and deploy to Vercel later without requiring credentials or paid calls now.

**Architecture:** Keep the stricter meal schema as the post-response validation boundary, but derive a separate schema containing only the JSON Schema subset accepted by OpenAI Structured Outputs. Configure the single Vercel function so its platform lifetime exceeds the analyzer’s 45-second timeout and client cancellation reaches the existing abort path.

**Tech Stack:** Node.js 24, OpenAI JavaScript SDK, OpenAI Responses API Structured Outputs, Vercel Functions, Node test runner.

## Global Constraints

- Never make an OpenAI API call while executing this plan.
- Never add or request an API key, bearer token, endpoint, account identifier, photo, or personal nutrition value.
- Keep `mealEstimateJsonSchema` as the strict local validation schema.
- The OpenAI request must use a separately exported schema without `$id`, `minLength`, `maxLength`, or `uniqueItems`.
- Keep all object fields required and every object closed with `additionalProperties: false`.
- Keep the analyzer timeout at 45 seconds.
- Configure only `api/meal-estimate.mjs` with `maxDuration: 60` and `supportsCancellation: true`.
- Preserve the existing single production route and security headers.

---

### Task 1: Derive an OpenAI-Compatible Structured Output Schema

**Files:**
- Modify: `meal-proxy/lib/meal-schema.mjs`
- Modify: `meal-proxy/lib/openai-client.mjs`
- Modify: `tests/meal-analysis-schema.test.mjs`
- Modify: `tests/meal-proxy.test.mjs`

**Interfaces:**
- Consumes: `mealEstimateJsonSchema`, the strict Ajv validator, and `buildRequestBody` through the public analyzer behavior.
- Produces: `mealEstimateOpenAIJsonSchema`, a deep-cloned schema with only the unsupported, nonessential keywords removed.

- [ ] **Step 1: Write the failing schema-subset test**

Import `mealEstimateOpenAIJsonSchema` in `tests/meal-analysis-schema.test.mjs` and add:

```js
test("exports a separate OpenAI schema without unsupported keywords", () => {
  const forbidden = new Set(["$id", "minLength", "maxLength", "uniqueItems"]);
  const visit = (value) => {
    if (Array.isArray(value)) {
      value.forEach(visit);
      return;
    }
    if (value === null || typeof value !== "object") return;
    for (const [key, child] of Object.entries(value)) {
      assert.equal(forbidden.has(key), false, `unsupported OpenAI schema keyword: ${key}`);
      visit(child);
    }
  };

  assert.notStrictEqual(mealEstimateOpenAIJsonSchema, mealEstimateJsonSchema);
  assert.equal(mealEstimateOpenAIJsonSchema.additionalProperties, false);
  assert.deepEqual(
    mealEstimateOpenAIJsonSchema.required,
    mealEstimateJsonSchema.required
  );
  visit(mealEstimateOpenAIJsonSchema);
});
```

- [ ] **Step 2: Update the outbound-request assertion and verify RED**

Import `mealEstimateOpenAIJsonSchema` in `tests/meal-proxy.test.mjs` and change the expected outbound schema from `mealEstimateJsonSchema` to `mealEstimateOpenAIJsonSchema`.

Run:

```bash
node --test tests/meal-analysis-schema.test.mjs tests/meal-proxy.test.mjs
```

Expected: FAIL because `mealEstimateOpenAIJsonSchema` is not exported.

- [ ] **Step 3: Implement the minimal schema derivation**

In `meal-proxy/lib/meal-schema.mjs`, after `mealEstimateJsonSchema`, add:

```js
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
```

In `meal-proxy/lib/openai-client.mjs`, import `mealEstimateOpenAIJsonSchema` and send it as `text.format.schema`. Continue validating returned data with `validateMealEstimate`.

- [ ] **Step 4: Verify GREEN and the strict local boundary**

Run:

```bash
node --test tests/meal-analysis-schema.test.mjs tests/meal-proxy.test.mjs
npm test
```

Expected: the focused tests pass and all 312 Node tests pass. Existing duplicate-option and string-boundary cases must remain rejected by the local validator.

- [ ] **Step 5: Commit**

```bash
git add \
  meal-proxy/lib/meal-schema.mjs \
  meal-proxy/lib/openai-client.mjs \
  tests/meal-analysis-schema.test.mjs \
  tests/meal-proxy.test.mjs
git commit -m "fix: make meal schema OpenAI compatible"
```

---

### Task 2: Align the Vercel Runtime with the Analyzer Deadline

**Files:**
- Modify: `meal-proxy/vercel.json`
- Modify: `tests/meal-proxy-deployment.test.mjs`

**Interfaces:**
- Consumes: the existing 45-second analyzer timeout and request-abort listener.
- Produces: an exact per-function Vercel configuration for a 60-second lifetime with cancellation enabled.

- [ ] **Step 1: Write the failing deployment assertion**

In the deployment configuration test, change the top-level key expectation and add the exact function assertion:

```js
assert.deepEqual(Object.keys(vercel).sort(), ["$schema", "functions", "headers"]);
assert.deepEqual(vercel.functions, {
  "api/meal-estimate.mjs": {
    maxDuration: 60,
    supportsCancellation: true
  }
});
```

- [ ] **Step 2: Verify RED**

Run:

```bash
node --test tests/meal-proxy-deployment.test.mjs
```

Expected: FAIL because `meal-proxy/vercel.json` has no `functions` object.

- [ ] **Step 3: Add the exact Vercel function configuration**

Add this top-level object to `meal-proxy/vercel.json`:

```json
"functions": {
  "api/meal-estimate.mjs": {
    "maxDuration": 60,
    "supportsCancellation": true
  }
}
```

Keep the existing `$schema` and route-scoped `headers` unchanged.

- [ ] **Step 4: Verify GREEN and the complete offline suite**

Run:

```bash
node --test tests/meal-proxy-deployment.test.mjs
npm test
git diff --check
```

Expected: the focused deployment test passes, all Node tests pass, and `git diff --check` prints nothing.

- [ ] **Step 5: Commit**

```bash
git add meal-proxy/vercel.json tests/meal-proxy-deployment.test.mjs
git commit -m "fix: align meal proxy runtime limits"
```

---

### Task 3: Reverify the Ready-but-Unconfigured App

**Files:**
- Read: `ios-health-sync/MealCaptureView.swift`
- Read: `ios-health-sync/AISettingsView.swift`
- Read: `ios-health-sync/MealReviewView.swift`

**Interfaces:**
- Consumes: the completed iOS feature, the hardened proxy source, and local fixture analyzers.
- Produces: fresh, non-paid verification evidence only.

- [ ] **Step 1: Run all source and native unit tests**

```bash
npm test
xcodebuild test \
  -project ios-health-sync/HabitHealthSync.xcodeproj \
  -scheme HabitHealthSync \
  -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro' \
  -only-testing:HabitHealthSyncTests
```

Expected: all Node and native unit tests pass.

- [ ] **Step 2: Run the offline meal capture UI tests serially**

```bash
xcodebuild test \
  -project ios-health-sync/HabitHealthSync.xcodeproj \
  -scheme HabitHealthSync \
  -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro' \
  -parallel-testing-enabled NO \
  -only-testing:HabitHealthSyncUITests/MealCaptureSmokeTests/testTodayLogMealOffersAllCaptureSourcesAndManualEntry \
  -only-testing:HabitHealthSyncUITests/MealCaptureSmokeTests/testStructuredReviewShowsEveryEstimateFieldRecalculatesAndConfirmsOnce
```

Expected: both fixture-backed UI tests pass without network access.

- [ ] **Step 3: Verify tracked source and configuration**

```bash
git diff --check
plutil -lint \
  ios-health-sync/Info.plist \
  ios-health-sync/HabitHealthSync.entitlements \
  ios-health-sync/HabitHealthSync.xcodeproj/project.pbxproj
```

Expected: no whitespace errors and all three files report `OK`.

