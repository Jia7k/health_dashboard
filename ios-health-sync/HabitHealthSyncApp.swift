import SwiftUI
import SwiftData

@MainActor
struct AppLaunchDependencies {
    let container: ModelContainer
    let health: any HealthDataProviding
    let nutritionHealth: any NutritionHealthProviding
    let store: any AppStoring
    let mealStore: any MealStoring
    let reconciler: MealHealthKitReconciler
    let cache: any DashboardCaching

    static func make(
        launchArguments: [String],
        liveHealth: () -> any HealthDataProviding = { HealthKitClient() }
    ) -> AppLaunchDependencies {
        let fixtureMode = launchArguments.contains("-FixtureDashboard")
            || launchArguments.contains("-FixtureMissingActivity")
            || launchArguments.contains("-FixtureNoSleep")
            || launchArguments.contains("-FixtureNoDashboard")

        if fixtureMode {
            do {
                let container = try AppModelContainer.makeInMemory()
                let mode: FixtureHealthRepository.Mode
                if launchArguments.contains("-FixtureNoDashboard") {
                    mode = .noDashboard
                } else if launchArguments.contains("-FixtureMissingActivity") {
                    mode = .missingActivity
                } else {
                    mode = .standard
                }
                let nutritionMode: FixtureNutritionHealthProvider.Mode
                if launchArguments.contains("-FixtureNutritionHealthKitFailure") {
                    nutritionMode = .failFirstMealQuery
                } else if launchArguments.contains("-FixtureNutritionDeleteFailureAfterEdit") {
                    nutritionMode = .failDeleteCall(2)
                } else if launchArguments.contains("-FixtureNutritionDeleteFailure") {
                    nutritionMode = .failDeleteCall(1)
                } else {
                    nutritionMode = .standard
                }
                let mealStore = SwiftDataMealStore(container: container)
                if launchArguments.contains("-FixtureNutritionMeal") {
                    try mealStore.save(FixtureNutritionMeal.visualQA())
                }
                let nutritionHealth = FixtureNutritionHealthProvider(mode: nutritionMode)
                return AppLaunchDependencies(
                    container: container,
                    health: FixtureHealthRepository(mode: mode),
                    nutritionHealth: nutritionHealth,
                    store: SwiftDataAppStore(container: container),
                    mealStore: mealStore,
                    reconciler: MealHealthKitReconciler(
                        health: nutritionHealth,
                        store: mealStore
                    ),
                    cache: MemoryDashboardCache()
                )
            } catch {
                fatalError("Unable to create the fixture app data store: \(error)")
            }
        }

        let container = AppModelContainer.makePersistent()
        let liveHealth = liveHealth()
        guard let nutritionHealth = liveHealth as? any NutritionHealthProviding else {
            fatalError("The live Health provider must also provide nutrition data.")
        }
        let mealStore = SwiftDataMealStore(container: container)
        return AppLaunchDependencies(
            container: container,
            health: liveHealth,
            nutritionHealth: nutritionHealth,
            store: SwiftDataAppStore(container: container),
            mealStore: mealStore,
            reconciler: MealHealthKitReconciler(
                health: nutritionHealth,
                store: mealStore
            ),
            cache: FileDashboardCache.applicationSupport()
        )
    }
}

@main
struct HabitHealthSyncApp: App {
    private let container: ModelContainer
    @StateObject private var coordinator: AppCoordinator

    init() {
        let launchArguments = ProcessInfo.processInfo.arguments
        let dependencies = AppLaunchDependencies.make(launchArguments: launchArguments)
        container = dependencies.container
        _coordinator = StateObject(wrappedValue: AppCoordinator(
            health: dependencies.health,
            store: dependencies.store,
            cache: dependencies.cache,
            mealStore: dependencies.mealStore,
            nutritionHealth: dependencies.nutritionHealth,
            reconciler: dependencies.reconciler,
            launchArguments: launchArguments
        ))
    }

    var body: some Scene {
        WindowGroup {
            ContentView(coordinator: coordinator)
        }
        .modelContainer(container)
    }
}
