import Foundation

struct FixtureHealthRepository: HealthDataProviding {
    enum Mode: Sendable {
        case standard
        case missingActivity
        case noDashboard
    }

    static let selectedDate = "2026-07-13"
    let mode: Mode

    init(mode: Mode = .standard) {
        self.mode = mode
    }

    func requestAuthorization() async throws {}

    func summariesForRecentDays(_ count: Int) async throws -> [HealthSummary] {
        if mode == .noDashboard { return [] }
        let boundedCount = max(1, min(count, 180))
        return Array(Self.records.suffix(boundedCount)).map { record in
            guard mode == .missingActivity, record.date == Self.selectedDate else { return record }
            return Self.missingActivity(record)
        }
    }

    private static func missingActivity(_ record: HealthSummary) -> HealthSummary {
        HealthSummary(
            date: record.date,
            sleepMinutes: record.sleepMinutes,
            mainSleepMinutes: record.mainSleepMinutes,
            napMinutes: record.napMinutes,
            inBedMinutes: record.inBedMinutes,
            awakeMinutes: record.awakeMinutes,
            coreSleepMinutes: record.coreSleepMinutes,
            deepSleepMinutes: record.deepSleepMinutes,
            remSleepMinutes: record.remSleepMinutes,
            unspecifiedSleepMinutes: record.unspecifiedSleepMinutes,
            sleepStart: record.sleepStart,
            sleepEnd: record.sleepEnd,
            longAwakenings: record.longAwakenings,
            sleepSegments: record.sleepSegments,
            steps: 0,
            stepsObserved: false,
            exerciseMinutes: 0,
            exerciseMinutesObserved: false,
            activeEnergy: record.activeEnergy,
            activeEnergyObserved: record.activeEnergyObserved,
            restingHeartRate: record.restingHeartRate,
            averageHeartRate: record.averageHeartRate,
            sleepingHeartRate: record.sleepingHeartRate,
            heartRateVariabilitySDNN: record.heartRateVariabilitySDNN,
            source: record.source
        )
    }

    private static let records: [HealthSummary] = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        let selected = formatter.date(from: selectedDate)!

        return (0..<30).map { index in
            let date = calendar.date(byAdding: .day, value: index - 29, to: selected)!
            let previous = calendar.date(byAdding: .day, value: -1, to: date)!
            let dateKey = formatter.string(from: date)
            let previousKey = formatter.string(from: previous)
            let sleepMinutes = 435 + (index % 6) * 9
            return HealthSummary(
                date: dateKey,
                sleepMinutes: sleepMinutes,
                mainSleepMinutes: sleepMinutes,
                napMinutes: 0,
                inBedMinutes: sleepMinutes + 20,
                awakeMinutes: 20,
                coreSleepMinutes: sleepMinutes * 50 / 100,
                deepSleepMinutes: sleepMinutes * 22 / 100,
                remSleepMinutes: sleepMinutes * 28 / 100,
                unspecifiedSleepMinutes: 0,
                sleepStart: "\(previousKey)T23:05:00+08:00",
                sleepEnd: "\(dateKey)T07:05:00+08:00",
                longAwakenings: index % 3,
                sleepSegments: nil,
                steps: 6_500 + index * 120,
                exerciseMinutes: 20 + index % 25,
                activeEnergy: 350 + index * 8,
                restingHeartRate: 64 - index % 5,
                averageHeartRate: 72 + index % 4,
                sleepingHeartRate: 56 - index % 4,
                heartRateVariabilitySDNN: 42 + Double(index % 8),
                source: "fixture"
            )
        }
    }()
}
