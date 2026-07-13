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

extension AppProfile {
    func dailyNutrition(meals: [Meal]) -> DailyNutrition {
        NutritionAggregator.local(meals: meals, goal: dailyCalorieGoal)
    }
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

    enum CodingKeys: String, CodingKey {
        case date
        case completedHabitIDs = "completedHabitIds"
        case activeHabitIDs = "activeHabitIds"
    }
}

struct DashboardProgress: Codable, Equatable, Sendable {
    let totalXP: Int
    let level: Int
    let xpIntoLevel: Int
    let xpToNextLevel: Int
    let rank: String
}

enum RecoveryStatus: String, Codable, Equatable, Sendable {
    case calibrating
    case ready
}

struct PersonalBaseline: Codable, Equatable, Sendable {
    let field: String
    let targetDate: String
    let windowDays: Int
    let sampleCount: Int
    let median: Double
    let mad: Double
    let scale: Double?
    let canScore: Bool
}

struct RecoveryConfidence: Codable, Equatable, Sendable {
    let score: Double?
    let label: String?
}

struct RecoveryWeightedComponent: Codable, Equatable, Sendable {
    let weight: Double
    let points: Double?
}

struct RecoveryHeartComponent: Codable, Equatable, Sendable {
    let weight: Double
    let value: Double?
    let baseline: PersonalBaseline?
    let robustZ: Double?
    let points: Double?
    let description: String
}

struct RecoveryActivityMetric: Codable, Equatable, Sendable {
    let value: Double?
    let baseline: PersonalBaseline?
    let robustZ: Double?
    let nonnegativeDeviation: Double?
    let available: Bool
}

struct RecoveryActivityMetrics: Codable, Equatable, Sendable {
    let exerciseMinutes: RecoveryActivityMetric
    let activeEnergy: RecoveryActivityMetric
}

struct RecoveryActivityComponent: Codable, Equatable, Sendable {
    let weight: Double
    let date: String?
    let points: Double?
    let loadDeviation: Double?
    let metrics: RecoveryActivityMetrics
}

struct RecoveryComponents: Codable, Equatable, Sendable {
    let sleep: RecoveryWeightedComponent
    let heartRateVariability: RecoveryHeartComponent
    let restingHeartRate: RecoveryHeartComponent
    let previousDayActivity: RecoveryActivityComponent
}

struct RecoveryHeartTrend: Codable, Equatable, Sendable {
    let value: Double?
    let baseline: PersonalBaseline?
    let points: Double?
    let description: String
}

struct RecoveryHeartTrends: Codable, Equatable, Sendable {
    let averageHeartRate: RecoveryHeartTrend
    let sleepingHeartRate: RecoveryHeartTrend
}

struct RecoveryResult: Codable, Equatable, Sendable {
    let status: RecoveryStatus
    let daysCollected: Int
    let daysRequired: Int
    let score: Double?
    let availableWeight: Double
    let baselineMaturity: Double
    let confidence: RecoveryConfidence
    let components: RecoveryComponents
    let heartTrends: RecoveryHeartTrends
    let disclaimer: String
}

struct HabitHealthPair: Codable, Equatable, Sendable {
    let date: String
    let x: Double
    let y: Double
}

struct HabitHealthRelationship: Codable, Equatable, Sendable {
    let id: String
    let xMetric: String
    let yMetric: String
    let alignment: String
    let method: String
    let sampleCount: Int
    let rho: Double?
    let confidenceInterval: HealthStatistics.ConfidenceInterval?
    let message: String
    let supportingDates: [String]
}

struct HabitHealthAnalysis: Codable, Equatable, Sendable {
    let relationships: [HabitHealthRelationship]
}
