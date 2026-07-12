# Evidence-Informed Automatic Sleep Score Design

## Goal

Replace the current 50/30/20 sleep score with a more complete, transparent automatic sleep-health model based on adult sleep-duration guidance, consensus sleep-continuity indicators, the Sleep Regularity Index, and the objective dimensions of the RU-SATED sleep-health framework.

The result is a research-informed wellness score. It is not a diagnosis, medical risk estimate, treatment recommendation, or substitute for clinical sleep assessment.

## User Context

- The user was born in 2003 and is scored using adult guidance.
- The user follows a regular daytime schedule, so local nighttime alignment can be included.
- The app remains fully automatic and uses only imported Apple Health data.
- Aortic valve regurgitation does not change the sleep formula. Resting and sleeping heart rate remain outside Sleep Score and are interpreted only against the user's personal baseline.

## Available Data

The inspected HealthKit import spans 2026-03-14 through 2026-07-11:

- 120 dated records;
- 67 records with valid main sleep and start/end timestamps;
- 66 records with observed awake minutes;
- 63 records with classified Core, Deep, or REM totals;
- 25 valid sleep windows in the latest 28 days;
- 13 valid sleep windows in the latest 14 days;
- no `inBedMinutes` values.

This is sufficient for duration, observed continuity, regularity, timing, stage trends, and rolling personal baselines. It is not sufficient for sleep-onset latency or conventional time-asleep divided by time-in-bed efficiency.

## Approved Score

The score has four objective components totaling 100 available points:

| Component | Maximum | Basis |
| --- | ---: | --- |
| Duration | 35 | Nightly total sleep and rolling 7-day adequacy |
| Continuity | 30 | Observed awake burden and sustained awakenings |
| Regularity | 25 | Rolling 14-day Sleep Regularity Index |
| Timing | 10 | Local nighttime alignment for a daytime schedule |

Sleep stages do not contribute points.

### Duration: 35 Points

Use total recorded sleep for the sleep-ending date: prefer `sleepMinutes`; otherwise use `mainSleepMinutes + napMinutes` when both values are available; otherwise use `mainSleepMinutes`.

The evidence anchor is 420 minutes, reflecting the adult recommendation to sleep at least seven hours regularly. The configured target remains visible for personal planning but does not turn an evidence-sufficient seven-hour night into a low score.

Define a continuous adequacy function:

```text
adequacy(minutes) = clamp((minutes - 240) / 180, 0, 1)
```

This gives no duration credit at four hours or less, rises continuously between four and seven hours, and reaches full credit at seven hours. Sleep beyond seven hours earns no extra points and is not automatically penalized. Longer-than-usual sleep may be described relative to the personal baseline without a medical label.

- Nightly adequacy contributes 20 points.
- The mean of valid total-sleep records from the sleep-ending date and previous six dates contributes 15 points.
- The rolling part requires at least four valid dates. Missing dates are omitted, never treated as zero.
- Show evidence shortfall as `max(0, 420 - totalSleepMinutes)` and 7-day cumulative shortfall as the sum over valid dates. Call this `sleep shortfall`, not biological sleep debt.

### Continuity: 30 Points

Do not infer or fabricate `inBedMinutes`.

Reconstruct the observed main sleep window from segment data and timestamps:

```text
asleepMinutes = union duration of Core, Deep, REM, and Unspecified intervals
awakeMinutes = union duration of Awake intervals intersecting the main sleep window
windowMinutes = last main-sleep end - first main-sleep start
unclassifiedMinutes = max(0, windowMinutes - asleepMinutes - awakeMinutes)
segmentCoverage = clamp((asleepMinutes + awakeMinutes) / windowMinutes, 0, 1)
observedContinuity = clamp(asleepMinutes / windowMinutes, 0, 1)
```

Use normalized record totals only when segment reconstruction is unavailable and the timestamp interval is valid. Expose the method and segment coverage in the response.

Point rules:

```text
awakeBurden = clamp((60 - awakeMinutes) / 40, 0, 1)
awakePoints = 20 * awakeBurden
awakeningPoints = 10 * clamp(1 - longAwakenings / 4, 0, 1)
```

The awake curve gives full credit through 20 observed minutes and decreases continuously to zero at 60 minutes. These are soft wellness-score boundaries based on consensus use of wake after sleep onset as a sleep-quality indicator; they are not diagnostic thresholds.

If `inBedMinutes` becomes available later, report conventional efficiency as a separate analysis value. Do not change the score's point basis between nights, because that would make trend values incomparable.

### Regularity: 25 Points

Retain the minute-state Sleep Regularity Index implementation:

```text
regularityPoints = 25 * SRI / 100
```

- Use the current rolling 14-date window.
- Require at least seven valid adjacent-day comparisons.
- Exclude missing nights from the state comparison rather than interpreting them as wakefulness.
- Return the valid pair count and window size with the SRI.
- Do not label a specific SRI value medically normal or abnormal because no universal clinical cutoff exists.

### Timing: 10 Points

For a regular daytime schedule, calculate how much of the local 02:00 through 04:00 window overlaps the observed main sleep interval:

```text
timingRatio = overlapMinutes(mainSleep, local 02:00-04:00) / 120
timingPoints = 10 * clamp(timingRatio, 0, 1)
```

This implements the objective timing concept used by RU-SATED without imposing a single bedtime. Timestamp offsets must be respected, including daylight-saving changes and travel. Timing is unavailable when the main sleep interval or timezone offset is invalid.

## Overall Score And Missing Data

- Sum available component points and divide by their available maxima.
- Require duration plus at least 60 total available points before returning an overall score.
- Return unavailable components as `null`; do not substitute population averages or personal medians.
- Never fill a wholly missing night with estimated sleep for scoring, trends, SRI, associations, or recovery calculations.
- A chart may show a missing marker, but not an interpolated score.
- Preserve current 0-100 bounds and the existing neutral score labels unless copy review identifies a clearer non-clinical vocabulary.

## Confidence

Confidence describes data completeness, not confidence that the score predicts health.

```text
componentCoverage = available score maximum, from 0 to 100
historyCoverage = 100 * clamp(validSleepDatesInLast14 / 12, 0, 1)
segmentCoveragePercent = 100 * segmentCoverage when available
confidenceScore =
  0.50 * componentCoverage +
  0.30 * historyCoverage +
  0.20 * segmentCoveragePercent
```

When segment coverage is unavailable, omit its weight and rescale the available confidence inputs. Label confidence High at 80 or above, Medium at 60 through 79.9, and Low below 60.

## Additional Analysis

Return enough data for the UI to explain every value:

- nightly total and main sleep;
- 7-day average duration and cumulative shortfall;
- observed sleep window, awake minutes, observed continuity, unclassified minutes, and segment coverage;
- number of sustained awakenings;
- SRI, valid adjacent-day comparisons, and 14-day coverage;
- local sleep start, end, midpoint, nighttime overlap, and timing points;
- circular bedtime, wake-time, and midpoint variability for 7-day and 28-day valid samples;
- today's Core, Deep, and REM minutes and percentages;
- 7-day and 28-day stage medians plus today's difference from the 28-day median;
- stage classification coverage.

Stage comparisons require at least five classified nights in the selected window. They use neutral phrases such as `above your 28-day median`, `near your median`, and `below your median`. They never claim an ideal stage percentage.

Generate up to three deterministic score drivers. Prefer the largest lost-point contributors and include positive contributors when fewer than three components lost meaningful points. Every driver states the observed value, comparison basis, and point effect.

## API Shape

Extend the existing `sleepScore` response without adding a second competing score:

```text
sleepScore: {
  score,
  coverage,
  label,
  confidence: { score, label },
  components: {
    duration: { maximum, points, nightlyPoints, rollingPoints, ... },
    continuity: { maximum, points, awakePoints, awakeningPoints, ... },
    regularity: { maximum, points, sri, validPairs, ... },
    timing: { maximum, points, overlapMinutes, ... }
  },
  analysis: {
    duration,
    schedule,
    stages,
    dataQuality
  },
  drivers,
  disclaimer
}
```

Trend rows continue exposing the overall score and coverage. Recovery Context and association analysis consume the revised score without treating it as medical evidence.

## Sleep Dashboard

Keep the existing game-dashboard visual language and add:

- a four-component score breakdown with maxima 35, 30, 25, and 10;
- a visible High, Medium, or Low data-confidence indicator;
- a compact `Why this score` section with up to three drivers;
- 7-day and 28-day analysis values for duration, shortfall, schedule variability, and continuity;
- stage trend comparisons beside the existing proportional timeline;
- explicit `Observed continuity` wording when time in bed is absent;
- `No data` for missing nights and components.

Do not add background images, diagnostic warnings, ideal-stage gauges, or generic heart-rate normal ranges.

## Evidence Boundaries

The implementation is informed by:

- AASM/SRS adult sleep-duration consensus: https://pmc.ncbi.nlm.nih.gov/articles/PMC4442216/
- Buysse's multidimensional sleep-health framework: https://pmc.ncbi.nlm.nih.gov/articles/PMC3902880/
- National Sleep Foundation sleep-quality consensus: https://pubmed.ncbi.nlm.nih.gov/28346153/
- Sleep Regularity Index population work: https://academic.oup.com/sleep/article/44/12/zsab254/6423246
- AASM consumer sleep-technology position statement: https://pmc.ncbi.nlm.nih.gov/articles/PMC5940440/

The dimensions and anchor values are evidence-informed. The 35/30/25/10 weights and continuous interpolation curves are transparent product choices and are not clinically validated.

## Testing

- Characterize the current score before replacing it.
- Add unit tests at every duration, awake-time, awakening, timing, coverage, and confidence boundary.
- Test missing dates, missing segments, overlapping segments, unknown stages, offset timestamps, midnight crossing, DST changes, and invalid intervals.
- Prove that stage values cannot alter score points.
- Prove that missing whole nights are never imputed.
- Prove that future `inBedMinutes` changes analysis only, not score points.
- Update API and frontend tests for the expanded response and four-component display.
- Run the full Node suite and existing Swift compatibility, reducer, scale, and generic iOS build checks.
- Verify the live Health import checksum, record count, date range, size, and modification time before and after source synchronization.

## Data Safety

- Do not edit, replace, normalize, or copy the live `data/health-imports.json` during implementation.
- Develop and test against fixtures or the existing staging copy.
- Synchronize source files to the live project with `data/`, internal work artifacts, and user-specific Xcode state excluded.
- Treat imported health values as private local data and do not send them to external services.

