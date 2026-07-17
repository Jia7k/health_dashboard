# Good Day Guild for iPhone

Good Day Guild is a native, local-first iPhone wellness dashboard. It opens directly to **Daily Command**, with Today, Quests, Meal, Sleep, and More in a stable tab bar. Manual meal capture, Fuel totals, quests, and the rest of the dashboard work without a Mac, Node server, account, network connection, or cloud service.

The app requests read access for its Health summaries and read/write access for five dietary types. The personal profile, meals and revisions, quests, completion history, XP, and last valid dashboard are owned on the iPhone. SwiftData is configured without CloudKit, and Health-derived data is not stored in iCloud.

> **Wellness only:** Nutrition estimates, Fuel, Sleep Score, Recovery Context, stage charts, heart trends, and habit associations are descriptive personal-wellness tools. They are not diagnostic, do not assess disease, do not prescribe treatment, and are not medical advice or exercise clearance.

## Run the native app

### Simulator fixture modes

Use an iPhone 17 Pro simulator for deterministic UI work. In the scheme's **Run > Arguments**, add the desired launch arguments:

- `-FixtureDashboard` uses synthetic 30-day Health data, an in-memory SwiftData store, and an in-memory dashboard cache. It never asks HealthKit for authorization.
- `-ResetFixtureStore` reseeds the deterministic fixture quests for a clean UI-test launch. Fixture state is isolated from production iPhone data.
- `-FixtureMissingActivity` uses the fixture dashboard while marking selected-day steps and exercise as missing rather than zero.
- `-FixtureNoSleep` works alone: it uses fixture-only dependencies and presents the Sleep view's missing-data mode.

The standard, missing-activity, and no-sleep fixture modes are covered by automated tests. The reset argument is normally paired with `-FixtureDashboard`.

### Native Focus meal camera

Fixture launches render the production Native Focus overlay over a deterministic local image when **Take Photo** is selected. This verifies layout, explicit capture, accessibility identifiers, sanitizer handoff, consent, and explicit analysis without claiming camera-hardware coverage.

On a physical iPhone, verify first permission, denial recovery, close without capture, library handoff, supported flash states, front/rear switching, one successful capture, double-shutter suppression, background interruption, and VoiceOver labels. Record pass/fail only; do not retain personal meal images.

### Physical iPhone

1. Connect and unlock the iPhone, accept any trust prompt, and enable Developer Mode if iOS requests it.
2. Open `HabitHealthSync.xcodeproj`, select the **HabitHealthSync** scheme, and choose the connected iPhone.
3. Confirm the existing signing team is `C49CJS5VQ2`, the bundle identifier remains `com.local.HabitHealthSync`, and the HealthKit capability is present. Do not replace the checked-in signing identity or entitlements.
4. Build and Run. The app's first screen is Daily Command; no Mac server should be started.
5. Approve the desired summary reads and the dietary energy, protein, carbohydrates, total fat, and fibre read/write categories in Apple's Health permission sheet. Keep the app open for the initial 120-day read.
6. Inspect Today, Quests, Meal, Sleep, and More. Complete and reverse a test quest, log and remove a clearly named test meal, then force quit and relaunch to inspect local persistence.
7. Background and foreground the app and use Today pull-to-refresh or **More > Refresh Health permissions and data** to inspect automatic and manual refresh behavior.

These are acceptance steps, not a claim that a particular physical device has completed them. Health authorization and visual inspection require on-device user interaction.

## Physical-device gate

The photo-estimate physical acceptance gate is blocked until an approved paid model and real private deployment exist. After that, use only a non-sensitive test meal and record pass/fail without screenshots or values: manual entry in airplane mode; capture/consent decline with no request; accept/analyze/clarify/edit/confirm; one Fuel change marked `Estimated` with a visible range; exactly one revision of dietary HealthKit samples; timeout/offline relaunch with a retryable sanitized draft; consent revocation with existing confirmed meals retained; old-token generic `401` after rotation followed by replacement-only Keychain recovery; camera denial followed by the Settings, photo-library, and manual-entry recovery choices on an iPhone; camera-unavailable recovery where applicable; and camera/PhotosPicker cancellation with no draft or Fuel change.

These device checks cannot be passed from simulator tests, source review, or documentation. Never record the photo, bearer token, HealthKit export, model response, endpoint credential, or personal nutrition values. Deployment setup, privacy limits, and the distinct source/local, paid-model, and account/deployment gates are in [`../meal-proxy/README.md`](../meal-proxy/README.md).

## Health refresh and permissions

The production app requests authorization before its first Health summary read. Launch refresh, a transition to the active foreground, Today manual refresh, and More's permission/data refresh all enter the same coordinator path. Overlapping launch, foreground, and manual requests coalesce, so one operation performs one authorization attempt and one 120-day read. Cancellation leaves the coordinator ready for a later foreground refresh, and stale work cannot replace a newer dashboard or cache generation.

The default Health history is **120 days**. `HealthKitClient` accepts **1 to 180 days** and clamps requests to that range. The dashboard path always requests the 120-day default.

The Health summary categories are read-only:

- Sleep Analysis, including in-bed, awake, Core, Deep, REM, and asleep-unspecified intervals.
- Step Count, Active Energy Burned, and Apple Exercise Time.
- Resting Heart Rate, Heart Rate, and Heart Rate Variability SDNN.
- Workouts permission; Plan 1 does not display workout records or derive exercise minutes from workout duration.

The app requests both read and write access for Dietary Energy Consumed, Dietary Protein, Dietary Carbohydrates, Dietary Fat Total, and Dietary Fibre. Energy is always written for a confirmed meal; each nonzero macro is written as one separate sample.

If data is absent or a read category is unavailable, optional values stay missing rather than becoming invented measurements. Apple does not disclose whether a person denied individual read categories, so the app cannot display a reliable per-category authorization checklist. Dietary data created by other apps may therefore be unavailable, and Fuel must not be read as a complete account of Apple Health.

If any dietary write is denied or unavailable, the confirmed local meal remains visible in Fuel and Meal history as failed or pending, with Retry available. To recover, open the Health app, open the profile/privacy area, choose **Apps and Services**, select **Good Day Guild**, and review both read and write access for all five dietary types. Apple may vary the exact menu labels by iOS release. Return to Good Day Guild, tap **More > Refresh Health permissions and data**, then retry the affected meal or deletion. Missing dietary results are never presented as proof of denial.

## Local data and offline behavior

The profile, optional calorie goal, meals and their revisions/tombstones, quests, historical active-quest snapshots, and completion entries live in the app's local SwiftData store on the iPhone. XP is awarded only for intentional quest completion, never for Health measurements. Production launches use a file-backed cache in Application Support for the last valid dashboard.

Confirming a meal commits it locally before Health reconciliation, so manual capture and Fuel work with Wi-Fi, cellular, the Mac, and proxies unavailable. A failed Health write does not roll back the meal. On launch, a valid dashboard cache can appear before HealthKit finishes; failed or selected-date-missing reads do not replace it. The Mac server is not read, started, or required for any native dashboard, Health refresh, profile, meal, or quest workflow.

Fixture launches use in-memory storage and cache, so they cannot read or modify production iPhone state. The launch arguments above are development/test controls, not user-facing reset controls.

## Manual nutrition and Fuel

Manual entry requires a name and a whole-number Best value from **1 through 10,000 kcal**. Lower and Upper are whole numbers of zero or more and must satisfy `Lower <= Best <= Upper`. They are uncertainty bounds, not extra calories; a manual Upper of **12,000** is accepted. Protein, carbohydrates, total fat, and fibre are each finite values from **0 through 1,000 g**; blank macro fields mean zero. Daily Fuel sums confirmed local ranges and macros, while pending drafts and deleted meals do not count.

### AI estimate and reviewed meal totals

The model result remains item-reconciled: its meal total is always the sum of its detected items. The review screen can store a separate local total when the user edits calories or macros. The app labels that difference, keeps item values unchanged, and offers **Use item sum**. Only the reviewed aggregate is used for the confirmed local meal, Fuel, and later HealthKit reconciliation.

Older pending drafts remain readable because the reviewed state is versioned inside the existing local estimate payload. No photo or reviewed estimate is uploaded again merely because a local value was edited.

Meal dates are ordinary local Gregorian calendar dates. Dietary Health queries use the complete local-day interval, including 23/25-hour daylight-saving days and local days whose first instant is after midnight. Nutrition never uses the sleep analysis 08:00 shift.

The optional Fuel target is entered only by the user and persists locally. Blank/Clear means no goal; otherwise it must be a whole number from **500 through 10,000 kcal**. The app never infers a recommendation from age, activity, weight, heart data, or any other profile or Health value.

## Dietary ownership and reconciliation

Each app-written sample has the app's Health source and metadata `com.local.HabitHealthSync.mealID = <meal UUID>`, `com.local.HabitHealthSync.mealRevision = <positive integer>`, and `com.local.HabitHealthSync.source = <meal source>`. A new manual meal starts at revision 1; an edit keeps its UUID and advances one revision; deletion advances one more revision and keeps a local tombstone. A sample is treated as owned only when its Health source is this app, its meal ID parses as that exact UUID, and its revision is a positive integer.

Confirm, relaunch, and retry are idempotent: reconciliation first queries that exact app-owned meal UUID, accepts a current revision only when every expected nutrient occurs exactly once, and otherwise replaces app-owned revisions up to the current revision with one complete current set. Edit removes only obsolete samples for the same owned UUID before writing the new revision. Delete removes the meal from Fuel immediately and later deletes only returned sample UUIDs for that owned meal; it never edits or deletes another app's samples. The retained tombstone remains authoritative after cleanup so stale Health data cannot resurrect a deleted meal.

Query, write, delete, and local outcome-save failures remain retryable. Relaunch, foreground refresh, manual refresh, and explicit Retry enqueue unfinished active revisions and tombstones. If cleanup cannot finish, Meal history keeps a visible **Pending Health cleanup** row instead of discarding deletion authority.

Fuel uses three deliberately limited provenance labels:

- **App meals**: local values are shown because no usable dietary snapshot or readable dietary samples are available.
- **Health**: readable Health totals are in use and every relevant app-owned current revision is complete exactly once.
- **Health + pending**: readable Health totals are combined with local replacement values while an app revision is missing, stale, duplicate, incomplete, or awaiting cleanup.

These labels describe the evidence the app could read, not authorization state or complete Health coverage. An unavailable read never becomes a fabricated `permission denied` or zero-total claim, and samples from other apps may be absent.

## Sleep-day and heart context

HealthKit sleep is queried in a window around each target date. The final record is assigned to the calendar date on which the main sleep episode ends. For the web-import compatibility model, the uploaded date is the canonical transport date, and the web app derives a separate analytical sleep day without rewriting this record: an episode starting at or before 08:00 local time belongs to the previous day, while a later start belongs to the current day. Main sleep and timestamped naps are attributed independently. Untimed naps remain on their canonical date. Calendar-day activity and resting/daily-average heart values remain on the canonical date.

The native analysis uses the same exact local cutoff: starts at `07:59:59` and `08:00:00` belong to the previous sleep day; `08:00:01` belongs to the current sleep day. The longest episode is main sleep, qualifying additional episodes are naps, and overlapping producers are normalized rather than added together. Apple Watch sleep stages are wearable estimates and their percentages do not add Sleep Score points.

Resting, daily-average, and sleeping heart values are described only against the user's recent personal baseline. No population labels, disease-specific thresholds, diagnosis, treatment advice, or exercise clearance are produced. The local heart context does not change sleep, activity, quests, XP, level, or Recovery calculations.

## Web import compatibility

The repository still contains the separate Node/web dashboard and its established import format. In that transport model, the iPhone uploads one canonical end-dated record so calendar-day activity remains correct. The web app reconstructs sleep episodes on read, derives a separate analytical sleep day without rewriting the raw imported record, and keeps timestamped naps on their own start-based day; naps with unavailable timing remain on their canonical date. This compatibility contract does not make the Mac server a dependency of the native app.

## Tests and builds

Run from the repository root:

```bash
npm test

xcrun swiftc -warnings-as-errors ios-health-sync/SleepWindowAnalyzer.swift tests/SleepWindowAnalyzerTests.swift -o /private/tmp/SleepWindowAnalyzerTests
/private/tmp/SleepWindowAnalyzerTests

xcrun swiftc -warnings-as-errors ios-health-sync/HealthSummary.swift tests/HealthSummaryCompatibilityTests.swift -o /private/tmp/HealthSummaryCompatibilityTests
/private/tmp/HealthSummaryCompatibilityTests

xcodebuild test -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro'

xcodebuild -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath /private/tmp/HabitHealthSyncBuild build CODE_SIGNING_ALLOWED=NO SWIFT_STRICT_CONCURRENCY=complete

git diff --check
plutil -lint ios-health-sync/Info.plist ios-health-sync/HabitHealthSync.entitlements ios-health-sync/HabitHealthSync.xcodeproj/project.pbxproj
```

The standalone sleep runner includes focused cutoff expectations at `07:59:59`, `08:00:00`, and `08:00:01`. The Node tests use temporary data directories and do not modify the repository's live `data/` files.
