import SwiftUI
import SwiftData

@main
struct HabitHealthSyncApp: App {
    private let container: ModelContainer
    @StateObject private var coordinator: AppCoordinator

    init() {
        let container = AppModelContainer.makePersistent()
        self.container = container
        _coordinator = StateObject(wrappedValue: AppCoordinator(
            health: HealthKitClient(),
            store: SwiftDataAppStore(container: container),
            cache: FileDashboardCache.applicationSupport()
        ))
    }

    var body: some Scene {
        WindowGroup {
            ContentView(coordinator: coordinator)
        }
        .modelContainer(container)
    }
}
