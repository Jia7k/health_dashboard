# Good Day Guild for iPhone

Good Day Guild is a native, local-first iPhone wellness dashboard. It opens directly to **Daily Command**, with Today, Quests, Meal, Sleep, and More in a stable tab bar. The Meal command is reserved for a later plan; the rest of the Plan 1 dashboard works without a Mac, Node server, account, network connection, or cloud service.

The app requests read-only Apple Health access and never writes to HealthKit. Health summaries, the personal profile, quests, completion history, XP, and the last valid dashboard are owned on the iPhone. SwiftData is configured without CloudKit, and Health-derived data is not stored in iCloud.

> **Wellness only:** Sleep Score, Recovery Context, stage charts, heart trends, and habit associations are descriptive personal-wellness tools. They are not diagnostic, do not assess disease, do not prescribe treatment, and are not medical or exercise clearance.

## Run the native app

### Simulator fixture modes

Use an iPhone 17 Pro simulator for deterministic UI work. In the scheme's **Run > Arguments**, add the desired launch arguments:

- `-FixtureDashboard` uses synthetic 30-day Health data, an in-memory SwiftData store, and an in-memory dashboard cache. It never asks HealthKit for authorization.
- `-ResetFixtureStore` reseeds the deterministic fixture quests for a clean UI-test launch. Fixture state is isolated from production iPhone data.
- `-FixtureMissingActivity` uses the fixture dashboard while marking selected-day steps and exercise as missing rather than zero.
- `-FixtureNoSleep` works alone: it uses fixture-only dependencies and presents the Sleep view's missing-data mode.

The standard, missing-activity, and no-sleep fixture modes are covered by automated tests. The reset argument is normally paired with `-FixtureDashboard`.

### Physical iPhone

1. Connect and unlock the iPhone, accept any trust prompt, and enable Developer Mode if iOS requests it.
2. Open `HabitHealthSync.xcodeproj`, select the **HabitHealthSync** scheme, and choose the connected iPhone.
3. Confirm the existing signing team is `C49CJS5VQ2`, the bundle identifier remains `com.local.HabitHealthSync`, and the HealthKit capability is present. Do not replace the checked-in signing identity or entitlements.
4. Build and Run. The app's first screen is Daily Command; no Mac server should be started.
5. Approve the desired read categories in Apple's Health permission sheet. Keep the app open for the initial 120-day read.
6. Inspect Today, Quests, Sleep, and More. Complete and reverse a test quest, then force quit and relaunch to inspect profile, quest, completion, and cached-dashboard persistence.
7. Background and foreground the app and use Today pull-to-refresh or **More > Refresh Health permissions and data** to inspect automatic and manual refresh behavior.

These are acceptance steps, not a claim that a particular physical device has completed them. Health authorization and visual inspection require on-device user interaction.

## Health refresh and permissions

The production app requests authorization before its first Health summary read. Launch refresh, a transition to the active foreground, Today manual refresh, and More's permission/data refresh all enter the same coordinator path. Overlapping launch, foreground, and manual requests coalesce, so one operation performs one authorization attempt and one 120-day read. Cancellation leaves the coordinator ready for a later foreground refresh, and stale work cannot replace a newer dashboard or cache generation.

The default Health history is **120 days**. `HealthKitClient` accepts **1 to 180 days** and clamps requests to that range. The dashboard path always requests the 120-day default.

The read-only categories are:

- Sleep Analysis, including in-bed, awake, Core, Deep, REM, and asleep-unspecified intervals.
- Step Count, Active Energy Burned, and Apple Exercise Time.
- Resting Heart Rate, Heart Rate, and Heart Rate Variability SDNN.
- Workouts permission; Plan 1 does not display workout records or derive exercise minutes from workout duration.

If data is absent or a read category is unavailable, optional values stay missing rather than becoming invented measurements. Apple does not disclose whether a person denied individual read categories, so the app cannot display a reliable per-category authorization checklist.

To recover permission access, open the Health app, open the profile/privacy area, choose **Apps and Services**, select **Good Day Guild**, and review its read categories. Apple may vary the exact menu labels by iOS release. Return to Good Day Guild and tap **More > Refresh Health permissions and data**; this path requests authorization when appropriate and then refreshes the local dashboard.

## Local data and offline behavior

The profile, sleep target, quests, historical active-quest snapshots, and completion entries live in the app's local SwiftData store on the iPhone. XP is awarded only for intentional quest completion, never for Health measurements. Production launches use a file-backed cache in Application Support for the last valid dashboard.

On launch, a valid cache can appear before HealthKit finishes. If refresh fails or the phone is offline, the last valid dashboard remains visible with cached/failed freshness; failed or selected-date-missing reads do not replace it. A successful newer generation atomically becomes the displayed and cached dashboard. The Mac server is not read, started, or required for any native dashboard, Health refresh, profile, or quest workflow.

Fixture launches use in-memory storage and cache, so they cannot read or modify production iPhone state. The launch arguments above are development/test controls, not user-facing reset controls.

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
