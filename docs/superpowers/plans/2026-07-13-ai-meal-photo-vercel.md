# AI Meal Photo and Vercel Proxy Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a private food-photo workflow that strips image metadata, obtains a bounded calorie and macronutrient estimate through a narrow Vercel proxy, requires structured user review, and saves the confirmed result through the local nutrition system from Plan 2.

**Architecture:** The iOS app owns capture, consent, local drafts, review, and confirmation. A separately deployable `meal-proxy` directory owns bearer authentication, multipart validation, the OpenAI Responses API call, strict result validation, and non-sensitive operational logging. The proxy is stateless and receives only one sanitized food JPEG plus meal-local context; it never receives HealthKit, profile, habit, diagnosis, or dashboard data.

**Tech Stack:** Swift 5, SwiftUI, SwiftData schema V3, PhotosUI, UIKit, ImageIO, Security/Keychain, XCTest/XCUITest, Node.js 22, Vercel Functions, OpenAI JavaScript SDK, Busboy, Ajv, Node test runner.

## Global Constraints

- Plan 3 of 4; it requires every Plan 1 and Plan 2 completion gate to pass.
- Manual entry from Plan 2 remains fully usable without AI consent, network access, Vercel, or an OpenAI account.
- Never place `OPENAI_API_KEY` in the iOS project, repository, build settings, app binary, screenshots, logs, or test fixtures.
- Send only a sanitized JPEG, optional note, locale, time zone, local meal timestamp, and request UUID.
- Never send HealthKit records, health scores, profile fields, date of birth, heart condition, habits, goals, prior meals, or the original photo asset.
- Require explicit, revocable consent before the first OpenAI request. Consent copy must name OpenAI processing and default abuse-monitoring retention of up to 30 days.
- Treat every model value as an editable estimate with a visible plausible range; never auto-confirm it or describe it as measured truth.
- Do not invent deterministic values when visual evidence is missing. Preserve uncertainty as assumptions, ranges, or one high-impact clarification.
- Keep one analysis request in flight at a time and preserve an editable local draft on timeout, refusal, malformed output, loss of connectivity, or app termination.
- The Vercel function is stateless: no database, Blob, object storage, file storage, conversation state, background mode, or server-side photo retention.
- Production photos and API-backed evaluation are excluded from automated CI.
- The deployed WAF rule is 10 requests per minute per IP for `/api/meal-estimate`.
- Continue all Plan 1 personal-baseline heart behavior and Plan 2 idempotent HealthKit meal reconciliation unchanged.

---

## File Structure

### Existing Files to Modify

- `.gitignore`: exclude proxy environment files, evaluation images/results, generated secrets, and local deployment state.
- `package.json`: include proxy unit tests in the root test command without making the dashboard depend on proxy packages.
- `ios-health-sync/NutritionDomain.swift`: add AI estimate provenance, confidence, assumptions, and clarification value types.
- `ios-health-sync/MealPersistence.swift`: add SwiftData schema V3 and persisted pending drafts.
- `ios-health-sync/AppPersistence.swift`: migrate V2 meals to V3 without changing confirmed nutrition values.
- `ios-health-sync/AppCoordinator.swift`: expose meal-capture presentation and refresh after confirmation.
- `ios-health-sync/RootTabView.swift`: connect the center action to photo, library, and manual entry choices.
- `ios-health-sync/TodayView.swift`: show pending-analysis state without adding it to Fuel totals.
- `ios-health-sync/MoreView.swift`: add AI privacy, consent, endpoint, and token controls.
- `ios-health-sync/Info.plist`: add the camera usage description.
- `ios-health-sync/HabitHealthSync.xcodeproj/project.pbxproj`: register new app, unit-test, and UI-test files.
- `ios-health-sync/README.md` and `README.md`: document consent, setup, estimation limits, and recovery.

### Files to Create

- `meal-proxy/package.json` and `meal-proxy/package-lock.json`: isolated Node runtime and pinned proxy dependencies.
- `meal-proxy/.env.example`: environment variable names with empty values and no secrets.
- `meal-proxy/vercel.json`: Node runtime, route, and deployment defaults that do not expose the web dashboard.
- `meal-proxy/api/meal-estimate.mjs`: Vercel HTTP adapter.
- `meal-proxy/lib/auth.mjs`: bearer parsing and constant-time comparison.
- `meal-proxy/lib/multipart.mjs`: bounded single-JPEG multipart parsing.
- `meal-proxy/lib/request-validation.mjs`: locale, time zone, timestamp, note, and UUID validation.
- `meal-proxy/lib/meal-schema.mjs`: versioned JSON Schema and semantic invariant checks.
- `meal-proxy/lib/openai-client.mjs`: Responses API adapter, prompt, timeout, and retry policy.
- `meal-proxy/lib/handler.mjs`: transport-independent request orchestration and stable public errors.
- `meal-proxy/lib/safe-logger.mjs`: allow-listed operational log fields.
- `meal-proxy/README.md`: Vercel project, environment, WAF, budget, rotation, and smoke-test instructions.
- `tests/meal-analysis-schema.test.mjs`: strict result and total-validation tests.
- `tests/meal-proxy.test.mjs`: authorization, HTTP, multipart, errors, logging, and mocked upstream tests.
- `tests/fixtures/meal-evaluation/nutrition5k-manifest.json`: fixed attributed dataset cases and expected metadata.
- `tests/fixtures/meal-evaluation/singapore-review.json`: eight named-dish ambiguity review cases.
- `scripts/fetch-nutrition5k-fixtures.mjs`: explicit local fixture download with SHA-256 verification.
- `scripts/evaluate-meal-model.mjs`: opt-in paid regression runner and summary writer.
- `ios-health-sync/KeychainStore.swift`: narrowly scoped secret storage.
- `ios-health-sync/MealAnalysisDomain.swift`: versioned request, result, confidence, and public error types.
- `ios-health-sync/MealAnalysisClient.swift`: configured HTTPS client with one-in-flight enforcement.
- `ios-health-sync/PhotoPreprocessor.swift`: orientation normalization, metadata removal, JPEG resizing, and size budget.
- `ios-health-sync/MealCaptureView.swift`: source chooser, camera wrapper, photo picker, note, and progress state.
- `ios-health-sync/AIConsentView.swift`: first-use disclosure and revocation controls.
- `ios-health-sync/MealReviewView.swift`: structured item, range, macro, assumption, and clarification editor.
- `ios-health-sync/AISettingsView.swift`: endpoint/token setup and connection validation.
- `ios-health-sync/HabitHealthSyncTests/MealAnalysisTests.swift`: domain, decoding, preprocessing, configuration, and draft tests.
- `ios-health-sync/HabitHealthSyncUITests/MealCaptureSmokeTests.swift`: consent, manual fallback, review, and confirmation UI tests.

## Stable Interfaces Produced by This Plan

```swift
struct MealAnalysisConfiguration: Sendable {
    static let service = "com.local.HabitHealthSync"
    static let account = "meal-proxy-token"

    let endpoint: URL
    private let keychain: any KeychainStoring

    init(endpoint: URL, keychain: any KeychainStoring = KeychainStore())
    func token() throws -> String
    func saveToken(_ token: String) throws
    func deleteToken() throws
}

struct MealAnalysisRequest: Equatable, Sendable {
    let requestId: UUID
    let jpegData: Data
    let note: String?
    let locale: String
    let timeZone: String
    let mealTimestamp: Date
}

enum EstimateConfidence: String, Codable, Sendable { case high, medium, low }

struct EstimatedMealItem: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    var name: String
    var portionDescription: String
    var nutrition: NutritionValues
    var assumptions: [String]
}

struct MealClarification: Codable, Equatable, Sendable {
    let question: String
    let impactDescription: String
    let options: [String]
    var selectedAnswer: String?
}

struct MealEstimate: Codable, Equatable, Sendable {
    let schemaVersion: Int
    let requestId: UUID
    var mealName: String
    var items: [EstimatedMealItem]
    var nutrition: NutritionValues
    var confidence: EstimateConfidence
    var confidenceReasons: [String]
    var assumptions: [String]
    var clarification: MealClarification?
    var warnings: [String]
}

enum PendingMealDraftState: String, Codable, Sendable {
    case captured, uploading, needsReview, failed
}

struct PendingMealDraft: Codable, Equatable, Sendable {
    let id: UUID
    let requestId: UUID
    var mealTimestamp: Date
    var note: String?
    var sanitizedJPEG: Data
    var estimate: MealEstimate?
    var state: PendingMealDraftState
    var lastPublicErrorCode: String?
    let createdAt: Date
    var updatedAt: Date
}

protocol MealAnalyzing: Sendable {
    func analyze(_ request: MealAnalysisRequest) async throws -> MealEstimate
}

@MainActor
protocol PendingMealDraftStoring {
    func load() throws -> PendingMealDraft?
    func save(_ draft: PendingMealDraft) throws
    func delete() throws
}
```

`MealAnalysisConfiguration` intentionally has no `accessToken` property and no `Equatable` conformance. The later Task 4 Keychain-only security requirement governs this interface: token save/load/delete uses the fixed generic-password service and account above, while configuration values contain only the endpoint and injected Keychain access.

The proxy returns schema version `1`. The app rejects every unknown schema version with `updateRequired`; it does not decode unknown versions opportunistically.

---

### Task 1: Define the Versioned Meal Estimate Contract and Semantic Validation

**Files:**
- Create: `meal-proxy/package.json`
- Create: `meal-proxy/package-lock.json`
- Create: `meal-proxy/lib/meal-schema.mjs`
- Create: `tests/meal-analysis-schema.test.mjs`
- Modify: `package.json`

**Interfaces:**
- Produces: `MEAL_ESTIMATE_SCHEMA_VERSION`, `mealEstimateJsonSchema`, `validateMealEstimate`, and `recalculateMealTotals`.
- Consumes: no network, secrets, image files, or iOS code.

- [ ] **Step 1: Add the isolated proxy package and lock dependencies**

Create `meal-proxy/package.json` with `"private": true`, `"type": "module"`, Node `>=22`, and dependencies on `ajv`, `busboy`, and `openai`. Run from `meal-proxy`:

```bash
npm install
```

Expected: `meal-proxy/package-lock.json` is created and `npm audit` reports no unresolved high or critical production vulnerability. Do not weaken validation to avoid a dependency warning.

- [ ] **Step 2: Write failing contract tests**

Use a complete valid object fixture with two items, then test these exact rejections:

```js
test('rejects inverted calorie ranges', () => {
  const value = validEstimate();
  value.items[0].calories = { lower: 500, best: 400, upper: 600 };
  assert.equal(validateMealEstimate(value).ok, false);
});

test('recalculates totals from item values', () => {
  const value = validEstimate();
  value.totals.calories.best = 9_999;
  const result = validateMealEstimate(value);
  assert.equal(result.ok, true);
  assert.equal(result.value.totals.calories.best, 640);
});
```

Cover item counts `0`, `1`, `30`, and `31`; item calories `0`, `1`, `5_000`, and `5_001`; meal calories `1` and `10_000`; macro values `0`, `1_000`, and `1_001`; `NaN`, infinity, negatives, unknown confidence enums, extra properties, missing properties, point-outside-range, clarification option counts `1`, `2`, `4`, and `5`, and request/schema mismatches.

- [ ] **Step 3: Run the focused tests and confirm failure**

```bash
node --test tests/meal-analysis-schema.test.mjs
```

Expected: FAIL because `meal-proxy/lib/meal-schema.mjs` does not exist.

- [ ] **Step 4: Implement strict JSON Schema and semantic invariants**

The schema has `additionalProperties: false` at every object level. It requires:

- `schemaVersion`, `requestId`, `mealName`, `items`, `totals`, `confidence`, `confidenceReasons`, `assumptions`, `clarification`, and `warnings`;
- 1-30 items, each with `name`, `portionDescription`, calorie range, four macro values, and item assumptions;
- confidence enum `high | medium | low`;
- nullable clarification containing one question, one impact description, and 2-4 fixed options;
- bounded finite values from the global constraints.

After Ajv validation, enforce `lower <= best <= upper`, recompute all calorie and macro totals from items, and return the recomputed result. Emit a `macroEnergyMismatch` warning when `abs(caloriesBest - (4p + 4c + 9f)) / caloriesBest > 0.35`; never modify nutrition from that warning.

- [ ] **Step 5: Run focused and root tests**

```bash
node --test tests/meal-analysis-schema.test.mjs
npm test
```

Expected: all meal schema tests pass and the existing dashboard suite remains green.

- [ ] **Step 6: Commit the contract**

```bash
git add package.json meal-proxy/package.json meal-proxy/package-lock.json meal-proxy/lib/meal-schema.mjs tests/meal-analysis-schema.test.mjs
git commit -m "feat: define strict meal estimate contract"
```

---

### Task 2: Implement Authentication, Multipart Limits, and the Stateless HTTP Handler

**Files:**
- Create: `meal-proxy/lib/auth.mjs`
- Create: `meal-proxy/lib/multipart.mjs`
- Create: `meal-proxy/lib/request-validation.mjs`
- Create: `meal-proxy/lib/safe-logger.mjs`
- Create: `meal-proxy/lib/handler.mjs`
- Create: `meal-proxy/api/meal-estimate.mjs`
- Create: `tests/meal-proxy.test.mjs`

**Interfaces:**
- Produces: `createMealEstimateHandler({ env, analyze, logger, now })` and a thin Vercel default export.
- Consumes: one injected `analyze` function; Task 3 provides the production OpenAI adapter.

- [ ] **Step 1: Write failing handler tests with an injected fake analyzer**

Test exact public behavior:

- only `POST` is allowed; all responses include `Cache-Control: no-store`;
- missing, malformed, and incorrect bearer tokens return the same `401 AUTH_REQUIRED` body;
- secret comparison uses equal-length buffers and `crypto.timingSafeEqual`;
- non-multipart requests return `415 INVALID_CONTENT_TYPE`;
- zero images, two images, a non-JPEG MIME, bad JPEG magic bytes, or a body over 2.5 MB returns `400 INVALID_REQUEST` or `413 REQUEST_TOO_LARGE` before `analyze` runs;
- note over 500 characters, malformed BCP 47 locale, invalid IANA zone, invalid timestamp, or invalid UUID returns `400 INVALID_REQUEST`;
- accepted requests pass only the allow-listed fields to `analyze`;
- unexpected errors return `500 INTERNAL_ERROR` without stack details;
- logs contain only request ID, status, latency milliseconds, response bytes, and model identifier.

- [ ] **Step 2: Run the handler tests and confirm failure**

```bash
node --test tests/meal-proxy.test.mjs
```

Expected: FAIL because the handler modules do not exist.

- [ ] **Step 3: Implement bounded multipart parsing**

Configure Busboy for one file, six fields, a 2.5 MB total request guard, and a 2 MB file limit matching iOS preprocessing. Accept field name `image` only, require `image/jpeg`, verify bytes begin `FF D8 FF`, accumulate only in memory, and discard buffers immediately after the handler returns.

Accepted text fields are exactly `note`, `locale`, `timeZone`, `mealTimestamp`, and `requestId`. Reject repeated or unknown fields. Validate locale with `Intl.Locale`, time zone with `Intl.DateTimeFormat`, ISO-8601 timestamp parsing, UUID syntax, and the 500-character note limit.

- [ ] **Step 4: Implement stable errors and allow-listed logs**

Use this public shape for every error:

```json
{
  "schemaVersion": 1,
  "error": {
    "code": "INVALID_REQUEST",
    "message": "The meal request could not be processed."
  }
}
```

Stable codes are `AUTH_REQUIRED`, `METHOD_NOT_ALLOWED`, `INVALID_CONTENT_TYPE`, `INVALID_REQUEST`, `REQUEST_TOO_LARGE`, `RATE_LIMITED`, `ANALYSIS_REFUSED`, `UPSTREAM_TIMEOUT`, `UPSTREAM_UNAVAILABLE`, `INVALID_MODEL_OUTPUT`, and `INTERNAL_ERROR`. `RATE_LIMITED` may add integer `retryAfterSeconds` from 1 through 3,600; every other error has only code and message. Never echo input fields, token fragments, filenames, prompts, model text, notes, or photos.

- [ ] **Step 5: Add the Vercel adapter**

`meal-proxy/api/meal-estimate.mjs` constructs the production dependencies once and delegates to `createMealEstimateHandler`. It must not import dashboard server modules or serve `public/`.

- [ ] **Step 6: Run handler and root tests**

```bash
node --test tests/meal-proxy.test.mjs
npm test
```

Expected: all tests pass, and spies prove invalid local input causes zero analyzer calls.

- [ ] **Step 7: Commit the HTTP boundary**

```bash
git add meal-proxy/api/meal-estimate.mjs meal-proxy/lib/auth.mjs meal-proxy/lib/multipart.mjs meal-proxy/lib/request-validation.mjs meal-proxy/lib/safe-logger.mjs meal-proxy/lib/handler.mjs tests/meal-proxy.test.mjs
git commit -m "feat: secure meal estimate endpoint"
```

---

### Task 3: Add the OpenAI Responses Adapter, Timeout, Retry, and Refusal Handling

**Files:**
- Create: `meal-proxy/lib/openai-client.mjs`
- Modify: `meal-proxy/lib/handler.mjs`
- Modify: `meal-proxy/api/meal-estimate.mjs`
- Modify: `tests/meal-proxy.test.mjs`

**Interfaces:**
- Produces: `createOpenAIMealAnalyzer({ client, model, timeoutMs, sleep })`.
- Consumes: validated JPEG bytes and request context from Task 2 plus the schema from Task 1.

- [ ] **Step 1: Write failing upstream contract tests**

Inject a fake OpenAI client and assert the outbound Responses request contains:

- model from `OPENAI_MODEL`, defaulting to `gpt-5.6-terra`;
- a system instruction that bans invented hidden ingredients, measurement claims, medical advice, and auto-confirmation;
- sanitized note, locale, time zone, and meal timestamp only;
- one base64 JPEG input with `detail: "high"`;
- strict Structured Output using the exact Task 1 JSON Schema;
- `store: false`;
- no tools, web search, files, conversation identifier, previous response identifier, or background mode.

Test success, explicit refusal, empty output, invalid JSON, schema-invalid output, transport failure, `429`, `400`, `500`, timeout, and abort. Verify exactly one retry for transport and 5xx responses, no retry for `400`, `401`, `403`, `429`, refusal, or invalid model output, and no more than two total upstream calls. Map upstream `429` to `RATE_LIMITED` with a bounded parsed `Retry-After` value.

- [ ] **Step 2: Run focused tests and confirm failure**

```bash
node --test --test-name-pattern="OpenAI" tests/meal-proxy.test.mjs
```

Expected: FAIL because the OpenAI adapter does not exist.

- [ ] **Step 3: Implement the production adapter**

Use an `AbortController` with a 45,000 ms overall deadline. The retry shares the original deadline and uses one bounded 250 ms delay. Parse only the SDK's documented structured output field, reject refusal before parsing, validate via Task 1, overwrite the model's request ID with the client request UUID, and return the recomputed totals.

Map timeout to `UPSTREAM_TIMEOUT`, refusal to `ANALYSIS_REFUSED`, invalid or malformed output to `INVALID_MODEL_OUTPUT`, and retry-exhausted transport/5xx to `UPSTREAM_UNAVAILABLE`. Preserve detailed causes only in memory for non-sensitive classification; never serialize or log upstream bodies.

- [ ] **Step 4: Run all proxy tests**

```bash
node --test tests/meal-analysis-schema.test.mjs tests/meal-proxy.test.mjs
npm test
```

Expected: all tests pass, including request-shape and retry-count assertions.

- [ ] **Step 5: Commit the OpenAI adapter**

```bash
git add meal-proxy/lib/openai-client.mjs meal-proxy/lib/handler.mjs meal-proxy/api/meal-estimate.mjs tests/meal-proxy.test.mjs
git commit -m "feat: analyze meals with structured vision output"
```

---

### Task 4: Add iOS Keychain Configuration and a Strict Meal Analysis Client

**Files:**
- Create: `ios-health-sync/KeychainStore.swift`
- Create: `ios-health-sync/MealAnalysisDomain.swift`
- Create: `ios-health-sync/MealAnalysisClient.swift`
- Create: `ios-health-sync/HabitHealthSyncTests/MealAnalysisTests.swift`
- Modify: `ios-health-sync/NutritionDomain.swift`
- Modify: `ios-health-sync/HabitHealthSync.xcodeproj/project.pbxproj`

**Interfaces:**
- Produces: `KeychainStoring`, `MealAnalysisConfiguration`, `MealAnalysisRequest`, `MealEstimate`, `MealAnalysisError`, `MealAnalyzing`, and `URLSessionMealAnalysisClient`.
- Consumes: Plan 2 `Meal`, `MealItem`, and `NutritionValues` only when converting a reviewed estimate.

- [ ] **Step 1: Write failing domain and client tests**

Cover:

- schema version `1` decodes and unknown versions throw `.updateRequired`;
- result totals are recalculated from decoded items before presentation;
- invalid bounds, item count, macros, confidence, or clarification options throw `.invalidResponse`;
- endpoint requires `https` outside a test-only injected URL protocol;
- bearer token is loaded from Keychain only when constructing a request and is never persisted to `UserDefaults`;
- multipart body contains exactly one JPEG and the five allow-listed text fields;
- `401`, `413`, `429` with `Retry-After`, timeout, refusal, unavailable, and malformed JSON map to user-facing typed errors;
- the actor rejects a second concurrent call with `.analysisAlreadyRunning`;
- response decoding ignores no unknown fields; a raw-JSON key preflight rejects extra keys at the envelope, item, range, and clarification levels before decoding.

- [ ] **Step 2: Run the unit tests and confirm failure**

```bash
xcodebuild test -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro' -only-testing:HabitHealthSyncTests/MealAnalysisTests
```

Expected: FAIL because the client types do not exist.

- [ ] **Step 3: Implement generic Keychain storage**

Use `kSecClassGenericPassword`, service `com.local.HabitHealthSync`, account `meal-proxy-token`, `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`, update-or-add semantics, and explicit deletion. Return `Data` internally and expose a UTF-8 token wrapper. Never print `OSStatus` alongside secret data.

- [ ] **Step 4: Implement strict request and response handling**

Build multipart in memory after preprocessing, set an ephemeral `URLSessionConfiguration` with no URL cache, add `Cache-Control: no-store`, and require a 2xx JSON response. Implement `StrictMealResponseDecoder` by parsing the raw object with `JSONSerialization`, recursively comparing each object's `Set<String>` against the exact allowed key set, then decoding a private DTO with `JSONDecoder` and applying the proxy-equivalent semantic validator. Generate one local UUID per item while mapping the accepted DTO and persist those IDs with the draft; item IDs are not model fields. Keep the actor's in-flight flag inside `defer` so cancellation and every error release it.

- [ ] **Step 5: Run tests and a simulator build**

```bash
xcodebuild test -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro' -only-testing:HabitHealthSyncTests/MealAnalysisTests
xcodebuild -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -sdk iphonesimulator -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro' build
```

Expected: `MealAnalysisTests` and the simulator build succeed.

- [ ] **Step 6: Commit the secure client**

```bash
git add ios-health-sync/KeychainStore.swift ios-health-sync/MealAnalysisDomain.swift ios-health-sync/MealAnalysisClient.swift ios-health-sync/NutritionDomain.swift ios-health-sync/HabitHealthSyncTests/MealAnalysisTests.swift ios-health-sync/HabitHealthSync.xcodeproj/project.pbxproj
git commit -m "feat: add private meal analysis client"
```

---

### Task 5: Sanitize Photos and Add Explicit AI Consent

**Files:**
- Create: `ios-health-sync/PhotoPreprocessor.swift`
- Create: `ios-health-sync/AIConsentView.swift`
- Create: `ios-health-sync/AISettingsView.swift`
- Create: `ios-health-sync/MealCaptureView.swift`
- Modify: `ios-health-sync/RootTabView.swift`
- Modify: `ios-health-sync/MoreView.swift`
- Modify: `ios-health-sync/Info.plist`
- Modify: `ios-health-sync/HabitHealthSyncTests/MealAnalysisTests.swift`
- Create: `ios-health-sync/HabitHealthSyncUITests/MealCaptureSmokeTests.swift`
- Modify: `ios-health-sync/HabitHealthSync.xcodeproj/project.pbxproj`

**Interfaces:**
- Produces: `PhotoPreprocessing`, `SanitizedMealPhoto`, `AIConsentState`, and settings actions for endpoint/token/consent.
- Consumes: Task 4 configuration and client; no HealthKit repository.

- [ ] **Step 1: Write failing photo preprocessing tests**

Generate an in-memory JPEG with a rotated orientation plus EXIF, GPS, TIFF, and user-comment dictionaries. Assert output:

- has normalized pixel orientation;
- has no EXIF, GPS, TIFF, IPTC, or location metadata when inspected through `CGImageSourceCopyPropertiesAtIndex`;
- uses JPEG MIME and `FF D8 FF` signature;
- has a longest edge no greater than 1,600 pixels;
- is below 2,000,000 bytes;
- never mutates the input `Data`;
- throws `.imageTooComplex` after bounded resize/quality attempts rather than exceeding the payload limit.

- [ ] **Step 2: Write failing consent UI tests**

Launch with `-FixtureMealPhoto` and a clean test store; this argument exposes a deterministic generated JPEG through a `Use test photo` command without opening the system picker. Choose it and assert no client call occurs before consent. Verify the screen states:

- the food photo and optional note go through the user's Vercel endpoint to OpenAI;
- no HealthKit, profile, diagnosis, or habit data is attached;
- the app/proxy do not retain the photo server-side;
- OpenAI may retain API content in abuse-monitoring logs for up to 30 days under default controls;
- OpenAI says API data is not used for training unless the account opts in;
- analysis is an estimate and requires review.

Declining returns to capture with Manual Entry available. Revoking consent in Settings prevents the next request but does not delete confirmed local meals.

- [ ] **Step 3: Run focused tests and confirm failure**

```bash
xcodebuild test -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro' -only-testing:HabitHealthSyncTests/MealAnalysisTests -only-testing:HabitHealthSyncUITests/MealCaptureSmokeTests
```

Expected: FAIL because preprocessing and consent UI are not implemented.

- [ ] **Step 4: Implement deterministic metadata removal and bounded compression**

Decode through ImageIO, render orientation-correct pixels into a new bitmap, resize to a 1,600-pixel maximum edge, and encode a new JPEG without copying source properties. Try quality `0.82`, `0.72`, and `0.62`, then reduce dimensions to `1,280` and `1,024` if needed. Return the first result below 2 MB or a typed error; never persist the original or sanitized bytes outside the active draft.

- [ ] **Step 5: Implement consent and settings storage**

Store consent version `1`, acceptance timestamp, and current accepted disclosure revision in SwiftData or `AppStorage`; store only the token in Keychain. Settings expose endpoint validation, token replacement/deletion, consent text, revocation, and a disabled Test Connection action until HTTPS endpoint and token are present.

Link the disclosure to `https://developers.openai.com/api/docs/guides/your-data`. The app must not claim zero OpenAI retention.

- [ ] **Step 6: Add camera and photo-library source adapters**

Use `PhotosPicker` for the library and a minimal `UIImagePickerController` wrapper for `.camera`. Add `NSCameraUsageDescription`: `Take a food photo so you can review an estimated meal entry.` Handle unavailable camera and picker cancellation without creating a draft or changing Fuel totals.

Wire the root Meal action to `MealCaptureView` while keeping Plan 2 Manual Entry available. Compile the deterministic test-photo source only for the fixture launch path; production capture never reads a bundled food image.

- [ ] **Step 7: Run tests and inspect the permission strings**

```bash
xcodebuild test -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro' -only-testing:HabitHealthSyncTests/MealAnalysisTests -only-testing:HabitHealthSyncUITests/MealCaptureSmokeTests
plutil -p ios-health-sync/Info.plist
```

Expected: tests pass and `NSCameraUsageDescription` is present without unrelated permission additions.

- [ ] **Step 8: Commit photo privacy and consent**

```bash
git add ios-health-sync/PhotoPreprocessor.swift ios-health-sync/AIConsentView.swift ios-health-sync/AISettingsView.swift ios-health-sync/MealCaptureView.swift ios-health-sync/RootTabView.swift ios-health-sync/MoreView.swift ios-health-sync/Info.plist ios-health-sync/HabitHealthSyncTests/MealAnalysisTests.swift ios-health-sync/HabitHealthSyncUITests/MealCaptureSmokeTests.swift ios-health-sync/HabitHealthSync.xcodeproj/project.pbxproj
git commit -m "feat: sanitize meal photos and require consent"
```

---

### Task 6: Persist Pending Drafts and Build Structured Review and Confirmation

**Files:**
- Modify: `ios-health-sync/MealCaptureView.swift`
- Create: `ios-health-sync/MealReviewView.swift`
- Modify: `ios-health-sync/MealAnalysisDomain.swift`
- Modify: `ios-health-sync/MealPersistence.swift`
- Modify: `ios-health-sync/AppPersistence.swift`
- Modify: `ios-health-sync/AppCoordinator.swift`
- Modify: `ios-health-sync/RootTabView.swift`
- Modify: `ios-health-sync/TodayView.swift`
- Modify: `ios-health-sync/HabitHealthSyncTests/MealAnalysisTests.swift`
- Modify: `ios-health-sync/HabitHealthSyncUITests/MealCaptureSmokeTests.swift`
- Modify: `ios-health-sync/HabitHealthSync.xcodeproj/project.pbxproj`

**Interfaces:**
- Produces: SwiftData schema V3 `PendingMealDraftEntity`, `SwiftDataPendingMealDraftStore`, and the complete Structured Review workflow.
- Consumes: Plan 2 `MealStoring`, `NutritionHealthProviding`, and meal reconciliation.

- [ ] **Step 1: Write failing draft persistence tests**

Cover exact states `captured`, `uploading`, `needsReview`, and `failed`. A draft stores request UUID, local meal time, optional note, sanitized JPEG, estimate JSON, editable fields, last public error code, and timestamps. Assert:

- one active draft is restored after recreating the in-memory SwiftData container;
- an interrupted `uploading` draft becomes retryable `captured` on launch;
- pending and failed drafts never contribute to `DailyNutrition`;
- deleting a draft removes its JPEG and estimate bytes;
- schema V2 confirmed meals migrate unchanged into V3;
- a confirmed estimate creates exactly one local `Meal` with source `.aiPhoto` and clears the draft only after the meal transaction succeeds.

- [ ] **Step 2: Write failing structured review UI tests**

Inject a deterministic two-item estimate and verify the review screen displays:

- meal name and editable local time;
- best calories and lower-upper range at equal visual prominence;
- confidence with reasons;
- every item name, portion, calorie range, four macros, and assumptions;
- optional clarification with 2-4 selectable answers and impact text;
- warnings, Edit, Cancel, Retry when relevant, and Confirm Meal.

Edit an item and assert totals recompute immediately. Confirmation must require valid item/range boundaries and must present values as `Estimated`; it must never use `Measured`.

- [ ] **Step 3: Run focused tests and confirm failure**

```bash
xcodebuild test -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro' -only-testing:HabitHealthSyncTests/MealAnalysisTests -only-testing:HabitHealthSyncUITests/MealCaptureSmokeTests
```

Expected: FAIL because schema V3 and review flow are incomplete.

- [ ] **Step 4: Add schema V3 and transactional draft storage**

Define `PendingMealDraftEntity` with unique draft UUID string, request UUID string, meal timestamp, optional note, `@Attribute(.externalStorage)` sanitized JPEG `Data`, optional encoded `MealEstimate` data, state raw value, optional public error code, created timestamp, and updated timestamp. Make it the only local location for a temporary sanitized JPEG and enforce at most one active entity in `SwiftDataPendingMealDraftStore`.

Define `AppSchemaV3` as every V2 model plus `PendingMealDraftEntity`; append it to `AppMigrationPlan` with one lightweight V2-to-V3 stage. Use a single SwiftData save for draft changes and a separate transactional conversion for confirmation. On successful meal save, invoke Plan 2 reconciliation; if HealthKit fails, keep the confirmed meal with `healthKitFailed` and still clear the draft.

- [ ] **Step 5: Build the capture state machine**

The center action presents `Take Photo`, `Choose Photo`, and `Manual Entry`. The AI path is:

```text
source -> sanitize -> consent -> save captured draft -> upload -> validate -> review -> confirm
```

Connectivity failure, timeout, refusal, unavailable model, and invalid output move to `failed` with Retry and Manual Entry actions. Retry reuses the sanitized draft image and same request UUID. Cancellation preserves a captured or failed draft only after the user chooses `Keep Draft`; otherwise delete it.

- [ ] **Step 6: Build Structured Review editing**

Use rows and editing sheets rather than nested cards. Recalculate totals from item values after every item edit. Selecting a clarification records the answer and keeps its impact description visible; it never changes nutrition silently, so the user edits affected items explicitly. Validate 1-30 items, all numeric bounds, finite values, and ranges locally. Save the user's edited values as the confirmed meal revision; retain AI assumptions/confidence as provenance metadata, not as medical data.

- [ ] **Step 7: Wire dashboard refresh and pending state**

Today shows a compact `Meal draft waiting for review` command when a draft exists. Fuel totals remain confirmed-only. After confirmation, refresh local nutrition immediately, then show HealthKit reconciliation status independently.

- [ ] **Step 8: Run all iOS tests and builds**

```bash
xcodebuild test -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro'
xcodebuild -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath /private/tmp/HabitHealthSyncBuild build CODE_SIGNING_ALLOWED=NO SWIFT_STRICT_CONCURRENCY=complete
```

Expected: all iOS tests pass and the unsigned device build succeeds with strict concurrency enabled.

- [ ] **Step 9: Commit capture and review**

```bash
git add ios-health-sync/MealCaptureView.swift ios-health-sync/MealReviewView.swift ios-health-sync/MealAnalysisDomain.swift ios-health-sync/MealPersistence.swift ios-health-sync/AppPersistence.swift ios-health-sync/AppCoordinator.swift ios-health-sync/RootTabView.swift ios-health-sync/TodayView.swift ios-health-sync/HabitHealthSyncTests/MealAnalysisTests.swift ios-health-sync/HabitHealthSyncUITests/MealCaptureSmokeTests.swift ios-health-sync/HabitHealthSync.xcodeproj/project.pbxproj
git commit -m "feat: review and confirm AI meal estimates"
```

---

### Task 7: Add Nutrition5k Regression Evaluation and Model Change Control

**Files:**
- Create: `tests/fixtures/meal-evaluation/nutrition5k-manifest.json`
- Create: `tests/fixtures/meal-evaluation/singapore-review.json`
- Create: `scripts/fetch-nutrition5k-fixtures.mjs`
- Create: `scripts/evaluate-meal-model.mjs`
- Modify: `.gitignore`
- Modify: `meal-proxy/package.json`
- Modify: `meal-proxy/README.md`
- Modify: `tests/meal-analysis-schema.test.mjs`

**Interfaces:**
- Produces: reproducible local commands `npm run fixtures:fetch -- --accept-license` and `npm run evaluate:model -- --confirm-paid-run` inside `meal-proxy`.
- Consumes: the production prompt, schema validator, and OpenAI adapter from Tasks 1 and 3.

- [ ] **Step 1: Write failing evaluator unit tests using recorded synthetic outputs**

Test metric functions without an API call:

- calorie median absolute percentage error;
- calorie-range ground-truth coverage;
- expected primary-category recognition using explicit case aliases;
- strict schema pass rate;
- ambiguity disclosure rate for low-confidence or materially ambiguous cases;
- refusal to count any output containing auto-confirmation or measurement claims.

Use edge cases with zero ground truth excluded from MAPE and report the exclusion count.

- [ ] **Step 2: Run evaluator tests and confirm failure**

```bash
node --test tests/meal-analysis-schema.test.mjs
```

Expected: FAIL because evaluation metric exports do not exist.

- [ ] **Step 3: Create the attributed fixture manifests**

Select exactly 24 Nutrition5k test-split cases spanning four calorie quartiles, simple and mixed plates, and varied ingredient counts. Commit IDs, source URLs, SHA-256 hashes, ground-truth calories/macros, primary-category aliases, dataset citation, CC BY 4.0 attribution, and the documented California cafeteria limitation. Do not commit downloaded images.

Add exactly eight Singapore named-dish review cases covering mixed rice, chicken rice, laksa, nasi lemak, roti prata, bak chor mee, biryani, and fish soup. These are qualitative prompt-only ambiguity checks for oil, sauce, broth, and portion assumptions, not image-accuracy ground truth.

- [ ] **Step 4: Implement explicit fixture download and paid evaluation**

`fetch-nutrition5k-fixtures.mjs` requires `--accept-license`, downloads only manifest URLs, checks SHA-256, and writes ignored files under `tests/fixtures/meal-evaluation/images/`.

`evaluate-meal-model.mjs` requires `--confirm-paid-run`, `OPENAI_API_KEY`, and `OPENAI_MODEL`; processes cases sequentially; writes no images to logs; and stores only de-identified result JSON in an ignored model-named, UTC-timestamped subdirectory of `artifacts/meal-evaluation/`. Never run it in CI or against personal photos.

Add exact package scripts `"fixtures:fetch": "node ../scripts/fetch-nutrition5k-fixtures.mjs"` and `"evaluate:model": "node ../scripts/evaluate-meal-model.mjs"`; neither script embeds the approval flag.

- [ ] **Step 5: Enforce the promotion report**

The summary exits nonzero unless:

- 100% of successful responses satisfy schema and numeric invariants;
- primary category appears in at least 90% of Nutrition5k cases;
- calorie median absolute percentage error is at most 30%;
- calorie range covers ground truth in at least 80% of cases;
- every low-confidence or materially ambiguous case exposes an assumption or clarification;
- no result is auto-confirmed or described as a measurement.

Label these as internal regression thresholds, not clinical validation or proof of accuracy for Singapore food.

- [ ] **Step 6: Run offline tests only**

```bash
node --test tests/meal-analysis-schema.test.mjs tests/meal-proxy.test.mjs
git check-ignore tests/fixtures/meal-evaluation/images/example.jpg artifacts/meal-evaluation/example.json
```

Expected: unit tests pass and both generated-data paths are ignored. Do not run the paid model evaluation until the user has created the account, set a budget, and explicitly approved API cost.

- [ ] **Step 7: Commit the evaluation harness**

```bash
git add .gitignore meal-proxy/package.json meal-proxy/README.md tests/fixtures/meal-evaluation/nutrition5k-manifest.json tests/fixtures/meal-evaluation/singapore-review.json scripts/fetch-nutrition5k-fixtures.mjs scripts/evaluate-meal-model.mjs tests/meal-analysis-schema.test.mjs
git commit -m "test: gate meal model changes with fixtures"
```

---

### Task 8: Configure Vercel Deployment, WAF, Budgets, and End-to-End Verification

**Files:**
- Create: `meal-proxy/vercel.json`
- Create: `meal-proxy/.env.example`
- Modify: `meal-proxy/README.md`
- Modify: `ios-health-sync/README.md`
- Modify: `README.md`
- Modify: `.gitignore`

**Interfaces:**
- Produces: a documented personal deployment and repeatable smoke-test checklist.
- Consumes: all prior Plan 3 tasks; no source-code dependency on a particular Vercel project URL.

- [ ] **Step 1: Add deployment configuration and secret exclusions**

Set the Vercel project root to `meal-proxy`, expose only `/api/meal-estimate`, and configure the supported Node runtime. Ignore `.vercel/`, every `.env*` except a committed `.env.example` containing only `OPENAI_API_KEY=`, `APP_ACCESS_TOKEN=`, and `OPENAI_MODEL=`, generated token files, evaluation images, and evaluation artifacts.

- [ ] **Step 2: Document account and secret setup without handling secrets in commands**

The user completes these authenticated steps:

1. Create an OpenAI API project with API billing, a monthly budget, and alerts.
2. Create a scoped API key and enter it directly as Vercel `OPENAI_API_KEY`.
3. Generate a random 32-byte token with `openssl rand -hex 32`, enter it directly as Vercel `APP_ACCESS_TOKEN`, and enter the same value once in the iOS Settings screen.
4. Set Vercel `OPENAI_MODEL=gpt-5.6-terra` only after the evaluation gate passes.
5. Add a fixed-window WAF rule for `/api/meal-estimate`: 10 requests per minute per source IP.
6. Deploy from the `meal-proxy` project root and paste the HTTPS endpoint into the app.

The documentation must say not to paste keys or tokens into Codex chat, shell history, source files, screenshots, or issue comments.

- [ ] **Step 3: Add non-sensitive deployment checks**

Document `curl` checks for `405 METHOD_NOT_ALLOWED`, generic `401 AUTH_REQUIRED`, `Cache-Control: no-store`, and a valid test image. Use shell prompts or temporary environment variables for the token and unset them afterward; never commit a command containing the value.

- [ ] **Step 4: Run the complete automated suite**

```bash
npm test
xcodebuild test -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro'
xcodebuild -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath /private/tmp/HabitHealthSyncBuild build CODE_SIGNING_ALLOWED=NO SWIFT_STRICT_CONCURRENCY=complete
git grep -nE 'OPENAI_API_KEY=|APP_ACCESS_TOKEN=|sk-[A-Za-z0-9_-]{20,}' -- ':!docs/superpowers/plans/*'
```

Expected: Node/iOS tests and unsigned device build pass; the secret scan returns no matches.

- [ ] **Step 5: Complete real-device acceptance after account setup**

On the physical iPhone:

1. Confirm manual entry still works in airplane mode.
2. Take a non-sensitive test-food photo, inspect consent, decline, and verify zero network request.
3. Accept consent, analyze the test meal, answer an available clarification, edit an item, and confirm.
4. Verify Fuel changes only after confirmation and uses `Estimated` with a visible range.
5. Verify exactly one revision of dietary HealthKit samples is written.
6. Force a timeout or disable networking, relaunch, and verify the draft remains retryable.
7. Revoke consent and verify future analysis is blocked while existing meals remain.
8. Rotate the personal token in Vercel and Keychain and verify the old token returns generic `401`.

Record only pass/fail observations; do not commit the photo, token, HealthKit export, model body, or personal nutrition values.

- [ ] **Step 6: Commit deployment documentation**

```bash
git add .gitignore meal-proxy/.env.example meal-proxy/vercel.json meal-proxy/README.md ios-health-sync/README.md README.md
git commit -m "docs: add private meal proxy deployment"
```

---

## Plan 3 Completion Gate

Plan 3 is complete only when:

- Node contract, handler, retry, refusal, privacy, and invariant tests pass;
- iOS client, Keychain, preprocessing, consent, draft, review, and UI tests pass;
- the original image and all metadata are absent from the transmitted JPEG;
- no AI call can occur before current consent, HTTPS configuration, and token availability;
- every model result is range-visible, editable, user-confirmed, and labeled as estimated;
- failures preserve manual entry and a retryable draft without changing confirmed Fuel;
- proxy logs and responses contain no token, photo, note, prompt, or model output;
- OpenAI and app secrets are absent from source control and the app binary;
- the opt-in model gate passes before the first deployment or any model alias change;
- WAF, OpenAI budget, alerting, and token rotation are configured by the user;
- the real-device checklist passes without committing personal data;
- `git status --short` shows no uncommitted Plan 3 files.

Plan 4 may then add secure one-time Mac migration and an optional read-only Mac mirror. AI analysis remains independent of that sync path.
