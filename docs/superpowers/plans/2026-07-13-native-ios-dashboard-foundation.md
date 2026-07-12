# Native iOS Dashboard Foundation Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the iPhone sync form with a native, offline-capable Daily Command dashboard whose Health, sleep, recovery, trend, quest, and XP outputs match the current Node implementation.

**Architecture:** Keep HealthKit access behind a small protocol, port the existing pure analysis functions into pure Swift, and compose view-ready snapshots in one coordinator. SwiftData owns profile, habit, and completion records; fixture repositories drive simulator and UI tests without requesting Health access.

**Tech Stack:** Swift 5, SwiftUI, SwiftData, HealthKit, XCTest/XCUITest, Node.js built-in test runner, iOS 17+, Xcode 26.6.

## Global Constraints

- Plan 1 of 4; later plans add nutrition, AI photo analysis, and secure Mac mirroring.
- Keep `IPHONEOS_DEPLOYMENT_TARGET = 17.0` and the existing bundle identifier and signing team.
- Do not overwrite or regenerate user-specific Xcode signing settings or `xcuserdata`.
- Use no third-party iOS dependencies.
- Default Health history is 120 days; accepted range remains 1-180 days.
- A sleep episode starting at or before local `08:00:00` belongs to the previous sleep day; `08:00:01` belongs to the current day.
- Preserve the approved sleep-score formulas, missing-data behavior, recovery rules, personal-baseline heart language, gamification, and thresholds exactly.
- Keep birth year `2003`, `regularDaytime` schedule, and `personal-baseline-only` heart context local.
- Do not store HealthKit-derived personal health information in CloudKit or iCloud.
- Configure SwiftData with `cloudKitDatabase: .none`; do not add iCloud or CloudKit entitlements for profile, habits, derived cache, or later meals.
- Do not add disease-specific heart thresholds, diagnosis, exercise clearance, or medical advice.
- The app must launch and show its last valid dashboard without the Mac or network.
- Use no background images, gradients, nested cards, or corner radii above 8 points.
- Preserve live `data/` files and keep test fixtures synthetic or de-identified.

---

## File Structure

### Existing Files to Modify

- `ios-health-sync/HabitHealthSyncApp.swift`: construct SwiftData and app dependencies.
- `ios-health-sync/ContentView.swift`: replace the sync form with the root tab shell.
- `ios-health-sync/HealthSummary.swift`: make transport records usable by the analysis layer.
- `ios-health-sync/HealthKitClient.swift`: conform to the new Health repository protocol and retain 120/180-day behavior.
- `ios-health-sync/SleepWindowAnalyzer.swift`: use episode-start 08:00 attribution on iPhone.
- `ios-health-sync/Info.plist`: update display and Health permission copy for the dashboard.
- `ios-health-sync/HabitHealthSync.xcodeproj/project.pbxproj`: add source and test target membership without changing signing values.
- `ios-health-sync/README.md`: document the native dashboard and fixture mode.
- `README.md`: make the iPhone the primary experience and retain wellness disclaimers.
- `tests/SleepWindowAnalyzerTests.swift`: replace end-date attribution expectations with the approved start cutoff.

### Files to Create

- `ios-health-sync/DashboardDomain.swift`: profile, habit, entry, score, recovery, trend, and dashboard value types.
- `ios-health-sync/Statistics.swift`: median, MAD, robust z-score, rank, Spearman, and deterministic bootstrap helpers.
- `ios-health-sync/HealthAnalysis.swift`: sleep score, schedule, stages, baseline, recovery, and relationship analysis.
- `ios-health-sync/Gamification.swift`: normalization, XP, level, rank, and streak calculations.
- `ios-health-sync/DashboardComposer.swift`: convert source records into one `DashboardSnapshot`.
- `ios-health-sync/AppPersistence.swift`: SwiftData entities and `SwiftDataAppStore`.
- `ios-health-sync/AppCoordinator.swift`: refresh state machine and offline cache selection.
- `ios-health-sync/RootTabView.swift`: stable five-position tab shell with a temporarily unavailable meal action.
- `ios-health-sync/TodayView.swift`: Daily Command overview.
- `ios-health-sync/QuestsView.swift`: habit completion and streak UI.
- `ios-health-sync/SleepView.swift`: sleep detail and stage/trend UI.
- `ios-health-sync/MoreView.swift`: trends, permissions, profile, sync status, and settings entry points.
- `ios-health-sync/FixtureHealthRepository.swift`: deterministic previews, simulator runs, and UI tests.
- `ios-health-sync/HabitHealthSyncTests/DashboardDomainTests.swift`: domain, analysis, persistence, and coordinator tests.
- `ios-health-sync/HabitHealthSyncUITests/DashboardSmokeTests.swift`: launch and navigation UI tests.
- `ios-health-sync/HabitHealthSync.xcodeproj/xcshareddata/xcschemes/HabitHealthSync.xcscheme`: shared build and test scheme.
- `tests/fixtures/dashboard-parity.json`: shared Node/Swift behavior fixtures.
- `tests/dashboard-parity.test.mjs`: prove current Node behavior matches the shared fixture.

## Stable Interfaces Produced by This Plan

```swift
protocol HealthDataProviding: Sendable {
    func requestAuthorization() async throws
    func summariesForRecentDays(_ count: Int) async throws -> [HealthSummary]
}

@MainActor
protocol AppStoring {
    func loadProfile() throws -> AppProfile
    func saveProfile(_ profile: AppProfile) throws
    func loadHabits() throws -> [Habit]
    func saveHabit(_ habit: Habit) throws
    func loadEntries() throws -> [HabitEntry]
    func setCompletion(habitID: String, date: String, completed: Bool) throws
}

enum DashboardComposer {
    static func compose(
        selectedDate: String,
        health: [HealthSummary],
        profile: AppProfile,
        habits: [Habit],
        entries: [HabitEntry]
    ) -> DashboardSnapshot
}
```

Later plans extend these contracts without allowing views to call HealthKit, SwiftData, Vercel, or the Mac server directly.

---

### Task 1: Add Shared Xcode Test Infrastructure and Domain Contracts

**Files:**
- Create: `ios-health-sync/DashboardDomain.swift`
- Create: `ios-health-sync/HabitHealthSyncTests/DashboardDomainTests.swift`
- Create: `ios-health-sync/HabitHealthSyncUITests/DashboardSmokeTests.swift`
- Create: `ios-health-sync/HabitHealthSync.xcodeproj/xcshareddata/xcschemes/HabitHealthSync.xcscheme`
- Modify: `ios-health-sync/HabitHealthSync.xcodeproj/project.pbxproj`

**Interfaces:**
- Produces: `AppProfile`, `Habit`, `HabitEntry`, `DashboardProgress`, and the app/unit/UI test targets.
- Consumes: existing `HealthSummary` from `ios-health-sync/HealthSummary.swift`.

- [ ] **Step 1: Write the failing domain test**

```swift
import XCTest
@testable import HabitHealthSync

final class DashboardDomainTests: XCTestCase {
    func testPersonalDefaultsAreExplicitAndLocal() {
        XCTAssertEqual(AppProfile.default.birthYear, 2003)
        XCTAssertEqual(AppProfile.default.scheduleType, .regularDaytime)
        XCTAssertEqual(AppProfile.default.heartContext, .personalBaselineOnly)
        XCTAssertEqual(AppProfile.default.sleepTargetMinutes, 480)
        XCTAssertNil(AppProfile.default.dailyCalorieGoal)
    }
}
```

- [ ] **Step 2: Add unit and UI test targets, then run the failing test**

Add `HabitHealthSyncTests` as `com.apple.product-type.bundle.unit-test` and `HabitHealthSyncUITests` as `com.apple.product-type.bundle.ui-testing`. Give them product identifiers `com.local.HabitHealthSyncTests` and `com.local.HabitHealthSyncUITests`, `GENERATE_INFOPLIST_FILE = YES`, `IPHONEOS_DEPLOYMENT_TARGET = 17.0`, `SWIFT_VERSION = 5.0`, and a target dependency on `HabitHealthSync`. Set the unit target's `TEST_HOST`/`BUNDLE_LOADER` to the built `HabitHealthSync.app`; set the UI target's `TEST_TARGET_NAME = HabitHealthSync`. Add both source groups, product references, build phases, dependencies, and Test-action entries to the shared scheme while keeping the app target's existing bundle identifier and signing team unchanged.

Run:

```bash
xcodebuild test -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro' -only-testing:HabitHealthSyncTests/DashboardDomainTests
```

Expected: FAIL because `AppProfile` is undefined.

- [ ] **Step 3: Implement the minimal domain types**

```swift
import Foundation

enum ScheduleType: String, Codable, Sendable { case regularDaytime }
enum HeartContext: String, Codable, Sendable { case personalBaselineOnly }

struct AppProfile: Codable, Equatable, Sendable {
    var sleepTargetMinutes: Int
    var dailyCalorieGoal: Int?
    var birthYear: Int
    var scheduleType: ScheduleType
    var heartContext: HeartContext
    var updatedAt: Date

    static let `default` = AppProfile(
        sleepTargetMinutes: 480,
        dailyCalorieGoal: nil,
        birthYear: 2003,
        scheduleType: .regularDaytime,
        heartContext: .personalBaselineOnly,
        updatedAt: .distantPast
    )
}

struct Habit: Identifiable, Codable, Equatable, Sendable {
    let id: String
    var name: String
    var category: String
    var active: Bool
    let createdAt: Date
    var archivedAt: Date?
}

struct HabitEntry: Codable, Equatable, Sendable {
    let date: String
    var completedHabitIDs: [String]
    var activeHabitIDs: [String]
}

struct DashboardProgress: Codable, Equatable, Sendable {
    let totalXP: Int
    let level: Int
    let xpIntoLevel: Int
    let xpToNextLevel: Int
    let rank: String
}
```

- [ ] **Step 4: Run the test and unsigned build**

Run the focused `xcodebuild test` command above, then:

```bash
xcodebuild -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath /private/tmp/HabitHealthSyncBuild build CODE_SIGNING_ALLOWED=NO SWIFT_STRICT_CONCURRENCY=complete
```

Expected: both commands finish with `** TEST SUCCEEDED **` and `** BUILD SUCCEEDED **`.

- [ ] **Step 5: Commit**

```bash
git add ios-health-sync/DashboardDomain.swift ios-health-sync/HabitHealthSyncTests ios-health-sync/HabitHealthSyncUITests ios-health-sync/HabitHealthSync.xcodeproj/project.pbxproj ios-health-sync/HabitHealthSync.xcodeproj/xcshareddata
git commit -m "test: add iOS dashboard test targets"
```

---

### Task 2: Freeze Node-to-Swift Parity Fixtures and Correct Sleep-Day Attribution

**Files:**
- Create: `tests/fixtures/dashboard-parity.json`
- Create: `tests/dashboard-parity.test.mjs`
- Modify: `ios-health-sync/SleepWindowAnalyzer.swift`
- Modify: `tests/SleepWindowAnalyzerTests.swift`
- Modify: `ios-health-sync/HabitHealthSyncTests/DashboardDomainTests.swift`

**Interfaces:**
- Produces: `SleepRecordAttribution.attributedDate(targetDate:sleepStart:calendar:)`.
- Produces: versioned fixture sections `sleepScores`, `recovery`, `statistics`, and `gamification`.
- Consumes: `projectHealthRecords`, `computeSleepScore`, `computeRecoveryContext`, and gamification exports from `lib/`.

- [ ] **Step 1: Replace end-date tests with failing 08:00 start tests**

```swift
func testSleepStartUsesInclusiveEightAMCutoff() {
    let cal = calendar("Asia/Singapore")
    let target = date(2026, 7, 11, 0, calendar: cal)
    XCTAssertEqual(SleepRecordAttribution.attributedDate(
        targetDate: target,
        sleepStart: date(2026, 7, 11, 7, 59, 59, calendar: cal),
        calendar: cal
    ), date(2026, 7, 10, 0, calendar: cal))
    XCTAssertEqual(SleepRecordAttribution.attributedDate(
        targetDate: target,
        sleepStart: date(2026, 7, 11, 8, 0, 0, calendar: cal),
        calendar: cal
    ), date(2026, 7, 10, 0, calendar: cal))
    XCTAssertEqual(SleepRecordAttribution.attributedDate(
        targetDate: target,
        sleepStart: date(2026, 7, 11, 8, 0, 1, calendar: cal),
        calendar: cal
    ), date(2026, 7, 11, 0, calendar: cal))
}
```

- [ ] **Step 2: Run the existing standalone sleep runner**

```bash
xcrun swiftc -warnings-as-errors ios-health-sync/SleepWindowAnalyzer.swift tests/SleepWindowAnalyzerTests.swift -o /private/tmp/SleepWindowAnalyzerTests
/private/tmp/SleepWindowAnalyzerTests
```

Expected: compile FAIL because `sleepStart` is not accepted, or assertion FAIL under end-date attribution.

- [ ] **Step 3: Implement start-based attribution**

```swift
enum SleepRecordAttribution {
    static func attributedDate(targetDate: Date, sleepStart: Date?, calendar: Calendar) -> Date {
        guard let sleepStart else { return calendar.startOfDay(for: targetDate) }
        let startOfDay = calendar.startOfDay(for: sleepStart)
        let cutoff = calendar.date(bySettingHour: 8, minute: 0, second: 0, of: sleepStart)!
        return sleepStart <= cutoff
            ? calendar.date(byAdding: .day, value: -1, to: startOfDay)!
            : startOfDay
    }
}
```

Update `SleepRecordCandidate` to pass `sleep.sleepStart`; retain the current deterministic collision ordering and allowed-date filtering.

- [ ] **Step 4: Add a reviewed parity fixture and Node oracle test**

The JSON root is exactly:

```json
{
  "schemaVersion": 1,
  "statistics": [],
  "sleepScores": [],
  "recovery": [],
  "gamification": []
}
```

Populate it from existing explicit regression cases with IDs `complete-night`, `duration-only`, `missing-duration`, `partial-continuity`, `regularity-midnight`, `calibrating-recovery`, `mature-recovery`, `full-board-xp`, and `archived-streak`. The Node test must call production exports and compare only reviewed expected fields; it must not rewrite the fixture.

```js
test("dashboard parity fixture remains the behavior oracle", async () => {
  const fixture = JSON.parse(await readFile(fixturePath, "utf8"));
  assert.equal(fixture.schemaVersion, 1);
  for (const item of fixture.gamification) {
    assert.deepEqual(calculateProgress(item.habits, item.entries, item.date), item.expectedProgress);
  }
});
```

- [ ] **Step 5: Run Node and Swift tests**

```bash
node --test tests/dashboard-parity.test.mjs tests/sleep-day-attribution.test.mjs
xcrun swiftc -warnings-as-errors ios-health-sync/SleepWindowAnalyzer.swift tests/SleepWindowAnalyzerTests.swift -o /private/tmp/SleepWindowAnalyzerTests
/private/tmp/SleepWindowAnalyzerTests
```

Expected: all tests PASS.

- [ ] **Step 6: Commit**

```bash
git add tests/fixtures/dashboard-parity.json tests/dashboard-parity.test.mjs tests/SleepWindowAnalyzerTests.swift ios-health-sync/SleepWindowAnalyzer.swift ios-health-sync/HabitHealthSyncTests/DashboardDomainTests.swift
git commit -m "feat: align iOS sleep-day attribution"
```

---

### Task 3: Port Statistics and Sleep Analysis as Pure Swift

**Files:**
- Create: `ios-health-sync/Statistics.swift`
- Create: `ios-health-sync/HealthAnalysis.swift`
- Modify: `ios-health-sync/DashboardDomain.swift`
- Modify: `ios-health-sync/HealthSummary.swift`
- Modify: `ios-health-sync/HabitHealthSyncTests/DashboardDomainTests.swift`
- Modify: `ios-health-sync/HabitHealthSync.xcodeproj/project.pbxproj`

**Interfaces:**
- Produces: `HealthStatistics`, `SleepScoreCalculator.compute(record:history:sleepTargetMinutes:)`, `SleepScoreResult`, and descriptive stage/schedule structures.
- Consumes: attributed `[HealthSummary]` sorted by `date` and `tests/fixtures/dashboard-parity.json`.

- [ ] **Step 1: Write failing fixture-driven analysis tests**

```swift
func testSleepScoreParityFixture() throws {
    let fixture = try ParityFixture.load()
    for item in fixture.sleepScores {
        let result = SleepScoreCalculator.compute(
            record: item.record,
            history: item.history,
            sleepTargetMinutes: 480
        )
        XCTAssertEqual(result.score, item.expected.score, item.id)
        XCTAssertEqual(result.coverage, item.expected.coverage, item.id)
        XCTAssertEqual(result.label, item.expected.label, item.id)
    }
}

func testStageSubstitutionCannotChangePoints() {
    let first = HealthSummary.fixture(core: 300, deep: 60, rem: 60)
    let second = HealthSummary.fixture(core: 60, deep: 300, rem: 60)
    XCTAssertEqual(
        SleepScoreCalculator.compute(record: first, history: [first]).score,
        SleepScoreCalculator.compute(record: second, history: [second]).score
    )
}
```

Add this exact test-only constructor so every omitted metric is deliberately unavailable:

```swift
private extension HealthSummary {
    static func fixture(core: Int, deep: Int, rem: Int) -> HealthSummary {
        HealthSummary(
            date: "2026-07-10", sleepMinutes: core + deep + rem,
            mainSleepMinutes: core + deep + rem, napMinutes: 0,
            inBedMinutes: nil, awakeMinutes: nil,
            coreSleepMinutes: core, deepSleepMinutes: deep, remSleepMinutes: rem,
            unspecifiedSleepMinutes: 0, sleepStart: nil, sleepEnd: nil,
            longAwakenings: nil, sleepSegments: nil,
            steps: 0, exerciseMinutes: 0, activeEnergy: 0,
            restingHeartRate: nil, averageHeartRate: nil,
            sleepingHeartRate: nil, heartRateVariabilitySDNN: nil,
            source: "unit-test"
        )
    }
}
```

Add this exact test-only decoder beside those tests and give each expected structure explicit `Codable` fields rather than `[String: Any]`:

```swift
struct ParityFixture: Decodable {
    struct StatisticsCase: Decodable {
        let id: String
        let values: [Double]
        let expectedMedian: Double?
        let expectedMAD: Double?
    }
    struct SleepCase: Decodable {
        let id: String
        let record: HealthSummary?
        let history: [HealthSummary]
        let expected: SleepExpected
    }
    struct SleepExpected: Decodable {
        let score: Int?
        let coverage: Int
        let label: String?
    }
    struct RecoveryCase: Decodable {
        let id: String
        let record: HealthSummary
        let history: [HealthSummary]
        let sleepScore: SleepScoreResult
        let expected: RecoveryExpected
    }
    struct RecoveryExpected: Decodable {
        let status: String
        let score: Int?
    }
    struct GamificationCase: Decodable {
        let id: String
        let habits: [Habit]
        let entries: [HabitEntry]
        let date: String
        let expectedProgress: DashboardProgress
    }

    let schemaVersion: Int
    let statistics: [StatisticsCase]
    let sleepScores: [SleepCase]
    let recovery: [RecoveryCase]
    let gamification: [GamificationCase]

    static func load(file: StaticString = #filePath) throws -> ParityFixture {
        let testFile = URL(fileURLWithPath: "\(file)")
        let url = testFile
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("tests/fixtures/dashboard-parity.json")
        let fixture = try JSONDecoder().decode(ParityFixture.self, from: Data(contentsOf: url))
        guard fixture.schemaVersion == 1 else { throw FixtureError.unsupportedVersion }
        return fixture
    }
}

private enum FixtureError: Error { case unsupportedVersion }
```

Make `SleepScoreResult` `Codable` so this decoder is type-safe. The fixture-facing recovery expectation remains the dedicated primitive `RecoveryExpected` above.

- [ ] **Step 2: Run the failing test**

Use the focused `xcodebuild test` command from Task 1.

Expected: FAIL because `SleepScoreCalculator` and result types do not exist.

- [ ] **Step 3: Implement statistics helpers**

```swift
enum HealthStatistics {
    static func median(_ values: [Double]) -> Double? {
        let sorted = values.filter(\.isFinite).sorted()
        guard !sorted.isEmpty else { return nil }
        let middle = sorted.count / 2
        return sorted.count.isMultiple(of: 2)
            ? (sorted[middle - 1] + sorted[middle]) / 2
            : sorted[middle]
    }

    static func medianAbsoluteDeviation(_ values: [Double]) -> Double? {
        guard let center = median(values) else { return nil }
        return median(values.map { abs($0 - center) })
    }

    static func robustZScore(_ value: Double, values: [Double]) -> Double? {
        guard value.isFinite,
              let center = median(values),
              let mad = medianAbsoluteDeviation(values),
              mad > 0 else { return nil }
        return (value - center) / (1.4826 * mad)
    }
}
```

Port rank handling, Spearman correlation, and deterministic bootstrap from `lib/statistics.mjs`, preserving the seed and tie behavior.

- [ ] **Step 4: Implement the approved sleep score contract**

Add `Equatable` and `Sendable` to `HealthSummary` and `SleepSegment`. Define `SleepScoreResult` as `Codable`, `Equatable`, and `Sendable` with optional integer score, integer coverage, optional label, typed confidence, typed duration/continuity/regularity/timing components, typed stage/schedule analysis, typed drivers, and disclaimer. Each component preserves its optional points and explicit available maximum. Confidence preserves score/label plus component, history, and segment coverage inputs. The analysis types preserve observed/unavailable state and never encode absent observations as zero.

Use these exact source mappings:

| Swift unit | Node behavior oracle |
| --- | --- |
| duration | `durationComponent` and `durationAdequacy` in `lib/health-analysis.mjs` |
| continuity | `continuityComponent` and `resolvedSleepIntervals` |
| regularity | `computeSleepRegularityIndex` |
| timing | `timingComponent` |
| stage descriptions | `stageAnalysis` and `stageComparison` |
| confidence | `sleepConfidence` |
| drivers and labels | `buildSleepDrivers` and `sleepScoreLabel` |

The result gate must be explicit:

```swift
let availableMaximum = components.reduce(0.0) { $0 + $1.availableMaximum }
let earned = components.compactMap(\.points).reduce(0, +)
let score: Int? = duration.nightlyPoints == nil || availableMaximum < 60
    ? nil
    : Int((100 * earned / availableMaximum).rounded())
```

Keep stages descriptive and score-inert. Preserve nullability rather than substituting zero.

- [ ] **Step 5: Run parity, existing Node tests, and unsigned build**

```bash
npm test
xcodebuild test -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro' -only-testing:HabitHealthSyncTests/DashboardDomainTests
xcodebuild -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath /private/tmp/HabitHealthSyncBuild build CODE_SIGNING_ALLOWED=NO SWIFT_STRICT_CONCURRENCY=complete
```

Expected: Node tests PASS, iOS tests succeed, and build succeeds with no warnings promoted to errors.

- [ ] **Step 6: Commit**

```bash
git add ios-health-sync/Statistics.swift ios-health-sync/HealthAnalysis.swift ios-health-sync/DashboardDomain.swift ios-health-sync/HealthSummary.swift ios-health-sync/HabitHealthSyncTests/DashboardDomainTests.swift ios-health-sync/HabitHealthSync.xcodeproj/project.pbxproj
git commit -m "feat: port sleep analysis to Swift"
```

---

### Task 4: Port Recovery, Relationships, and Gamification

**Files:**
- Create: `ios-health-sync/Gamification.swift`
- Modify: `ios-health-sync/HealthAnalysis.swift`
- Modify: `ios-health-sync/DashboardDomain.swift`
- Modify: `ios-health-sync/HabitHealthSyncTests/DashboardDomainTests.swift`
- Modify: `ios-health-sync/HabitHealthSync.xcodeproj/project.pbxproj`

**Interfaces:**
- Produces: `RecoveryCalculator`, `RecoveryResult`, `HabitHealthAnalyzer`, and `Gamification` static operations.
- Consumes: `HealthStatistics`, `SleepScoreResult`, `Habit`, `HabitEntry`, and parity fixtures.

- [ ] **Step 1: Write failing parity tests**

```swift
func testRecoveryAndGamificationParity() throws {
    let fixture = try ParityFixture.load()
    for item in fixture.recovery {
        let result = RecoveryCalculator.compute(
            record: item.record,
            history: item.history,
            sleepScore: item.sleepScore
        )
        XCTAssertEqual(result.status.rawValue, item.expected.status, item.id)
        XCTAssertEqual(result.score, item.expected.score, item.id)
    }
    for item in fixture.gamification {
        XCTAssertEqual(
            Gamification.progress(habits: item.habits, entries: item.entries, through: item.date),
            item.expectedProgress,
            item.id
        )
    }
}
```

- [ ] **Step 2: Run and confirm failure**

Run the focused iOS test command.

Expected: FAIL because `RecoveryCalculator` and `Gamification` are undefined.

- [ ] **Step 3: Implement gamification exactly**

```swift
enum Gamification {
    static func progress(habits: [Habit], entries: [HabitEntry], through date: String) -> DashboardProgress {
        let known = Set(habits.map(\.id))
        let total = entries.filter { $0.date <= date }.reduce(0) { total, entry in
            let active = entry.activeHabitIDs.filter(known.contains)
            let completed = entry.completedHabitIDs.filter(Set(active).contains)
            let fullBoard = !entry.activeHabitIDs.isEmpty
                && active.count == entry.activeHabitIDs.count
                && completed.count == entry.activeHabitIDs.count
            return total + completed.count * 25 + (fullBoard ? 25 : 0)
        }
        let level = total / 1_500 + 1
        return DashboardProgress(
            totalXP: total,
            level: level,
            xpIntoLevel: total % 1_500,
            xpToNextLevel: 1_500 - total % 1_500,
            rank: rank(for: level)
        )
    }
}
```

Add streak behavior that counts only dates where the habit was active and uses consecutive local date keys. Match `lib/gamification.mjs` normalization and rank boundaries.

- [ ] **Step 4: Implement recovery and relationship ports**

Define `RecoveryStatus` as `calibrating | ready` and a `Codable`, `Equatable`, `Sendable` `RecoveryResult` with the exact top-level Node fields: status, days collected/required, optional score, available weight, baseline maturity, confidence score/label, four named components, average/sleeping-heart trend objects, and disclaimer. The heart components retain value, personal-baseline median/MAD/scale/sample count, robust z-score, optional points, and description. The activity component retains date, optional points/load deviation, and exercise/active-energy metric objects. No component substitutes zero for missing points.

Port these exact exports and private dependencies from `lib/health-analysis.mjs`:

- `buildPersonalBaseline` and `describeBaselineDeviation`;
- `computeRecoveryContext` with 28 prior calendar days, 14-observation minimum, MAD guard, and 50/20/15/15 nominal weights;
- `buildHabitHealthPairSets` and `analyzeHabitHealth`; and
- point-free personal-baseline descriptions for average and sleeping heart rate.

Use `HealthStatistics.robustZScore`, Spearman, and deterministic bootstrap rather than adding alternate formulas.

- [ ] **Step 5: Run all parity and regression tests**

```bash
npm test
xcodebuild test -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro' -only-testing:HabitHealthSyncTests
```

Expected: all Node and iOS tests PASS.

- [ ] **Step 6: Commit**

```bash
git add ios-health-sync/Gamification.swift ios-health-sync/HealthAnalysis.swift ios-health-sync/DashboardDomain.swift ios-health-sync/HabitHealthSyncTests/DashboardDomainTests.swift ios-health-sync/HabitHealthSync.xcodeproj/project.pbxproj
git commit -m "feat: port recovery and quests to Swift"
```

---

### Task 5: Add SwiftData Ownership for Profile, Habits, and Entries

**Files:**
- Create: `ios-health-sync/AppPersistence.swift`
- Modify: `ios-health-sync/HabitHealthSyncApp.swift`
- Modify: `ios-health-sync/HabitHealthSyncTests/DashboardDomainTests.swift`
- Modify: `ios-health-sync/HabitHealthSync.xcodeproj/project.pbxproj`

**Interfaces:**
- Produces: `AppStoring` and `SwiftDataAppStore`.
- Consumes: `AppProfile`, `Habit`, and `HabitEntry`.

- [ ] **Step 1: Write failing in-memory persistence tests**

```swift
@MainActor
func testCompletionSnapshotsActiveHabitIDs() throws {
    let store = try SwiftDataAppStore.inMemory()
    try store.saveHabit(Habit(id: "walk", name: "Walk", category: "Movement", active: true, createdAt: .now, archivedAt: nil))
    try store.saveHabit(Habit(id: "read", name: "Read", category: "Growth", active: true, createdAt: .now, archivedAt: nil))
    try store.setCompletion(habitID: "walk", date: "2026-07-13", completed: true)
    XCTAssertEqual(try store.loadEntries(), [
        HabitEntry(date: "2026-07-13", completedHabitIDs: ["walk"], activeHabitIDs: ["read", "walk"])
    ])
}
```

- [ ] **Step 2: Run and confirm failure**

Run `xcodebuild test` for `HabitHealthSyncTests`.

Expected: FAIL because `SwiftDataAppStore` is undefined.

- [ ] **Step 3: Implement SwiftData entities and repository**

```swift
import SwiftData

@Model final class StoredHabit {
    @Attribute(.unique) var id: String
    var name: String
    var category: String
    var active: Bool
    var createdAt: Date
    var archivedAt: Date?

    init(_ habit: Habit) {
        id = habit.id
        name = habit.name
        category = habit.category
        active = habit.active
        createdAt = habit.createdAt
        archivedAt = habit.archivedAt
    }
}

@Model final class StoredHabitEntry {
    @Attribute(.unique) var date: String
    var completedHabitIDs: [String]
    var activeHabitIDs: [String]

    init(_ entry: HabitEntry) {
        date = entry.date
        completedHabitIDs = entry.completedHabitIDs
        activeHabitIDs = entry.activeHabitIDs
    }
}
```

Add the exact singleton profile and versioned baseline schema:

```swift
@Model final class StoredProfile {
    @Attribute(.unique) var key: String
    var sleepTargetMinutes: Int
    var dailyCalorieGoal: Int?
    var birthYear: Int
    var scheduleType: String
    var heartContext: String
    var updatedAt: Date

    init(_ profile: AppProfile) {
        key = "primary"
        sleepTargetMinutes = profile.sleepTargetMinutes
        dailyCalorieGoal = profile.dailyCalorieGoal
        birthYear = profile.birthYear
        scheduleType = profile.scheduleType.rawValue
        heartContext = profile.heartContext.rawValue
        updatedAt = profile.updatedAt
    }
}

enum AppSchemaV1: VersionedSchema {
    static let versionIdentifier = Schema.Version(1, 0, 0)
    static var models: [any PersistentModel.Type] {
        [StoredProfile.self, StoredHabit.self, StoredHabitEntry.self]
    }
}

enum AppMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [AppSchemaV1.self] }
    static var stages: [MigrationStage] { [] }
}
```

The container factory uses `AppSchemaV1` plus `AppMigrationPlan` and an explicit local `ModelConfiguration` with `cloudKitDatabase: .none`. Add a project-setting test that finds no iCloud container or CloudKit entitlement. Validate habit IDs at 1-128 characters, trimmed names at 1-256, categories at 1-128, at most 1,000 unique completed/active IDs per entry, ISO local date keys, sleep target 420-540 minutes, optional calorie goal 500-10,000, birth year 1900 through the current local year, `.regularDaytime`, and `.personalBaselineOnly`. Sort habits by creation date then ID and entries by date. `setCompletion` creates one date row, snapshots currently active IDs, and updates completion IDs without duplicates.

- [ ] **Step 4: Wire the production container**

```swift
@main
struct HabitHealthSyncApp: App {
    private let container = AppModelContainer.makePersistent()

    var body: some Scene {
        WindowGroup { ContentView() }
            .modelContainer(container)
    }
}
```

- [ ] **Step 5: Run persistence tests and build twice**

Run iOS tests, then the unsigned device build twice against the same derived-data path.

Expected: tests PASS; both builds succeed; no model-container crash appears in simulator launch logs.

- [ ] **Step 6: Commit**

```bash
git add ios-health-sync/AppPersistence.swift ios-health-sync/HabitHealthSyncApp.swift ios-health-sync/HabitHealthSyncTests/DashboardDomainTests.swift ios-health-sync/HabitHealthSync.xcodeproj/project.pbxproj
git commit -m "feat: store quests locally on iPhone"
```

---

### Task 6: Add Dashboard Composition and Offline Refresh State

**Files:**
- Create: `ios-health-sync/DashboardComposer.swift`
- Create: `ios-health-sync/AppCoordinator.swift`
- Create: `ios-health-sync/FixtureHealthRepository.swift`
- Modify: `ios-health-sync/HealthKitClient.swift`
- Modify: `ios-health-sync/HealthSummary.swift`
- Modify: `ios-health-sync/HabitHealthSyncTests/DashboardDomainTests.swift`
- Modify: `ios-health-sync/HabitHealthSync.xcodeproj/project.pbxproj`

**Interfaces:**
- Produces: `HealthDataProviding`, `DashboardComposer.compose`, and `@MainActor AppCoordinator`.
- Consumes: `AppStoring`, Health analysis modules, and `[HealthSummary]`.

- [ ] **Step 1: Write failing coordinator tests**

```swift
@MainActor
func testRefreshPublishesCachedDashboardBeforeHealthRequestCompletes() async throws {
    let health = ControlledHealthRepository()
    let store = try SwiftDataAppStore.inMemory()
    let coordinator = AppCoordinator(health: health, store: store, cache: MemoryDashboardCache.fixture)
    let refresh = Task { await coordinator.refresh() }
    await health.waitUntilRequested(dayCount: 120)
    XCTAssertNotNil(coordinator.snapshot)
    XCTAssertEqual(coordinator.freshness, .cached)
    XCTAssertTrue(health.requestedDayCounts.contains(120))
    await health.resume(with: [])
    await refresh.value
}
```

`ControlledHealthRepository` is a test actor whose continuation is resumed exactly once by `resume(with:)`; `waitUntilRequested(dayCount:)` returns only after the requested count has been recorded. Add a second test that cancels the refresh task and proves a later refresh is permitted.

- [ ] **Step 2: Run and verify failure**

Expected: FAIL because coordinator and repository protocols do not exist.

- [ ] **Step 3: Add repository and composer contracts**

```swift
protocol HealthDataProviding: Sendable {
    func requestAuthorization() async throws
    func summariesForRecentDays(_ count: Int) async throws -> [HealthSummary]
}

extension HealthKitClient: HealthDataProviding {}

struct DashboardSnapshot: Equatable, Sendable {
    let selectedDate: String
    let health: HealthSummary?
    let sleep: SleepScoreResult
    let recovery: RecoveryResult?
    let progress: DashboardProgress
}

enum DashboardFreshness: Equatable, Sendable {
    case loading
    case cached
    case fresh(Date)
    case failed(lastSuccessfulAt: Date?)
}

enum DashboardComposer {
    static func compose(selectedDate: String, health: [HealthSummary], profile: AppProfile, habits: [Habit], entries: [HabitEntry]) -> DashboardSnapshot {
        let ordered = health.sorted { $0.date < $1.date }
        let record = ordered.first { $0.date == selectedDate }
        let sleep = SleepScoreCalculator.compute(record: record, history: ordered, sleepTargetMinutes: profile.sleepTargetMinutes)
        let recovery = record.map { RecoveryCalculator.compute(record: $0, history: ordered, sleepScore: sleep) }
        return DashboardSnapshot(selectedDate: selectedDate, health: record, sleep: sleep, recovery: recovery, progress: Gamification.progress(habits: habits, entries: entries, through: selectedDate))
    }
}
```

- [ ] **Step 4: Implement the coordinator state machine**

The coordinator publishes cached data first, prevents overlapping refreshes, requests 120 days, writes only a versioned derived cache, and leaves the prior snapshot visible on failure. Fixture mode is selected by the launch argument `-FixtureDashboard` and never requests HealthKit.

```swift
@MainActor
final class AppCoordinator: ObservableObject {
    @Published private(set) var snapshot: DashboardSnapshot?
    @Published private(set) var freshness: DashboardFreshness = .loading
    @Published private(set) var errorMessage: String?
    private var refreshTask: Task<Void, Never>?
    private var refreshToken: UInt64 = 0

    func refresh() async {
        if let refreshTask {
            await refreshTask.value
            return
        }
        refreshToken &+= 1
        let token = refreshToken
        let task = Task { await performRefresh() }
        refreshTask = task
        await task.value
        if refreshToken == token { refreshTask = nil }
    }
}
```

- [ ] **Step 5: Run coordinator tests, full Node tests, and build**

Expected: cache-first, overlap, success, and failure tests PASS; `npm test` and unsigned build succeed.

- [ ] **Step 6: Commit**

```bash
git add ios-health-sync/DashboardComposer.swift ios-health-sync/AppCoordinator.swift ios-health-sync/FixtureHealthRepository.swift ios-health-sync/HealthKitClient.swift ios-health-sync/HealthSummary.swift ios-health-sync/HabitHealthSyncTests/DashboardDomainTests.swift ios-health-sync/HabitHealthSync.xcodeproj/project.pbxproj
git commit -m "feat: compose offline iPhone dashboard"
```

---

### Task 7: Build Daily Command Shell and Today View

**Files:**
- Create: `ios-health-sync/RootTabView.swift`
- Create: `ios-health-sync/TodayView.swift`
- Modify: `ios-health-sync/ContentView.swift`
- Modify: `ios-health-sync/HabitHealthSyncApp.swift`
- Modify: `ios-health-sync/HabitHealthSyncUITests/DashboardSmokeTests.swift`
- Modify: `ios-health-sync/HabitHealthSync.xcodeproj/project.pbxproj`

**Interfaces:**
- Produces: `RootTabView` and `TodayView`.
- Consumes: `AppCoordinator.snapshot`, freshness, errors, and refresh command.

- [ ] **Step 1: Write failing UI smoke test**

```swift
func testDailyCommandShowsCoreSections() {
    let app = XCUIApplication()
    app.launchArguments = ["-FixtureDashboard"]
    app.launch()
    XCTAssertTrue(app.navigationBars["Good Day Guild"].waitForExistence(timeout: 3))
    XCTAssertTrue(app.staticTexts["Readiness"].exists)
    XCTAssertTrue(app.staticTexts["Daily missions"].exists)
    XCTAssertTrue(app.staticTexts["Fuel"].exists)
    XCTAssertTrue(app.buttons["Log meal"].exists)
}
```

- [ ] **Step 2: Run and verify failure**

```bash
xcodebuild test -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro' -only-testing:HabitHealthSyncUITests/DashboardSmokeTests/testDailyCommandShowsCoreSections
```

Expected: FAIL because the sync form is still the first screen.

- [ ] **Step 3: Implement the stable tab shell**

Use `TabView` positions Today, Quests, a central Meal action, Sleep, and More. The Meal button is visibly present but reports `Meal entry unavailable` until Plan 2. Use SF Symbols and explicit accessibility labels.

```swift
TabView(selection: $selection) {
    TodayView().tag(AppTab.today).tabItem { Label("Today", systemImage: "sun.max") }
    UnavailableTabView(title: "Quests").tag(AppTab.quests).tabItem { Label("Quests", systemImage: "checklist") }
    Color.clear.tag(AppTab.meal).tabItem { Label("Meal", systemImage: "camera.fill") }
    UnavailableTabView(title: "Sleep").tag(AppTab.sleep).tabItem { Label("Sleep", systemImage: "moon.stars") }
    UnavailableTabView(title: "More").tag(AppTab.more).tabItem { Label("More", systemImage: "ellipsis.circle") }
}
```

Define `UnavailableTabView` as a private, compact `ContentUnavailableView` in `RootTabView.swift`; Task 8 removes it when the three real views are registered.

- [ ] **Step 4: Implement the selected Daily Command hierarchy**

Use one readiness summary, a stable three-column metric row, unframed section layouts, individual mission rows, and a Fuel row that shows `No nutrition data` until Plan 2. Every metric handles missing values with `No data`, never `0`.

The top-level accessibility identifiers are `today.readiness`, `today.metrics`, `today.missions`, `today.fuel`, and `today.refresh`.

- [ ] **Step 5: Run UI test and capture screenshots**

```bash
xcodebuild test -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro' -only-testing:HabitHealthSyncUITests
xcrun simctl boot 'iPhone 17 Pro'
xcrun simctl launch booted com.local.HabitHealthSync -FixtureDashboard
xcrun simctl io booted screenshot /private/tmp/daily-command.png
```

Inspect `/private/tmp/daily-command.png` at original detail. Expected: no overlap, clipped labels, image background, nested cards, or blank sections.

- [ ] **Step 6: Commit**

```bash
git add ios-health-sync/RootTabView.swift ios-health-sync/TodayView.swift ios-health-sync/ContentView.swift ios-health-sync/HabitHealthSyncApp.swift ios-health-sync/HabitHealthSyncUITests/DashboardSmokeTests.swift ios-health-sync/HabitHealthSync.xcodeproj/project.pbxproj
git commit -m "feat: build Daily Command iPhone view"
```

---

### Task 8: Build Quests, Sleep, Trends, and Settings Views

**Files:**
- Create: `ios-health-sync/QuestsView.swift`
- Create: `ios-health-sync/SleepView.swift`
- Create: `ios-health-sync/MoreView.swift`
- Modify: `ios-health-sync/RootTabView.swift`
- Modify: `ios-health-sync/HabitHealthSyncUITests/DashboardSmokeTests.swift`
- Modify: `ios-health-sync/HabitHealthSync.xcodeproj/project.pbxproj`

**Interfaces:**
- Produces: editable local quests and read-only health/sleep/trend views.
- Consumes: `AppCoordinator`, `AppStoring`, score analysis, and gamification.

- [ ] **Step 1: Write failing navigation and quest tests**

```swift
func testQuestCompletionAndSleepNavigation() {
    let app = XCUIApplication()
    app.launchArguments = ["-FixtureDashboard", "-ResetFixtureStore"]
    app.launch()
    app.tabBars.buttons["Quests"].tap()
    app.buttons["Complete Morning walk"].tap()
    XCTAssertTrue(app.staticTexts["1 day streak"].waitForExistence(timeout: 2))
    app.tabBars.buttons["Sleep"].tap()
    XCTAssertTrue(app.staticTexts["Observed continuity"].exists)
    XCTAssertTrue(app.staticTexts["Sleep stages are descriptive estimates"].exists)
}
```

- [ ] **Step 2: Run and verify failure**

Expected: FAIL because the compact interim views do not expose these controls.

- [ ] **Step 3: Implement Quests**

Show active habits, completion toggles, current/best streak, XP reward, add/edit/archive sheets, and historical active-ID snapshots. Archive instead of deleting a habit with history. Use the existing name/category length limits and reject blank values inline.

- [ ] **Step 4: Implement Sleep and More**

Sleep shows score/coverage/confidence, duration, observed continuity, regularity, timing, stage minutes/percentages, seven/28-day comparisons, and neutral drivers. More provides Trends, Health permission refresh, profile sleep target, app version, data freshness, and the wellness disclaimer. It does not expose a calorie goal until Plan 2 or Mac controls until Plan 4.

- [ ] **Step 5: Run all iOS tests and visual checks**

Test fixture states for full, sparse, no-sleep, calibrating, and mature baseline data. Capture Today, Quests, Sleep, and More at normal and accessibility-extra-extra-extra-large text sizes.

Expected: tests PASS; all text wraps without overlap; no population heart ranges or medical recommendations appear.

- [ ] **Step 6: Commit**

```bash
git add ios-health-sync/QuestsView.swift ios-health-sync/SleepView.swift ios-health-sync/MoreView.swift ios-health-sync/RootTabView.swift ios-health-sync/HabitHealthSyncUITests/DashboardSmokeTests.swift ios-health-sync/HabitHealthSync.xcodeproj/project.pbxproj
git commit -m "feat: add native quest and sleep views"
```

---

### Task 9: Integrate Real HealthKit Refresh and Finish Foundation Documentation

**Files:**
- Modify: `ios-health-sync/HealthKitClient.swift`
- Modify: `ios-health-sync/AppCoordinator.swift`
- Modify: `ios-health-sync/Info.plist`
- Modify: `ios-health-sync/README.md`
- Modify: `README.md`
- Modify: `ios-health-sync/HabitHealthSyncTests/DashboardDomainTests.swift`

**Interfaces:**
- Produces: production HealthKit refresh on authorization, launch, foreground, and manual request.
- Consumes: all Plan 1 contracts.

- [ ] **Step 1: Write failing refresh-policy tests**

```swift
@MainActor
func testForegroundRefreshIsDeduplicatedAndUsesOneHundredTwentyDays() async {
    let health = CountingHealthRepository()
    let coordinator = AppCoordinator.fixture(health: health)
    coordinator.applicationDidEnterForeground()
    coordinator.applicationDidEnterForeground()
    await health.waitForRequest()
    XCTAssertEqual(health.requestedDayCounts, [120])
}
```

- [ ] **Step 2: Run and verify failure**

Expected: FAIL until foreground refresh and overlap prevention are connected.

- [ ] **Step 3: Wire production lifecycle and permission copy**

Use `@Environment(\.scenePhase)` in the root shell; refresh when phase becomes `.active`. The first Health action calls `requestAuthorization`, then refreshes. Update `CFBundleDisplayName` to `Good Day Guild` and describe direct local dashboard analysis in `NSHealthShareUsageDescription`.

- [ ] **Step 4: Run the complete verification matrix**

```bash
npm test
xcrun swiftc -warnings-as-errors ios-health-sync/SleepWindowAnalyzer.swift tests/SleepWindowAnalyzerTests.swift -o /private/tmp/SleepWindowAnalyzerTests
/private/tmp/SleepWindowAnalyzerTests
xcrun swiftc -warnings-as-errors ios-health-sync/HealthSummary.swift tests/HealthSummaryCompatibilityTests.swift -o /private/tmp/HealthSummaryCompatibilityTests
/private/tmp/HealthSummaryCompatibilityTests
xcodebuild test -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro'
xcodebuild -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath /private/tmp/HabitHealthSyncBuild build CODE_SIGNING_ALLOWED=NO SWIFT_STRICT_CONCURRENCY=complete
```

Expected: every command PASS.

- [ ] **Step 5: Perform signed-device acceptance for Plan 1**

On the user's iPhone, confirm authorization, 120-day refresh, current sleep-day attribution, app relaunch cache, quest persistence, and full dashboard use while the Mac server is stopped. Do not alter or import Mac `data/` during this check.

- [ ] **Step 6: Update documentation and commit**

Document simulator fixture mode, Health permission recovery, offline semantics, 120/180-day limits, wellness boundaries, and exact test commands.

```bash
git add ios-health-sync/HealthKitClient.swift ios-health-sync/AppCoordinator.swift ios-health-sync/Info.plist ios-health-sync/README.md README.md ios-health-sync/HabitHealthSyncTests/DashboardDomainTests.swift
git commit -m "docs: finish native dashboard foundation"
```

## Plan 1 Completion Gate

Do not begin Plan 2 until:

- the native app opens to Daily Command on simulator and physical iPhone;
- Node/Swift parity, unit, UI, standalone Swift, and unsigned build checks pass;
- actual HealthKit data refreshes without the Mac;
- force quit and relaunch retain profile, habits, entries, and cached dashboard;
- all sleep-day cutoff tests pass at `07:59:59`, `08:00:00`, and `08:00:01`; and
- the user-specific Xcode signing settings and live Mac `data/` files are unchanged.
