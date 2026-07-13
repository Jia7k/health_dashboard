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
    @State private var showsMealActions = false
    @State private var mealEditor: MealEditorRequest?

    var body: some View {
        TabView(selection: $selection) {
            TodayView(coordinator: coordinator, onLogMeal: { showsMealActions = true })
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

            MealHistoryView(
                coordinator: coordinator,
                onManualEntry: { mealEditor = MealEditorRequest(meal: nil) },
                onEdit: { mealEditor = MealEditorRequest(meal: $0) }
            )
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
        .confirmationDialog("Log meal", isPresented: $showsMealActions, titleVisibility: .visible) {
            Button("Manual Entry") {
                mealEditor = MealEditorRequest(meal: nil)
            }
            Button("Cancel", role: .cancel) {}
        }
        .sheet(item: $mealEditor) { request in
            MealEntryView(
                meal: request.meal,
                mealDate: coordinator.currentMealDate,
                onSave: saveMeal
            )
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

    private func saveMeal(_ meal: Meal) -> String? {
        do {
            try coordinator.saveMeal(meal)
            return nil
        } catch {
            return error.localizedDescription
        }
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
