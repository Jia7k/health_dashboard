# AI Meal Analysis Activation Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Activate the already-implemented Good Day Guild camera-to-nutrition workflow through a private OpenAI/Vercel deployment and verify one complete meal on the physical iPhone.

**Architecture:** Good Day Guild keeps meals, drafts, profile data, and HealthKit-derived data on the iPhone. A stateless Vercel function receives one sanitized JPEG plus meal-local context, calls the OpenAI Responses API, validates the structured estimate, returns it to the app, and retains no application database or photo store.

**Tech Stack:** Swift 5, SwiftUI, SwiftData, HealthKit, PhotosUI, UIKit, Node.js 24, OpenAI JavaScript SDK, OpenAI Responses API, Vercel Functions, XCTest/XCUITest, Node test runner.

## Global Constraints

- Work from a clean checkout of `origin/main`; do not modify or clean `/Users/jiarong/Documents/habitTracker`, which contains unrelated uncommitted work.
- Never put an OpenAI API key or personal bearer token in source, Git, chat, command arguments, screenshots, logs, CI, or test fixtures.
- Never paste either secret into this plan or any committed document.
- The app remains usable for manual meal entry without AI consent, an endpoint, a token, a network connection, Vercel, or OpenAI.
- Send only one sanitized JPEG, an optional note, locale, time zone, local meal timestamp, and request UUID.
- Never send HealthKit records, health scores, profile fields, birth year, heart context, habits, goals, or meal history to OpenAI.
- Require current user consent before every photo-analysis workflow can send a request.
- Treat every result as an editable estimate with a visible calorie range, confidence, assumptions, and optional clarification.
- Do not auto-confirm a model result.
- Use `gpt-5.6-terra` as the evaluation candidate because the current official model catalog identifies it as the balance-of-cost-and-quality image-input model and currently lists no distinct dated Terra snapshot.
- Re-run the paid evaluation before changing `OPENAI_MODEL`.
- Do not run the paid evaluation until the user has enabled API billing, reviewed expected spend, set budget alerts, and explicitly approved the paid run.
- Do not deploy until the paid gate passes and the intended Vercel account/project, environment variables, and rate-limit rule are confirmed.
- The production Vercel route is only `/api/meal-estimate`.
- The production rate limit is a 60-second fixed window, 10 requests per source IP, with blocking `429`.
- The physical-device test uses a non-sensitive meal photo and records only pass/fail, never the image or nutrition values.

---

### Task 1: Establish the Canonical Clean Workspace

**Files:**
- Read: `/Users/jiarong/Documents/habitTracker`
- Read: `/Users/jiarong/Documents/Codex/2026-07-10/is-it/work/habitTracker`
- Create at execution time: `/Users/jiarong/Documents/habitTracker-good-day-guild`

**Interfaces:**
- Consumes: `origin/main` at or after merge commit `8f36cd7`.
- Produces: a clean isolated Git worktree used for every remaining task.

- [ ] **Step 1: Confirm the old workspace remains dirty and untouched**

Run:

```bash
git -C /Users/jiarong/Documents/habitTracker status --short
```

Expected: existing modified and untracked files are listed. Do not stash, reset, clean, checkout, or overwrite them.

- [ ] **Step 2: Confirm the latest remote branch contains Good Day Guild**

Run:

```bash
git -C /Users/jiarong/Documents/habitTracker show-ref --verify refs/remotes/origin/main
git -C /Users/jiarong/Documents/habitTracker log -1 --oneline origin/main
```

Expected: `origin/main` resolves successfully and its history contains merge commit `8f36cd7` or a newer descendant.

- [ ] **Step 3: Create the isolated worktree**

Use the `superpowers:using-git-worktrees` skill. Create a new local branch named `codex/activate-ai-meals` from `origin/main` at:

```text
/Users/jiarong/Documents/habitTracker-good-day-guild
```

Expected: the new worktree is clean, contains `ios-health-sync/MealCaptureView.swift`, and contains `meal-proxy/api/meal-estimate.mjs`.

- [ ] **Step 4: Verify the baseline**

Run:

```bash
cd /Users/jiarong/Documents/habitTracker-good-day-guild
npm test
xcodebuild test \
  -project ios-health-sync/HabitHealthSync.xcodeproj \
  -scheme HabitHealthSync \
  -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro' \
  -only-testing:HabitHealthSyncTests
git diff --check
```

Expected: 312 Node tests pass, 242 native unit tests pass, and `git diff --check` prints nothing.

---

### Task 2: Record the Deployable Model Rule

**Files:**
- Modify: `meal-proxy/README.md`
- Modify: `tests/meal-proxy-deployment.test.mjs`

**Interfaces:**
- Consumes: the official OpenAI model page for `gpt-5.6-terra` and the existing paid evaluation gate.
- Produces: documentation that permits the exact evaluated catalog identifier while still requiring re-evaluation before any model change.

- [ ] **Step 1: Write the failing documentation assertion**

Replace the immutable-only assertion in `tests/meal-proxy-deployment.test.mjs` with:

```js
assert.match(
  proxyReadme,
  /OPENAI_MODEL.*exact evaluated catalog identifier.*gpt-5\.6-terra.*re-evaluat.*before.*change/is
);
```

- [ ] **Step 2: Run the focused test and confirm failure**

Run:

```bash
node --test tests/meal-proxy-deployment.test.mjs
```

Expected: FAIL because `meal-proxy/README.md` still prohibits every alias and does not contain the new evaluated-catalog rule.

- [ ] **Step 3: Update the paid-model and deployment rules**

In `meal-proxy/README.md`, replace the immutable-only requirement with these exact requirements:

```markdown
Set `OPENAI_MODEL` only to the exact evaluated catalog identifier recorded by the paid promotion run. The initial candidate is `gpt-5.6-terra`: the current official model catalog identifies it as the balance-of-cost-and-quality image-input model and currently exposes no distinct dated Terra snapshot. Re-run the complete paid evaluation before changing this identifier, including when OpenAI later publishes a dated snapshot or replacement alias.
```

Update the numbered deployment step to require the same exact evaluated identifier.

- [ ] **Step 4: Run focused and complete offline tests**

Run:

```bash
node --test tests/meal-proxy-deployment.test.mjs
npm test
```

Expected: the deployment test passes and all 312 offline Node tests pass.

- [ ] **Step 5: Commit the model rule**

Run:

```bash
git add meal-proxy/README.md tests/meal-proxy-deployment.test.mjs
git commit -m "docs: align meal model gate with current catalog"
```

Expected: one commit containing only the documentation rule and its regression assertion.

---

### Task 3: Complete the User-Owned OpenAI Gate

**Files:**
- Read: `meal-proxy/README.md`
- Generate locally and keep ignored: `tests/fixtures/meal-evaluation/images/`
- Generate locally and keep ignored: `artifacts/meal-evaluation/gpt-5.6-terra/`

**Interfaces:**
- Consumes: a dedicated funded OpenAI API project, a restricted API key entered privately by the user, and explicit paid-run approval.
- Produces: a successful `promotion-passed.json` for `gpt-5.6-terra`, or a documented failed gate with no deployment.

- [ ] **Step 1: User configures the OpenAI project**

In the OpenAI Platform dashboard, the user:

1. Creates or selects a dedicated Good Day Guild project.
2. Enables API billing.
3. Sets monthly budget alerts and notification recipients.
4. Creates a restricted project API key with only the access needed to call the Responses API.
5. Stores the key in their password manager and does not send it through chat.

Expected: the user confirms completion without disclosing the key.

- [ ] **Step 2: Review and accept the fixture license**

Run:

```bash
cd /Users/jiarong/Documents/habitTracker-good-day-guild
npm run fixtures:fetch -- --accept-license
```

Expected: exactly 24 pinned Nutrition5k images are present under the ignored fixture directory and their SHA-256 checks pass.

- [ ] **Step 3: Load the API key without shell-history exposure**

In the user's own interactive Zsh terminal, run:

```zsh
read -r -s "OPENAI_API_KEY?OpenAI API key: "
echo
export OPENAI_API_KEY
export OPENAI_MODEL='gpt-5.6-terra'
```

Expected: no secret is echoed. `OPENAI_MODEL` is the literal evaluated candidate.

- [ ] **Step 4: Obtain explicit paid-run approval**

Before making model calls, report that the evaluation will process 24 non-personal benchmark images sequentially and may incur OpenAI API charges. Continue only after the user explicitly approves that paid run.

- [ ] **Step 5: Run the paid evaluation**

In the same user terminal:

```zsh
cd /Users/jiarong/Documents/habitTracker-good-day-guild
npm run evaluate:model -- --confirm-paid-run
evaluation_status=$?
unset OPENAI_API_KEY OPENAI_MODEL
test "$evaluation_status" -eq 0
```

Expected: exit code `0`, a de-identified summary, and `promotion-passed.json` under the ignored `artifacts/meal-evaluation/gpt-5.6-terra/` directory. If the command exits nonzero, stop; do not deploy or weaken thresholds.

- [ ] **Step 6: Review the promotion without exposing model responses**

Inspect only the aggregate and promotion fields:

```bash
find artifacts/meal-evaluation/gpt-5.6-terra -name promotion-passed.json -print
```

Expected: exactly one marker from the approved run. Do not print personal data, raw images, or full model responses.

---

### Task 4: Deploy the Stateless Vercel Proxy

**Files:**
- Read: `meal-proxy/vercel.json`
- Read: `meal-proxy/.env.example`
- Create locally and keep ignored: `meal-proxy/.vercel/`
- Create temporarily outside Git: one mode-`0600` bearer-token file

**Interfaces:**
- Consumes: the passed model gate, an intended Vercel account, `OPENAI_API_KEY`, `APP_ACCESS_TOKEN`, and `OPENAI_MODEL=gpt-5.6-terra`.
- Produces: one authenticated HTTPS endpoint for `/api/meal-estimate`.

- [ ] **Step 1: Run the source deployment audit**

Run:

```bash
cd /Users/jiarong/Documents/habitTracker-good-day-guild
npm test
node --test tests/meal-proxy-deployment.test.mjs
```

Expected: all tests pass before any deployment state is created.

- [ ] **Step 2: Authenticate the pinned Vercel CLI**

Run from `meal-proxy`:

```bash
npx --yes vercel@56.2.1 login
npx --yes vercel@56.2.1 whoami
```

Expected: browser authentication completes and `whoami` prints the intended Vercel account name.

- [ ] **Step 3: Link a dedicated Vercel project**

Run:

```bash
cd /Users/jiarong/Documents/habitTracker-good-day-guild/meal-proxy
npx --yes vercel@56.2.1 link
```

Choose a dedicated project whose root is the current `meal-proxy` directory. Do not link the root web dashboard.

Expected: ignored `.vercel/project.json` exists and identifies the intended project.

- [ ] **Step 4: Create the personal bearer token without terminal output**

Run:

```bash
umask 077
token_file="$HOME/.good-day-guild-app-token"
test ! -e "$token_file"
openssl rand -hex 32 > "$token_file"
chmod 600 "$token_file"
pbcopy < "$token_file"
```

Expected: the token is in the macOS clipboard and the temporary file is mode `0600`; the token is not printed.

- [ ] **Step 5: Configure production environment variables in Vercel**

In the Vercel project dashboard, add production values for:

```text
OPENAI_API_KEY
APP_ACCESS_TOKEN
OPENAI_MODEL
```

Use the dedicated OpenAI project key, paste the generated bearer token for `APP_ACCESS_TOKEN`, and set `OPENAI_MODEL` to `gpt-5.6-terra`.

Expected: all three names exist for Production, with values hidden by Vercel.

- [ ] **Step 6: Configure the route rate limit**

In Vercel Firewall, create a rule for `/api/meal-estimate` with:

```text
Window: 60 seconds
Limit: 10 requests
Key: source IP
Action: block with 429
```

Expected: the rule is enabled only after the user reviews any Vercel pricing notice.

- [ ] **Step 7: Deploy production**

Run:

```bash
cd /Users/jiarong/Documents/habitTracker-good-day-guild/meal-proxy
npx --yes vercel@56.2.1 --prod
```

Expected: deployment succeeds and returns one HTTPS production URL.

- [ ] **Step 8: Run non-sensitive deployed smoke checks**

Run:

```bash
cd /Users/jiarong/Documents/habitTracker-good-day-guild
zsh meal-proxy/scripts/smoke-check.zsh
```

Enter the production endpoint and bearer token only at the silent prompts.

Expected: method, missing-token, wrong-token, valid-token/content-type, and security-header checks all pass without invoking the model.

---

### Task 5: Configure and Verify Good Day Guild on the iPhone

**Files:**
- Read: `ios-health-sync/AISettingsView.swift`
- Read: `ios-health-sync/MealCaptureView.swift`
- Read: `ios-health-sync/MealReviewView.swift`
- Read: `ios-health-sync/README.md`

**Interfaces:**
- Consumes: the deployed HTTPS endpoint and the same bearer token stored in the temporary mode-`0600` file.
- Produces: a configured iPhone app and one successful end-to-end non-sensitive meal.

- [ ] **Step 1: Install the latest Good Day Guild build**

Open:

```text
/Users/jiarong/Documents/habitTracker-good-day-guild/ios-health-sync/HabitHealthSync.xcodeproj
```

Build the `HabitHealthSync` scheme to the connected iPhone. Confirm the installed display name remains `Good Day Guild` and bundle identifier remains `com.local.HabitHealthSync`.

Expected: the existing Good Day Guild installation updates in place and retains local SwiftData and HealthKit authorization state.

- [ ] **Step 2: Configure AI settings**

In Good Day Guild:

1. Open **More**.
2. Open the AI meal-analysis settings.
3. Enter the deployed HTTPS `/api/meal-estimate` endpoint.
4. Paste the bearer token into the replacement-only token field.
5. Save both values.
6. Tap **Test Connection**.

Expected: the connection test succeeds without sending a photo or invoking OpenAI.

- [ ] **Step 3: Clear the temporary secret copy**

After both Vercel and the iPhone contain the token, run:

```bash
token_file="$HOME/.good-day-guild-app-token"
rm -f "$token_file"
unset token_file
pbcopy </dev/null
```

Expected: the temporary file is gone and the macOS clipboard is empty.

- [ ] **Step 4: Complete current AI consent**

Read the disclosure in the app and accept only if it accurately states that a sanitized photo and meal-local context are sent to OpenAI, while HealthKit/profile/history data remain local.

Expected: the app reports current AI consent.

- [ ] **Step 5: Run one non-sensitive end-to-end meal**

On the physical iPhone:

1. Tap **Meal** or **Log meal**.
2. Take a non-sensitive food photo.
3. Add an optional preparation note.
4. Run analysis.
5. Review the calorie estimate and visible range.
6. Edit at least one field.
7. Answer the clarification if present.
8. Confirm the meal.

Expected: one confirmed estimated meal appears in Fuel and Meal history, pending drafts no longer count, and the confirmed values are written or visibly queued for retry in Apple Health.

- [ ] **Step 6: Verify privacy and recovery behavior**

Verify:

- Canceling camera or photo selection creates no meal.
- Airplane mode leaves manual entry usable.
- A failed analysis keeps a retryable sanitized draft.
- Revoking AI consent blocks future analysis but preserves confirmed meals.
- Removing the test meal removes it from Fuel and reconciles only app-owned HealthKit samples.

Expected: every behavior matches `ios-health-sync/README.md`.

---

### Task 6: Record Activation Evidence

**Files:**
- Modify: `ios-health-sync/README.md`
- Modify: `meal-proxy/README.md`

**Interfaces:**
- Consumes: passed paid evaluation, passed smoke checks, and passed physical-device acceptance.
- Produces: a non-sensitive activation record that does not contain endpoint, account, token, photo, prompt, response, or nutrition values.

- [ ] **Step 1: Add a non-sensitive acceptance record**

Add a dated note stating only:

```markdown
- Paid model gate: passed for `gpt-5.6-terra`.
- Private Vercel route smoke checks: passed.
- Physical iPhone photo → review → confirm → Fuel → HealthKit acceptance: passed.
```

Do not include identifiers, URLs, screenshots, secrets, model bodies, or personal meal values.

- [ ] **Step 2: Run final verification**

Run:

```bash
npm test
xcodebuild test \
  -project ios-health-sync/HabitHealthSync.xcodeproj \
  -scheme HabitHealthSync \
  -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro' \
  -only-testing:HabitHealthSyncTests
git diff --check
plutil -lint \
  ios-health-sync/Info.plist \
  ios-health-sync/HabitHealthSync.entitlements \
  ios-health-sync/HabitHealthSync.xcodeproj/project.pbxproj
```

Expected: 312 Node tests pass, 242 native unit tests pass, no whitespace errors appear, and all three plist/project files report `OK`.

- [ ] **Step 3: Commit the activation record**

Run:

```bash
git add ios-health-sync/README.md meal-proxy/README.md
git commit -m "docs: record AI meal activation"
```

Expected: the commit contains no endpoint, token, account identifier, personal image, or personal nutrition value.
