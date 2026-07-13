import Foundation

protocol HealthDataProviding: Sendable {
    func requestAuthorization() async throws
    func summariesForRecentDays(_ count: Int) async throws -> [HealthSummary]
}

struct SleepSegment: Codable, Equatable, Sendable {
    let start: String
    let end: String
    let stage: String
}

struct HealthSummary: Codable, Identifiable, Equatable, Sendable {
    let date: String
    let sleepMinutes: Int
    let mainSleepMinutes: Int?
    let napMinutes: Int?
    let inBedMinutes: Int?
    let awakeMinutes: Int?
    let coreSleepMinutes: Int?
    let deepSleepMinutes: Int?
    let remSleepMinutes: Int?
    let unspecifiedSleepMinutes: Int?
    let sleepStart: String?
    let sleepEnd: String?
    let longAwakenings: Int?
    let sleepSegments: [SleepSegment]?
    let steps: Int
    var stepsObserved: Bool = true
    let exerciseMinutes: Int
    var exerciseMinutesObserved: Bool = true
    let activeEnergy: Int
    var activeEnergyObserved: Bool = true
    let restingHeartRate: Int?
    let averageHeartRate: Int?
    let sleepingHeartRate: Int?
    let heartRateVariabilitySDNN: Double?
    let source: String

    var id: String { date }
}

extension HealthSummary {
    private enum CodingKeys: String, CodingKey {
        case date
        case sleepMinutes
        case mainSleepMinutes
        case napMinutes
        case inBedMinutes
        case awakeMinutes
        case coreSleepMinutes
        case deepSleepMinutes
        case remSleepMinutes
        case unspecifiedSleepMinutes
        case sleepStart
        case sleepEnd
        case longAwakenings
        case sleepSegments
        case steps
        case exerciseMinutes
        case activeEnergy
        case restingHeartRate
        case averageHeartRate
        case sleepingHeartRate
        case heartRateVariabilitySDNN
        case source
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        date = try container.decode(String.self, forKey: .date)
        sleepMinutes = try container.decode(Int.self, forKey: .sleepMinutes)
        mainSleepMinutes = try container.decodeIfPresent(Int.self, forKey: .mainSleepMinutes)
        napMinutes = try container.decodeIfPresent(Int.self, forKey: .napMinutes)
        inBedMinutes = try container.decodeIfPresent(Int.self, forKey: .inBedMinutes)
        awakeMinutes = try container.decodeIfPresent(Int.self, forKey: .awakeMinutes)
        coreSleepMinutes = try container.decodeIfPresent(Int.self, forKey: .coreSleepMinutes)
        deepSleepMinutes = try container.decodeIfPresent(Int.self, forKey: .deepSleepMinutes)
        remSleepMinutes = try container.decodeIfPresent(Int.self, forKey: .remSleepMinutes)
        unspecifiedSleepMinutes = try container.decodeIfPresent(Int.self, forKey: .unspecifiedSleepMinutes)
        sleepStart = try container.decodeIfPresent(String.self, forKey: .sleepStart)
        sleepEnd = try container.decodeIfPresent(String.self, forKey: .sleepEnd)
        longAwakenings = try container.decodeIfPresent(Int.self, forKey: .longAwakenings)
        sleepSegments = try container.decodeIfPresent([SleepSegment].self, forKey: .sleepSegments)
        steps = try container.decode(Int.self, forKey: .steps)
        stepsObserved = true
        exerciseMinutes = try container.decode(Int.self, forKey: .exerciseMinutes)
        exerciseMinutesObserved = true
        activeEnergy = try container.decode(Int.self, forKey: .activeEnergy)
        activeEnergyObserved = true
        restingHeartRate = try container.decodeIfPresent(Int.self, forKey: .restingHeartRate)
        averageHeartRate = try container.decodeIfPresent(Int.self, forKey: .averageHeartRate)
        sleepingHeartRate = try container.decodeIfPresent(Int.self, forKey: .sleepingHeartRate)
        heartRateVariabilitySDNN = try container.decodeIfPresent(Double.self, forKey: .heartRateVariabilitySDNN)
        source = try container.decode(String.self, forKey: .source)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(date, forKey: .date)
        try container.encode(sleepMinutes, forKey: .sleepMinutes)
        try container.encodeIfPresent(mainSleepMinutes, forKey: .mainSleepMinutes)
        try container.encodeIfPresent(napMinutes, forKey: .napMinutes)
        try container.encodeIfPresent(inBedMinutes, forKey: .inBedMinutes)
        try container.encodeIfPresent(awakeMinutes, forKey: .awakeMinutes)
        try container.encodeIfPresent(coreSleepMinutes, forKey: .coreSleepMinutes)
        try container.encodeIfPresent(deepSleepMinutes, forKey: .deepSleepMinutes)
        try container.encodeIfPresent(remSleepMinutes, forKey: .remSleepMinutes)
        try container.encodeIfPresent(unspecifiedSleepMinutes, forKey: .unspecifiedSleepMinutes)
        try container.encodeIfPresent(sleepStart, forKey: .sleepStart)
        try container.encodeIfPresent(sleepEnd, forKey: .sleepEnd)
        try container.encodeIfPresent(longAwakenings, forKey: .longAwakenings)
        try container.encodeIfPresent(sleepSegments, forKey: .sleepSegments)
        try container.encode(steps, forKey: .steps)
        try container.encode(exerciseMinutes, forKey: .exerciseMinutes)
        try container.encode(activeEnergy, forKey: .activeEnergy)
        try container.encodeIfPresent(restingHeartRate, forKey: .restingHeartRate)
        try container.encodeIfPresent(averageHeartRate, forKey: .averageHeartRate)
        try container.encodeIfPresent(sleepingHeartRate, forKey: .sleepingHeartRate)
        try container.encodeIfPresent(heartRateVariabilitySDNN, forKey: .heartRateVariabilitySDNN)
        try container.encode(source, forKey: .source)
    }
}

struct HealthImportPayload: Codable, Sendable {
    let records: [HealthSummary]
}

struct HealthImportResponse: Codable, Sendable {
    let imported: Int
    let records: [HealthSummary]
}
