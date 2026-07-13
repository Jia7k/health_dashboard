import Combine
import Foundation

@MainActor
final class AppCoordinator: ObservableObject {
    @Published private(set) var snapshot: DashboardSnapshot?
    @Published private(set) var freshness: DashboardFreshness = .loading
    @Published private(set) var errorMessage: String?
    @Published private(set) var meals: [Meal] = []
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
        if fixtureMode {
            let mode: FixtureHealthRepository.Mode = launchArguments.contains("-FixtureMissingActivity")
                ? .missingActivity
                : .standard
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
        if let refreshTask {
            await refreshTask.value
            return
        }

        reloadLocalNutrition()
        refreshToken &+= 1
        let token = refreshToken
        let task = Task { [weak self] in
            guard let self else { return }
            await self.performRefresh(token: token)
            await self.refreshNutritionFromHealth()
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
            // Aggregate Health totals cannot safely subtract one pending tombstone.
            let includesPendingDeletedHealthMeal = pendingDeletedMeals.contains { meal in
                dietaryHealthSnapshot?.currentOwnedRevisions[meal.id] != nil
            }
            meals = activeMeals
            dailyNutrition = NutritionAggregator.daily(
                meals: activeMeals.filter { $0.mealDate == mealDate },
                health: includesPendingDeletedHealthMeal ? nil : dietaryHealthSnapshot,
                goal: goal
            )
        } catch {
            nutritionErrorMessage = error.localizedDescription
        }
    }

    func saveMeal(_ meal: Meal) throws {
        guard let mealStore, reconciler != nil else {
            throw NutritionCoordinatorError.dependenciesUnavailable
        }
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
        try mealStore.markDeleted(id: id, at: now())
        reloadLocalNutrition()
        reconcileMeal(id: id)
    }

    private func finishForegroundRefresh(token: UInt64) {
        guard foregroundRefreshToken == token else { return }
        foregroundRefreshTask = nil
    }

    private func reconcileMeal(id: UUID) {
        guard let reconciler else { return }
        Task { @MainActor [weak self] in
            do {
                try await reconciler.reconcile(mealID: id)
            } catch is CancellationError {
                return
            } catch {
                // The reconciler persists the retryable failure on the current revision.
            }
            guard let self else { return }
            await self.refreshNutritionFromHealth()
        }
    }

    private func refreshNutritionFromHealth() async {
        guard let nutritionHealth, !Task.isCancelled else { return }
        do {
            dietaryHealthSnapshot = try await nutritionHealth.dietarySnapshot(
                for: Self.date(from: selectedDate()) ?? now()
            )
            nutritionErrorMessage = nil
        } catch is CancellationError {
            return
        } catch {
            dietaryHealthSnapshot = nil
            nutritionErrorMessage = error.localizedDescription
        }
        reloadLocalNutrition()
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
