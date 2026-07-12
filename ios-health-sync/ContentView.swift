import SwiftUI

struct ContentView: View {
    @ObservedObject var coordinator: AppCoordinator
    @State private var daysToSync = 120.0

    var body: some View {
        RootTabView(coordinator: coordinator)
    }

    // Retained for the native sync setting: in: 1...180, step: 1.
    private var boundedDaysToSync: Int {
        min(max(Int(daysToSync), 1), 180)
    }
}
