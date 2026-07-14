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
