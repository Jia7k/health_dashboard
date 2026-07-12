# Native iOS Health Dashboard and AI Meal Analysis Design

Status: Approved in conversation on 2026-07-13

## Goal

Turn the existing `HabitHealthSync` iPhone companion into the primary, native dashboard for the personal habit and health system. The iPhone app must:

- work when the Mac is switched off;
- read Apple Health data directly and reproduce the existing evidence-informed analysis;
- support habits, quests, streaks, and progress locally;
- estimate calories and macronutrients from a food photo through a secure OpenAI API proxy;
- require review and confirmation before an estimate changes daily intake;
- write confirmed nutrition to HealthKit when permission is available; and
- update the existing Mac web dashboard as an optional, read-only mirror when the Mac is reachable.

The product is for one person. It does not need registration, multi-user tenancy, social features, or public App Store distribution in the first release.

## Existing System

The repository currently contains:

- a Node.js web dashboard and JSON persistence layer;
- validated sleep, recovery, trend, relationship, and gamification modules;
- a 120-day default HealthKit import window with a 180-day maximum;
- an inclusive 08:00 sleep-day attribution rule;
- a SwiftUI iOS 17 companion that reads HealthKit and uploads summaries to the Mac; and
- Swift sleep-window and transport tests.

The new app extends this target rather than creating a separate iOS project. Existing HealthKit query and sleep-window code remains the starting point, but the one-page sync form becomes a full SwiftUI application.

## Approved Product Decisions

- The iPhone is the primary dashboard and the only editable source for app-owned data after migration.
- HealthKit is the source of truth for measured health samples.
- SwiftData stores app-owned records on the iPhone. It does not use CloudKit.
- The selected mobile layout is **Daily Command**: a balanced overview of readiness, health, quests, and nutrition.
- The center tab-bar action opens meal capture rather than a chatbot.
- The selected meal result UI is **Structured Review**, not conversational chat or one-tap auto-add.
- AI output is an estimate with a plausible range, confidence level, assumptions, and clarification when useful.
- The user confirms or corrects every AI estimate before it is saved.
- Vercel hosts a narrow Node.js proxy. It holds the OpenAI API key but no health or meal database.
- The initial OpenAI model is `gpt-5.6-terra`, selected as the current balance of capability and cost. A model change requires the meal evaluation suite to pass before deployment.
- The app and dashboard work offline except for requesting a new AI food analysis.
- The Mac dashboard is a read-only local mirror after a successful one-time migration.
- No background images are used in the dashboard. A captured meal photo can appear as user content in its review flow.
- Existing personalization remains explicit and local: birth year 2003, adult sleep-duration guidance, and a regular daytime schedule.

## Research Basis and Safety Boundary

Apple treats health and fitness data as especially sensitive, prohibits storing personal health information in iCloud, and requires disclosure and permission when personal data is shared with third-party AI. This design therefore keeps HealthKit-derived records on the iPhone and the user's Mac rather than CloudKit, and sends no HealthKit values to OpenAI. See [Apple App Review Guidelines 5.1.2 and 5.1.3](https://developer.apple.com/app-store/review/guidelines/).

OpenAI's current models support image input, and GPT-5.6 Terra is the documented balance between intelligence and cost. The proxy uses the Responses API with high-detail image input and strict Structured Outputs. See [OpenAI model guidance](https://developers.openai.com/api/docs/models), [Images and vision](https://developers.openai.com/api/docs/guides/images-vision), and [Structured Outputs](https://developers.openai.com/api/docs/guides/structured-outputs).

Food photography can improve dietary records, but portion-size interpretation remains a major source of error. Research finds image-assisted methods useful while also showing meaningful error and sensitivity to image quality, food shape, containers, and hidden details. This is why the product retains ranges and assumptions and requires confirmation rather than presenting a photograph as a measurement. See [Image-assisted dietary assessment review](https://pubmed.ncbi.nlm.nih.gov/25441955/), [portion-size image evaluation](https://pmc.ncbi.nlm.nih.gov/articles/PMC9291996/), and [nutrition-professional image interpretation study](https://pmc.ncbi.nlm.nih.gov/articles/PMC6115988/).

Model regression testing uses a small attributed subset of [Nutrition5k](https://github.com/google-research-datasets/Nutrition5k), which provides real food imagery with ingredient masses and calorie and macronutrient ground truth under a Creative Commons 4.0 license. Its California cafeteria bias is documented, so it is a regression aid rather than proof of accuracy for Singapore meals or restaurant food.

The app is a personal wellness tracker, not a medical device. It must not diagnose, grade, or treat aortic valve regurgitation; prescribe exercise or diet; or claim that sleep, heart, calorie, or recovery estimates are medically validated measurements. Heart-rate interpretation remains relative to the user's own baseline, as already approved, without disease-specific thresholds.

## Scope

### In Scope

- Native SwiftUI Daily Command dashboard.
- Direct HealthKit reads for sleep, steps, exercise, energy, heart metrics, workouts, and dietary samples.
- Swift ports of the current scoring, sleep attribution, statistics, and gamification behavior.
- SwiftData models for profile, habits, completions, meals, pending drafts, and sync state.
- Camera capture, photo-library selection, and manual meal entry.
- Structured AI meal review with calorie and macro estimates, ranges, assumptions, confidence, and one material clarification.
- Confirmed nutrition writes to HealthKit with idempotent edit, retry, and delete behavior.
- Secure Vercel proxy using the OpenAI Responses API.
- One-time import from the current Mac data and subsequent read-only Mac snapshots.
- Unit, contract, UI, parity, privacy, and real-device tests.
- Documentation for local setup, Vercel deployment, OpenAI billing, permissions, and recovery.

### Out of Scope

- App Store release, subscription billing, or public distribution.
- Multi-user accounts, Sign in with Apple, or a shared household mode.
- CloudKit, iCloud health-data storage, or a cloud health database.
- A general-purpose AI health assistant or automated ChatGPT conversation.
- Medical diagnosis, symptom triage, treatment advice, or disease-specific scoring.
- Automatic calorie, weight-loss, or macro prescriptions.
- Automatic meal confirmation without user review.
- Persistent server-side food-photo storage.
- On-device food-recognition model training.
- Background Mac synchronization that must run while the iOS app is suspended.
- Apple Watch complications or a watchOS app in the first release.

## System Architecture

```mermaid
flowchart LR
    Watch["Apple Watch"] --> HealthKit["HealthKit on iPhone"]
    HealthKit --> IOS["Native SwiftUI app"]
    IOS --> SwiftData["Local SwiftData store"]
    IOS --> Keychain["iOS Keychain"]
    IOS -->|"Food photo + optional note only"| Proxy["Vercel meal proxy"]
    Proxy -->|"Responses API, store=false"| OpenAI["OpenAI vision model"]
    OpenAI -->|"Strict structured estimate"| Proxy
    Proxy --> IOS
    IOS -->|"Confirmed dietary samples"| HealthKit
    IOS -->|"TLS-pinned snapshot when available"| Mac["Local Mac dashboard mirror"]
```

### Source-of-Truth Rules

| Data | Authoritative source | Secondary representation |
| --- | --- | --- |
| Sleep, activity, workouts, and heart samples | HealthKit | Derived iPhone cache and optional Mac snapshot |
| Dietary samples from all apps | HealthKit when readable | Daily nutrition presentation |
| Meal details entered by this app | iPhone SwiftData | App-owned HealthKit samples and optional Mac mirror |
| Habits, completions, profile, and calorie goal | iPhone SwiftData after migration | Read-only Mac mirror |
| Scoring formulas | Versioned Swift analysis modules | Existing Node implementation retained for parity |
| OpenAI API key | Vercel encrypted environment variable | None |
| Personal proxy access token | iOS Keychain and Vercel environment variable | None |
| Mac pairing token and certificate pin | iOS Keychain and local Mac pairing state | None |

Derived scores can be deleted and recomputed. Measured samples and confirmed user records must not be silently replaced by estimates.

## iOS Component Boundaries

The iOS target remains iOS 17 or newer so SwiftData can be used without a compatibility storage layer.

### Application Shell

`HabitHealthSyncApp` creates the SwiftData container, dependency graph, and root `TabView`. `ContentView` becomes the application shell rather than retaining HealthKit, network, and presentation logic in one form.

The tab structure is:

1. **Today**: Daily Command overview.
2. **Quests**: habits, completions, streaks, XP, and history.
3. **Meal**: a visually central camera action, not a persistent content tab.
4. **Sleep**: detailed sleep score, stages, timing, consistency, and trends.
5. **More**: trends, meal history, permissions, sync, profile, export, and settings.

Metric cards navigate to dedicated details. The app does not hide important values behind an AI conversation.

### Health Repository

A `HealthDataRepository` protocol owns authorization, queries, and dietary writes. `HealthKitClient` implements it. Views and scoring modules depend on the protocol so tests can use deterministic fixtures.

Responsibilities:

- request only the HealthKit types needed by enabled features;
- query the default 120-day analysis window and allow a maximum of 180 days;
- refresh on first authorization, app launch, foreground transition, manual refresh, and after a confirmed nutrition write;
- expose authorization/write failures without claiming to know whether read permission was denied, because HealthKit protects that distinction;
- preserve raw timestamp offsets for sleep analysis; and
- return typed domain values rather than view-ready strings.

### Analysis Engine

Pure Swift modules reproduce the existing Node behavior for:

- sleep-window reconstruction and overlap handling;
- inclusive 08:00 sleep-day attribution;
- evidence-informed sleep scoring and missing-data weight redistribution;
- personal-baseline recovery context;
- rolling trends and relationship statistics;
- gamification, streaks, ranks, and XP; and
- daily dashboard composition.

The same canonical JSON fixtures run through Node and Swift parity runners. Numeric tolerance is exact for integer outputs and explicitly bounded for floating-point statistics. Any intentional formula change requires its own evidence review and specification rather than being folded into the platform port.

The aortic-valve context remains `personal-baseline-only`. Heart values can be compared with the user's established rolling baseline, but the app must not apply disease-stage assumptions, diagnose abnormality, or recommend exercise intensity from heart rate alone.

### Local Persistence

SwiftData repositories isolate persistence from views and analysis. Migrations are versioned and tested. App-owned records use stable UUID strings so Mac migration and HealthKit reconciliation do not depend on SwiftData internal identifiers.

The core models are:

#### Profile

- `id`: fixed singleton identifier;
- `sleepTargetMinutes`: integer, clamped to the existing 420-540 range;
- `dailyCalorieGoal`: optional positive integer;
- `birthYear`: 2003, retained locally for the existing adult-guidance assumption;
- `scheduleType`: fixed `regularDaytime` for this design;
- `heartContext`: fixed `personal-baseline-only` value;
- `migrationState`: `notStarted`, `imported`, or `iphonePrimary`; and
- `updatedAt`: timestamp.

The app never generates a calorie goal from age, heart condition, or an AI response. A goal is displayed only after the user enters one.

#### Habit

- `id`, `name`, `category`, `active`, `createdAt`, and `archivedAt`;
- field limits and normalization match the Node schema; and
- archived habits remain available for historical streak and XP calculations.

#### HabitEntry

- `date`: local `YYYY-MM-DD` calendar date;
- `completedHabitIDs`: unique stable IDs; and
- `activeHabitIDs`: the set active on that date, preserving historical full-board calculations.

#### Meal

- `id`: stable UUID;
- `capturedAt` and editable `mealDate`;
- `name`, optional preparation note, and `source` (`aiPhoto` or `manual`);
- `status`: `pending`, `confirmed`, `healthKitFailed`, or `deleted`;
- best, lower, and upper calorie estimates;
- protein, carbohydrate, fat, and fibre grams;
- confidence level (`low`, `medium`, or `high`) without presenting it as a calibrated probability;
- assumptions, uncertainty reasons, and optional clarification answer;
- itemized food components;
- revision number and timestamps; and
- HealthKit sample identifiers and last synchronization error.

Meals use ordinary local calendar dates. The 08:00 sleep attribution rule does not move meals.

#### MealItem

- stable item UUID;
- food name;
- estimated amount and unit;
- best, lower, and upper calorie estimates;
- protein, carbohydrate, fat, and fibre grams; and
- item-specific uncertainty note.

#### PendingMealDraft

- draft UUID, creation timestamp, optional note, and local protected-file URL;
- no HealthKit or dashboard effect; and
- local photo deletion after confirmation, cancellation, manual replacement, or explicit draft deletion.

Pending photos remain only inside the app container until the user resolves or deletes the draft. Confirmed meals do not retain the source photograph by default.

### Dashboard Cache

The app can cache the last composed dashboard for fast launch, but cache entries include an analysis-version identifier and source-data fingerprint. A version or source change invalidates the cache. Offline launch shows the most recently valid cache and its refresh time.

## Daily Command Interface

The Today screen follows the selected balanced layout:

- date, personal greeting, current level, and XP progress;
- one readiness summary with a short, non-medical explanation;
- compact sleep, movement, and resting-heart-rate metrics;
- today's quests and completion count;
- a Fuel section with confirmed calorie intake, optional goal, macro totals, and estimate-range context; and
- stable bottom navigation with a central camera button.

Visual requirements:

- preserve the current guild-inspired type and restrained palette;
- use multiple semantic colours for sleep, movement, heart, nutrition, and warnings;
- no photographic, generated, gradient, or decorative image background;
- no nested cards or oversized dashboard typography;
- repeated cards use at most an 8-point corner radius;
- use native SF Symbols for familiar iOS controls;
- support Dynamic Type, VoiceOver, sufficient contrast, Reduce Motion, and 44-point touch targets; and
- maintain stable metric and tab dimensions so loading and long values do not shift the layout.

## Meal Capture and Review Flow

### Capture

The center action offers:

- **Take Photo**;
- **Choose Photo**; and
- **Manual Entry**.

Before the first AI request, a consent screen explains that the selected food photo and optional ingredient/preparation note are sent through the user's Vercel endpoint to OpenAI. It also explains that no HealthKit values or profile details are attached. Consent is stored locally and can be reviewed in Settings.

The iPhone normalizes orientation, removes EXIF and location metadata, converts the image to JPEG, limits the longest edge to 1600 pixels, and targets a payload below 2 MB. The original Photos-library asset is not modified.

An optional note is limited to 500 characters and is intended for details such as ingredients, oils, sauces, cooking method, or known portion size. The request also includes locale and meal time so local foods can be interpreted without sending health history.

### AI Analysis

The proxy asks the model to:

- identify visible foods without inventing hidden ingredients;
- estimate portions and itemized nutrients;
- return a best estimate plus plausible lower and upper bounds;
- name assumptions and uncertainty sources;
- assign a qualitative confidence level;
- ask at most one clarification question, selected for the largest likely calorie impact; and
- refuse to present the result as a measurement or medical recommendation.

The app never fills missing visual evidence with a hidden deterministic value. A likely cooking oil, sauce, or portion can be represented as an explicit assumption and range, then corrected by the user.

### Structured Review

The selected review screen shows:

- meal name and time;
- best calories and plausible range at equal visual prominence;
- confidence and reasons;
- every detected item with portion and calories;
- protein, carbohydrate, fat, and fibre totals;
- assumptions;
- the optional high-impact clarification; and
- **Edit** and **Confirm Meal** actions.

The user can change the meal date, food names, portions, item calories, macro values, assumptions, and clarification answer. Confirmation stores the resulting values as user-confirmed estimates, not as measured truth.

### Daily Nutrition

Daily intake uses confirmed meals only. The app displays:

- a point total from confirmed best estimates;
- a combined lower-to-upper range;
- macro totals; and
- an optional user-entered goal.

When dietary HealthKit read access returns samples, the dashboard can include nutrition entered by other apps and avoid double counting app-owned samples through metadata. When those samples are unavailable, the dashboard explicitly labels the value **App meals** and uses confirmed local meals rather than implying complete HealthKit coverage.

## HealthKit Nutrition Writes

The app requests write access for dietary energy, protein, carbohydrates, total fat, and fibre. Each quantity sample carries app-specific metadata containing the meal UUID, revision, and source.

Confirmation follows this order:

1. Save the confirmed local meal with `healthKitSyncState = pending`.
2. Query this app's HealthKit samples for the meal UUID.
3. If matching revision samples already exist, mark the meal synchronized without writing duplicates.
4. If older revision samples exist, delete only this app's matching samples.
5. Write the current revision samples.
6. Persist returned sample identifiers and mark the meal synchronized.

Editing increments the revision and repeats reconciliation. Deleting removes only samples created by this app and keeps a local deletion tombstone until the next Mac snapshot acknowledges it.

If HealthKit writing fails or is not authorized, the local meal remains confirmed and visible with a clear `Not written to HealthKit` status and a retry command. A failed HealthKit write never silently removes intake from the app dashboard.

## Vercel Meal Proxy

### Endpoint

`POST /api/meal-estimate`

Request requirements:

- `Authorization: Bearer <personal access token>`;
- `multipart/form-data` with one JPEG image;
- maximum body size 2.5 MB;
- optional note up to 500 characters;
- BCP 47 locale, IANA time zone, local meal timestamp, and client request UUID; and
- no HealthKit samples, scores, profile, diagnosis, or habit data.

Responses use stable error codes and a versioned JSON body. Success returns:

- `schemaVersion` and `requestId`;
- `mealName`;
- itemized food components;
- point and range calorie totals;
- protein, carbohydrate, fat, and fibre totals;
- qualitative confidence plus reasons;
- assumptions;
- zero or one clarification with fixed answer options and an estimated impact description; and
- non-medical warnings.

The proxy validates MIME type, JPEG signature, size, note length, locale shape, request UUID, and authorization before calling OpenAI.

### OpenAI Contract

- Endpoint: Responses API.
- Model: `gpt-5.6-terra` through `OPENAI_MODEL`.
- Image detail: `high`.
- Output: strict JSON Schema through Structured Outputs.
- Storage: `store: false`.
- Tools, web search, file storage, conversation state, and background mode: disabled.
- Timeout: 45 seconds at the proxy, with one bounded retry only for retryable upstream transport or 5xx failures.

The proxy recalculates meal totals from validated item values rather than trusting a separately generated total. A valid result contains 1-30 items; each item has 1-5,000 kcal and 0-1,000 g for each macro; the complete meal has 1-10,000 kcal; and every range satisfies `lower <= best <= upper`. Clarifications contain 2-4 fixed answer options. The proxy rejects negative or non-finite values, inverted ranges, unknown enum values, missing fields, out-of-bound values, and point estimates outside their ranges. Macro-to-energy consistency is a warning signal, not a mechanism for silently overwriting the model or user values.

### Model Change Control

`OPENAI_MODEL` is configurable so a deprecation does not require an iOS release. A model alias change is deployed only after:

- schema contract tests pass;
- the fixed meal fixture suite produces valid, reviewable results;
- no material regression appears in item recognition, ranges, or clarification quality; and
- the user-facing consent remains accurate.

The app accepts only the supported schema version. An unknown version produces a safe `Update required` state rather than attempting best-effort decoding.

## Proxy Security and Privacy

- `OPENAI_API_KEY`, `APP_ACCESS_TOKEN`, and `OPENAI_MODEL` live in Vercel environment variables and never in source control or the iOS binary.
- A random 256-bit access token is generated during deployment, entered once in the app's setup screen, and stored in Keychain.
- Token comparison is constant-time and failures return a generic unauthorized response.
- Vercel WAF applies a fixed-window rule to `/api/meal-estimate`, initially 10 requests per minute per IP, while the app permits only one in-flight analysis.
- The OpenAI project has a user-approved usage budget and alerts before production requests are enabled.
- Application logs contain request UUID, status, latency, response size, and model identifier only. They exclude authorization headers, photos, notes, prompts, and model output.
- The function processes the JPEG in memory and writes no request or response body to disk, object storage, a database, or Vercel Blob.
- Responses use `Cache-Control: no-store`.
- Secrets are rotatable without rebuilding the scoring or persistence layers.

The privacy copy must be precise: this app and its Vercel proxy do not retain the photo server-side, but OpenAI may retain API customer content in abuse-monitoring logs for up to 30 days under default API data controls. OpenAI states that API data is not used to train models unless the account opts in. The consent screen links to [OpenAI API data controls](https://developers.openai.com/api/docs/guides/your-data).

## Mac Migration and Read-Only Mirror

### Pairing Transport

Health snapshots and pairing secrets must not travel over the existing unauthenticated LAN HTTP endpoint.

The Mac server gains a separate HTTPS sync listener with a locally generated certificate and random bearer token. The ordinary dashboard listener binds to `127.0.0.1` only, while the authenticated sync listener binds to the selected LAN interface. Pairing presents a QR code and equivalent text containing:

- host and HTTPS port;
- certificate SHA-256 fingerprint; and
- one-time bearer token.

The iPhone stores the endpoint, certificate pin, and token in Keychain. It accepts the self-signed certificate only when the presented certificate fingerprint exactly matches the pin. The ordinary web dashboard can continue using localhost HTTP because it does not traverse the network.

The certificate, private key, token, and pairing state live outside source control in the local data directory with owner-only file permissions. Regenerating pairing credentials invalidates the old iPhone connection.

### One-Time Import

`GET /api/mobile/bootstrap` returns a versioned snapshot of habits, habit entries, and profile only. It does not send the Mac's stored Health history to the iPhone because HealthKit is authoritative there.

Migration is two-phase:

1. The iPhone downloads and validates the bootstrap payload.
2. SwiftData persists all records in one transaction.
3. The iPhone verifies counts and a payload digest.
4. The user confirms that the imported habits and history are visible.
5. The iPhone posts the digest to `POST /api/mobile/claim-primary`.
6. The Mac marks the iPhone primary and disables web mutations without deleting existing files.

If any step before claim fails, the Mac remains editable and the iPhone can discard or retry the incomplete migration.

### Ongoing Snapshot Sync

After migration, the iPhone sends a complete, versioned snapshot to `POST /api/mobile/snapshot`. It includes normalized Health summaries, habits, entries, profile, confirmed meal metadata, deletion tombstones, and generation metadata, but no photos or secrets.

Each snapshot has a monotonic sequence and UUID. The Mac:

- authenticates and validates the entire payload before writing;
- rejects stale sequences and duplicate UUIDs idempotently;
- writes all related JSON files through the existing atomic transaction mechanism; and
- acknowledges the accepted sequence so the iPhone can clear acknowledged tombstones.

Sync is attempted after relevant changes and whenever the app enters the foreground. If the Mac is unavailable, the iPhone records a nonblocking pending state and retries on the next foreground refresh or manual Sync command. The design does not promise execution while the iOS app is suspended.

After claim, every legacy mutation route, including `/api/health/import`, habit completion, profile, reset, and meal mutation routes, returns a stable read-only error. Only the authenticated snapshot and pairing routes can change mirrored data. The web UI renders the data and explains that edits happen on iPhone.

## Error Handling

### HealthKit

- Missing optional samples produce `Unavailable`, never invented zeros.
- Authorization or query errors affect only sections whose required inputs are unavailable; independent sections continue working.
- A failed nutrition write leaves the local confirmed meal intact and retryable.
- Duplicate reconciliation is based on app metadata and meal revision.
- Unsupported or malformed samples are skipped with local diagnostics that contain no private values.

### AI Analysis

- No network: offer **Retry**, **Save as Pending**, or **Manual Entry**.
- Timeout or retryable upstream failure: one proxy retry, then a stable unavailable error.
- Unauthorized token: open a setup-repair path without exposing the token.
- Rate limit: show a retry time and retain the local draft.
- Refusal or unusable image: preserve the photo locally and request a clearer image or manual entry.
- Invalid schema or numeric bounds: reject the estimate and do not alter intake.
- Low confidence: require visible assumptions and a clarification or manual review; never auto-confirm.
- App termination during upload: retain the pending draft and do not create a meal.

### Local Persistence

- SwiftData writes use repository transactions and stable domain validation.
- Migration failures do not partially mark the iPhone primary.
- A corrupted cache is deleted and recomputed; corrupted source records surface a recovery error and are never silently reset.
- Destructive reset actions require explicit typed confirmation and never erase HealthKit samples from other apps.

### Mac Sync

- Certificate mismatch stops sync and requires re-pairing.
- Invalid auth, schema, digest, or sequence causes no file writes.
- A failed atomic snapshot keeps the prior Mac data set intact.
- Mac unavailability never blocks iPhone dashboard, habit, meal, or HealthKit behavior.

## Testing Strategy

### Swift Unit Tests

- Health summary normalization and authorization-state presentation.
- Sleep reconstruction, stages, missing values, and overlap resolution.
- Starts at `07:59:59`, exactly `08:00:00`, and `08:00:01` across offsets and daylight-saving transitions.
- Sleep, recovery, relationship, and gamification fixture parity with Node.
- SwiftData CRUD, migration, rollback, archive history, and deletion tombstones.
- Daily meal aggregation, range summation, optional goals, and calendar-day assignment.
- HealthKit metadata construction, idempotent reconciliation, edit, retry, and delete state machines through a fake repository.
- AI response decoding, schema-version rejection, numeric validation, and confidence presentation.
- Cache invalidation by analysis version and source fingerprint.

### Node and Proxy Tests

- Authorization, constant-time secret checks, method handling, content type, image signature, size, and note limits.
- Strict request and response schema validation.
- Mocked OpenAI success, refusal, timeout, malformed output, retryable 5xx, and non-retryable errors.
- No second upstream call for invalid local input.
- No body, token, prompt, or output values in application logs.
- `store: false`, expected model, high image detail, no tools, and response schema are present in the upstream request.
- Range, total, item-count, finite-number, and enum invariants.
- `Cache-Control: no-store` and stable public error codes.

### Cross-Platform Parity Tests

Canonical, de-identified fixtures are executed by both the Node and Swift engines. The suite covers complete and sparse Health records, all sleep stages, naps, day boundaries, baseline formation, heart values, trends, habits, XP, and rank transitions.

The port is accepted only when:

- integer scores and classifications match exactly;
- missingness decisions match exactly;
- floating-point statistics remain inside named tolerances; and
- user-visible reason codes map to equivalent language.

### Meal Evaluation Fixtures

A fixed, attributed set of at least 24 Nutrition5k test-split images covers different calorie quartiles, ingredient counts, simple plates, and mixed dishes. Ground-truth calories and macros come from the dataset metadata. A separate eight-case prompt-only review set covers common Singapore dish names and hidden-oil, sauce, and portion ambiguities without pretending to provide image-ground-truth accuracy.

Before the first model deployment and every model change:

- 100% of successful model responses must satisfy the strict schema and numeric invariants;
- the expected primary food category must appear in at least 90% of Nutrition5k cases;
- median absolute percentage error of the best calorie estimate must be at most 30%;
- the returned calorie range must include ground truth in at least 80% of cases;
- every low-confidence or materially ambiguous case must expose an assumption or clarification; and
- no case may be auto-confirmed or described as a measurement.

These thresholds are an internal regression gate, not a clinical validation claim. A model that misses the gate is not promoted; manual meal entry remains available. No production meal photo or personal health record is committed to the repository or sent through automated CI.

### UI and Accessibility Tests

- First launch, HealthKit permission, partial data, and no-data states.
- Daily Command layout on supported iPhone sizes, Dynamic Type sizes, dark appearance if enabled, and landscape where applicable.
- VoiceOver labels and order for scores, ranges, quest controls, meal items, and camera actions.
- Camera denied, photo-library denied, cancellation, offline draft, manual entry, analysis, clarification, editing, confirmation, and deletion.
- Long food names, large calorie values, loading states, and errors do not resize or overlap controls.
- Reduce Motion removes nonessential transitions.

### Real-Device Verification

- Install and launch on the user's signed iPhone.
- Read actual Apple Watch sleep, stages, steps, workouts, energy, and heart samples.
- Verify the 120-day default history and inclusive 08:00 attribution.
- Confirm the dashboard remains functional with the Mac powered off.
- Analyze a consented test meal, edit it, confirm it, and verify one set of HealthKit dietary samples.
- Relaunch and verify local persistence and no duplicate samples.
- Edit and delete the test meal and verify HealthKit reconciliation.
- Turn the Mac on, pair over the pinned HTTPS channel, migrate, sync, and verify the web mirror.
- Turn the Mac off during a pending sync, continue using the app, then verify foreground retry after the Mac returns.

## Delivery Stages

Each stage is independently buildable and testable:

1. **Native foundation**: dependency boundaries, SwiftData, HealthKit repository, analysis parity, and Daily Command read-only dashboard.
2. **Local ownership**: quests, profile, settings, app-owned edits, one-time Mac bootstrap import, and primary-device claim.
3. **Nutrition foundation**: local meal models, manual entry, HealthKit nutrition reads/writes, daily Fuel section, and reconciliation tests.
4. **AI meal capture**: camera flow, consent, Structured Review, Vercel proxy, OpenAI contract, WAF rule, and deployment documentation.
5. **Mac mirror**: pinned HTTPS pairing, versioned snapshots, read-only web state, retries, and live data-safety verification.

The implementation may be installed for testing after each stage, but the completed feature is not declared done until every acceptance criterion below passes.

## Acceptance Criteria

- The iPhone launches directly into a native Daily Command dashboard, not a sync form or embedded website.
- The dashboard shows HealthKit-derived sleep, activity, heart, quest, and nutrition information with clear missing states.
- Current Node and new Swift outputs match on the parity suite.
- Sleep beginning at or before 08:00 is attributed to the previous sleep day, including existing and newly read history.
- Habits, completions, profile, meals, and progress persist across force quit and device restart.
- With the Mac switched off, all dashboard, habit, manual meal, HealthKit, and cached-history functions remain available.
- A food photo sends only the sanitized image, optional note, locale, and meal-time metadata to the proxy.
- The result includes itemization, best calories, a plausible range, macros, confidence, assumptions, and at most one clarification.
- No AI result changes daily intake before explicit confirmation.
- Confirming a meal updates the local dashboard immediately and writes at most one current revision of each dietary HealthKit type.
- Retrying, editing, and deleting a meal cannot create duplicate app-owned HealthKit samples.
- Offline or failed analysis retains a safe local draft or permits manual entry.
- The OpenAI key is absent from the repository and app binary; personal proxy and Mac pairing tokens are stored in Keychain.
- The proxy writes no photo, note, prompt, or model result to its storage or application logs.
- AI consent accurately discloses OpenAI processing and default API abuse-monitoring retention.
- Mac migration is transactional and never deletes the original local JSON data.
- After migration, the Mac dashboard is read-only and accepts only authenticated, TLS-pinned, monotonically ordered snapshots.
- Mac sync failure never blocks or rolls back an iPhone action.
- Full Node tests, Swift tests, unsigned build, signed real-device build, UI checks, and data-integrity checks pass.

## Data Safety and Repository Rules

- Never commit production HealthKit data, meal photos, access tokens, certificates, private keys, OpenAI keys, Vercel environment files, or user-specific Xcode state.
- Do not overwrite the user's signing settings in `project.pbxproj`.
- Preserve and fingerprint live `data/` files before migration or deployment that can mutate them.
- The one-time import copies Mac app data to iPhone before the Mac becomes read-only; it does not erase the source.
- Test and demo fixtures must be synthetic or de-identified.
- Add generated `.superpowers/` visual-companion files to `.gitignore`; they are design scratch space, not product source.

## Approaches Considered

1. **Native iPhone app plus narrow AI proxy**. Approved because it works with the Mac off, keeps HealthKit local, protects the API key, and provides the cleanest iOS experience.
2. **Full cloud health backend**. Rejected because it adds accounts, synchronization conflicts, privacy burden, and unnecessary health-data storage for one person.
3. **Continue using the Mac as the backend**. Rejected because food analysis and the dashboard would fail whenever the Mac is unavailable.
4. **Put the OpenAI key directly in the app**. Rejected because client applications cannot reliably protect API secrets.
5. **Automate a specific personal ChatGPT conversation**. Rejected because a ChatGPT chat is not a stable external application API or structured persistence boundary.
6. **CloudKit synchronization**. Rejected for HealthKit-derived personal health information under Apple's current health-data rules.
7. **AI chat as the meal interface**. Rejected because a structured review makes ranges, assumptions, ingredients, and confirmation state easier to inspect and validate.

## Deployment Prerequisites

The user will create and authorize:

- a Vercel account and project;
- an OpenAI API project with separate API billing;
- a scoped OpenAI API key stored only in Vercel;
- the random personal proxy token; and
- the Vercel WAF rate-limit rule.

Codex can prepare the source, commands, environment-variable names, tests, and deployment flow, but account creation, billing consent, and secret entry require the user's authenticated approval.
