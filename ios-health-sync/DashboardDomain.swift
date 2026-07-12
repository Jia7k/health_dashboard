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
