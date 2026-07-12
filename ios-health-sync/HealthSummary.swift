import Foundation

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
    let exerciseMinutes: Int
    let activeEnergy: Int
    let restingHeartRate: Int?
    let averageHeartRate: Int?
    let sleepingHeartRate: Int?
    let heartRateVariabilitySDNN: Double?
    let source: String

    var id: String { date }
}

struct HealthImportPayload: Codable, Sendable {
    let records: [HealthSummary]
}

struct HealthImportResponse: Codable, Sendable {
    let imported: Int
    let records: [HealthSummary]
}
