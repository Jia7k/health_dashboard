import Foundation

struct DashboardSnapshot: Codable, Equatable, Sendable {
    let selectedDate: String
    let health: HealthSummary?
    let sleep: SleepScoreResult
    let recovery: RecoveryResult?
    let progress: DashboardProgress
}

extension DashboardSnapshot {
    private enum CodingKeys: String, CodingKey {
        case selectedDate
        case health
        case healthStepsObserved
        case healthExerciseMinutesObserved
        case healthActiveEnergyObserved
        case sleep
        case recovery
        case progress
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        selectedDate = try container.decode(String.self, forKey: .selectedDate)
        var decodedHealth = try container.decodeIfPresent(HealthSummary.self, forKey: .health)
        if var health = decodedHealth {
            let stepsObserved = try container.decodeIfPresent(
                Bool.self,
                forKey: .healthStepsObserved
            ) ?? health.stepsObserved
            let exerciseObserved = try container.decodeIfPresent(
                Bool.self,
                forKey: .healthExerciseMinutesObserved
            ) ?? health.exerciseMinutesObserved
            let activeEnergyObserved = try container.decodeIfPresent(
                Bool.self,
                forKey: .healthActiveEnergyObserved
            ) ?? health.activeEnergyObserved
            health.stepsObserved = stepsObserved
            health.exerciseMinutesObserved = exerciseObserved
            health.activeEnergyObserved = activeEnergyObserved
            decodedHealth = health
        }
        health = decodedHealth
        sleep = try container.decode(SleepScoreResult.self, forKey: .sleep)
        recovery = try container.decodeIfPresent(RecoveryResult.self, forKey: .recovery)
        progress = try container.decode(DashboardProgress.self, forKey: .progress)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(selectedDate, forKey: .selectedDate)
        try container.encodeIfPresent(health, forKey: .health)
        try container.encodeIfPresent(
            health?.stepsObserved,
            forKey: .healthStepsObserved
        )
        try container.encodeIfPresent(
            health?.exerciseMinutesObserved,
            forKey: .healthExerciseMinutesObserved
        )
        try container.encodeIfPresent(
            health?.activeEnergyObserved,
            forKey: .healthActiveEnergyObserved
        )
        try container.encode(sleep, forKey: .sleep)
        try container.encodeIfPresent(recovery, forKey: .recovery)
        try container.encode(progress, forKey: .progress)
    }
}

enum DashboardFreshness: Equatable, Sendable {
    case loading
    case cached
    case fresh(Date)
    case failed(lastSuccessfulAt: Date?)

    var refreshAccessibilityValue: String {
        switch self {
        case .loading:
            return "Refresh in progress"
        case .cached:
            return "Showing saved dashboard"
        case .fresh(let date):
            let milliseconds = Int64((date.timeIntervalSince1970 * 1_000).rounded())
            return "Last refreshed \(date.formatted(date: .abbreviated, time: .standard)). "
                + "Precise timestamp \(milliseconds) milliseconds since 1970"
        case .failed:
            return "Refresh failed"
        }
    }
}

enum DashboardComposer {
    static func compose(
        selectedDate: String,
        health: [HealthSummary],
        profile: AppProfile,
        habits: [Habit],
        entries: [HabitEntry]
    ) -> DashboardSnapshot {
        var healthByDate: [String: HealthSummary] = [:]
        for record in health {
            healthByDate[record.date] = record
        }
        let ordered = healthByDate.values.sorted { $0.date < $1.date }
        let record = ordered.first { $0.date == selectedDate }
        let sleep = SleepScoreCalculator.compute(
            record: record,
            history: ordered,
            sleepTargetMinutes: profile.sleepTargetMinutes
        )
        let recovery = record.map {
            RecoveryCalculator.compute(record: $0, history: ordered, sleepScore: sleep)
        }
        return DashboardSnapshot(
            selectedDate: selectedDate,
            health: record,
            sleep: sleep,
            recovery: recovery,
            progress: Gamification.progress(habits: habits, entries: entries, through: selectedDate)
        )
    }
}

struct DashboardCacheRecord: Equatable, Sendable {
    let snapshot: DashboardSnapshot
    let lastSuccessfulAt: Date
}

protocol DashboardCaching: Sendable {
    func load() async -> DashboardCacheRecord?
    func save(_ record: DashboardCacheRecord, generation: UInt64) async throws
}

extension DashboardCaching {
    func save(_ record: DashboardCacheRecord) async throws {
        try await save(record, generation: 0)
    }
}

actor MemoryDashboardCache: DashboardCaching {
    private var record: DashboardCacheRecord?
    private var latestGeneration: UInt64 = 0

    init(initial: DashboardCacheRecord? = nil) {
        record = initial
    }

    func load() -> DashboardCacheRecord? {
        record
    }

    func save(_ record: DashboardCacheRecord, generation: UInt64) throws {
        latestGeneration = max(latestGeneration, generation)
        try Task.checkCancellation()
        guard generation == latestGeneration else { return }
        self.record = record
    }
}

actor FileDashboardCache: DashboardCaching {
    private struct Envelope: Codable {
        let schemaVersion: Int
        let snapshot: DashboardSnapshot
        let lastSuccessfulAt: Date
    }

    static let schemaVersion = 2

    let url: URL
    private var latestGeneration: UInt64 = 0

    init(url: URL) {
        self.url = url
    }

    static func applicationSupport() -> FileDashboardCache {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return FileDashboardCache(
            url: base
                .appendingPathComponent("HabitHealthSync", isDirectory: true)
                .appendingPathComponent("dashboard-cache.json")
        )
    }

    func load() -> DashboardCacheRecord? {
        guard
            let data = try? Data(contentsOf: url),
            let envelope = try? JSONDecoder().decode(Envelope.self, from: data),
            envelope.schemaVersion == Self.schemaVersion
        else {
            return nil
        }
        return DashboardCacheRecord(
            snapshot: envelope.snapshot,
            lastSuccessfulAt: envelope.lastSuccessfulAt
        )
    }

    func save(_ record: DashboardCacheRecord, generation: UInt64) throws {
        latestGeneration = max(latestGeneration, generation)
        try Task.checkCancellation()
        guard generation == latestGeneration else { return }
        let envelope = Envelope(
            schemaVersion: Self.schemaVersion,
            snapshot: record.snapshot,
            lastSuccessfulAt: record.lastSuccessfulAt
        )
        let directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: nil
        )
        try JSONEncoder().encode(envelope).write(to: url, options: [.atomic, .completeFileProtection])
    }
}
