# The Good Day Guild

The Good Day Guild is a private, local-first habit, nutrition, and Apple Health dashboard. The native iPhone app is the primary experience: it opens to Daily Command, tracks meals and Fuel, turns habits into quests, awards XP only for intentional completion, and analyzes Health data for sleep, movement, recovery, and personal trends.

The core iPhone and manual-meal experience is local and works offline without an account or cloud service. The iPhone owns its profile, meals and revisions, quests, completion history, Health-derived dashboard, and cache locally; it does not require the Mac server. Once an endpoint and token are configured, the settings connection test may send a bearer-authenticated JSON request to Vercel, but sends no photo and cannot invoke OpenAI. Photo analysis and OpenAI use require explicit current consent. The separate web app remains available and stores its own data as JSON files on the Mac.

> **Wellness only:** Nutrition estimates, Fuel, Sleep Score, Recovery Context, stage charts, heart trends, and habit associations are descriptive wellness tools. They are not clinically validated, do not diagnose or assess disease, do not prescribe treatment, and must not be used as medical advice or exercise clearance.

## Native iPhone app

Build `ios-health-sync/HabitHealthSync.xcodeproj` and run the **HabitHealthSync** scheme on an iPhone 17 Pro simulator or a connected iPhone. The first screen is the native Daily Command dashboard with Today, Quests, Meal, Sleep, and More tabs. Manual meal capture, Fuel, quests, profile, sleep, trends, Health refresh, and the last valid dashboard all work without starting Node or connecting to the Mac.

Production launch requests read access for Health summaries plus read/write access for dietary energy, protein, carbohydrates, total fat, and fibre. Launch, foreground activation, Today manual refresh, and More's permission/data refresh share one coalescing coordinator path. The accepted summary history range remains 1 to 180 days. A valid local cache is displayed while Health refreshes and remains available if refresh fails or the phone is offline; stale or selected-date-missing work cannot replace a newer valid generation.

The iPhone stores its profile, optional calorie goal, meals and revision tombstones, quests, historical active-quest snapshots, and completions in local SwiftData with CloudKit disabled. Confirmed meals affect Fuel immediately and remain visible and retryable if Health writing fails, so meal logging works offline. Health-derived personal data is not stored in iCloud. Simulator fixture launches use synthetic Health records plus isolated in-memory persistence/cache: `-FixtureDashboard` is standard, `-ResetFixtureStore` reseeds quests, `-FixtureMissingActivity` exposes missing movement, and `-FixtureNoSleep` exposes the Sleep missing-data view. Fixture foreground refresh never requests HealthKit authorization.

For Health permission recovery, review **Good Day Guild** under the Health app's profile/privacy **Apps and Services** area, including both read and write access for all five dietary types. Then use **More > Refresh Health permissions and data** and retry any failed meal or cleanup. Apple may vary those menu labels and does not reveal individual read denials to apps. See [`ios-health-sync/README.md`](ios-health-sync/README.md) for exact ownership, reconciliation, offline/cache, build, and physical-device acceptance rules.

## Source and local verification

The optional photo-estimate proxy is isolated in [`meal-proxy/`](meal-proxy/). Manual meal entry remains available without it. Its tracked configuration contains no deployed URL, credential, project/account identifier, or selected model. See [`meal-proxy/README.md`](meal-proxy/README.md) for the source audit, the separate paid-model and account/deployment gates, and non-sensitive smoke checks. Source checks do not prove that a paid model, budget, WAF rule, secret configuration, or deployment exists.

## Native nutrition and HealthKit

Manual Best calories must be a whole number from **1 through 10,000**. Lower and Upper must be nonnegative whole numbers ordered `Lower <= Best <= Upper`; Upper **12,000** is accepted. Protein, carbohydrates, total fat, and fibre must each be finite values from **0 through 1,000 g**. Meals use ordinary local calendar dates and never the sleep analysis 08:00 shift. The optional local goal is user-entered only, from **500 through 10,000 kcal**, and is never inferred as a recommendation.

Every app-written dietary sample carries the app Health source, exact meal UUID metadata `com.local.HabitHealthSync.mealID`, and positive integer revision metadata `com.local.HabitHealthSync.mealRevision`. New meals start at revision 1; edit keeps the UUID and advances one revision; delete advances a retained tombstone. Confirm/relaunch/retry, edit, and delete reconcile only that app-owned UUID and replace incomplete or obsolete owned revisions with at most one current energy sample plus one sample for each nonzero macro. Sample deletion is also constrained by returned sample UUID, so another app's samples are never edited or deleted.

Local confirmation and Fuel do not wait for Health. Failed writes and cleanup remain visible and retryable; the tombstone stays authoritative even after successful cleanup. Partial or denied dietary write access therefore leaves a usable local meal, and restoring access plus Refresh/Retry resumes reconciliation.

Fuel says **App meals**, **Health**, or **Health + pending** according to readable evidence and reconciliation state. Those labels do not assert authorization or full Health coverage: unavailable reads never become a fabricated denial or zero, and dietary samples from other apps may be unavailable.

## Start the web app

Run commands from the project folder. There are no runtime packages to install.

### Mac-only mode

```bash
npm start
```

Open [http://127.0.0.1:3000](http://127.0.0.1:3000). This mode binds only to the Mac and cannot receive a sync from a physical iPhone.

### Local-network mode for iPhone sync

```bash
npm run start:lan
```

Keep the process running. On the Mac, continue to use [http://127.0.0.1:3000](http://127.0.0.1:3000). The server also prints one or more phone endpoints in this form:

```text
http://YOUR_MAC_IP:3000/api/health/import
```

Another device on the same local network can open the dashboard at `http://YOUR_MAC_IP:3000`. The iPhone companion needs the complete import endpoint, including `/api/health/import`.

To use another port, set `PORT` for either command:

```bash
PORT=3001 npm start
PORT=3001 npm run start:lan
```

The corresponding Mac URL is `http://127.0.0.1:3001`; use the endpoint printed by the LAN server on the iPhone. Press `Control-C` to stop the app. LAN mode uses unencrypted HTTP and has no user login, so use it only on a trusted network and stop it when sync is finished.

## Where data is stored

The server validates data before saving it and uses atomic file replacement so an interrupted write does not leave a half-written JSON file.

| Data | Local file |
| --- | --- |
| Apple Health daily summaries and selected sleep-stage intervals | `data/health-imports.json` |
| Quests | `data/habits.json` |
| Completion history | `data/habit-entries.json` |
| Sleep target and migration state | `data/profile.json` |

Health imports are keyed by calendar date. A new import replaces the existing record for each matching date and leaves every other date unchanged. Large selected ranges upload as bounded, sequential batches, each safely below the server request limit. If a later batch fails, retry the same range: matching dates are replaced, so earlier successful batches do not create duplicates or clear older history.

The browser also keeps a date-matched snapshot of the last successful dashboard response in local storage. If the server is temporarily unavailable, that browser can show the snapshot with a visible `Cached` status. A cache is for display only; edits, export, reset, and iPhone sync still require the server.

### One-time browser migration

Older versions stored habits and completion entries only in the browser. On the first page load after this update, the browser checks these local-storage keys:

```text
habit-health-tracker:habits
habit-health-tracker:entries
habit-health-tracker:server-migration-v1
habit-health-tracker:dashboard-cache-v1
```

If the migration marker is absent, the browser sends the old habits and entries to the server before loading the first dashboard. The server accepts them only when its quest and completion stores are empty and no earlier migration is recorded. It validates and saves all three migration files together.

After a successful import, or if the server replies that migration was already completed, the browser writes the migration marker. It never deletes the original habit or entry keys, so the old browser copy remains as a fallback. If migration fails, no marker is written and the browser tries again on a later load. Server data is not merged with a second nonempty browser state.

Local storage belongs to one browser profile. A different browser has its own migration marker, legacy copy, and dashboard cache, while all browsers connected to this server share the JSON files above.

## Sleep Score

Sleep Score is a research-informed wellness summary, not a clinical assessment. It uses transparent local product rules informed by adult sleep-duration guidance, sleep-continuity indicators, the Sleep Regularity Index (SRI), and the timing dimension of sleep health. The exact 35/30/25/10 weights and continuous curves are product choices, not clinically validated scoring weights.

`clamp(value, 0, 1)` means values below 0 become 0 and values above 1 become 1.

### Components: 100 possible points

| Component | Maximum | What it describes |
| --- | ---: | --- |
| Duration | 35 | Sleep-day and rolling seven-date sleep-duration adequacy |
| Continuity | 30 | Observed awake burden and sustained awakenings |
| Regularity | 25 | Rolling 14-day Sleep Regularity Index |
| Timing | 10 | Overlap with local 02:00-04:00 nighttime hours |

Sleep stages are descriptive only and never add or remove points.

### Duration: 35 possible points

The app uses total recorded sleep on the analytical sleep day: a positive `sleepMinutes` value when available; otherwise `mainSleepMinutes + napMinutes` when both are available; otherwise `mainSleepMinutes`. A zero legacy total with no positive main sleep or valid interval evidence is treated as missing. The evidence anchor is 420 minutes (seven hours). The personal target remains available for planning but does not reduce a seven-hour night.

```text
adequacy(minutes) = clamp((minutes - 240) / 180, 0, 1)
nightlyPoints = 20 * adequacy(totalSleepMinutes)
rollingPoints = 15 * adequacy(mean(valid total-sleep records from the selected date and prior six dates))
```

The curve is continuous from no credit at 240 minutes or less to full credit at 420 minutes. Sleep beyond seven hours earns no extra points and is not automatically penalized. The rolling contribution requires at least four valid dates; missing dates are omitted, never counted as zero. The dashboard displays both nightly shortfall as `max(0, 420 - totalSleepMinutes)` and a seven-date cumulative shortfall across valid dates. These are sleep-shortfall descriptions, not biological sleep debt.

### Continuity: 30 possible points

Continuity uses observed sleep segments, not an inferred time-in-bed value. The dashboard labels this measure `Observed continuity`. When segment reconstruction is available, the app derives the main sleep window and reports its method and segment coverage:

```text
asleepMinutes = union of Core, Deep, REM, and unspecified-asleep intervals
awakeMinutes = union of Awake intervals within the main sleep window
windowMinutes = last main-sleep end - first main-sleep start
unclassifiedMinutes = max(0, windowMinutes - asleepMinutes - awakeMinutes)
segmentCoverage = clamp((asleepMinutes + awakeMinutes) / windowMinutes, 0, 1)
observedContinuity = clamp(asleepMinutes / windowMinutes, 0, 1)
```

Resolved segments are selected only when they contain asleep evidence and classify at least 80% of the observed main-sleep window. When that source-quality gate passes, all continuity measurements and awake points use the resolved segments. When it does not pass, coherent normalized main-sleep, awake, and timestamp-window values are used together when available. Rejected raw segment coverage remains clearly named data-quality metadata and is not mixed into the selected continuity reconstruction, but its finite completeness value still contributes the approved 20% confidence term. The response exposes the selected continuity source and its available maximum.

The app never fabricates `inBedMinutes` or conventional efficiency. If future data includes time in bed, conventional efficiency can be shown separately without changing score points, coverage, confidence, drivers, trends, Recovery Context, or associations.

```text
awakeBurden = clamp((60 - awakeMinutes) / 40, 0, 1)
awakePoints = 20 * awakeBurden
awakeningPoints = 10 * clamp(1 - longAwakenings / 4, 0, 1)
```

Observed awake time receives full credit through 20 minutes and declines continuously to zero at 60 minutes. Sustained awakenings are awake intervals counted by the imported summary. These are soft wellness-score boundaries, not diagnostic thresholds.

### Regularity: 25 possible points

```text
regularityPoints = 25 * SRI / 100
```

The SRI uses a rolling 14-date window keyed to each interval's local sleep-end observation date. For a valid selected interval, the window ends on that local sleep-end observation date, which can differ from the analytical sleep day. If the selected end timestamp is unavailable or invalid, the selected date is the fallback boundary and invalid intervals do not contribute pairs. It builds minute-level states from valid main-sleep start/end intervals and measures how often the state matches exactly 24 hours later. At least seven valid adjacent-day pairs are required. Missing nights are excluded rather than treated as wakefulness, and the response reports valid-pair count and window size. The app does not call a particular SRI medically normal or abnormal.

### Timing: 10 possible points

For a regular daytime schedule, timing measures overlap between the observed main sleep interval and local 02:00-04:00. Fixed-offset timestamps are respected. The analysis exposes the selected night's local bedtime, wake time, and midpoint as minute-of-day values. When the sleep-start and sleep-end timestamps carry different numeric offsets, timing and midpoint analysis are unavailable rather than claiming transition-aware daylight-saving or travel reconstruction. The embedded local bedtime and wake clock observations remain available.

```text
timingRatio = overlapMinutes(mainSleep, local 02:00-04:00) / 120
timingPoints = 10 * clamp(timingRatio, 0, 1)
```

Timing is unavailable when the main sleep interval or timezone offset is invalid.

### Missing data, coverage, confidence, and labels

Every score component key is present as an object with both its nominal `maximum` and evidence-backed `availableMaximum`. When evidence is unavailable, its measurements, points, and related subfields are `null`; the app does not substitute population averages, personal medians, or a whole-night estimate. It sums available component points and divides by their available maxima, but only returns an overall score when Duration is available and at least 60 total points are available. Full-evidence component rows show `points / maximum`; partial rows show `points / availableMaximum available, maximum max`, so a missing subpart is not presented as a point loss. Otherwise the dashboard shows `No data` for the score or affected component. Missing nights, including the Health companion's zero-total record with no positive main sleep or valid interval evidence, remain missing in scores, trends, SRI, associations, and recovery calculations; charts use a missing marker rather than an interpolated score.

```text
componentCoverage = available score maximum, from 0 to 100
historyCoverage = 100 * clamp(validSleepDatesInLast14 / 12, 0, 1)
segmentCoveragePercent = 100 * segmentCoverage when available
confidenceScore =
  0.50 * componentCoverage +
  0.30 * historyCoverage +
  0.20 * segmentCoveragePercent
```

When segment coverage is unavailable, its confidence weight is omitted and the remaining inputs are rescaled. Confidence describes data completeness, not whether the score predicts health: `High` is 80 or above, `Medium` is 60 through 79.9, and `Low` is below 60. The overall score keeps the app's neutral labels: `Very Low` (0-40), `Low` (41-60), `OK` (61-80), `High` (81-95), and `Very High` (96-100).

Core, Deep, and REM values are descriptive wearable estimates only. Seven- and 28-date stage medians for minutes and percentages are available when their selected window contains at least five classified nights. The analysis payload includes each current stage's numeric percentage-point difference from the available 28-date percentage median. The visible neutral `Above`, `Near`, or `Below` comparison uses the same comparison only; it does not visibly compare either window's minute medians or the seven-date median. It never claims an ideal stage percentage, and stages remain score-inert.

## Recovery Context

Recovery Context is a wellness summary, not a recommendation to exercise. It stays in `Calibrating N/28 days` until the previous 28 calendar days contain a Health record for every day. After calibration, its nominal weighting is:

```text
Recovery Context =
  50% Sleep Score
  20% HRV baseline component
  15% resting-heart-rate baseline component
  15% pre-sleep activity-load component
```

### Personal calibration

Each heart or activity baseline uses valid observations from the 28 calendar days before the selected date. A metric needs at least 14 observations. The app uses the rolling median and median absolute deviation (MAD), which are less sensitive to one unusually high or low day:

```text
robustZ = (value - median) / (1.4826 * MAD)
HRV component = clamp(50 + 20 * robustZ, 0, 100)
resting-HR component = clamp(50 - 20 * robustZ, 0, 100)
```

If the metric is absent, has fewer than 14 observations, or has a MAD of zero, that component is unavailable. Daily average heart rate and sleeping heart rate use the same personal-baseline descriptions for trends, but they contribute no additional Recovery Context points.

### Pre-sleep activity

Pre-sleep activity uses exercise minutes and active energy from the attributed analytical sleep day, then compares them with their own 28-day baselines. Only above-baseline deviations are averaged:

```text
loadDeviation = mean(max(exerciseZ, 0), max(activeEnergyZ, 0))
activityComponent = clamp(75 - 20 * loadDeviation, 25, 75)
```

Near- or below-baseline activity is not penalized. If a Recovery component is missing, available components are reweighted to 100. Confidence is the available source weight multiplied by baseline maturity: below 60% is `Low`, 60-84% is `Medium`, and 85% or more is `High`.

### Heart-rate language and aortic valve regurgitation

Resting, daily average, and sleeping heart rate are described only as `below`, `near`, or `above` the user's recent personal baseline. The app never compares these values with population ranges.

Aortic valve regurgitation is handled only through this personal-baseline heart-rate wording. The app does not ask for or infer valve-disease severity, diagnosis, cardiovascular risk, treatment needs, or exercise safety. The condition does not change Sleep Score, activity calculations, quests, XP, levels, or any other scoring behavior. Medical decisions and exercise clearance belong with a qualified clinician who knows the person's history.

## iPhone Health and web-import compatibility

The native app requests read-only access for summary data and read/write access for its five dietary types. It currently requests:

- Sleep Analysis, mapped to in bed, awake, Core, Deep, REM, and asleep-unspecified intervals.
- Step Count and Active Energy Burned as daily cumulative totals.
- Apple Exercise Time as daily exercise minutes.
- Resting Heart Rate as a daily average.
- Heart Rate for a daily average and a median during the main sleep interval.
- Heart Rate Variability (SDNN) as a median during the main sleep interval, in milliseconds.
- Workouts read access. The current app does not upload workout records or workout details; its `exerciseMinutes` value comes from Apple Exercise Time.
- Dietary Energy Consumed, Dietary Protein, Dietary Carbohydrates, Dietary Fat Total, and Dietary Fibre for the local meal reconciliation described above.

Sleep is queried from 18:00 on the previous day through 18:00 on the target day. In the repository's web-import compatibility model, the iPhone uploads one canonical end-dated record so calendar-day activity remains correct. The web app reconstructs sleep episodes on read and derives a separate analytical sleep day without rewriting the raw imported record: an episode starting at or before 08:00 local time belongs to the previous local date, while a later start belongs to the current local date. Overlapping producers are not added together: the source with the best detailed-stage coverage is selected. The longest sleep episode is main sleep, and additional episodes of at least 20 minutes are naps. Timestamped naps use their own start time; naps with unavailable timing remain on their canonical date, independently of main sleep.

The native dashboard performs its direct analysis on the iPhone and does not need this import path or a running Mac server. The existing web transport accepts daily summary values plus selected stage names and interval timestamps; HealthKit objects and Health source/device identifiers are not part of that format.

### Native 120-day refresh

1. Build and run `ios-health-sync/HabitHealthSync.xcodeproj` on an unlocked iPhone using the checked-in team, bundle identifier, and HealthKit capability.
2. Approve the desired summary reads and dietary read/write categories in Apple's Health sheet. The first real refresh requests authorization before summaries and meal reconciliation.
3. Keep the app open for its 120-day default read. The accepted range is 1 to 180 days.
4. Use Today refresh, foreground the app, or tap **More > Refresh Health permissions and data** for a later refresh. Overlapping triggers coalesce.
5. Force quit and relaunch to inspect the local profile, quests, entries, and last-valid-dashboard cache while the Mac server remains stopped.

An episode starting at `07:59:59` or `08:00:00` belongs to the previous analytical sleep day; `08:00:01` belongs to the current day. Resting, daily-average, and sleeping heart context is personal-baseline-only, never a population classification. These are descriptive wellness outputs, not diagnosis, medical advice, or exercise clearance.

## Export and reset

In **Settings > Your data**, **Export JSON** downloads `good-day-guild-export-YYYY-MM-DD.json`. The file contains `exportedAt`, `healthRecords`, `habits`, `entries`, and `profile`. Export does not change stored data and does not include raw HealthKit objects, the legacy browser-local habit copy, or the browser dashboard cache.

The two reset controls have intentionally different scopes:

- **Reset quests** requires the exact phrase `RESET QUESTS`. It clears `habits.json` and `habit-entries.json`. It preserves all Health imports, the sleep target, personal-heart context, and server migration state.
- **Reset all data** requires the exact phrase `RESET ALL DATA`. It clears Health imports, quests, and completion history, then restores the profile to an 8-hour sleep target, personal-baseline-only heart context, and an incomplete server migration state. It does not change Apple Health on the iPhone.

Cancel, close the dialog, or enter a phrase with different spelling, capitalization, or whitespace and nothing is reset. Multi-file resets are transactional: if the whole operation cannot complete, the previous files are restored.

Neither reset erases browser local storage. In the same browser, the retained local migration marker prevents the old habit copy from being imported again automatically. A different browser profile without a marker can still attempt its one-time migration if the reset server is empty. Export before resetting if a restorable record is needed.

## Tests and builds

Run the complete Node test suite, or keep it watching for changes:

```bash
npm test
npm run test:watch
```

The Node tests use temporary data directories rather than the app's `data/` folder.

On a Mac with Xcode command-line tools, compile and run both Foundation-only iOS checks:

```bash
xcrun swiftc -warnings-as-errors ios-health-sync/SleepWindowAnalyzer.swift tests/SleepWindowAnalyzerTests.swift -o /private/tmp/SleepWindowAnalyzerTests
/private/tmp/SleepWindowAnalyzerTests

xcrun swiftc -warnings-as-errors ios-health-sync/HealthSummary.swift tests/HealthSummaryCompatibilityTests.swift -o /private/tmp/HealthSummaryCompatibilityTests
/private/tmp/HealthSummaryCompatibilityTests
```

Run the full native unit and UI scheme on the required simulator:

```bash
xcodebuild test -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro'
```

Build the generic iOS device target without code signing:

```bash
xcodebuild -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath /private/tmp/HabitHealthSyncBuild build CODE_SIGNING_ALLOWED=NO SWIFT_STRICT_CONCURRENCY=complete
```

## Connection troubleshooting

- A physical iPhone cannot use `127.0.0.1`; use the Mac's current LAN address and the complete `/api/health/import` path.
- If the address changed after switching Wi-Fi or waking the Mac, restart `npm run start:lan` and copy the newly printed endpoint.
- Keep the Mac awake, keep both devices on the same network, and temporarily disconnect VPNs or guest-network isolation that blocks device-to-device traffic.
- Allow incoming local-network connections for the Node process in the Mac firewall, and enable **Local Network** access for Habit Health Sync in iPhone Settings.
- From iPhone Safari, `http://YOUR_MAC_IP:3000/api/health/schema` should show JSON. If it does not, fix the network path before trying a Health upload.
- If the connection works but expected fields are missing, review the companion's Health read permissions and confirm Apple Health contains data for those dates. Missing optional measurements stay missing rather than being invented.
- If port 3000 is busy, use a different `PORT` in LAN mode and copy the endpoint printed for that port.

## Research basis

The formulas are research-informed, transparent local estimates, not clinical scores. These are the approved supporting sources:

- American Academy of Sleep Medicine and Sleep Research Society, [Recommended Amount of Sleep for a Healthy Adult](https://pmc.ncbi.nlm.nih.gov/articles/PMC4442216/) - adult sleep-duration consensus.
- Buysse, [Sleep Health: Can We Define It? Does It Matter?](https://pmc.ncbi.nlm.nih.gov/articles/PMC3902880/) - multidimensional sleep-health framework.
- National Sleep Foundation, [Sleep Quality Recommendations](https://pubmed.ncbi.nlm.nih.gov/28346153/) - consensus continuity indicators.
- Phillips et al., [Sleep Regularity Index population work](https://academic.oup.com/sleep/article/44/12/zsab254/6423246) - SRI context.
- American Academy of Sleep Medicine, [Consumer Sleep Technology Position Statement](https://pmc.ncbi.nlm.nih.gov/articles/PMC5940440/) - wearable-data limitations.
- Chinoy et al., [Validation of wearable sleep, heart-rate, and HRV estimates](https://pmc.ncbi.nlm.nih.gov/articles/PMC9412437/) - strengths and limits of wearable estimates.
- Lee et al., [Validation of six commercial wrist-worn sleep trackers against polysomnography](https://pmc.ncbi.nlm.nih.gov/articles/PMC12038347/) - nightly sleep-stage classification limits.
- Shcherbina et al., [Apple Watch serial HRV and resting-heart-rate validation](https://pmc.ncbi.nlm.nih.gov/articles/PMC11478500/) - support for personal trend interpretation.
- European Society of Cardiology, [Sports cardiology and exercise guidance for valvular heart disease](https://academic.oup.com/eurheartj/article/42/1/17/5898937) - why disease-specific exercise decisions require clinical assessment rather than an app score.
