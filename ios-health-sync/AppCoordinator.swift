import Combine
import Foundation

enum PendingMealDraftRestorationIssue: Equatable, Sendable {
    case storageUnavailable
    case corruptDraftDiscarded
}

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
    @Published private(set) var pendingMealDraft: PendingMealDraft?
    @Published private(set) var pendingDraftRestorationIssue: PendingMealDraftRestorationIssue?

    private let health: any HealthDataProviding
    private let store: any AppStoring
    private let cache: any DashboardCaching
    private let mealStore: (any MealStoring)?
    private let nutritionHealth: (any NutritionHealthProviding)?
    private let reconciler: MealHealthKitReconciler?
    private let pendingDraftStore: (any PendingMealDraftStoring)?
    private let mealDraftConfirmation: MealDraftConfirmationService?
    private let fixtureMode: Bool
    private let now: () -> Date
    private let selectedDate: () -> String
    private let nutritionTimeZone: () -> TimeZone
    private var lastSuccessfulAt: Date?
    private var refreshTask: Task<Void, Never>?
    private var refreshToken: UInt64 = 0
    private var foregroundRefreshTask: Task<Void, Never>?
    private var foregroundRefreshToken: UInt64 = 0
    private var dietaryHealthSnapshot: ContextualDietaryHealthSnapshot?
    private var nutritionReadTask: Task<Void, Never>?
    private var nutritionGeneration: UInt64 = 0
    private var reconciliationTasks: [UUID: Task<Void, Never>] = [:]
    private var reconciliationTokens: [UUID: UUID] = [:]

    init(
        health: any HealthDataProviding,
        store: any AppStoring,
        cache: any DashboardCaching,
        mealStore: (any MealStoring)? = nil,
        nutritionHealth: (any NutritionHealthProviding)? = nil,
        reconciler: MealHealthKitReconciler? = nil,
        pendingDraftStore: (any PendingMealDraftStoring)? = nil,
        mealDraftConfirmation: MealDraftConfirmationService? = nil,
        launchArguments: [String] = ProcessInfo.processInfo.arguments,
        now: @escaping () -> Date = { Date() },
        selectedDate: @escaping () -> String = { AppCoordinator.localDate() },
        nutritionTimeZone: @escaping () -> TimeZone = { .current }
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
        self.pendingDraftStore = pendingDraftStore
        self.mealDraftConfirmation = mealDraftConfirmation
        self.now = now
        self.nutritionTimeZone = nutritionTimeZone
        if fixtureMode {
            self.selectedDate = { FixtureHealthRepository.selectedDate }
        } else {
            self.selectedDate = selectedDate
        }
        reloadPendingMealDraft()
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
            let queryContext = NutritionQueryContext(
                mealDate: mealDate,
                timeZone: nutritionTimeZone()
            )
            let matchingHealthSnapshot = dietaryHealthSnapshot.flatMap {
                $0.context == queryContext ? $0.snapshot : nil
            }
            let tombstoneIDs = Set(try mealStore.tombstones().map(\.id))
            let pendingDeletedMeals = try mealStore.pendingHealthKitMeals().filter {
                $0.status == .deleted
            }
            let selectedPendingTombstoneIDs = Set(pendingDeletedMeals.compactMap { meal in
                meal.mealDate == mealDate ? meal.id : nil
            })
            meals = activeMeals
            pendingMealDeletions = pendingDeletedMeals
            dailyNutrition = NutritionAggregator.daily(
                meals: activeMeals.filter { $0.mealDate == mealDate },
                health: matchingHealthSnapshot,
                goal: goal,
                tombstoneIDs: tombstoneIDs,
                pendingTombstoneIDs: selectedPendingTombstoneIDs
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

    func reloadPendingMealDraft() {
        guard let pendingDraftStore else {
            pendingMealDraft = nil
            pendingDraftRestorationIssue = nil
            return
        }
        do {
            pendingMealDraft = try pendingDraftStore.load()
            pendingDraftRestorationIssue = nil
        } catch let error as PendingMealDraftStoreError where error.isStoredDataCorruption {
            pendingMealDraft = nil
            do {
                try pendingDraftStore.delete()
                pendingDraftRestorationIssue = .corruptDraftDiscarded
            } catch {
                pendingDraftRestorationIssue = .storageUnavailable
            }
        } catch {
            pendingMealDraft = nil
            pendingDraftRestorationIssue = .storageUnavailable
        }
    }

    func acceptPendingMealDraft(_ draft: PendingMealDraft?) {
        pendingMealDraft = draft
        pendingDraftRestorationIssue = nil
    }

    @discardableResult
    func confirmMealDraft(
        reviewedEstimate: ReviewedMealEstimate,
        mealTimestamp: Date,
        note: String?
    ) throws -> Meal {
        try confirmPendingMealDraft { draft, confirmation in
            try confirmation.confirm(
                draftID: draft.id,
                reviewedEstimate: reviewedEstimate,
                mealTimestamp: mealTimestamp,
                note: note
            )
        }
    }

    @discardableResult
    func confirmMealDraft(
        reviewedEstimate: MealEstimate,
        mealTimestamp: Date
    ) throws -> Meal {
        try confirmPendingMealDraft { draft, confirmation in
            try confirmation.confirm(
                draftID: draft.id,
                reviewedEstimate: ReviewedMealEstimate(
                    estimate: reviewedEstimate,
                    nutritionOverride: draft.nutritionOverride
                ),
                mealTimestamp: mealTimestamp,
                note: draft.note
            )
        }
    }

    private func confirmPendingMealDraft(
        _ confirm: (
            PendingMealDraft,
            MealDraftConfirmationService
        ) throws -> Meal
    ) throws -> Meal {
        guard let draft = pendingMealDraft,
              let mealDraftConfirmation,
              reconciler != nil else {
            throw NutritionCoordinatorError.dependenciesUnavailable
        }
        let meal = try confirm(draft, mealDraftConfirmation)
        pendingMealDraft = nil
        invalidateNutritionRead()
        reloadLocalNutrition()
        reconcileMeal(id: meal.id)
        return meal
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
        let context = NutritionQueryContext(
            mealDate: selectedDate(),
            timeZone: nutritionTimeZone()
        )
        guard let interval = Self.dietaryInterval(
            for: context.mealDate,
            timeZone: context.timeZone
        ) else {
            nutritionErrorMessage = NutritionCoordinatorError.invalidMealDate(context.mealDate).localizedDescription
            return
        }
        let task = Task { @MainActor [weak self] in
            do {
                let snapshot = try await nutritionHealth.dietarySnapshot(in: interval)
                guard !Task.isCancelled else { return }
                self?.finishNutritionRead(snapshot, context: context, generation: generation)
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

    private func finishNutritionRead(
        _ snapshot: DietaryHealthSnapshot,
        context: NutritionQueryContext,
        generation: UInt64
    ) {
        guard generation == nutritionGeneration else { return }
        dietaryHealthSnapshot = ContextualDietaryHealthSnapshot(
            context: context,
            snapshot: snapshot
        )
        nutritionErrorMessage = nil
        nutritionReadTask = nil
        reloadLocalNutrition()
    }

    private func failNutritionRead(_ error: Error, generation: UInt64) {
        guard generation == nutritionGeneration else { return }
        nutritionErrorMessage = error.localizedDescription
        nutritionReadTask = nil
        reloadLocalNutrition()
    }

    private func enqueuePendingReconciliations() {
        guard let mealStore, reconciler != nil else { return }
        do {
            for meal in try mealStore.pendingHealthKitMeals() {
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

    nonisolated private static func dietaryInterval(
        for localDate: String,
        timeZone: TimeZone
    ) -> DateInterval? {
        let bytes = Array(localDate.utf8)
        let hyphen: UInt8 = 0x2D
        let zero: UInt8 = 0x30
        let nine: UInt8 = 0x39
        guard bytes.count == 10,
              bytes[4] == hyphen,
              bytes[7] == hyphen,
              bytes.enumerated().allSatisfy({ index, byte in
                  index == 4 || index == 7 || (zero...nine).contains(byte)
              }) else {
            return nil
        }

        func component(_ range: Range<Int>) -> Int {
            range.reduce(0) { value, index in
                value * 10 + Int(bytes[index] - zero)
            }
        }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        var components = DateComponents()
        components.calendar = calendar
        components.timeZone = timeZone
        components.year = component(0..<4)
        components.month = component(5..<7)
        components.day = component(8..<10)
        components.hour = 12

        guard let anchor = calendar.date(from: components) else {
            return nil
        }

        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        let resolved = calendar.dateComponents([.year, .month, .day, .hour], from: anchor)
        guard resolved.year == components.year,
              resolved.month == components.month,
              resolved.day == components.day,
              resolved.hour == components.hour,
              formatter.string(from: anchor) == localDate,
              let interval = calendar.dateInterval(of: .day, for: anchor) else {
            return nil
        }
        return interval
    }
}

private struct NutritionQueryContext: Equatable {
    let mealDate: String
    let timeZone: TimeZone
}

private struct ContextualDietaryHealthSnapshot {
    let context: NutritionQueryContext
    let snapshot: DietaryHealthSnapshot
}

private enum NutritionCoordinatorError: LocalizedError {
    case dependenciesUnavailable
    case invalidMealDate(String)

    var errorDescription: String? {
        switch self {
        case .dependenciesUnavailable:
            return "Meal tracking is unavailable. Relaunch the app and try again."
        case .invalidMealDate(let mealDate):
            return "Nutrition data cannot be loaded for invalid date \(mealDate)."
        }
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
