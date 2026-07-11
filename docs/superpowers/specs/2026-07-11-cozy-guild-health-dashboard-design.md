# Cozy Guild Health Dashboard Design

Date: 2026-07-11
Status: Approved design, pending final written-spec review

> **Superseded sync-range guidance:** This document's 45-day instructions are historical. The approved current behavior is defined by the [120-Day Health Sync Design](2026-07-11-120-day-health-sync-design.md): 120 days by default, a 180-day maximum, bounded sequential uploads, and bounded HealthKit day work.

## Summary

Redesign the local Habit Health Tracker as a responsive game dashboard named **The Good Day Guild**. The interface uses a calm, playful guild theme without background images. It preserves the working iPhone-to-Mac Apple Health sync and adds transparent backend analysis for sleep, recovery context, health trends, habit relationships, and game progression.

The product remains a private wellness tracker. It does not diagnose disease, prescribe treatment, or clear the user for exercise.

## Goals

- Make daily habit tracking feel like completing guild quests.
- Display Apple Health totals and sleep stages in a useful, readable dashboard.
- Produce a research-informed Sleep Score with a visible formula and data-confidence state.
- Produce a transparent Recovery Context estimate using personal baselines.
- Analyse relationships between sleep, movement, and habit completion only when enough paired data exists.
- Interpret resting and general heart-rate values only relative to the user's own baseline because the user has disclosed aortic valve regurgitation.
- Preserve all existing health imports, habits, and completion history.
- Keep all application data local to the Mac and the existing local-network HealthKit bridge.

## Non-Goals

- Medical diagnosis, triage, or treatment recommendations.
- Disease-severity assessment from Apple Health data.
- Generic heart-rate labels such as "healthy," "unhealthy," "normal," or "dangerous."
- Exercise clearance or disease-specific exercise restrictions.
- Awarding or removing game progress based on involuntary health measurements.
- Reproducing Apple's private Sleep Score algorithm exactly.
- Cloud accounts, social features, leaderboards, or remote hosting.

## Product Language

- Habits become **quests**.
- Habit completion earns **XP**.
- The user has a **rank** and **level**.
- The daily home screen is the **guild board**.
- "Readiness" is renamed **Recovery Context** so it cannot be mistaken for exercise clearance.
- Health measurements use neutral phrases such as "near your baseline" and "above your recent baseline."

## Visual Design

The approved direction is **Cozy Guild**.

- Base background: pale lavender-gray.
- Navigation rail: dark aubergine.
- Primary accent: clear violet.
- Supporting accents: gold for XP, coral for attention, green for completion, and blue for sleep.
- Surfaces are white with quiet borders and restrained shadows.
- Cards use an 8px maximum radius.
- No bitmap, gradient-orb, decorative SVG, or background-image treatment.
- Typography pairs a readable system sans serif with a restrained serif accent for short guild headings.
- Desktop uses a compact left navigation rail. Mobile converts it to a stable bottom navigation bar.
- Motion is limited to XP progress, quest completion, number transitions, and chart focus states, with reduced-motion support.

## Primary Screens

### Today

- Date navigation and Apple Health sync status.
- Rank, level, total XP, and progress to next level.
- Recovery Context ring with component breakdown and confidence.
- Health summary: sleep, steps, exercise minutes, active energy, resting heart rate, daily average heart rate, sleeping heart rate, and HRV when available.
- Daily quest list with completion controls and streaks.
- One evidence-backed insight with a link to supporting days.
- Fourteen-day rhythm chart.

### Quests

- Add, edit, archive, and complete habits.
- Category, XP value, current streak, best streak, and completion history.
- No XP is generated from Apple Health measurements.

### Sleep

- Sleep Score and the points earned by each component.
- Total sleep, main sleep, naps, time in bed, efficiency, sleep start/end, and awakenings.
- Awake, Core, Deep, REM, and unspecified stage durations.
- Stage timeline when interval data is available.
- Fourteen- and twenty-eight-day trends.
- Stage values are described as wearable estimates and compared with the user's own history. They are not labelled medically normal or abnormal.

### Trends

- Health and habit charts over 14, 28, and 60 days.
- Personal heart-rate baseline bands.
- Habit-health associations with sample size, effect size, and confidence.
- "No clear pattern yet" is a valid result.

### Settings

- Sleep target, constrained to 7-9 hours and defaulting to 8 hours.
- Health sync endpoint and last successful import.
- Data export plus separately confirmed `Reset quests` and `Reset all data` controls. Quest reset preserves Health imports; all-data reset requires the exact phrase `RESET ALL DATA`.
- A health-context note that heart-rate interpretation is personal-baseline-only. The app does not ask for or infer aortic-regurgitation severity.

## Architecture

Keep the current dependency-free Node, HTML, CSS, and JavaScript stack.

Split the server into focused modules:

- `server.mjs`: HTTP routing and static files.
- `lib/storage.mjs`: validated JSON persistence and atomic writes.
- `lib/health-analysis.mjs`: sleep, baseline, confidence, and trend calculations.
- `lib/gamification.mjs`: XP, levels, ranks, and streaks.
- `lib/statistics.mjs`: robust baselines, rank correlation, and bootstrap intervals.
- `lib/validation.mjs`: API input normalization.

Use Node's built-in test runner. Do not add a database or application framework.

## Persistence And Migration

Existing health records in `data/health-imports.json` remain valid. New fields are optional, and old records receive an explicit lower data-confidence value rather than synthetic stage values.

Habits and completion entries currently live in browser local storage. Add server-side files:

- `data/habits.json`
- `data/habit-entries.json`
- `data/profile.json`

On first load after the update:

1. The browser reads the existing local-storage habits and entries.
2. If server-side habit data is empty, the browser imports the existing state once.
3. The server validates and persists the import.
4. The browser records a migration marker but retains the original local-storage data as a fallback until the server confirms success.

This migration lets the backend correlate health and habit completion without losing current history.

## Health Data Model

Each daily HealthKit record keeps the existing fields and may add:

```json
{
  "date": "YYYY-MM-DD",
  "sleepMinutes": 0,
  "mainSleepMinutes": 0,
  "napMinutes": 0,
  "inBedMinutes": 0,
  "awakeMinutes": 0,
  "coreSleepMinutes": 0,
  "deepSleepMinutes": 0,
  "remSleepMinutes": 0,
  "unspecifiedSleepMinutes": 0,
  "sleepStart": "ISO-8601 timestamp or null",
  "sleepEnd": "ISO-8601 timestamp or null",
  "longAwakenings": 0,
  "sleepSegments": [
    { "start": "ISO-8601", "end": "ISO-8601", "stage": "core" }
  ],
  "steps": 0,
  "exerciseMinutes": 0,
  "activeEnergy": 0,
  "restingHeartRate": null,
  "averageHeartRate": null,
  "sleepingHeartRate": null,
  "heartRateVariabilitySDNN": null,
  "source": "healthkit"
}
```

Sleep is attributed to the calendar date on which the main sleep episode ends. The iPhone queries a window from 18:00 on the previous day to 18:00 on the target day so sleep is not split at midnight.

Valid sleep-segment stages are `inBed`, `awake`, `core`, `deep`, `rem`, and `unspecified`.

Sleep samples are grouped by source. For overlapping sources, the app selects the source with the greatest valid detailed-stage coverage instead of summing duplicates. The largest sleep episode is main sleep; additional asleep episodes of at least 20 minutes are naps.

## iPhone HealthKit Bridge

Expand read authorization to include heart rate and HRV SDNN in addition to the existing sleep analysis, steps, active energy, Apple exercise time, resting heart rate, and workouts.

Daily average heart rate is calculated across the target day. Sleeping heart rate and HRV use the median of samples overlapping the main sleep episode and remain optional when HealthKit has no samples in that window.

The bridge sends the most recent 45 days on demand. New sleep-stage and interval fields are optional so older server versions and no-stage nights fail gracefully.

The UI continues to provide:

- Health permission request.
- Configurable local server endpoint.
- Test server connection.
- Sync progress and a human-readable result.

No-data HealthKit results continue to resolve as missing measurements rather than a failed sync.

## Sleep Score

The score follows the public structure of Apple Watch Sleep Score while using a fully documented local formula. Apple publishes weights of 50 points for duration, 30 for consistency, and 20 for interruptions, but not its exact curves.

### Duration: 50 points

```text
durationPoints = 50 * clamp(mainSleepMinutes / sleepTargetMinutes, 0, 1)
```

The default target is 480 minutes and the setting is constrained to 420-540 minutes. Longer sleep is not penalized.

### Regularity: 30 points

Use the Sleep Regularity Index over the previous 14 days. Construct minute-level asleep/awake states from sleep intervals and compute the probability that each valid minute matches the state exactly 24 hours later.

```text
regularityPoints = 30 * SRI / 100
```

At least seven valid day pairs are required. Until then this component is unavailable.

### Continuity: 20 points

Twelve points come from sleep efficiency:

```text
efficiency = mainSleepMinutes / mainSleepSessionMinutes
efficiencyPoints = 12 * clamp((efficiency - 0.70) / 0.25, 0, 1)
```

Eight points come from internal awake episodes lasting at least five minutes:

```text
awakeningPoints = 8 * clamp(1 - longAwakenings / 4, 0, 1)
```

### Missing Components

The score is the weighted mean of available components, rescaled to 0-100. It always displays data coverage, such as `80% data coverage`, so a partial score cannot be mistaken for a full measurement.

Use current Apple labels:

- 0-40: Very Low
- 41-60: Low
- 61-80: OK
- 81-95: High
- 96-100: Very High

Sleep-stage percentages do not contribute points. Independent validation shows that consumer wearables are better suited to broad stage trends than exact nightly stage grading.

## Recovery Context

Recovery Context is a wellness estimate, not an exercise or medical clearance.

After 28 calendar days of calibration, calculate:

```text
Recovery Context =
  50% Sleep Score
  20% HRV baseline component
  15% resting-heart-rate baseline component
  15% previous-day activity-load component
```

Before calibration completes, show the Sleep Score and a `Calibrating N/28 days` state instead of a confident Recovery Context number.

### Personal Heart Baselines

For HRV and resting heart rate, calculate a robust 28-day rolling median and median absolute deviation. Require at least 14 valid observations inside the window.

```text
robustZ = (value - median) / (1.4826 * MAD)
HRV component = clamp(50 + 20 * robustZ, 0, 100)
RHR component = clamp(50 - 20 * robustZ, 0, 100)
```

If MAD is zero or insufficient data exists, omit the component and lower confidence.

Daily average and sleeping heart rate are trend-only. They use the same personal-baseline calculation and neutral wording, but they do not contribute additional points to Recovery Context.

Because the user has aortic valve regurgitation:

- Heart-rate numbers are never compared with population ranges.
- Copy describes only deviation from the user's own baseline.
- The app does not infer valve-disease severity, cardiovascular risk, or exercise safety.
- The condition does not alter sleep, activity, XP, quests, or other scoring behavior.

### Activity Load

Calculate separate robust z-scores for previous-day exercise minutes and active energy against their 28-day histories. Average only their positive deviations:

```text
loadDeviation = mean(max(exerciseZ, 0), max(activeEnergyZ, 0))
activityComponent = clamp(75 - 20 * loadDeviation, 25, 75)
```

Load near or below the recent median does not reduce recovery. Unusually high positive deviation gently lowers this component; inactivity is not punished.

Recovery Context reweights available components to 100%. Confidence equals the available source weight multiplied by baseline maturity. Label confidence Low below 60%, Medium from 60-84%, and High from 85%.

## Habit And Health Analysis

Predeclare a small set of questions to avoid searching for arbitrary correlations:

- Prior-night Sleep Score versus same-day habit completion.
- Sleep duration versus same-day habit completion.
- Sleep regularity versus same-day habit completion.
- Exercise minutes versus that night's Sleep Score.
- Quest completion versus that night's bedtime consistency.

Require at least 28 paired days. Use Spearman rank correlation, report the sample count and effect size, and compute a deterministic 95% bootstrap confidence interval. Describe a relationship only when the interval excludes zero; otherwise show `No clear pattern yet`.

Use association language, never causation language.

## Gamification

- Completing a quest grants 25 XP once per date.
- Undoing completion removes the corresponding XP.
- Completing every active quest on a date grants a 25 XP board bonus.
- Each level requires 1,500 XP.
- Rank titles change every five levels.
- Current and best streaks are displayed but do not multiply XP.
- Apple Health values never award, remove, or multiply XP.

## HTTP API

Retain the existing endpoints and add:

- `GET /api/dashboard?date=YYYY-MM-DD&days=60`
- `GET /api/habits`
- `POST /api/habits`
- `PATCH /api/habits/:id`
- `PUT /api/completions/:date/:habitId`
- `POST /api/migrations/browser-state`
- `GET /api/health/analysis?days=60`
- `GET /api/profile`
- `PATCH /api/profile`
- `GET /api/export`
- `POST /api/reset`

The dashboard endpoint returns display-ready health analysis, gamification totals, quests, trends, confidence, and sync metadata in one request.

## Error Handling

- Preserve previous data if an import or write fails.
- Use atomic temporary-file replacement for JSON writes.
- Return structured JSON errors with a human-readable message.
- Treat missing sleep stages as partial data, not zero-duration stages.
- Treat insufficient baseline history as calibration, not poor recovery.
- Reject invalid dates, negative durations, impossible stage names, excessive segment counts, and malformed timestamps.
- If the server is offline, the web UI remains readable using its last successful state and clearly marks it as cached.
- If the iPhone cannot connect, keep the sync result visible with the endpoint and retry action.

## Accessibility And Responsive Behavior

- All controls have visible focus states and accessible names.
- Quest completion uses a real checkbox/button state, not color alone.
- Charts include text summaries and tooltips.
- Colors meet WCAG AA contrast for normal text.
- Reduced-motion preference disables nonessential transitions.
- Mobile layouts avoid horizontal page scrolling and preserve a minimum 44px touch target.
- Long habit names wrap without shifting action controls.

## Verification

### Backend Tests

- Existing-record migration and optional new fields.
- Sleep attribution across midnight.
- Overlapping sleep-source de-duplication.
- Main sleep and nap classification.
- All Sleep Score boundaries and missing-component reweighting.
- SRI construction and minimum-data behavior.
- Robust HRV/RHR baselines, zero MAD, outliers, and missing data.
- Recovery Context calibration and confidence.
- XP idempotency, undo, board bonus, levels, and streaks.
- Correlation sample thresholds and deterministic confidence intervals.
- API validation and persistence-failure behavior.

### iOS Verification

- HealthKit authorization compiles and requests only required read types.
- No-data queries return optional measurements.
- Stage intervals are attributed to the correct wake date.
- The device build succeeds for a generic iOS destination.
- Server connection test and import response remain compatible.

### Browser Verification

- Today, Quests, Sleep, Trends, and Settings workflows.
- Existing local-storage migration.
- Quest completion, XP, undo, date navigation, and sync refresh.
- Partial-data, calibrating, offline, and error states.
- Desktop and mobile screenshots with no overlap or clipped text.
- Keyboard navigation and reduced-motion behavior.

## Research Basis

- Apple Watch Sleep Score publicly weights duration, bedtime consistency, and interruptions at 50/30/20.
- AASM and Sleep Research Society recommend adults regularly obtain at least seven hours of sleep.
- Sleep continuity measures include efficiency, awakenings, and wake after sleep onset.
- The Sleep Regularity Index measures repeated sleep/wake state 24 hours apart.
- Independent Apple Watch validation supports trend use while showing nontrivial nightly stage-classification error.
- Apple Watch HRV uses SDNN and shows device bias versus reference measurements, supporting personal-baseline interpretation.

The score remains explicitly research-informed rather than clinically validated.

### References

- Apple Support, [View your sleep score on Apple Watch](https://support.apple.com/en-hk/guide/watch/apded441a669/26/watchos/26).
- American Academy of Sleep Medicine and Sleep Research Society, [Recommended Amount of Sleep for a Healthy Adult](https://pmc.ncbi.nlm.nih.gov/articles/PMC4442216/).
- National Sleep Foundation, [Sleep Quality Recommendations](https://escholarship.org/uc/item/9xc5x5h2).
- Phillips et al., [Irregular sleep/wake patterns and the Sleep Regularity Index](https://www.nature.com/articles/s41598-017-03171-4).
- Chinoy et al., [Validation of wearable sleep, heart-rate, and HRV estimates](https://pmc.ncbi.nlm.nih.gov/articles/PMC9412437/).
- Lee et al., [Validation of six commercial wrist-worn sleep trackers against polysomnography](https://pmc.ncbi.nlm.nih.gov/articles/PMC12038347/).
- Shcherbina et al., [Apple Watch serial HRV and resting-heart-rate validation](https://pmc.ncbi.nlm.nih.gov/articles/PMC11478500/).
- European Society of Cardiology, [Sports cardiology and exercise guidance for valvular heart disease](https://academic.oup.com/eurheartj/article/42/1/17/5898937).
