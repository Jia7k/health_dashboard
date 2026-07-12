import Foundation
import SwiftData

@Model
final class StoredProfile {
    @Attribute(.unique) var key: String
    var sleepTargetMinutes: Int
    var dailyCalorieGoal: Int?
    var birthYear: Int
    var scheduleType: String
    var heartContext: String
    var updatedAt: Date

    init(_ profile: AppProfile) {
        key = "primary"
        sleepTargetMinutes = profile.sleepTargetMinutes
        dailyCalorieGoal = profile.dailyCalorieGoal
        birthYear = profile.birthYear
        scheduleType = profile.scheduleType.rawValue
        heartContext = profile.heartContext.rawValue
        updatedAt = profile.updatedAt
    }

    func update(with profile: AppProfile) {
        sleepTargetMinutes = profile.sleepTargetMinutes
        dailyCalorieGoal = profile.dailyCalorieGoal
        birthYear = profile.birthYear
        scheduleType = profile.scheduleType.rawValue
        heartContext = profile.heartContext.rawValue
        updatedAt = profile.updatedAt
    }

    func appProfile() throws -> AppProfile {
        guard
            let scheduleType = ScheduleType(rawValue: scheduleType),
            let heartContext = HeartContext(rawValue: heartContext)
        else {
            throw AppStoreError.invalidStoredProfile
        }
        return AppProfile(
            sleepTargetMinutes: sleepTargetMinutes,
            dailyCalorieGoal: dailyCalorieGoal,
            birthYear: birthYear,
            scheduleType: scheduleType,
            heartContext: heartContext,
            updatedAt: updatedAt
        )
    }
}

@Model
final class StoredHabit {
    @Attribute(.unique) var id: String
    var name: String
    var category: String
    var active: Bool
    var createdAt: Date
    var archivedAt: Date?

    init(_ habit: Habit) {
        id = habit.id
        name = habit.name
        category = habit.category
        active = habit.active
        createdAt = habit.createdAt
        archivedAt = habit.archivedAt
    }

    func update(with habit: Habit) {
        name = habit.name
        category = habit.category
        active = habit.active
        createdAt = habit.createdAt
        archivedAt = habit.archivedAt
    }

    var habit: Habit {
        Habit(
            id: id,
            name: name,
            category: category,
            active: active,
            createdAt: createdAt,
            archivedAt: archivedAt
        )
    }
}

@Model
final class StoredHabitEntry {
    @Attribute(.unique) var date: String
    var completedHabitIDs: [String]
    var activeHabitIDs: [String]

    init(_ entry: HabitEntry) {
        date = entry.date
        completedHabitIDs = entry.completedHabitIDs
        activeHabitIDs = entry.activeHabitIDs
    }

    func update(with entry: HabitEntry) {
        completedHabitIDs = entry.completedHabitIDs
        activeHabitIDs = entry.activeHabitIDs
    }

    var entry: HabitEntry {
        HabitEntry(
            date: date,
            completedHabitIDs: completedHabitIDs,
            activeHabitIDs: activeHabitIDs
        )
    }
}

enum AppSchemaV1: VersionedSchema {
    static let versionIdentifier = Schema.Version(1, 0, 0)
    static var models: [any PersistentModel.Type] {
        [StoredProfile.self, StoredHabit.self, StoredHabitEntry.self]
    }
}

enum AppMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [AppSchemaV1.self] }
    static var stages: [MigrationStage] { [] }
}

enum AppStoreError: Error, Equatable {
    case invalidProfile
    case invalidHabitID
    case invalidHabitName
    case invalidHabitCategory
    case invalidEntryDate
    case tooManyCompletedHabitIDs
    case tooManyActiveHabitIDs
    case habitNotActiveOnDate
    case invalidStoredProfile
}

@MainActor
protocol AppStoring: AnyObject {
    func loadProfile() throws -> AppProfile
    func saveProfile(_ profile: AppProfile) throws
    func loadHabits() throws -> [Habit]
    func saveHabit(_ habit: Habit) throws
    func loadEntries() throws -> [HabitEntry]
    func saveEntry(_ entry: HabitEntry) throws
    func setCompletion(habitID: String, date: String, completed: Bool) throws
}

enum AppModelContainer {
    enum StorageMode: Equatable { case localOnly }

    static let storageMode: StorageMode = .localOnly

    @MainActor
    static func makePersistent() -> ModelContainer {
        do {
            return try make(inMemory: false)
        } catch {
            fatalError("Unable to create the local app data store: \(error)")
        }
    }

    @MainActor
    static func makeInMemory() throws -> ModelContainer {
        try make(inMemory: true)
    }

    @MainActor
    private static func make(inMemory: Bool) throws -> ModelContainer {
        let schema = Schema(versionedSchema: AppSchemaV1.self)
        let cloudKitDatabase: ModelConfiguration.CloudKitDatabase
        switch storageMode {
        case .localOnly:
            cloudKitDatabase = .none
        }
        let configuration = ModelConfiguration(
            "HabitHealthSyncLocal",
            schema: schema,
            isStoredInMemoryOnly: inMemory,
            groupContainer: .none,
            cloudKitDatabase: cloudKitDatabase
        )
        return try ModelContainer(
            for: schema,
            migrationPlan: AppMigrationPlan.self,
            configurations: [configuration]
        )
    }
}

@MainActor
final class SwiftDataAppStore: AppStoring {
    private let container: ModelContainer
    private let context: ModelContext

    init(container: ModelContainer) {
        self.container = container
        context = container.mainContext
    }

    static func inMemory() throws -> SwiftDataAppStore {
        SwiftDataAppStore(container: try AppModelContainer.makeInMemory())
    }

    func loadProfile() throws -> AppProfile {
        let profiles = try context.fetch(FetchDescriptor<StoredProfile>())
        guard let profile = profiles.first(where: { $0.key == "primary" }) else {
            return .default
        }
        return try profile.appProfile()
    }

    func saveProfile(_ profile: AppProfile) throws {
        try validate(profile)
        let profiles = try context.fetch(FetchDescriptor<StoredProfile>())
        if let stored = profiles.first(where: { $0.key == "primary" }) {
            stored.update(with: profile)
        } else {
            context.insert(StoredProfile(profile))
        }
        try context.save()
    }

    func storedProfileCount() throws -> Int {
        try context.fetch(FetchDescriptor<StoredProfile>())
            .filter { $0.key == "primary" }
            .count
    }

    func loadHabits() throws -> [Habit] {
        try context.fetch(FetchDescriptor<StoredHabit>())
            .map(\.habit)
            .sorted {
                if $0.createdAt != $1.createdAt { return $0.createdAt < $1.createdAt }
                return $0.id < $1.id
            }
    }

    func saveHabit(_ habit: Habit) throws {
        let normalized = try normalized(habit)
        let habits = try context.fetch(FetchDescriptor<StoredHabit>())
        if let stored = habits.first(where: { $0.id == normalized.id }) {
            stored.update(with: normalized)
        } else {
            context.insert(StoredHabit(normalized))
        }
        try context.save()
    }

    func loadEntries() throws -> [HabitEntry] {
        try context.fetch(FetchDescriptor<StoredHabitEntry>())
            .map(\.entry)
            .sorted { $0.date < $1.date }
    }

    func saveEntry(_ entry: HabitEntry) throws {
        let normalized = try normalized(entry)
        let entries = try context.fetch(FetchDescriptor<StoredHabitEntry>())
        if let stored = entries.first(where: { $0.date == normalized.date }) {
            stored.update(with: normalized)
        } else {
            context.insert(StoredHabitEntry(normalized))
        }
        try context.save()
    }

    func setCompletion(habitID: String, date: String, completed: Bool) throws {
        try validateHabitID(habitID)
        guard Self.isCanonicalLocalDate(date) else { throw AppStoreError.invalidEntryDate }

        let entries = try context.fetch(FetchDescriptor<StoredHabitEntry>())
        let storedEntry: StoredHabitEntry
        let createdEntry: Bool
        if let existing = entries.first(where: { $0.date == date }) {
            storedEntry = existing
            createdEntry = false
        } else {
            let activeIDs = try loadHabits().filter(\.active).map(\.id)
            guard activeIDs.count <= 1_000 else { throw AppStoreError.tooManyActiveHabitIDs }
            let entry = HabitEntry(date: date, completedHabitIDs: [], activeHabitIDs: activeIDs.sorted())
            storedEntry = StoredHabitEntry(entry)
            context.insert(storedEntry)
            createdEntry = true
        }

        guard storedEntry.activeHabitIDs.contains(habitID) else {
            if createdEntry { context.delete(storedEntry) }
            throw AppStoreError.habitNotActiveOnDate
        }

        var completedIDs = Set(storedEntry.completedHabitIDs)
        if completed {
            completedIDs.insert(habitID)
        } else {
            completedIDs.remove(habitID)
        }
        guard completedIDs.count <= 1_000 else { throw AppStoreError.tooManyCompletedHabitIDs }
        storedEntry.completedHabitIDs = completedIDs.sorted()
        storedEntry.activeHabitIDs = Array(Set(storedEntry.activeHabitIDs)).sorted()
        try context.save()
    }

    private func validate(_ profile: AppProfile) throws {
        let currentYear = Calendar.current.component(.year, from: Date())
        guard
            (420...540).contains(profile.sleepTargetMinutes),
            profile.dailyCalorieGoal.map({ (500...10_000).contains($0) }) ?? true,
            (1900...currentYear).contains(profile.birthYear),
            profile.scheduleType == .regularDaytime,
            profile.heartContext == .personalBaselineOnly
        else {
            throw AppStoreError.invalidProfile
        }
    }

    private func normalized(_ habit: Habit) throws -> Habit {
        try validateHabitID(habit.id)
        let name = habit.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...256).contains(name.count) else { throw AppStoreError.invalidHabitName }
        guard (1...128).contains(habit.category.count) else { throw AppStoreError.invalidHabitCategory }
        return Habit(
            id: habit.id,
            name: name,
            category: habit.category,
            active: habit.active,
            createdAt: habit.createdAt,
            archivedAt: habit.archivedAt
        )
    }

    private func normalized(_ entry: HabitEntry) throws -> HabitEntry {
        guard Self.isCanonicalLocalDate(entry.date) else { throw AppStoreError.invalidEntryDate }
        try entry.completedHabitIDs.forEach(validateHabitID)
        try entry.activeHabitIDs.forEach(validateHabitID)
        let completedIDs = Array(Set(entry.completedHabitIDs)).sorted()
        let activeIDs = Array(Set(entry.activeHabitIDs)).sorted()
        guard completedIDs.count <= 1_000 else { throw AppStoreError.tooManyCompletedHabitIDs }
        guard activeIDs.count <= 1_000 else { throw AppStoreError.tooManyActiveHabitIDs }
        return HabitEntry(
            date: entry.date,
            completedHabitIDs: completedIDs,
            activeHabitIDs: activeIDs
        )
    }

    private func validateHabitID(_ id: String) throws {
        guard (1...128).contains(id.count) else { throw AppStoreError.invalidHabitID }
    }

    private static func isCanonicalLocalDate(_ value: String) -> Bool {
        let parts = value.split(separator: "-", omittingEmptySubsequences: false)
        guard
            value.count == 10,
            parts.count == 3,
            parts[0].count == 4,
            parts[1].count == 2,
            parts[2].count == 2,
            let year = Int(parts[0]),
            let month = Int(parts[1]),
            let day = Int(parts[2])
        else {
            return false
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        guard let date = calendar.date(from: DateComponents(year: year, month: month, day: day)) else {
            return false
        }
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        return components.year == year && components.month == month && components.day == day
    }
}
