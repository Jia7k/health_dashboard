# iOS Health Sync Companion

Habit Health Sync is a small SwiftUI iPhone app that reads selected Apple Health data and sends local wellness summaries to The Good Day Guild running on a Mac. It requests read-only HealthKit access and never writes to Apple Health.

The connection stays on the local network. There is no account or cloud upload, but the current connection uses unencrypted HTTP, so use it only on a trusted network.

## What you need

- A Mac with Xcode and the Xcode command-line tools.
- A physical iPhone for useful personal Health data.
- The Mac and iPhone on the same local network.
- The web app running in LAN mode on the Mac.
- An Apple ID development team selected in Xcode.

## Start the Mac server

From the main project folder, run:

```bash
npm run start:lan
```

Keep that process running. The Mac dashboard is available at:

```text
http://127.0.0.1:3000
```

The server prints the endpoint to enter on the iPhone:

```text
http://YOUR_MAC_IP:3000/api/health/import
```

Copy the complete printed endpoint. A physical iPhone cannot use `127.0.0.1`, because that address refers to the iPhone itself. `npm start` is also Mac-only; use `npm run start:lan` for a physical phone.

If port 3000 is already in use, choose another port:

```bash
PORT=3001 npm run start:lan
```

Then use the endpoint printed with port 3001. The companion's prefilled endpoint is only a development default and may not match the Mac's current address.

## Build and install on an iPhone

1. Open `HabitHealthSync.xcodeproj` in Xcode. From the project root, `open ios-health-sync/HabitHealthSync.xcodeproj` does the same thing.
2. Select the blue **HabitHealthSync** project, then the **HabitHealthSync** target.
3. Open **Signing & Capabilities** and select your Apple ID team.
4. Confirm the **HealthKit** capability is present. The checked-in entitlement is `com.apple.developer.healthkit`.
5. Connect and unlock the iPhone, accept any **Trust This Computer** prompt, and select that iPhone as the Xcode run destination.
6. Press Xcode's Run button. If iOS asks you to trust the developer profile, follow the on-device prompt or the path it gives you in Settings, then run again.
7. When Habit Health Sync first contacts the Mac, tap **Allow** on the iOS local-network permission prompt.

Apple does not allow Xcode automation to choose the signing team, trust a device profile, grant local-network access, or grant Health read access. Those taps must be completed on the Mac or iPhone by the user.

## Health permissions and calculations

The app calls HealthKit authorization with no write types and the following read types:

| HealthKit type | What the companion sends |
| --- | --- |
| Sleep Analysis | In bed, awake, Core, Deep, REM, and asleep-unspecified intervals; daily sleep totals are derived from them |
| Step Count | Calendar-day cumulative steps |
| Active Energy Burned | Calendar-day cumulative kilocalories |
| Apple Exercise Time | Calendar-day cumulative exercise minutes |
| Resting Heart Rate | Calendar-day average, rounded to beats per minute |
| Heart Rate | Calendar-day average and median samples overlapping the main sleep interval |
| Heart Rate Variability SDNN | Median samples overlapping the main sleep interval, in milliseconds |
| Workouts | Read permission is requested, but workout records and workout details are not currently queried or uploaded |

Sleep stages are values within the single Sleep Analysis permission rather than separate permissions. The `exerciseMinutes` field comes from Apple Exercise Time, not from summing workout durations.

On the first sync, tap **Request Health access and sync**. In Apple's Health permission sheet, enable all requested read categories for a complete summary, or select only the categories you are comfortable sharing with this local app. The app requests no write access.

To review permissions later, open Apple's Health app, open the profile/privacy area, choose **Apps and Services**, then choose **Habit Health Sync**. Apple changes some menu wording between iOS releases; the app name and individual Health categories remain the useful landmarks. After changing permissions, perform the 120-day resync below.

HealthKit can return no samples when data is absent or read access is not available. The companion represents optional sleep-stage and heart measurements as missing. Required cumulative activity totals and total sleep can be zero when no samples are returned; it does not invent optional values.

## Exact 120-day backfill and resync

The companion starts at **120 days** and accepts a range from 1 to 180 days. Confirm the 120-day default after relaunching; use a smaller range only when troubleshooting.

1. Start `npm run start:lan` on the Mac and leave it running.
2. Confirm that the iPhone and Mac are on the same trusted local network.
3. Launch Habit Health Sync on the iPhone.
4. Replace **Import endpoint** with the exact `http://MAC_IP:PORT/api/health/import` URL printed by the Mac.
5. Confirm the day stepper reads **120 days**. Use a smaller range only when troubleshooting.
6. Tap **Test server connection**.
7. Wait for the exact success message: `Connected to the web app. Ready to sync.` Do not continue if the connection test fails.
8. Tap **Request Health access and sync**.
9. If prompted, allow local-network access and approve the desired Health read permissions.
10. Keep the iPhone app open while its status changes through `Requesting Apple Health permission...`, `Reading Health data...`, and `Uploading N days...`.
11. Wait for `Imported N days into the web app.` This is the server-confirmed result.
12. On the Mac, open [http://127.0.0.1:3000](http://127.0.0.1:3000) and use **Refresh dashboard**, or reload the page.

The endpoint and day count are held only for the current app session. Check both after relaunching the companion and confirm the day count is 120. To resync after a permission change or after Apple Health updates older records, repeat all steps above and select 120 days again. Use a smaller range only when troubleshooting.

The server stores one record per date. Large ranges upload in sequential encoded batches no larger than 900,000 bytes. A repeated sync replaces only matching dates and preserves every date outside the selected range, so retrying after a later batch fails is safe: the backfill neither duplicates days nor resets quests or other Health history.

## How sleep is summarized

For each target day, the iPhone queries Sleep Analysis from 18:00 on the previous day through 18:00 on the target day. The final record is assigned to the calendar date on which the main sleep episode ends, which avoids splitting an overnight sleep at midnight.

The uploaded date is the canonical transport date. The web app derives a separate analytical sleep day without rewriting this record: an episode starting at or before 08:00 local time belongs to the previous day, while a later start belongs to the current day. Main sleep and timestamped naps are attributed independently. Calendar-day activity and resting/daily-average heart values remain on the canonical date. Untimed naps remain on their canonical date.

The reducer then:

- groups samples by Health source/device producer;
- chooses one source with the greatest nonoverlapping Core, Deep, and REM coverage, using total asleep coverage as the next preference;
- normalizes overlaps instead of adding duplicate sources together;
- joins asleep segments into one episode when the gap is 90 minutes or less;
- uses the longest episode as main sleep;
- counts other episodes of at least 20 minutes as naps; and
- counts awake intervals of at least five minutes inside main sleep as long awakenings.

Sleeping heart rate and HRV SDNN are medians of samples that overlap the resulting main-sleep interval. If there is no valid main-sleep interval or no sample in it, those values remain missing.

## Data sent to the Mac

Uploads use a `records` array. A record can contain:

```json
{
  "date": "2026-07-11",
  "sleepMinutes": 450,
  "mainSleepMinutes": 420,
  "napMinutes": 30,
  "inBedMinutes": 455,
  "awakeMinutes": 15,
  "coreSleepMinutes": 230,
  "deepSleepMinutes": 80,
  "remSleepMinutes": 110,
  "unspecifiedSleepMinutes": 30,
  "sleepStart": "2026-07-10T23:00:00+08:00",
  "sleepEnd": "2026-07-11T06:15:00+08:00",
  "longAwakenings": 1,
  "sleepSegments": [
    {
      "start": "2026-07-10T23:00:00+08:00",
      "end": "2026-07-11T01:00:00+08:00",
      "stage": "core"
    }
  ],
  "steps": 9200,
  "exerciseMinutes": 38,
  "activeEnergy": 510,
  "restingHeartRate": 58,
  "averageHeartRate": 72,
  "sleepingHeartRate": 54,
  "heartRateVariabilitySDNN": 47.6,
  "source": "healthkit"
}
```

Optional fields are omitted when they are unavailable. The server adds its own `importedAt` timestamp.

The companion sends the chosen source's normalized sleep interval timestamps and stage names, but it does not send HealthKit objects, workout records, or Health source/device identifiers. The summaries are stored on the Mac in `data/health-imports.json`.

## Troubleshooting

### `Enter a valid import endpoint URL.`

Enter a complete URL with the scheme, current Mac address, port, and path:

```text
http://192.168.x.x:3000/api/health/import
```

Do not omit `http://` or `/api/health/import`.

### `The web app server did not respond.`

- Confirm the Mac is still running `npm run start:lan`, not `npm start`.
- Copy the newly printed endpoint after changing Wi-Fi, ports, or network adapters; the Mac's address can change.
- Keep the Mac awake and both devices on the same non-guest network.
- In iPhone Settings, enable **Local Network** for Habit Health Sync.
- In macOS firewall settings, allow incoming local connections for the Node process.
- Disconnect a VPN temporarily if it blocks local device traffic.
- Open `http://YOUR_MAC_IP:PORT/api/health/schema` in iPhone Safari. A working server returns JSON. The **Test server connection** button checks this same schema path.

### `The web app did not accept the Health import.`

The connection was made, but an upload batch did not receive a successful server response. Check that the endpoint ends in `/api/health/import`, keep the server running through the upload, and test the connection again. Retry the same range safely because matching dates replace earlier successful batches; use a smaller day range only to distinguish a transient timeout from endpoint configuration.

### Sync succeeds but values are missing or zero

- Confirm the expected records exist in Apple Health for those dates.
- Review each Health read permission for Habit Health Sync.
- Confirm sleep was recorded as Sleep Analysis rather than only as an alarm or schedule.
- Confirm 120 days and sync again after changing permissions. Use a smaller range only when troubleshooting.
- Refresh the Mac dashboard after the iPhone reports the imported-day count.

### Simulator notes

The iOS Simulator can often reach the Mac at `http://127.0.0.1:3000/api/health/import`, but it does not provide the same personal Health store as a physical iPhone. Use a physical device for a real backfill.

## Tests and build checks

From the main project folder, compile and run the Foundation-only sleep reducer:

```bash
xcrun swiftc -warnings-as-errors ios-health-sync/SleepWindowAnalyzer.swift tests/SleepWindowAnalyzerTests.swift -o /private/tmp/SleepWindowAnalyzerTests
/private/tmp/SleepWindowAnalyzerTests
```

Compile and run the JSON compatibility check:

```bash
xcrun swiftc -warnings-as-errors ios-health-sync/HealthSummary.swift tests/HealthSummaryCompatibilityTests.swift -o /private/tmp/HealthSummaryCompatibilityTests
/private/tmp/HealthSummaryCompatibilityTests
```

Build the generic iOS device target without selecting a signing team:

```bash
xcodebuild -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath /private/tmp/HabitHealthSyncBuild build CODE_SIGNING_ALLOWED=NO SWIFT_STRICT_CONCURRENCY=complete
```

For an actual iPhone install, return to Xcode, select a development team, choose the connected iPhone, and Run.

## Wellness and heart-data limits

The companion collects summaries; it does not diagnose, assess symptoms, or decide whether exercise is safe. In the dashboard, resting, daily average, and sleeping heart rate are interpreted only against that user's 28-day personal baselines. The app never compares them with population ranges.

Aortic valve regurgitation is not collected or graded by the companion. The dashboard's disclosed health context affects only neutral personal-baseline heart wording. It does not change sleep, activity, quest, XP, or Recovery calculations and is never used as diagnosis or exercise clearance.

See the main [`README.md`](../README.md#sleep-score) for the current 35/30/25/10 Sleep Score formula, data-confidence rules, Recovery Context formula, reset/export behavior, nonmedical limitations, and approved research links.
