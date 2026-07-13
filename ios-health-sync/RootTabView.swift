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
    @Environment(\.scenePhase) private var scenePhase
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

            QuestsView(coordinator: coordinator)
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

            SleepView(coordinator: coordinator)
                .tag(AppTab.sleep)
                .tabItem {
                    Label("Sleep", systemImage: "moon.stars.fill")
                        .accessibilityLabel("Sleep")
                }

            MoreView(coordinator: coordinator)
                .tag(AppTab.more)
                .tabItem {
                    Label("More", systemImage: "ellipsis.circle")
                        .accessibilityLabel("More")
                }
        }
        .stableTabBarPresentation()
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
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                coordinator.applicationDidEnterForeground()
            }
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

private extension View {
    @ViewBuilder
    func stableTabBarPresentation() -> some View {
        if #available(iOS 26.0, *) {
            tabBarMinimizeBehavior(.never)
        } else {
            self
        }
    }
}
