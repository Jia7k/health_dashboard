# Sleep-Day Attribution Design

## Goal

Show each sleep episode on the day it belongs to in the user's routine without moving or rewriting the imported Apple Health calendar data.

The rule applies to the complete persisted history and every future import. It is an analytical read-time projection, not a migration.

## Approved Behavior

- Attribute main sleep and each qualifying nap independently from the episode's local start timestamp.
- A start at or before `08:00:00` belongs to the previous calendar day.
- A start after `08:00:00` belongs to the timestamp's current calendar day.
- Interpret the date and clock using the UTC offset embedded in the ISO-8601 timestamp. A `Z` timestamp uses UTC.
- Reinterpret all existing history, including the current 120-day dashboard history, and all future imports.
- Keep persisted Health JSON byte-for-byte unchanged by this feature.
- Keep steps, exercise minutes, active energy, resting heart rate, and daily average heart rate on their imported calendar dates.
- Move sleeping heart rate and sleep-period HRV with the selected main sleep because those measurements were queried over that sleep interval.
- Attribute naps independently when their segment timestamps are available.

### Cutoff Examples

| Episode start | Attributed sleep day |
| --- | --- |
| `2026-07-11T00:00:00+08:00` | `2026-07-10` |
| `2026-07-11T07:59:59+08:00` | `2026-07-10` |
| `2026-07-11T08:00:00+08:00` | `2026-07-10` |
| `2026-07-11T08:00:01+08:00` | `2026-07-11` |
| `2026-07-11T23:00:00+08:00` | `2026-07-11` |

## Scope

### In Scope

- A pure backend sleep-day attribution module.
- Read-time projection for dashboard analysis and the health summary API.
- Episode reconstruction, deterministic collision handling, and conservative fallbacks.
- Sleep scoring, recovery context, trends, and habit-health association alignment.
- User-facing labels and documentation that currently describe sleep-ending dates.
- Automated Node tests plus retained Swift regression coverage and browser verification.

### Out of Scope

- Rewriting `data/health-imports.json` or changing its storage schema.
- Changing HealthKit permissions, query windows, or the iPhone upload payload.
- Changing the 120-day sync default or 180-day iPhone maximum.
- Estimating missing episode times, sleep stages, heart values, or naps.
- Changing the evidence-informed sleep score weights or medical thresholds.

## Architecture

Add a focused backend module at `lib/sleep-day-attribution.mjs`, with a public operation that accepts validated persisted records and returns projected analytical records. It must not mutate its input.

The projection runs after records are read and before they are supplied to sleep scoring, recovery scoring, trends, habit-health analysis, or read-facing API responses. The import path continues to validate, merge, save, and return canonical imported records.

The projected record for a date is composed from two independent sources:

1. Calendar fields come from the persisted record whose `date` equals that date.
2. Sleep fields come from episodes attributed to that date under the 08:00 rule.

This separation prevents a sleep-date correction from shifting daytime activity or daily heart summaries. Projection is performed across all persisted records before a requested date range is filtered, so an adjacent raw record can contribute sleep to the first visible date. The visible range remains controlled by the existing dashboard or health-summary date filter.

If attributed sleep lands on a date with no calendar record, the projection creates an in-memory sleep-only record. Missing calendar metrics remain unavailable; they must not be represented as measured zeros. Nothing is persisted.

## Episode Reconstruction

Detailed Apple Watch records contain normalized `sleepSegments`. The backend reducer mirrors the established iPhone rules so attribution and totals remain consistent:

1. Reject malformed timestamps, non-positive intervals, and unknown stages.
2. Resolve overlaps deterministically with the existing priority: awake, deep, REM, core, unspecified sleep, then in-bed.
3. Build episodes from asleep stages. Consecutive asleep segments separated by no more than 90 minutes belong to one episode.
4. Within each canonical source record, select the longest episode as its main-sleep candidate. Break ties by earliest start, then earliest end.
5. Mark every other episode with at least 20 minutes asleep as a qualifying nap. Ignore shorter secondary episodes, matching the iPhone analyzer.
6. Assign each main-sleep candidate or nap independently using its own start timestamp and the inclusive 08:00 cutoff. A nap remains a nap after attribution even when its destination day has no main sleep.

When multiple source records contribute main-sleep candidates to one attributed day, select the longest candidate as that day's main sleep, with the same start/end tie-breakers. Demote every other qualifying main candidate to a nap. Existing nap candidates never compete for main-sleep status.

## Projected Sleep Fields

For each attributed day:

- `sleepStart` and `sleepEnd` describe the selected main episode, or remain unavailable on a nap-only day.
- `mainSleepMinutes` is the selected main episode's asleep duration, or remains unavailable on a nap-only day.
- `napMinutes` is the sum of all qualifying non-main episodes attributed to the day.
- `sleepMinutes` equals main sleep plus naps.
- Stage totals are recomputed from included episode segments.
- `awakeMinutes` and `longAwakenings` are recomputed within the selected main episode.
- `sleepSegments` contains only normalized segments relevant to the attributed day's included episodes and main-sleep awakening analysis.
- `inBedMinutes` follows the selected main sleep's source aggregate when available; the projection does not invent in-bed intervals.
- `sleepingHeartRate` and `heartRateVariabilitySDNN` follow the source record that supplied the selected main episode.

Minute rounding uses one deterministic largest-remainder allocation per total. The following invariants must hold whenever detailed segments support the values:

- `sleepMinutes = mainSleepMinutes + napMinutes`;
- `sleepMinutes = coreSleepMinutes + deepSleepMinutes + remSleepMinutes + unspecifiedSleepMinutes` when all stage classes are available;
- no segment or episode is counted on more than one attributed day.

## Conservative Fallbacks

The projection must preserve observed data without presenting guesses as measurements:

- If detailed segments are missing but `sleepStart`, `sleepEnd`, and a positive `mainSleepMinutes` are valid, move the aggregate main sleep using `sleepStart`.
- An aggregate nap with no recoverable nap timestamp remains on the persisted source date because its independent cutoff result is unknowable.
- If an aggregate main and untimed nap split across dates, retain their duration totals but report the stage breakdown as unavailable rather than assigning aggregate stages to the wrong episode.
- If `sleepStart` is missing or invalid, leave all sleep fields on the persisted source date.
- Discard an invalid segment from episode reconstruction; use valid remaining segments when possible, otherwise use the aggregate fallback.
- If two projected candidates are exact duplicates, deduplicate by normalized stage, start, and end before totaling.
- Never convert missing sleep or activity measurements into zero solely because projection could not place them.

## Analysis Alignment

The user-facing day now means the day leading into that sleep episode, not the day on which the episode ended. Date-sensitive analysis must follow that meaning:

- Rolling duration, sleep-score trends, quest comparisons, and bedtime consistency use the attributed sleep day.
- Exercise and quest-completion associations that previously selected the next sleep-ending date select sleep on the same attributed day.
- Relationship metrics change from "Prior-night Sleep Score" and "Prior-night sleep duration" to "That night's Sleep Score" and "That night's sleep duration." Chart subtitles change from "by sleep-ending date" to "by sleep day." Association descriptions state that sleep and behavior are paired on the same attributed day.
- Recovery activity uses activity from the attributed sleep day, which is the pre-sleep day for the user's regular daytime schedule. The existing `previousDayActivity` API component key remains stable for compatibility, but the visible label becomes "Pre-sleep activity."
- Resting and average heart-rate baselines continue to use unshifted calendar-day values.
- Sleeping-heart-rate and sleep-period-HRV baselines use the shifted sleep values.

Sleep Regularity Index must remain based on actual timestamp occupancy rather than a relabeled calendar key. Its internal observation day is derived from the main sleep's local ending timestamp, preserving the existing 18:00-to-18:00 comparison window and DST/offset behavior. The resulting regularity score is displayed on the newly attributed sleep day. Timing remains based directly on the local start and end timestamps.

## API Behavior

- `POST /api/health/import` remains the canonical persistence boundary. It stores and returns imported records without projection.
- `GET /api/health/summary` returns projected analytical records, filtered after projection to the requested range.
- `GET /api/dashboard` uses one projected history consistently for selected-day health, sleep score, recovery, trends, and relationship analysis.
- Sync freshness continues to use `importedAt` from canonical records, not projected records.
- Habits, entries, profile data, quests, and completion dates are unchanged.

## Error Handling

Projection is deterministic and local; it introduces no network failure mode. A malformed optional sleep field must degrade only that record's sleep detail, not fail the whole dashboard request. Existing persisted-record validation remains authoritative for required fields.

Programming errors and violated invariants must fail tests. Runtime data-quality problems use the conservative fallbacks above and produce missing analytical values where attribution cannot be supported. The raw imported record remains available on disk for later reprocessing.

## Testing

### Attribution Unit Tests

- Starts at `07:59:59`, exactly `08:00:00`, and `08:00:01`.
- Starts before midnight, after midnight, and during daytime.
- Positive and negative UTC offsets plus `Z` timestamps.
- Cross-midnight main sleep.
- Main sleep and naps assigned to different days.
- Multiple naps independently assigned across the cutoff.
- Multiple candidate main sleeps landing on one day with deterministic tie-breaking and demotion of the shorter candidate to a nap.
- A nap-only destination day that does not promote the nap to main sleep.
- Duplicate, overlapping, malformed, and unsupported segments.
- Missing segments, missing start, untimed naps, and sleep-only destination dates.
- Minute and stage conservation invariants.
- Input records remain deeply unchanged.

### Integration Tests

- Dashboard selected record, score, recovery context, trends, and associations all use the same projection.
- Steps, exercise, active energy, resting heart rate, and average heart rate stay on their imported dates.
- Sleeping heart rate and sleep-period HRV follow main sleep.
- Pre-sleep activity uses the attributed day rather than one additional day earlier.
- Existing 120-day history is reinterpreted without a new import.
- Projection occurs before range filtering at the oldest boundary.
- Import responses and persisted JSON remain canonical and unchanged.
- Health-summary reads return projected dates.
- SRI is unchanged for an identical timestamp series before and after date projection.
- Human-visible labels contain no remaining sleep-ending-date claims.

### Regression And Browser Verification

- Run the full Node test suite.
- Run the existing Swift sleep analyzer and transport compatibility tests without changing iPhone attribution behavior.
- Build the iOS source target with code signing disabled.
- Fingerprint every live `data/` file and the user-specific Xcode project before and after deployment.
- Verify Today, Sleep, trend, and insight views at desktop and mobile viewport sizes using the live imported data.
- Confirm the currently running server has been restarted with the updated backend before browser verification.

## Documentation

Update the root README, iPhone companion README, API descriptions, chart subtitles, recovery label, and relationship-alignment text. Documentation must distinguish between:

- canonical import date, which remains the current iPhone transport/storage behavior; and
- analytical sleep day, which uses the episode-start 08:00 rule in the web app.

## Data Safety

- Do not edit, rewrite, format, or copy live `data/` files as part of implementation.
- Do not overwrite `ios-health-sync/HabitHealthSync.xcodeproj/project.pbxproj`; it contains user-specific signing settings.
- Sync source changes to the live project with `data/`, internal work artifacts, user-specific Xcode state, and build products excluded.
- Compare live data-file checksums, sizes, modification times, record counts, and date ranges before and after deployment.

## Approaches Considered

1. Backend read-time projection. Approved because it updates all history immediately, preserves raw Health data, and keeps calendar metrics correctly dated.
2. Rewrite persisted records. Rejected because it is destructive, difficult to reverse, and couples sleep movement to unrelated daily metrics.
3. Change the iPhone payload to separate calendar and sleep records. Deferred because it requires a schema migration and companion-app update without improving the immediate result.

## Limitation

Independent nap attribution requires timestamped segments. When Apple Health or an older import supplies only an aggregate nap duration, the backend cannot credibly infer which side of 08:00 the nap began on and keeps that nap on its canonical source date.
