import SwiftUI

struct RootTabView: View {
    enum AppTab: Hashable {
        case today
        case quests
        case meal
        case sleep
        case more
    }

    @ObservedObject var coordinator: AppCoordinator
    @State private var selection: AppTab = .today
    @State private var showsMealUnavailable = false

    var body: some View {
        TabView(selection: tabSelection) {
            TodayView(coordinator: coordinator, onLogMeal: showMealUnavailable)
                .tag(AppTab.today)
                .tabItem {
                    Label("Today", systemImage: "sun.max.fill")
                        .accessibilityLabel("Today")
                }

            UnavailableTabView(title: "Quests", systemImage: "checklist")
                .tag(AppTab.quests)
                .tabItem {
                    Label("Quests", systemImage: "checklist")
                        .accessibilityLabel("Quests")
                }

            Color.clear
                .tag(AppTab.meal)
                .tabItem {
                    Label("Meal", systemImage: "camera.fill")
                        .accessibilityLabel("Meal")
                }

            UnavailableTabView(title: "Sleep", systemImage: "moon.stars.fill")
                .tag(AppTab.sleep)
                .tabItem {
                    Label("Sleep", systemImage: "moon.stars.fill")
                        .accessibilityLabel("Sleep")
                }

            UnavailableTabView(title: "More", systemImage: "ellipsis.circle")
                .tag(AppTab.more)
                .tabItem {
                    Label("More", systemImage: "ellipsis.circle")
                        .accessibilityLabel("More")
                }
        }
        .tint(.mint)
        .toolbarBackground(.visible, for: .tabBar)
        .preferredColorScheme(.dark)
        .alert("Meal entry unavailable", isPresented: $showsMealUnavailable) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Meal tracking arrives in a later update.")
        }
        .task {
            await coordinator.refresh()
        }
    }

    private var tabSelection: Binding<AppTab> {
        Binding(
            get: { selection },
            set: { newSelection in
                if newSelection == .meal {
                    showMealUnavailable()
                } else {
                    selection = newSelection
                }
            }
        )
    }

    private func showMealUnavailable() {
        showsMealUnavailable = true
    }
}

private struct UnavailableTabView: View {
    let title: String
    let systemImage: String

    var body: some View {
        NavigationStack {
            ContentUnavailableView(
                title,
                systemImage: systemImage,
                description: Text("Not available yet.")
            )
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
