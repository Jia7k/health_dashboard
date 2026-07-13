import SwiftUI
import SwiftData

@MainActor
struct AppLaunchDependencies {
    let container: ModelContainer
    let health: any HealthDataProviding
    let store: any AppStoring
    let cache: any DashboardCaching

    static func make(
        launchArguments: [String],
        liveHealth: () -> any HealthDataProviding = { HealthKitClient() }
    ) -> AppLaunchDependencies {
        let fixtureMode = launchArguments.contains("-FixtureDashboard")
            || launchArguments.contains("-FixtureMissingActivity")
            || launchArguments.contains("-FixtureNoSleep")

        if fixtureMode {
            do {
                let container = try AppModelContainer.makeInMemory()
                let mode: FixtureHealthRepository.Mode = launchArguments.contains("-FixtureMissingActivity")
                    ? .missingActivity
                    : .standard
                return AppLaunchDependencies(
                    container: container,
                    health: FixtureHealthRepository(mode: mode),
                    store: SwiftDataAppStore(container: container),
                    cache: MemoryDashboardCache()
                )
            } catch {
                fatalError("Unable to create the fixture app data store: \(error)")
            }
        }

        let container = AppModelContainer.makePersistent()
        return AppLaunchDependencies(
            container: container,
            health: liveHealth(),
            store: SwiftDataAppStore(container: container),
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
