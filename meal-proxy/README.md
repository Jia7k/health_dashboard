# Meal Proxy

The meal proxy accepts one sanitized JPEG and returns a user-reviewable estimate. It is not a medical measurement service and it must not auto-confirm a meal.

## Nutrition5k Regression Gate

`tests/fixtures/meal-evaluation/nutrition5k-manifest.json` pins 24 official Nutrition5k held-out overhead RGB PNG sources. The manifest records each source object's immutable GCS generation and PNG SHA-256 separately from any local derived JPEG hash. The actual GCS object path begins `nutrition5k_dataset/imagery/realsense_overhead/...`; the repository's conceptual `imagery/realsense_overhead/...` directory omits the bucket-prefix segment. It also records the official repository revision, metadata/split object pins, CC BY 4.0 attribution, paper citation, and the California-cafeteria limitation.

The eight named Singapore cases are qualitative human-review prompts only. They have no fabricated nutrition ground truth, image score, or promotion weight.

To retrieve the ignored local fixture PNGs after reviewing the dataset license:

```sh
npm run fixtures:fetch -- --accept-license
```

This command fetches only the 24 manifest-pinned official objects. It verifies every existing/downloaded PNG hash, follows only approved official HTTPS object URLs, and writes only to the ignored fixture image directory. It is intentionally excluded from ordinary tests and CI.

To run the paid model gate, all three conditions are mandatory: the literal confirmation flag, a nonempty `OPENAI_API_KEY` in the environment, and a bounded `OPENAI_MODEL` name. A funded OpenAI account, known budget, and explicit authorization for the expected cost are also required before invoking it.

```sh
npm run evaluate:model -- --confirm-paid-run
```

The evaluator imports the production prompt, JSON schema, validator, retry policy, and OpenAI adapter. It verifies all 24 source PNG hashes, converts each official PNG to a bounded JPEG before the JPEG adapter sees it, processes cases sequentially, and writes only de-identified numeric/result metadata to ignored `artifacts/meal-evaluation/`. It never evaluates personal photos. SIGINT/SIGTERM preserve only completed de-identified records and create no promotion success marker.

The thresholds are internal regression controls only: all 24 official records must be valid successes with no missing, duplicate, malformed, unknown, or invalid-ID rows; strict production-schema/numeric pass rate of 100%; exact primary-category recognition of at least 90%; calorie MdAPE at most 30%; calorie range coverage at least 80%; disclosure for every low-confidence/materially ambiguous result; and no auto-confirmation/measurement claims. Passing does not establish medical validity, one-photo measurement accuracy, or generalization to Singapore cuisine.

Ordinary `npm test` remains offline and does not run fixture retrieval or paid evaluation.

## Source and local verification

`vercel.json` uses the current [Vercel project configuration schema](https://vercel.com/docs/project-configuration/vercel-json) and applies security headers only to `/api/meal-estimate`. The Vercel project root must be `meal-proxy`; its only function source is `api/meal-estimate.mjs`. There are no rewrites, public assets, analytics, extra functions, endpoint URL, credential, account identifier, or project identifier in tracked source.

The proxy pins `24.x` in `package.json`, matching the supported Node major documented by [Vercel Node.js versions](https://vercel.com/docs/functions/runtimes/node-js/node-js-versions). Vercel applies supported minor and patch updates. `.env.example` is deliberately limited to the three empty names required by the proxy. Local `.env` files, Vercel state, generated token files, downloaded evaluation images, and evaluation artifacts are ignored.

Run the repository tests and the deployment audit before any human deployment step:

```sh
npm test
node --test tests/meal-proxy-deployment.test.mjs
```

These are source/local checks only. They do not establish a paid model result, an account control, a deployed endpoint, or a physical-device result.

## Paid model gate

Do not set `OPENAI_MODEL` until Task 7 has a paid promotion report for one exact evaluated catalog identifier. The initial candidate is `gpt-5.6-terra`: the current official model catalog identifies it as the balance-of-cost-and-quality image-input model and currently exposes no distinct dated Terra snapshot. Re-evaluate the complete gate before any model identifier change, including when OpenAI later publishes a dated snapshot or replacement alias. This checkout has no approved promotion result yet, so keep `OPENAI_MODEL=` empty in the example until the paid gate passes. The evaluator remains opt-in and must be authorized separately with its documented confirmation flag, funded project, and expected-cost approval.

API estimates are not medical advice or measurements. One photo has limited accuracy, especially for hidden oil, sauce, portion size, and cuisines unlike the benchmark. A passing paid evaluator is still not medical validation or a guarantee for a personal meal.

## Account and deployment gate

This section is an authenticated-human handoff, not evidence that any item is configured.

1. Create or use a dedicated OpenAI API project, enable API billing, and configure a monthly budget plus notification alerts. The [OpenAI project guide](https://help.openai.com/en/articles/9186755-managing-projects-in-the-api-platform) describes the budget as a soft alert threshold: requests can continue after it is exceeded.
2. Create a scoped project API key with the smallest appropriate permissions, following [API key permissions](https://help.openai.com/en/articles/8867743-assign-api-key-permissions) and [key safety](https://help.openai.com/en/articles/5112595-best-practices-for-api-key-safety). Enter it directly as Vercel `OPENAI_API_KEY`; never place it in the iPhone app or a browser client.
3. Generate a 32-byte personal bearer token locally with `openssl rand -hex 32`. Enter it directly as Vercel `APP_ACCESS_TOKEN`, then enter it once in the app's replacement-only Keychain field. Do not reveal, copy, or retain the generated value in chat, shell history, source, screenshots, issue comments, logs, or CI output.
4. Set Vercel `OPENAI_MODEL` only to the exact evaluated catalog identifier from the passed Task 7 report. The initial candidate is `gpt-5.6-terra`; re-run the complete paid evaluation before changing it.
5. In the current Vercel product controls, configure a fixed-window rule for `/api/meal-estimate`: 60-second window, 10 requests, source IP key, and blocking `429` action. The [Vercel WAF rate-limiting documentation](https://vercel.com/docs/vercel-firewall/vercel-waf/rate-limiting) describes the available fixed-window/IP controls and the first-use pricing review. Do not accept that review or publish the rule without the account holder.
6. After the paid model, account controls, and route audit have direct evidence, deploy from `meal-proxy` using the documented [environment-variable](https://vercel.com/docs/environment-variables) and [CLI deployment](https://vercel.com/docs/cli/deploying-from-cli) procedures. Enter only the resulting HTTPS function endpoint in the app.

Before deployment, directly verify that an intended Vercel project is already authenticated and selected, all three environment names exist for the intended environment without displaying values, OpenAI billing/budget alerts are confirmed, the WAF rule is confirmed, and no other route or repository secret can be exposed. [Vercel linking](https://vercel.com/docs/cli/link) can create a project, so do not use it casually. Environment changes apply only to new deployments.

No key, token, photo, note, model request/response body, HealthKit export, or personal nutrition value may enter chat, shell history, source, screenshots, issue comments, logs, or CI output. The app and proxy do not intentionally retain photos server-side. That is not a zero-retention promise from providers: [OpenAI API data controls](https://developers.openai.com/api/docs/guides/your-data) state that API data is not used for training unless an account opts in, while default abuse-monitoring content can be retained up to 30 days with exceptions and flagged images can be retained for manual review.

## Non-sensitive deployed smoke checks

Run these only after the paid and account/deployment gates have direct evidence. The checker prompts silently for both the HTTPS base URL and valid bearer token. It passes the token to curl only through a configuration stream on standard input, never through process arguments, tracked files, command history, output, or response output. It creates a mode-restricted temporary directory, removes it through an exit trap, and unsets sensitive variables.

```zsh
zsh meal-proxy/scripts/smoke-check.zsh
```

The checker makes only non-sensitive error requests and prints concise pass/fail labels. It locally asserts the exact `405 METHOD_NOT_ALLOWED` envelope for `GET`, the exact and indistinguishable `401 AUTH_REQUIRED` envelope for missing and deliberately wrong bearers, and the exact `415 INVALID_CONTENT_TYPE` envelope for a valid-bearer JSON request. It also asserts `Cache-Control: no-store`, `X-Content-Type-Options: nosniff`, `Referrer-Policy: no-referrer`, and `X-Frame-Options: DENY` on every response. It never submits an image, note, prompt, or paid model request.

A valid non-personal test image may be used only after the paid model gate and real deployment are configured. Check only that its response conforms to the strict schema; do not print or save the image, note, prompt, model body, token, or personal nutrition values. Confirm platform logs and local command output contain none of those values.
