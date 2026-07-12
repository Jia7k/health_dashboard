import SwiftUI
import SwiftData

@main
struct HabitHealthSyncApp: App {
    private let container = AppModelContainer.makePersistent()

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .modelContainer(container)
    }
}
