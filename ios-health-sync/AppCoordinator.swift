import Combine
import Foundation

@MainActor
final class AppCoordinator: ObservableObject {
    @Published private(set) var snapshot: DashboardSnapshot?
    @Published private(set) var freshness: DashboardFreshness = .loading
    @Published private(set) var errorMessage: String?
    @Published private(set) var meals: [Meal] = []
    @Published private(set) var pendingMealDeletions: [Meal] = []
    @Published private(set) var dailyNutrition = DailyNutrition(
        values: .zero,
        provenance: .appMeals,
        goal: nil
    )
    @Published private(set) var nutritionErrorMessage: String?

    private let health: any HealthDataProviding
    private let store: any AppStoring
    private let cache: any DashboardCaching
    private let mealStore: (any MealStoring)?
    private let nutritionHealth: (any NutritionHealthProviding)?
    private let reconciler: MealHealthKitReconciler?
    private let fixtureMode: Bool
    private let now: () -> Date
    private let selectedDate: () -> String
    private var lastSuccessfulAt: Date?
    private var refreshTask: Task<Void, Never>?
    private var refreshToken: UInt64 = 0
    private var foregroundRefreshTask: Task<Void, Never>?
    private var foregroundRefreshToken: UInt64 = 0
    private var dietaryHealthSnapshot: DietaryHealthSnapshot?
    private var nutritionReadTask: Task<Void, Never>?
    private var nutritionGeneration: UInt64 = 0
    private var reconciliationTasks: [UUID: Task<Void, Never>] = [:]
    private var reconciliationTokens: [UUID: UUID] = [:]
    private var suppressedTombstoneIDs: Set<UUID> = []

    init(
        health: any HealthDataProviding,
        store: any AppStoring,
        cache: any DashboardCaching,
        mealStore: (any MealStoring)? = nil,
        nutritionHealth: (any NutritionHealthProviding)? = nil,
        reconciler: MealHealthKitReconciler? = nil,
        launchArguments: [String] = ProcessInfo.processInfo.arguments,
        now: @escaping () -> Date = { Date() },
        selectedDate: @escaping () -> String = { AppCoordinator.localDate() }
    ) {
        fixtureMode = launchArguments.contains("-FixtureDashboard")
            || launchArguments.contains("-FixtureMissingActivity")
            || launchArguments.contains("-FixtureNoSleep")
            || launchArguments.contains("-FixtureNoDashboard")
        if fixtureMode {
            let mode: FixtureHealthRepository.Mode
            if launchArguments.contains("-FixtureNoDashboard") {
                mode = .noDashboard
            } else if launchArguments.contains("-FixtureMissingActivity") {
                mode = .missingActivity
            } else {
                mode = .standard
            }
            self.health = FixtureHealthRepository(mode: mode)
        } else {
            self.health = health
        }
        self.store = store
        self.cache = cache
        self.mealStore = mealStore
        self.nutritionHealth = nutritionHealth
        self.reconciler = reconciler
        self.now = now
        if fixtureMode {
            self.selectedDate = { FixtureHealthRepository.selectedDate }
        } else {
            self.selectedDate = selectedDate
        }
    }

    func refresh() async {
        reloadLocalNutrition()
        enqueuePendingReconciliations()
        refreshNutrition()

        if let refreshTask {
            await refreshTask.value
            return
        }

        refreshToken &+= 1
        let token = refreshToken
        let task = Task { [weak self] in
            guard let self else { return }
            await self.performRefresh(token: token)
        }
        refreshTask = task
        await withTaskCancellationHandler(operation: {
            await task.value
        }, onCancel: {
            task.cancel()
        })
        if refreshToken == token {
            refreshTask = nil
        }
    }

    func applicationDidEnterForeground() {
        guard foregroundRefreshTask == nil else { return }

        foregroundRefreshToken &+= 1
        let token = foregroundRefreshToken
        let task = Task { [weak self] in
            guard let self else { return }
            await self.refresh()
            self.finishForegroundRefresh(token: token)
        }
        foregroundRefreshTask = task
    }

    func cancelRefresh() {
        foregroundRefreshToken &+= 1
        foregroundRefreshTask?.cancel()
        foregroundRefreshTask = nil
        refreshToken &+= 1
        refreshTask?.cancel()
        refreshTask = nil
        invalidateNutritionRead()
    }

    var currentMealDate: String {
        selectedDate()
    }

    func reloadLocalNutrition() {
        guard let mealStore else { return }
        do {
            let activeMeals = try mealStore.allMeals()
            let goal = try store.loadProfile().dailyCalorieGoal
            let mealDate = selectedDate()
            let pendingDeletedMeals = try mealStore.pendingHealthKitMeals().filter {
                $0.status == .deleted && $0.mealDate == mealDate
            }
            suppressedTombstoneIDs.formUnion(pendingDeletedMeals.map(\.id))
            meals = activeMeals
            pendingMealDeletions = pendingDeletedMeals
            dailyNutrition = NutritionAggregator.daily(
                meals: activeMeals.filter { $0.mealDate == mealDate },
                health: dietaryHealthSnapshot,
                goal: goal,
                pendingTombstoneIDs: suppressedTombstoneIDs
            )
        } catch {
            nutritionErrorMessage = error.localizedDescription
        }
    }

    func saveMeal(_ meal: Meal) throws {
        guard let mealStore, reconciler != nil else {
            throw NutritionCoordinatorError.dependenciesUnavailable
        }
        invalidateNutritionRead()
        try mealStore.save(meal)
        reloadLocalNutrition()
        reconcileMeal(id: meal.id)
    }

    func retryHealthSync(mealID: UUID) {
        reconcileMeal(id: mealID)
    }

    func deleteMeal(id: UUID) throws {
        guard let mealStore, reconciler != nil else {
            throw NutritionCoordinatorError.dependenciesUnavailable
        }
        invalidateNutritionRead()
        try mealStore.markDeleted(id: id, at: now())
        suppressedTombstoneIDs.insert(id)
        reloadLocalNutrition()
        reconcileMeal(id: id)
    }

    private func finishForegroundRefresh(token: UInt64) {
        guard foregroundRefreshToken == token else { return }
        foregroundRefreshTask = nil
    }

    private func reconcileMeal(id: UUID) {
        guard let reconciler, reconciliationTasks[id] == nil else { return }
        let token = UUID()
        reconciliationTokens[id] = token
        let task = Task { @MainActor [weak self] in
            do {
                try await reconciler.reconcile(mealID: id)
            } catch is CancellationError {
                self?.finishReconciliation(mealID: id, token: token)
                return
            } catch {
                // The reconciler persists the retryable failure on the current revision.
            }
            guard let self else { return }
            self.reloadLocalNutrition()
            self.finishReconciliation(mealID: id, token: token)
            self.refreshNutrition()
        }
        reconciliationTasks[id] = task
    }

    func refreshNutrition() {
        guard let nutritionHealth else { return }
        invalidateNutritionRead()
        let generation = nutritionGeneration
        let date = Self.date(from: selectedDate()) ?? now()
        let task = Task { @MainActor [weak self] in
            do {
                let snapshot = try await nutritionHealth.dietarySnapshot(for: date)
                guard !Task.isCancelled else { return }
                self?.finishNutritionRead(snapshot, generation: generation)
            } catch is CancellationError {
                return
            } catch {
                self?.failNutritionRead(error, generation: generation)
            }
        }
        nutritionReadTask = task
    }

    private func invalidateNutritionRead() {
        nutritionGeneration &+= 1
        nutritionReadTask?.cancel()
        nutritionReadTask = nil
    }

    private func finishNutritionRead(_ snapshot: DietaryHealthSnapshot, generation: UInt64) {
        guard generation == nutritionGeneration else { return }
        dietaryHealthSnapshot = snapshot
        nutritionErrorMessage = nil
        clearReconciledTombstoneSuppressions()
        nutritionReadTask = nil
        reloadLocalNutrition()
    }

    private func failNutritionRead(_ error: Error, generation: UInt64) {
        guard generation == nutritionGeneration else { return }
        nutritionErrorMessage = error.localizedDescription
        nutritionReadTask = nil
        reloadLocalNutrition()
    }

    private func clearReconciledTombstoneSuppressions() {
        guard let mealStore else { return }
        do {
            let pendingIDs = Set(try mealStore.pendingHealthKitMeals().compactMap { meal in
                meal.status == .deleted ? meal.id : nil
            })
            suppressedTombstoneIDs.formIntersection(pendingIDs)
        } catch {
            nutritionErrorMessage = error.localizedDescription
        }
    }

    private func enqueuePendingReconciliations() {
        guard let mealStore, reconciler != nil else { return }
        do {
            for meal in try mealStore.pendingHealthKitMeals() {
                if meal.status == .deleted {
                    suppressedTombstoneIDs.insert(meal.id)
                }
                reconcileMeal(id: meal.id)
            }
        } catch {
            nutritionErrorMessage = error.localizedDescription
        }
    }

    private func finishReconciliation(mealID: UUID, token: UUID) {
        guard reconciliationTokens[mealID] == token else { return }
        reconciliationTokens.removeValue(forKey: mealID)
        reconciliationTasks.removeValue(forKey: mealID)
    }

    private func performRefresh(token: UInt64) async {
        if let cached = await cache.load() {
            do {
                try Task.checkCancellation()
                guard isCurrent(token) else { return }
                snapshot = cached.snapshot
                lastSuccessfulAt = cached.lastSuccessfulAt
                freshness = .cached
            } catch {
                return
            }
        }

        do {
            try Task.checkCancellation()
            guard isCurrent(token) else { return }
            let profile = try store.loadProfile()
            let habits = try store.loadHabits()
            let entries = try store.loadEntries()
            let date = selectedDate()

            if !fixtureMode {
                try await health.requestAuthorization()
                try Task.checkCancellation()
                guard isCurrent(token) else { return }
            }

            let summaries = try await health.summariesForRecentDays(120)
            try Task.checkCancellation()
            guard isCurrent(token) else { return }
            guard summaries.contains(where: { $0.date == date }) else {
                throw DashboardRefreshError.selectedDateUnavailable(date)
            }

            let composed = DashboardComposer.compose(
                selectedDate: date,
                health: summaries,
                profile: profile,
                habits: habits,
                entries: entries
            )
            let completedAt = now()
            let cacheRecord = DashboardCacheRecord(
                snapshot: composed,
                lastSuccessfulAt: completedAt
            )
            try Task.checkCancellation()
            guard isCurrent(token) else { return }
            try? await cache.save(cacheRecord, generation: token)
            try Task.checkCancellation()
            guard isCurrent(token) else { return }

            snapshot = composed
            lastSuccessfulAt = completedAt
            freshness = .fresh(completedAt)
            errorMessage = nil
        } catch is CancellationError {
            return
        } catch {
            guard isCurrent(token) else { return }
            freshness = .failed(lastSuccessfulAt: lastSuccessfulAt)
            errorMessage = error.localizedDescription
        }
    }

    private func isCurrent(_ token: UInt64) -> Bool {
        refreshToken == token
    }

    nonisolated private static func localDate() -> String {
        let formatter = DateFormatter()
        formatter.calendar = .current
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: Date())
    }

    nonisolated private static func date(from localDate: String) -> Date? {
        let formatter = DateFormatter()
        formatter.calendar = .current
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: localDate)
    }
}

private enum NutritionCoordinatorError: LocalizedError {
    case dependenciesUnavailable

    var errorDescription: String? {
        "Meal tracking is unavailable. Relaunch the app and try again."
    }
}

private enum DashboardRefreshError: LocalizedError {
    case selectedDateUnavailable(String)

    var errorDescription: String? {
        switch self {
        case .selectedDateUnavailable(let date):
            return "No health data is available for \(date). Check Health access and refresh again."
        }
    }
}
