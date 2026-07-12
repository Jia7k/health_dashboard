import Foundation

enum Gamification {
    struct Streak: Codable, Equatable, Sendable {
        let current: Int
        let best: Int
    }

    static func progress(habits: [Habit], entries: [HabitEntry], through date: String) -> DashboardProgress {
        guard dateOrdinal(date) != nil else { return progress(totalXP: 0) }
        let knownIDs = Set(habits.map(\.id))
        var entriesByDate: [String: HabitEntry] = [:]
        for entry in entries where dateOrdinal(entry.date) != nil && entriesByDate[entry.date] == nil {
            entriesByDate[entry.date] = entry
        }
        let totalXP = entriesByDate.values
            .filter { $0.date <= date }
            .reduce(0) { $0 + xp(for: $1, knownIDs: knownIDs) }
        return progress(totalXP: totalXP)
    }

    static func progress(totalXP: Int) -> DashboardProgress {
        let safeXP = max(0, totalXP)
        let level = safeXP / 1_500 + 1
        let xpIntoLevel = safeXP % 1_500
        return DashboardProgress(
            totalXP: safeXP,
            level: level,
            xpIntoLevel: xpIntoLevel,
            xpToNextLevel: 1_500 - xpIntoLevel,
            rank: rank(for: level)
        )
    }

    static func streak(entries: [HabitEntry], habitID: String, through date: String) -> Streak {
        guard !habitID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              dateOrdinal(date) != nil else { return Streak(current: 0, best: 0) }

        var entriesByDate: [String: HabitEntry] = [:]
        for entry in entries where dateOrdinal(entry.date) != nil && entriesByDate[entry.date] == nil {
            entriesByDate[entry.date] = entry
        }
        let completionDates = entriesByDate.values
            .filter {
                $0.date <= date
                    && Set($0.completedHabitIDs).contains(habitID)
                    && Set($0.activeHabitIDs).contains(habitID)
            }
            .map(\.date)
            .sorted()
        let completed = Set(completionDates)

        var current = 0
        var cursor = date
        while completed.contains(cursor), let previous = shiftedDate(cursor, by: -1) {
            current += 1
            cursor = previous
        }

        var best = 0
        var run = 0
        var previous: String?
        for completionDate in completionDates {
            run = previous.flatMap { shiftedDate($0, by: 1) } == completionDate ? run + 1 : 1
            best = max(best, run)
            previous = completionDate
        }
        return Streak(current: current, best: best)
    }

    private static func xp(for entry: HabitEntry, knownIDs: Set<String>) -> Int {
        let activeIDs = unique(entry.activeHabitIDs).filter(knownIDs.contains)
        let activeIDSet = Set(activeIDs)
        let completedIDs = unique(entry.completedHabitIDs).filter(activeIDSet.contains)
        let fullBoard = !entry.activeHabitIDs.isEmpty
            && activeIDs.count == unique(entry.activeHabitIDs).count
            && activeIDs.count == completedIDs.count
        return completedIDs.count * 25 + (fullBoard ? 25 : 0)
    }

    private static func unique(_ values: [String]) -> [String] {
        var seen: Set<String> = []
        return values.filter { seen.insert($0).inserted }
    }

    private static func rank(for level: Int) -> String {
        if level <= 4 { return "Newcomer" }
        if level <= 9 { return "Steady Pathfinder" }
        if level <= 14 { return "Guild Keeper" }
        return "Master of Rhythm"
    }

    private static func shiftedDate(_ date: String, by days: Int) -> String? {
        guard let ordinal = dateOrdinal(date) else { return nil }
        let shifted = Date(timeIntervalSince1970: Double(ordinal + days) * 86_400)
        let parts = calendar.dateComponents([.year, .month, .day], from: shifted)
        guard let year = parts.year, let month = parts.month, let day = parts.day else { return nil }
        return String(format: "%04d-%02d-%02d", year, month, day)
    }

    private static func dateOrdinal(_ value: String) -> Int? {
        guard value.count == 10 else { return nil }
        let pieces = value.split(separator: "-", omittingEmptySubsequences: false)
        guard pieces.count == 3,
              pieces[0].count == 4, pieces[1].count == 2, pieces[2].count == 2,
              let year = Int(pieces[0]), let month = Int(pieces[1]), let day = Int(pieces[2]),
              let date = calendar.date(from: DateComponents(year: year, month: month, day: day)),
              calendar.dateComponents([.year, .month, .day], from: date)
                == DateComponents(year: year, month: month, day: day) else { return nil }
        return Int(date.timeIntervalSince1970 / 86_400)
    }

    private static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }
}
