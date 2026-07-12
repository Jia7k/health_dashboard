# Secure Mac Migration and Read-Only Mirror Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Import the existing Mac profile, habits, and habit history into the iPhone exactly once, make the iPhone the primary offline source of truth, and keep the Mac dashboard as an optional authenticated read-only mirror.

**Architecture:** The existing HTTP dashboard remains loopback-only. A separate HTTPS listener exposes only versioned mobile sync endpoints on the selected LAN address, authenticates a generated bearer token, and uses exact certificate pinning in the iOS client. Bootstrap import and primary claim are separate operations; after claim, complete iPhone snapshots replace the mirror through the existing atomic JSON transaction system while all legacy web mutations are rejected.

**Tech Stack:** Swift 5, SwiftUI, SwiftData schema V4, Security/Keychain, CryptoKit, VisionKit, XCTest/XCUITest, Node.js 22 built-in HTTPS/crypto/fs APIs, OpenSSL command-line certificate generation, QRCode npm package, Node test runner.

## Global Constraints

- Plan 4 of 4; it requires every completion gate from Plans 1-3 to pass.
- The iOS dashboard, habits, meals, HealthKit refresh, analysis, and AI review must continue working when the Mac is off or unreachable.
- Bind the ordinary dashboard server to `127.0.0.1` only. Refuse configuration that attempts to expose it on `0.0.0.0` or a LAN address.
- Never send pairing secrets or health snapshots over the ordinary HTTP listener.
- Expose only `/api/mobile/*` on the LAN HTTPS listener; do not serve web files, legacy routes, or proxy routes there.
- Store the TLS private key, certificate, bearer-token digest, pairing state, and migration backup under `~/Library/Application Support/HabitTracker/mobile-sync/` by default, never inside the repository.
- Use directory mode `0700` and private file mode `0600`; refuse to start mobile sync if the private key or state is group/world accessible.
- Generate the bearer token inside the setup script, show it once in the QR/text pairing payload, store only its SHA-256 digest on the Mac, and store the token itself only in iOS Keychain.
- The iPhone accepts the self-signed certificate only when the SHA-256 fingerprint of the presented leaf DER certificate exactly equals the paired pin.
- Bootstrap includes profile, habits, and habit entries only. HealthKit is authoritative on iPhone and Mac health imports are never sent back to iPhone.
- Claiming primary never deletes the original Mac files. Create a checksum-verified immutable migration backup before the claim is committed.
- After claim, every legacy mutating API returns `409 IPHONE_PRIMARY_READ_ONLY`; frontend controls alone are not a security boundary.
- Full snapshots include normalized health summaries, profile, habits, entries, confirmed meal metadata, tombstones, and generation metadata, but no photos, sanitized draft images, API keys, tokens, certificates, diagnoses, or AI prompts.
- Validate authentication, schema version, body digest, record bounds, sequence, and snapshot identity before any mirror file is written.
- A failed transaction retains the previous complete mirror and returns no acknowledgement.
- Retry on app foreground or explicit Sync; do not promise sync while iOS is suspended or terminated.
- Preserve personal-baseline-only heart interpretation. Do not add disease-specific thresholds to either platform.

---

## File Structure

### Existing Files to Modify

- `package.json` and new `package-lock.json`: remove insecure LAN start behavior, add pairing commands, and pin QR generation.
- `.gitignore`: exclude pairing credentials, private migration backups, generated QR artifacts, and local sync state regardless of configured location.
- `server.mjs`: force loopback HTTP and optionally start the isolated HTTPS sync listener.
- `lib/app-server.mjs`: enforce post-claim read-only behavior and render mirrored meals/health summaries.
- `lib/storage.mjs`: expose reusable strict transaction helpers without weakening file allowlists.
- `public/js/api.js`: understand the stable read-only error and stop issuing mutation calls when claimed.
- `public/js/bootstrap.js`: carry mirror state into view actions.
- `public/js/dashboard-loader.js`: preserve the last good dashboard on sync refresh errors.
- `public/js/views.js`: render a persistent read-only state and remove edit/reset/import commands after claim.
- `public/index.html` and `public/styles.css`: add the restrained read-only status treatment without a background image.
- `ios-health-sync/HabitHealthSyncApp.swift`: trigger nonblocking foreground sync.
- `ios-health-sync/AppCoordinator.swift`: publish Mac sync state independently from dashboard refresh state.
- `ios-health-sync/AppPersistence.swift`: migrate V3 to V4 and register sync/tombstone entities.
- `ios-health-sync/MealPersistence.swift`: retain deleted meal tombstones until acknowledged.
- `ios-health-sync/MoreView.swift`: add Pair Mac, migration review, status, retry, and forget controls.
- `ios-health-sync/Info.plist`: update camera copy to include pairing-code scanning.
- `ios-health-sync/HabitHealthSync.xcodeproj/project.pbxproj`: register app, test, and UI-test files and remove the obsolete client.
- `ios-health-sync/README.md` and `README.md`: document secure pairing, source-of-truth ownership, backup, recovery, and read-only behavior.

### Files to Delete

- `ios-health-sync/LocalWebAppClient.swift`: remove the unauthenticated LAN health-import transport after the secure snapshot path is accepted.

### Files to Create

- `lib/mobile-snapshot-schema.mjs`: versioned bootstrap/snapshot validation, envelope digesting, and normalized projections.
- `lib/pairing-storage.mjs`: private file writes, credential checks, claim state, and migration backup.
- `lib/mobile-sync-server.mjs`: isolated HTTPS routes, authentication, bootstrap, claim, status, and snapshot handling.
- `scripts/setup-mobile-pairing.mjs`: OpenSSL certificate generation, token generation, fingerprinting, QR, and text output.
- `scripts/rotate-mobile-pairing.mjs`: explicit credential rotation that invalidates the previous connection without deleting mirror data.
- `tests/mobile-snapshot-schema.test.mjs`: envelope, bounds, digest, sequence, and projection tests.
- `tests/mobile-sync-server.test.mjs`: TLS, authentication, bootstrap, claim, read-only, idempotency, and atomic-failure tests.
- `tests/fixtures/mobile-sync/bootstrap-v1.json`: synthetic cross-platform bootstrap fixture.
- `tests/fixtures/mobile-sync/snapshot-v1.json`: synthetic cross-platform complete snapshot fixture.
- `ios-health-sync/MacSyncModels.swift`: pairing payload, bootstrap, snapshot, acknowledgement, and typed error models.
- `ios-health-sync/MacPairingClient.swift`: Keychain credentials, certificate pinning, no-redirect HTTPS transport, and status calls.
- `ios-health-sync/MacMigrationCoordinator.swift`: two-phase import and claim state machine.
- `ios-health-sync/MacSnapshotBuilder.swift`: deterministic payload encoding, digesting, sequence, and tombstone inclusion.
- `ios-health-sync/MacSyncCoordinator.swift`: serialized send, exact retry, change coalescing, foreground refresh, and acknowledgement.
- `ios-health-sync/MacPairingView.swift`: QR scanner, text setup, import review, and claim confirmation.
- `ios-health-sync/MacSyncStatusView.swift`: mirror state, last success, pending reason, retry, and forget controls.
- `ios-health-sync/HabitHealthSyncTests/MacSyncTests.swift`: parsing, pinning, import, envelope, sequence, retry, and tombstone tests.
- `ios-health-sync/HabitHealthSyncUITests/MacSyncSmokeTests.swift`: pairing/manual-entry, migration review, offline, and read-only status UI tests.

## Stable Interfaces Produced by This Plan

```swift
struct MacPairingCredentials: Equatable, Sendable {
    let endpoint: URL
    let certificateSHA256: Data
    let bearerToken: String
}

struct MobileSnapshotEnvelope: Codable, Equatable, Sendable {
    let schemaVersion: Int
    let snapshotId: UUID
    let sequence: UInt64
    let payloadBase64: String
    let digestSHA256: String
}

protocol MacSyncTransporting: Sendable {
    func bootstrap() async throws -> BootstrapEnvelope
    func claimPrimary(_ request: PrimaryClaimRequest) async throws -> PrimaryClaimResponse
    func status() async throws -> MacMirrorStatus
    func sendSnapshot(_ envelope: MobileSnapshotEnvelope) async throws -> SnapshotAcknowledgement
}

@MainActor
protocol MacSnapshotBuilding {
    func pendingOrCreateSnapshot() throws -> PendingMacSnapshot
    func acknowledge(_ acknowledgement: SnapshotAcknowledgement) throws
    func markDirty() throws
}
```

Node mobile endpoints:

```text
GET  /api/mobile/status
GET  /api/mobile/bootstrap
POST /api/mobile/claim-primary
POST /api/mobile/snapshot
```

Every endpoint requires the paired token in the HTTP Bearer authorization header, returns `Cache-Control: no-store`, rejects browser CORS, and uses schema version `1`.

---

### Task 1: Define Cross-Platform Bootstrap and Snapshot Envelopes

**Files:**
- Create: `lib/mobile-snapshot-schema.mjs`
- Create: `tests/mobile-snapshot-schema.test.mjs`
- Create: `tests/fixtures/mobile-sync/bootstrap-v1.json`
- Create: `tests/fixtures/mobile-sync/snapshot-v1.json`
- Create: `ios-health-sync/MacSyncModels.swift`
- Create: `ios-health-sync/HabitHealthSyncTests/MacSyncTests.swift`
- Modify: `ios-health-sync/HabitHealthSync.xcodeproj/project.pbxproj`

**Interfaces:**
- Produces: byte-stable base64 envelopes and validators in both Node and Swift.
- Consumes: Plan 1 profile/habit/entry/health models and Plan 2 confirmed meal/tombstone models.

- [ ] **Step 1: Write failing Node envelope tests**

Define a bootstrap envelope:

```json
{
  "schemaVersion": 1,
  "snapshotId": "00000000-0000-4000-8000-000000000001",
  "generatedAt": "2026-07-13T00:00:00.000Z",
  "payloadBase64": "eyJwcm9maWxlIjp7InNsZWVwVGFyZ2V0TWludXRlcyI6NDgwLCJoZWFydENvbnRleHQiOiJwZXJzb25hbC1iYXNlbGluZS1vbmx5IiwiYnJvd3Nlck1pZ3JhdGlvbkNvbXBsZXRlZCI6dHJ1ZX0sImhhYml0cyI6W10sImVudHJpZXMiOltdfQ==",
  "digestSHA256": "2f5c757d83e628ea9deac035a189451f824401dc8da04d240f7b9572fe570c40",
  "counts": { "profile": 1, "habits": 0, "entries": 0 }
}
```

Those bytes decode exactly to `{"profile":{"sleepTargetMinutes":480,"heartContext":"personal-baseline-only","browserMigrationCompleted":true},"habits":[],"entries":[]}`.

The decoded bootstrap payload is exactly `{ profile, habits, entries }`. A full snapshot envelope adds integer `sequence >= 1`; its payload is exactly `{ generatedAt, profile, habits, entries, healthSummaries, confirmedMeals, tombstones }`.

Test valid fixtures plus invalid base64, noncanonical base64, digest mismatch, count mismatch, duplicate IDs, dangling entry habit IDs, invalid date/timestamp/UUID, unknown fields, unknown version, sequence `0`, sequence above JavaScript's maximum safe integer `9_007_199_254_740_991`, photos or secret-like fields, unconfirmed meals, out-of-bound nutrition, and malformed tombstones.

- [ ] **Step 2: Run Node tests and confirm failure**

```bash
node --test tests/mobile-snapshot-schema.test.mjs
```

Expected: FAIL because the schema module does not exist.

- [ ] **Step 3: Implement exact byte-envelope validation**

Avoid cross-language JSON canonicalization ambiguity: the producer serializes a payload once, hashes those exact UTF-8 bytes, and places those bytes in canonical base64. The receiver decodes base64, verifies SHA-256 before JSON parsing, then rejects unknown fields and semantic violations.

Set decoded payload maximums: 5 MB, 366 health days, 1,000 habits, 100,000 entries, 10,000 confirmed meals, and 10,000 tombstones. Require sequence from `1` through `9_007_199_254_740_991`. Sort output arrays deterministically by date/time then UUID, but validate correctness independently of order.

- [ ] **Step 4: Write failing Swift fixture and digest tests**

Decode the same committed fixtures in `MacSyncTests`. Verify exact digest bytes, count values, unknown-version rejection, sequence bounds, and a Swift-built synthetic snapshot accepted by the Node fixture rules. Add both JSON fixtures to the unit-test target's Copy Bundle Resources phase and load them from `Bundle(for: MacSyncTests.self)` by exact filename.

- [ ] **Step 5: Implement Swift models and deterministic payload encoding**

Use `JSONEncoder` with ISO-8601 dates and `.sortedKeys`, hash the resulting bytes with `SHA256`, then encode those unchanged bytes as base64. Use explicit `CodingKeys` and post-decode field validation; unknown envelope schema versions throw `.updateRequired`.

- [ ] **Step 6: Run both test suites**

```bash
node --test tests/mobile-snapshot-schema.test.mjs
xcodebuild test -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro' -only-testing:HabitHealthSyncTests/MacSyncTests
```

Expected: both suites accept the same fixtures and reject all malformed variants.

- [ ] **Step 7: Commit the shared wire contract**

```bash
git add lib/mobile-snapshot-schema.mjs tests/mobile-snapshot-schema.test.mjs tests/fixtures/mobile-sync/bootstrap-v1.json tests/fixtures/mobile-sync/snapshot-v1.json ios-health-sync/MacSyncModels.swift ios-health-sync/HabitHealthSyncTests/MacSyncTests.swift ios-health-sync/HabitHealthSync.xcodeproj/project.pbxproj
git commit -m "feat: define secure mobile snapshot contract"
```

---

### Task 2: Generate and Protect Mac Pairing Credentials and Migration Backups

**Files:**
- Create: `lib/pairing-storage.mjs`
- Create: `scripts/setup-mobile-pairing.mjs`
- Create: `scripts/rotate-mobile-pairing.mjs`
- Create: `package-lock.json`
- Modify: `package.json`
- Modify: `.gitignore`
- Create: `tests/mobile-sync-server.test.mjs`

**Interfaces:**
- Produces: `PairingStore`, `createPairingCredentials`, `verifyPrivatePermissions`, `createLegacyBackup`, and setup/rotation commands.
- Consumes: current `data/*.json` only to fingerprint and back up; never modifies them.

- [ ] **Step 1: Install and pin QR generation**

Add dependency `qrcode` and scripts:

```json
{
  "start": "node server.mjs",
  "pair:setup": "node scripts/setup-mobile-pairing.mjs",
  "pair:rotate": "node scripts/rotate-mobile-pairing.mjs",
  "test": "node --test tests/*.test.mjs"
}
```

Remove `start:lan`; `server.mjs` will reject non-loopback `HOST` even when manually supplied.

```bash
npm install
```

Expected: a root `package-lock.json` is generated and no unresolved high or critical production vulnerability remains.

- [ ] **Step 2: Write failing private-storage tests**

Using a temporary directory, assert:

- the state directory is `0700` and key/state/backup files are `0600`;
- path traversal and symlink targets are rejected;
- pairing state stores token SHA-256 only, not the bearer token;
- group/world-readable key or state makes startup fail;
- an existing credential set is not overwritten without `--rotate`;
- backup manifest hashes exactly match copied raw source bytes;
- a backup failure leaves claim state unchanged;
- rotation changes certificate pin and token digest but leaves mirror JSON and legacy backups unchanged.

- [ ] **Step 3: Run focused tests and confirm failure**

```bash
node --test --test-name-pattern="pairing storage|backup|rotation" tests/mobile-sync-server.test.mjs
```

Expected: FAIL because pairing storage does not exist.

- [ ] **Step 4: Implement private state storage**

Default to `${HOME}/Library/Application Support/HabitTracker/mobile-sync`, overridable only by absolute `HABIT_TRACKER_SYNC_STATE_DIR`. Write temporary files with `0600`, fsync, rename, and re-check `lstat` permissions and symlink status before reading. State contains certificate fingerprint, token digest, selected host/port, pending bootstrap metadata, claim metadata, and no raw token.

- [ ] **Step 5: Implement certificate and pairing generation**

Invoke `/usr/bin/openssl` with argument arrays, no shell interpolation, to create a 3,072-bit RSA self-signed SHA-256 certificate valid for 365 days with selected IP/hostname SAN values. Generate `randomBytes(32).toString("base64url")`, hash the leaf DER certificate, and construct the value printed once with:

```js
const pairingURL = new URL("habithealth://pair");
pairingURL.search = new URLSearchParams({ host, port: String(port), pin, token }).toString();
```

Render the same payload as an ANSI terminal QR plus labeled host, port, fingerprint, and token text. Do not write the QR payload or raw token to disk.

- [ ] **Step 6: Implement immutable pre-claim backup**

Immediately before claim, copy raw `health-imports.json`, `habits.json`, `habit-entries.json`, and `profile.json` when present into a new timestamp-plus-UUID backup directory. Write a manifest with filename, byte length, and SHA-256; re-read and verify all copies; chmod every file `0600`; never automatically prune backups.

- [ ] **Step 7: Run tests and inspect ignored paths**

```bash
node --test --test-name-pattern="pairing storage|backup|rotation" tests/mobile-sync-server.test.mjs
git check-ignore mobile-sync/key.pem mobile-sync/pairing-state.json mobile-sync/backups/example/profile.json
```

Expected: storage tests pass and representative private paths are ignored.

- [ ] **Step 8: Commit credential tooling**

```bash
git add package.json package-lock.json .gitignore lib/pairing-storage.mjs scripts/setup-mobile-pairing.mjs scripts/rotate-mobile-pairing.mjs tests/mobile-sync-server.test.mjs
git commit -m "feat: generate private Mac pairing credentials"
```

---

### Task 3: Start an Isolated Authenticated HTTPS Mobile Sync Listener

**Files:**
- Create: `lib/mobile-sync-server.mjs`
- Modify: `server.mjs`
- Modify: `lib/app-server.mjs`
- Modify: `tests/mobile-sync-server.test.mjs`
- Modify: `tests/api-regression.test.mjs`
- Modify: `tests/ios-sync-config.test.mjs`

**Interfaces:**
- Produces: `createMobileSyncServer({ dataDir, pairingStore, tls, now, transactionHooks })`.
- Consumes: Task 1 validators and Task 2 private pairing store.

- [ ] **Step 1: Write failing listener and authentication tests**

Generate a temporary certificate at test runtime and assert:

- ordinary HTTP listens only on `127.0.0.1` and refuses `HOST=0.0.0.0`;
- HTTPS exposes the four declared mobile paths and returns `404` for `/`, `/api/dashboard`, `/api/health/import`, static files, and proxy paths;
- every mobile response has `Cache-Control: no-store` and no permissive CORS headers;
- missing, malformed, and incorrect bearers return identical `401 AUTH_REQUIRED` bodies;
- token digest comparison uses fixed-size buffers and `timingSafeEqual`;
- body length over 5 MB, body timeout over 15 seconds, malformed JSON, and unknown fields fail before route logic;
- logs contain method, route code, status, latency, and snapshot UUID only, never token, payload, health, meal, or profile values.

- [ ] **Step 2: Run focused tests and confirm failure**

```bash
node --test --test-name-pattern="listener|auth|route isolation" tests/mobile-sync-server.test.mjs
```

Expected: FAIL because the HTTPS listener does not exist.

- [ ] **Step 3: Implement the isolated server**

Use `node:https.createServer` with the protected key/certificate. Reject requests with an `Origin` header, redirects, chunked bodies exceeding the cap, and host values outside the configured LAN host/port. Parse JSON only after bearer validation to avoid work for unauthenticated clients.

Use stable JSON errors: `AUTH_REQUIRED`, `INVALID_REQUEST`, `PAYLOAD_TOO_LARGE`, `UPDATE_REQUIRED`, `DIGEST_MISMATCH`, `BOOTSTRAP_CHANGED`, `MIGRATION_NOT_CLAIMED`, `STALE_SNAPSHOT`, `SNAPSHOT_CONFLICT`, and `INTERNAL_ERROR`.

- [ ] **Step 4: Force the dashboard server to loopback**

Remove LAN URL advertising and insecure health-import instructions from `server.mjs`. Start HTTPS only when valid pairing credentials exist or `HABIT_TRACKER_MOBILE_SYNC=1`; otherwise print a non-sensitive instruction to run `npm run pair:setup`. Failure to start optional HTTPS must be explicit but must not corrupt or widen the HTTP listener.

- [ ] **Step 5: Run server and regression tests**

```bash
node --test tests/mobile-sync-server.test.mjs tests/api-regression.test.mjs tests/ios-sync-config.test.mjs
npm test
```

Expected: all tests pass; no test can reach a legacy route through the HTTPS server.

- [ ] **Step 6: Commit listener isolation**

```bash
git add lib/mobile-sync-server.mjs server.mjs lib/app-server.mjs tests/mobile-sync-server.test.mjs tests/api-regression.test.mjs tests/ios-sync-config.test.mjs
git commit -m "feat: isolate mobile sync behind pinned HTTPS"
```

---

### Task 4: Pair iPhone Through QR or Text with Exact Certificate Pinning

**Files:**
- Create: `ios-health-sync/MacPairingClient.swift`
- Create: `ios-health-sync/MacPairingView.swift`
- Modify: `ios-health-sync/KeychainStore.swift`
- Modify: `ios-health-sync/MoreView.swift`
- Modify: `ios-health-sync/Info.plist`
- Modify: `ios-health-sync/HabitHealthSyncTests/MacSyncTests.swift`
- Create: `ios-health-sync/HabitHealthSyncUITests/MacSyncSmokeTests.swift`
- Modify: `ios-health-sync/HabitHealthSync.xcodeproj/project.pbxproj`

**Interfaces:**
- Produces: `MacPairingPayload`, `MacCredentialStore`, `PinnedSessionDelegate`, and `URLSessionMacSyncTransport`.
- Consumes: Plan 3 generic Keychain primitives; uses distinct account names from the meal proxy token.

- [ ] **Step 1: Write failing pairing and pin tests**

Cover:

- custom URL parses one HTTPS host, a port from 1 through 65,535, exactly 32-byte certificate hash, and a 32-byte-or-longer base64url token;
- duplicate, missing, extra, malformed, `http`, user-info, query-fragment, and localhost values are rejected;
- manual fields produce the identical credential value;
- certificate pin accepts only exact SHA-256 of presented leaf DER bytes;
- any mismatch, empty trust, non-server-trust challenge, redirect, or changed endpoint fails closed;
- endpoint, pin, and token use three `ThisDeviceOnly` Keychain accounts and are all removed by Forget Mac;
- no credential is written before a successful authenticated `/api/mobile/status` response.
- `NSLocalNetworkUsageDescription` is present and no `NSAllowsArbitraryLoads` or HTTP exception is added.

- [ ] **Step 2: Run focused tests and confirm failure**

```bash
xcodebuild test -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro' -only-testing:HabitHealthSyncTests/MacSyncTests -only-testing:HabitHealthSyncUITests/MacSyncSmokeTests
```

Expected: FAIL because pairing transport and views do not exist.

- [ ] **Step 3: Implement strict pinning and credential storage**

For `NSURLAuthenticationMethodServerTrust`, obtain the leaf with `SecTrustCopyCertificateChain`, hash `SecCertificateCopyData` using CryptoKit, and compare two 32-byte buffers with an XOR-accumulating constant-time helper before using the credential. Cancel every other server-trust challenge. Disable redirects in the task delegate and use an ephemeral session with no cache or cookies.

Store accounts `mac-sync-endpoint`, `mac-sync-certificate-sha256`, and `mac-sync-token` under the app Keychain service with `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`.

Add `NSLocalNetworkUsageDescription`: `Connect to your Mac to update your private read-only dashboard.` Keep App Transport Security defaults; exact certificate pinning is not permission to add a broad transport exception.

- [ ] **Step 4: Build QR and manual pairing UI**

Use `DataScannerViewController` for QR when supported and a manual form for endpoint, 64-hex pin, and token. The view validates locally, calls status through the pinned session, then stores credentials. It never displays a stored token after setup. Update camera permission copy to `Take food photos and scan your Mac pairing code.` Assert both privacy strings and the absence of ATS exceptions with `plutil -p ios-health-sync/Info.plist`.

- [ ] **Step 5: Run tests and a simulator build**

```bash
xcodebuild test -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro' -only-testing:HabitHealthSyncTests/MacSyncTests -only-testing:HabitHealthSyncUITests/MacSyncSmokeTests
xcodebuild -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -sdk iphonesimulator -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro' build
```

Expected: pairing tests and simulator build pass; camera-unavailable UI falls back to manual fields.

- [ ] **Step 6: Commit secure iPhone pairing**

```bash
git add ios-health-sync/MacPairingClient.swift ios-health-sync/MacPairingView.swift ios-health-sync/KeychainStore.swift ios-health-sync/MoreView.swift ios-health-sync/Info.plist ios-health-sync/HabitHealthSyncTests/MacSyncTests.swift ios-health-sync/HabitHealthSyncUITests/MacSyncSmokeTests.swift ios-health-sync/HabitHealthSync.xcodeproj/project.pbxproj
git commit -m "feat: pair iPhone with certificate-pinned Mac"
```

---

### Task 5: Implement Transactional Bootstrap Import and Primary Claim

**Files:**
- Create: `ios-health-sync/MacMigrationCoordinator.swift`
- Modify: `lib/mobile-sync-server.mjs`
- Modify: `lib/pairing-storage.mjs`
- Modify: `ios-health-sync/AppPersistence.swift`
- Modify: `ios-health-sync/MacPairingView.swift`
- Modify: `ios-health-sync/HabitHealthSyncTests/MacSyncTests.swift`
- Modify: `ios-health-sync/HabitHealthSyncUITests/MacSyncSmokeTests.swift`
- Modify: `tests/mobile-sync-server.test.mjs`

**Interfaces:**
- Produces: V4 `MigrationStateEntity`, `MacSyncStateEntity`, `DeletionTombstoneEntity`, `MacMigrationCoordinator`, bootstrap GET, and claim POST.
- Consumes: Plan 1 SwiftData repositories and Task 2 backup service.

- [ ] **Step 1: Write failing Node bootstrap and claim tests**

Assert:

- bootstrap includes normalized profile, habits, and entries but excludes `health-imports.json`, meals, secrets, pairing state, and backup paths;
- payload digest/counts match decoded bytes and current source files;
- pending bootstrap metadata expires after 30 minutes;
- claim requires matching snapshot ID, digest, counts, and still-current source digest;
- source change after bootstrap returns `409 BOOTSTRAP_CHANGED` and leaves Mac editable;
- backup is fully verified before claim state changes;
- backup or state-write failure leaves Mac editable;
- repeated identical claim is idempotent; conflicting claim is rejected.

- [ ] **Step 2: Write failing iOS migration tests**

Assert:

- bootstrap digest/count/schema are verified before SwiftData mutation;
- import is allowed when local habits/entries are empty; meals and health cache do not block it;
- existing local habits or entries produce `.localHabitDataExists` before mutation;
- one V4 SwiftData transaction inserts habits/entries and merges only `sleepTargetMinutes` into the existing iPhone profile;
- iPhone birth year, daytime schedule, calorie goal, consent, meals, and personal-baseline heart context remain unchanged;
- invalid record or count mismatch rolls back every inserted record;
- imported records carry the bootstrap batch UUID so an unclaimed retry replaces only that batch;
- app relaunch after import resumes at `awaitingUserConfirmation` or `awaitingClaim` without reimporting;
- claim is never sent until the user confirms visible counts.

- [ ] **Step 3: Run focused tests and confirm failure**

```bash
node --test --test-name-pattern="bootstrap|claim" tests/mobile-sync-server.test.mjs
xcodebuild test -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro' -only-testing:HabitHealthSyncTests/MacSyncTests
```

Expected: FAIL because migration routes and coordinator are incomplete.

- [ ] **Step 4: Implement bootstrap state and claim preconditions**

`GET /api/mobile/bootstrap` reads current legacy data under the data-directory queue, validates it, creates the byte envelope, and records pending ID/digest/counts/source fingerprint/expiry in private pairing state. `POST /api/mobile/claim-primary` re-reads source files, compares the source fingerprint, creates and verifies the private backup, then atomically records `primaryClaimedAt`, bootstrap digest, and backup manifest path.

- [ ] **Step 5: Implement the complete SwiftData V4 schema and import transaction**

Define V4 once and do not alter its model list in later tasks. Add optional `importBatchId` to habit and entry entities plus:

- singleton `MigrationStateEntity`: phase, bootstrap UUID, digest, profile/habit/entry counts, importedAt, and claimedAt;
- singleton `MacSyncStateEntity`: next sequence as signed 64-bit storage bounded to the safe integer above, pending envelope bytes, pending UUID/digest, dirty flag, last attempt/success, last acknowledgement, and public error code;
- `DeletionTombstoneEntity`: unique tombstone UUID, entity type, entity UUID, deletedAt, and optional included snapshot UUID.

Define `AppSchemaV4` as every V3 model plus these three models and append one lightweight V3-to-V4 migration stage to `AppMigrationPlan`. On first V4 launch, backfill a tombstone for every existing Plan 2 meal whose status is `.deleted` and has no tombstone UUID. Use one `ModelContext.transaction` to validate all bootstrap records, remove only a previous unclaimed import batch, insert the new batch, merge sleep target, verify fetched counts, and save migration phase. On any thrown error call rollback and keep the previous state.

- [ ] **Step 6: Build import review and explicit claim UI**

Show source Mac name, profile count, habit count, entry-day count, digest suffix, and a read-only sample of imported habit names. The enabled command is `Make iPhone Primary`; explanatory copy states that the Mac becomes read-only but its source files and backup remain. After success, show backup creation time and begin snapshot sequence at `1`.

- [ ] **Step 7: Run migration tests**

```bash
node --test --test-name-pattern="bootstrap|claim" tests/mobile-sync-server.test.mjs
xcodebuild test -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro' -only-testing:HabitHealthSyncTests/MacSyncTests -only-testing:HabitHealthSyncUITests/MacSyncSmokeTests
```

Expected: all import/claim tests pass, including injected write failures.

- [ ] **Step 8: Commit two-phase migration**

```bash
git add lib/mobile-sync-server.mjs lib/pairing-storage.mjs tests/mobile-sync-server.test.mjs ios-health-sync/MacMigrationCoordinator.swift ios-health-sync/AppPersistence.swift ios-health-sync/MacPairingView.swift ios-health-sync/HabitHealthSyncTests/MacSyncTests.swift ios-health-sync/HabitHealthSyncUITests/MacSyncSmokeTests.swift
git commit -m "feat: migrate Mac habits before primary claim"
```

---

### Task 6: Enforce and Render the Mac Read-Only Mirror

**Files:**
- Modify: `lib/app-server.mjs`
- Modify: `public/js/api.js`
- Modify: `public/js/bootstrap.js`
- Modify: `public/js/views.js`
- Modify: `public/index.html`
- Modify: `public/styles.css`
- Modify: `tests/api-regression.test.mjs`
- Modify: `tests/dashboard-api.test.mjs`
- Modify: `tests/frontend-api.test.mjs`
- Modify: `tests/frontend-bootstrap.test.mjs`
- Modify: `tests/frontend-views.test.mjs`

**Interfaces:**
- Produces: backend-enforced `IPHONE_PRIMARY_READ_ONLY` and a view model with `mirror.readOnly`.
- Consumes: pairing store's dynamic claim state.

- [ ] **Step 1: Write failing backend read-only tests**

Before claim, preserve existing localhost behavior. After claim, assert `409` with:

```json
{
  "error": {
    "code": "IPHONE_PRIMARY_READ_ONLY",
    "message": "This Mac is a read-only mirror. Make changes on iPhone."
  }
}
```

Cover `POST /api/health/import`, browser migration, habit create, habit patch, completion PUT, profile patch, reset, and every current/future route under `/api/meals` for `POST`, `PUT`, `PATCH`, and `DELETE`. Verify GET dashboard, profile, habits, export, and static assets remain available. Restart the server and assert lock state persists.

- [ ] **Step 2: Write failing frontend tests**

Given `mirror.readOnly=true`, assert:

- a persistent status strip says `iPhone is primary` and shows last mirror time;
- add, edit, complete, profile-save, import, reset, and meal mutation controls are absent or disabled;
- navigation, dates, sleep stages, trends, recovery, habits, and meal/Fuel data remain readable;
- an unexpected read-only API response transitions the UI immediately without retrying the mutation;
- focus moves to the read-only status after a rejected stale-page mutation.

- [ ] **Step 3: Run focused tests and confirm failure**

```bash
node --test tests/api-regression.test.mjs tests/dashboard-api.test.mjs tests/frontend-api.test.mjs tests/frontend-bootstrap.test.mjs tests/frontend-views.test.mjs
```

Expected: FAIL because claim state is not enforced or rendered.

- [ ] **Step 4: Add centralized mutation enforcement**

Before legacy route dispatch, ask the injected primary-state provider. Treat `POST`, `PUT`, `PATCH`, and `DELETE` as mutation methods, allow only the HTTPS mobile server to bypass this guard, and return the stable error. Do not duplicate route-specific checks.

- [ ] **Step 5: Render operational read-only state**

Include `mirror: { readOnly, lastSnapshotAt, lastSequence }` in dashboard/profile responses. Remove mutating actions from the view model when claimed, preserve compact game-dashboard styling, and use existing icon/control conventions. Do not use a hero, background image, marketing copy, or nested cards.

- [ ] **Step 6: Run frontend and complete Node tests**

```bash
node --test tests/api-regression.test.mjs tests/dashboard-api.test.mjs tests/frontend-api.test.mjs tests/frontend-bootstrap.test.mjs tests/frontend-views.test.mjs
npm test
```

Expected: all backend and frontend tests pass in editable and read-only modes.

- [ ] **Step 7: Commit read-only enforcement**

```bash
git add lib/app-server.mjs public/js/api.js public/js/bootstrap.js public/js/views.js public/index.html public/styles.css tests/api-regression.test.mjs tests/dashboard-api.test.mjs tests/frontend-api.test.mjs tests/frontend-bootstrap.test.mjs tests/frontend-views.test.mjs
git commit -m "feat: make claimed Mac dashboard read only"
```

---

### Task 7: Push Complete Idempotent Snapshots Through Atomic Mac Transactions

**Files:**
- Create: `ios-health-sync/MacSnapshotBuilder.swift`
- Create: `ios-health-sync/MacSyncCoordinator.swift`
- Modify: `lib/mobile-sync-server.mjs`
- Modify: `lib/mobile-snapshot-schema.mjs`
- Modify: `lib/app-server.mjs`
- Modify: `lib/storage.mjs`
- Modify: `ios-health-sync/AppPersistence.swift`
- Modify: `ios-health-sync/MealPersistence.swift`
- Modify: `ios-health-sync/AppCoordinator.swift`
- Modify: `ios-health-sync/HabitHealthSyncTests/MacSyncTests.swift`
- Modify: `tests/mobile-sync-server.test.mjs`
- Modify: `tests/storage-validation.test.mjs`

**Interfaces:**
- Produces: V4 `MacSyncStateEntity`, `DeletionTombstoneEntity`, serialized pending snapshot, sync coordinator, and snapshot POST.
- Consumes: all iPhone-owned repositories and existing `writeJsonTransaction`.

- [ ] **Step 1: Write failing server snapshot tests**

After claim, assert:

- valid sequence `1` writes `health-imports.json`, `habits.json`, `habit-entries.json`, `profile.json`, `meal-mirror.json`, and `mobile-sync-state.json` in one transaction;
- validation/auth/digest failures write none of those files;
- transaction failure after each target rolls back every file;
- repeated latest UUID/sequence/digest returns the original acknowledgement without a write;
- same UUID with different digest, same sequence with new UUID, and any lower sequence return stable conflicts without writes;
- sequence `last + 1` succeeds and acknowledgements contain exact accepted sequence, UUID, digest, and tombstone IDs;
- meal mirror contains confirmed meals only and no JPEG, note, prompt, token, certificate, pending draft, or secret fields;
- a snapshot arriving before claim returns `409 MIGRATION_NOT_CLAIMED`.

- [ ] **Step 2: Write failing iOS queue and acknowledgement tests**

Assert:

- a failed send preserves identical sequence, UUID, payload bytes, and digest for retry;
- changes during a failed/in-flight send set `dirty=true` but do not replace the pending envelope;
- after acknowledgement, included tombstones clear and a dirty current snapshot is built with sequence plus one;
- mismatched acknowledgement clears nothing and marks a conflict;
- health summary dates are limited to the configured 120-day dashboard window unless the user later changes that local setting;
- app continues local saves and dashboard refresh when transport is unavailable;
- meals include confirmed values/provenance but exclude photos, drafts, and proxy configuration;
- Forget Mac removes credentials and pending sync state but never deletes iPhone records.

- [ ] **Step 3: Run focused tests and confirm failure**

```bash
node --test --test-name-pattern="snapshot|transaction" tests/mobile-sync-server.test.mjs tests/storage-validation.test.mjs
xcodebuild test -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro' -only-testing:HabitHealthSyncTests/MacSyncTests
```

Expected: FAIL because snapshot persistence and coordinator are incomplete.

- [ ] **Step 4: Extend the atomic file allowlist**

Add `meal-mirror.json` and `mobile-sync-state.json` to the explicit app transaction allowlist. `mobile-sync-state.json` stores schema version, last sequence, last snapshot UUID, digest, accepted timestamp, and acknowledged tombstone IDs. The profile projection stores sleep target, optional calorie goal, birth year, regular-daytime schedule, personal-baseline heart context, updated timestamp, and browser-migration marker; extend `readProfile` to validate and return those mirrored fields without adding diagnosis data. Never permit arbitrary snapshot-supplied filenames.

- [ ] **Step 5: Implement snapshot validation and projection before writes**

Authenticate, cap/decode, verify digest, parse, validate every record, compare sequence/identity, and project to all six file values in memory. Only then call `writeJsonTransaction` once. The success response is written after the transaction resolves; client disconnect does not cancel or partially acknowledge a started transaction.

- [ ] **Step 6: Implement durable iOS pending snapshots**

V4 stores the complete pending envelope, last acknowledgement, dirty flag, last attempt/success, and sync error code. Reuse an existing pending envelope byte-for-byte until acknowledged. Tombstones contain UUID, entity type, entity UUID, deletion time, and included snapshot UUID; clear only IDs echoed by a matching acknowledgement.

- [ ] **Step 7: Implement serialized nonblocking sync**

An actor permits one send at a time. Repository change notifications call `markDirty`; they never await network inside user save operations. On success, acknowledge then build one coalesced follow-up snapshot if dirty. On failure, expose pending status and stop until foreground or manual retry; do not use an unbounded timer loop.

- [ ] **Step 8: Run complete Node and iOS tests**

```bash
npm test
xcodebuild test -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro'
```

Expected: all tests pass, including every injected transaction failure and exact-retry assertion.

- [ ] **Step 9: Commit snapshot sync**

```bash
git add lib/mobile-sync-server.mjs lib/mobile-snapshot-schema.mjs lib/app-server.mjs lib/storage.mjs tests/mobile-sync-server.test.mjs tests/storage-validation.test.mjs ios-health-sync/MacSnapshotBuilder.swift ios-health-sync/MacSyncCoordinator.swift ios-health-sync/AppPersistence.swift ios-health-sync/MealPersistence.swift ios-health-sync/AppCoordinator.swift ios-health-sync/HabitHealthSyncTests/MacSyncTests.swift
git commit -m "feat: mirror iPhone snapshots atomically"
```

---

### Task 8: Add Lifecycle Sync, Recovery UI, Documentation, and Real-Device Acceptance

**Files:**
- Create: `ios-health-sync/MacSyncStatusView.swift`
- Modify: `ios-health-sync/HabitHealthSyncApp.swift`
- Modify: `ios-health-sync/AppCoordinator.swift`
- Modify: `ios-health-sync/MoreView.swift`
- Modify: `ios-health-sync/HabitHealthSyncUITests/MacSyncSmokeTests.swift`
- Modify: `ios-health-sync/HabitHealthSync.xcodeproj/project.pbxproj`
- Delete: `ios-health-sync/LocalWebAppClient.swift`
- Modify: `ios-health-sync/README.md`
- Modify: `README.md`
- Modify: `.gitignore`

**Interfaces:**
- Produces: complete foreground/manual sync UX and owner recovery runbook.
- Consumes: all Plan 4 services.

- [ ] **Step 1: Write failing lifecycle and recovery UI tests**

Assert:

- entering `.active` requests one refresh when paired and claimed;
- repeated scene notifications while a send runs coalesce into one later snapshot;
- Mac unavailable shows `Pending - Mac unavailable` without blocking Today, Quests, Sleep, habits, or meals;
- manual Sync retries the exact pending snapshot;
- certificate mismatch shows `Re-pair required` and does not offer an insecure bypass;
- auth failure opens repair/rotation instructions without displaying the stored token;
- Forget Mac requires confirmation and affects only credentials/sync state;
- UI never claims background or suspended sync.

- [ ] **Step 2: Run focused tests and confirm failure**

```bash
xcodebuild test -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro' -only-testing:HabitHealthSyncTests/MacSyncTests -only-testing:HabitHealthSyncUITests/MacSyncSmokeTests
```

Expected: FAIL because lifecycle and recovery surfaces are incomplete.

- [ ] **Step 3: Wire app lifecycle without coupling dashboard refresh**

Observe `scenePhase`; on `.active`, launch a cancelable task that refreshes local HealthKit/dashboard data and separately asks the sync coordinator to retry. A sync error updates only Mac mirror status. Do not put network work in SwiftData save transactions or gate app navigation on it.

- [ ] **Step 4: Finish status and recovery controls**

More shows paired Mac name/endpoint, primary state, last successful sequence/time, pending state, Sync, Re-pair, and Forget Mac. Use concise state text and standard icons with accessibility labels. Keep the operational game-dashboard visual language and no background imagery.

- [ ] **Step 5: Remove the obsolete insecure client**

Delete `LocalWebAppClient.swift` and its Xcode references after all secure pairing/snapshot tests pass. Remove README directions that tell the iPhone to post HealthKit data to LAN HTTP. Keep `/api/health/import` only as a localhost legacy route, read-only after primary claim.

- [ ] **Step 6: Document setup, ownership, backup, and recovery**

Include exact commands for `npm run pair:setup`, `npm start`, credential rotation, finding the private state directory, verifying backup manifest checksums, restoring a backup only after stopping the server, re-pairing after a certificate change, and confirming the dashboard URL remains `http://127.0.0.1:3000`.

State plainly: iPhone is primary after claim; Mac sync occurs on foreground/change attempts while reachable; no cloud health database exists; Mac-off operation is normal; old backups contain private health/habit data and must remain protected.

- [ ] **Step 7: Run final automated verification**

```bash
npm test
xcodebuild test -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -destination 'platform=iOS Simulator,OS=latest,name=iPhone 17 Pro'
xcodebuild -project ios-health-sync/HabitHealthSync.xcodeproj -scheme HabitHealthSync -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath /private/tmp/HabitHealthSyncBuild build CODE_SIGNING_ALLOWED=NO SWIFT_STRICT_CONCURRENCY=complete
git grep -nE 'BEGIN (RSA |EC )?PRIVATE KEY|habithealth://pair.*token=|mac-sync-token.*[A-Za-z0-9_-]{32,}' -- ':!docs/superpowers/plans/*'
```

Expected: Node/iOS tests and strict-concurrency device build pass; secret scan returns no matches.

- [ ] **Step 8: Complete physical-device migration and mirror acceptance**

With Mac and iPhone on the same trusted local network:

1. Record SHA-256 fingerprints and counts of current Mac data files without changing them.
2. Run pairing setup, scan the code, and verify the app displays the expected pin suffix.
3. Download bootstrap and verify no Mac Health history appears in the iPhone import payload.
4. Import, inspect habit names/history/counts, and claim iPhone primary.
5. Verify a private backup exists with matching manifest hashes and original data files still exist.
6. Attempt every legacy web mutation and verify stable read-only responses while dashboard GETs work.
7. Change one habit and confirm one meal on iPhone; sync; verify the Mac mirror updates once.
8. Repeat the same snapshot and verify an idempotent acknowledgement with no file changes.
9. Turn the Mac off, use iPhone dashboard/habits/meals, relaunch, and verify normal local behavior plus pending mirror state.
10. Turn the Mac on, foreground the app, and verify the pending exact snapshot then one coalesced current snapshot are accepted.
11. Present a different test certificate and verify pin failure with no bypass.
12. Rotate pairing credentials and verify the old token/pin can no longer sync.

Record pass/fail and non-sensitive sequence IDs only. Never commit tokens, certificates, private keys, backups, HealthKit data, meal photos, or personal snapshot bodies.

- [ ] **Step 9: Commit lifecycle and documentation**

```bash
git add .gitignore ios-health-sync/HabitHealthSyncApp.swift ios-health-sync/AppCoordinator.swift ios-health-sync/MoreView.swift ios-health-sync/MacSyncStatusView.swift ios-health-sync/HabitHealthSyncUITests/MacSyncSmokeTests.swift ios-health-sync/HabitHealthSync.xcodeproj/project.pbxproj ios-health-sync/README.md README.md
git rm ios-health-sync/LocalWebAppClient.swift
git commit -m "docs: finish private iPhone-to-Mac mirror"
```

---

## Plan 4 Completion Gate

Plan 4 is complete only when:

- ordinary web HTTP is provably bound to loopback and HTTPS exposes mobile routes only;
- token authentication and exact leaf-certificate pinning fail closed;
- private Mac credential/state/backup permissions are verified at startup;
- bootstrap excludes Mac Health history and passes byte digest/count checks;
- iPhone import is transactional and claim cannot occur before user confirmation;
- a checksum-verified immutable legacy backup exists before read-only state is committed;
- all legacy mutations are rejected by the backend after claim and hidden/disabled in the frontend;
- full snapshots validate before one atomic transaction and exact retries are idempotent;
- stale/conflicting snapshots and injected write failures leave the previous mirror intact;
- acknowledged tombstones clear only after matching sequence/UUID/digest acknowledgement;
- iPhone features remain usable while Mac is off, unpaired, unavailable, or out of date;
- foreground/manual retry, certificate mismatch, rotation, and Forget Mac behavior pass tests;
- obsolete unauthenticated iPhone-to-Mac HTTP code and documentation are removed;
- all Node, Swift unit, UI, simulator, and unsigned device build checks pass;
- the physical-device migration/mirror checklist passes without exposing personal data;
- `git status --short` shows no uncommitted Plan 4 files.

At this point the iPhone is the complete personal app, the Mac is an optional read-only mirror, and the Vercel proxy remains a narrow photo-estimation service rather than a health database.
