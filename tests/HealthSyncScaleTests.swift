import Foundation

private enum ScaleTestFailure: Error, CustomStringConvertible {
    case assertion(String)
    case injected

    var description: String {
        switch self {
        case .assertion(let message): return message
        case .injected: return "injected task failure"
        }
    }
}

private actor ConcurrencyTracker {
    private var active = 0
    private var peak = 0

    func begin() {
        active += 1
        peak = max(peak, active)
    }

    func end() {
        active -= 1
    }

    func peakCount() -> Int {
        peak
    }
}

private func require(_ condition: @autoclosure () -> Bool, _ message: String) throws {
    if !condition() {
        throw ScaleTestFailure.assertion(message)
    }
}

private func denseRecord(day: Int, segmentCount: Int = 160) -> HealthSummary {
    let date = String(format: "2026-%02d-%02d", ((day - 1) / 28) + 1, ((day - 1) % 28) + 1)
    let segments = (0..<segmentCount).map { index in
        let minute = index % 59
        return SleepSegment(
            start: "\(date)T00:\(String(format: "%02d", minute)):00+08:00",
            end: "\(date)T00:\(String(format: "%02d", minute + 1)):00+08:00",
            stage: ["core", "deep", "rem", "awake"][index % 4]
        )
    }

    return HealthSummary(
        date: date,
        sleepMinutes: 480,
        mainSleepMinutes: 450,
        napMinutes: 30,
        inBedMinutes: 510,
        awakeMinutes: 30,
        coreSleepMinutes: 240,
        deepSleepMinutes: 90,
        remSleepMinutes: 120,
        unspecifiedSleepMinutes: 0,
        sleepStart: "\(date)T23:00:00+08:00",
        sleepEnd: "\(date)T07:00:00+08:00",
        longAwakenings: 2,
        sleepSegments: segments,
        steps: 12_345,
        exerciseMinutes: 45,
        activeEnergy: 678,
        restingHeartRate: 61,
        averageHeartRate: 74,
        sleepingHeartRate: 55,
        heartRateVariabilitySDNN: 48.7,
        source: "healthkit"
    )
}

private func verifyBatches(dayCount: Int) throws {
    let records = (1...dayCount).map { denseRecord(day: $0) }
    let unbounded = try JSONEncoder().encode(HealthImportPayload(records: records))
    try require(unbounded.count > HealthImportBatcher.maximumBodyBytes, "\(dayCount)-day fixture must exceed the body cap")

    let batches = try HealthImportBatcher.encodedBatches(for: records)
    try require(batches.count > 1, "\(dayCount)-day fixture must split into multiple payloads")
    try require(
        batches.allSatisfy { $0.count <= HealthImportBatcher.maximumBodyBytes },
        "every encoded payload must stay within the body cap"
    )

    let decodedDates = try batches.flatMap { data in
        try JSONDecoder().decode(HealthImportPayload.self, from: data).records.map(\.date)
    }
    try require(decodedDates == records.map(\.date), "batched records must decode exactly once and in input order")
}

private func verifyBatchEdgeCases() throws {
    let emptyBatches = try HealthImportBatcher.encodedBatches(for: [])
    try require(emptyBatches.count == 1, "empty input must produce one payload")
    let emptyPayload = try JSONDecoder().decode(HealthImportPayload.self, from: emptyBatches[0])
    try require(emptyPayload.records.isEmpty, "empty payload must decode with no records")

    do {
        _ = try HealthImportBatcher.encodedBatches(for: [denseRecord(day: 1, segmentCount: 12_000)])
        throw ScaleTestFailure.assertion("one oversized record must fail")
    } catch LocalWebAppSyncError.uploadFailed {
        // Expected.
    }
}

private func responseRecord(date: String, steps: Int) -> HealthSummary {
    HealthSummary(
        date: date,
        sleepMinutes: 480,
        mainSleepMinutes: 450,
        napMinutes: 30,
        inBedMinutes: 510,
        awakeMinutes: 30,
        coreSleepMinutes: 240,
        deepSleepMinutes: 90,
        remSleepMinutes: 120,
        unspecifiedSleepMinutes: 0,
        sleepStart: "\(date)T23:00:00+08:00",
        sleepEnd: "\(date)T07:00:00+08:00",
        longAwakenings: 2,
        sleepSegments: [],
        steps: steps,
        exerciseMinutes: 45,
        activeEnergy: 678,
        restingHeartRate: 61,
        averageHeartRate: 74,
        sleepingHeartRate: 55,
        heartRateVariabilitySDNN: 48.7,
        source: "healthkit"
    )
}

private func verifyCumulativeResponseAggregation() throws {
    let firstStore = [
        responseRecord(date: "2026-07-09", steps: 4_000),
        responseRecord(date: "2026-07-10", steps: 5_000)
    ]
    let finalStore = [
        responseRecord(date: "2026-07-09", steps: 4_000),
        responseRecord(date: "2026-07-10", steps: 9_999),
        responseRecord(date: "2026-07-11", steps: 6_000)
    ]
    var accumulator = HealthImportResponseAccumulator()

    accumulator.include(HealthImportResponse(imported: 2, records: firstStore))
    accumulator.include(HealthImportResponse(imported: 1, records: finalStore))
    let result = accumulator.response

    try require(result.imported == 3, "batch imported counts must be summed")
    try require(result.records.map { $0.date } == finalStore.map { $0.date }, "final records must match the latest cumulative store once")
    try require(Set(result.records.map { $0.date }).count == result.records.count, "final cumulative dates must not be duplicated")
    try require(result.records.first { $0.date == "2026-07-10" }?.steps == 9_999, "latest cumulative store contents must win")
}

private func trackedOperation(
    _ value: Int,
    tracker: ConcurrencyTracker,
    failingAt failureValue: Int? = nil
) async throws -> Int {
    await tracker.begin()
    do {
        try await Task.sleep(nanoseconds: 5_000_000)
        if value == failureValue {
            throw ScaleTestFailure.injected
        }
        await tracker.end()
        return value
    } catch {
        await tracker.end()
        throw error
    }
}

private func verifyBoundedSuccess() async throws {
    let tracker = ConcurrencyTracker()
    let inputs = Array(0..<40)
    let outputs = try await BoundedTaskGroup.map(inputs, maximumConcurrency: 4) { value in
        try await trackedOperation(value, tracker: tracker)
    }

    try require(outputs == inputs, "bounded map must return every successful output exactly once")
    let peak = await tracker.peakCount()
    try require(peak <= 4, "successful work exceeded concurrency 4")
}

private func verifyBoundedFailure() async throws {
    let tracker = ConcurrencyTracker()
    do {
        _ = try await BoundedTaskGroup.map(Array(0..<40), maximumConcurrency: 4) { value in
            try await trackedOperation(value, tracker: tracker, failingAt: 5)
        }
        throw ScaleTestFailure.assertion("injected error must be propagated")
    } catch ScaleTestFailure.injected {
        // Expected.
    }
    let peak = await tracker.peakCount()
    try require(peak <= 4, "failing work exceeded concurrency 4")
}

@main
struct HealthSyncScaleTests {
    static func main() async throws {
        try verifyBatches(dayCount: 120)
        try verifyBatches(dayCount: 180)
        try verifyBatchEdgeCases()
        try verifyCumulativeResponseAggregation()
        try await verifyBoundedSuccess()
        try await verifyBoundedFailure()
        print("HealthSyncScaleTests PASS")
    }
}
