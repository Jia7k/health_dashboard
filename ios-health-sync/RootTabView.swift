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
    let photoPreprocessor: any PhotoPreprocessing
    @ObservedObject var consentStore: AIConsentStore
    @ObservedObject var aiSettings: AISettingsStore
    let fixtureMealPhoto: Data?
    @Environment(\.scenePhase) private var scenePhase
    @State private var selection: AppTab = .today
    @State private var showsMealActions = false
    @State private var mealEditor: MealEditorRequest?
    @State private var mealCapture: MealCaptureRequest?
    @State private var opensManualEntryAfterCapture = false

    init(coordinator: AppCoordinator) {
        let preferences = UserDefaultsAISettingsPreferences()
        self.init(
            coordinator: coordinator,
            photoPreprocessor: PhotoPreprocessor(),
            consentStore: AIConsentStore(preferences: preferences),
            aiSettings: AISettingsStore(preferences: preferences),
            fixtureMealPhoto: nil
        )
    }

    init(
        coordinator: AppCoordinator,
        photoPreprocessor: any PhotoPreprocessing,
        consentStore: AIConsentStore,
        aiSettings: AISettingsStore,
        fixtureMealPhoto: Data?
    ) {
        _coordinator = ObservedObject(wrappedValue: coordinator)
        self.photoPreprocessor = photoPreprocessor
        _consentStore = ObservedObject(wrappedValue: consentStore)
        _aiSettings = ObservedObject(wrappedValue: aiSettings)
        self.fixtureMealPhoto = fixtureMealPhoto
    }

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
                onTakePhoto: { openCapture(.camera) },
                onChoosePhoto: { openCapture(.library) },
                onUseTestPhoto: fixtureMealPhoto == nil ? nil : { openCapture(.fixture) },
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

            MoreView(
                coordinator: coordinator,
                aiSettings: aiSettings,
                consentStore: consentStore
            )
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
            Button("Take Photo") { openCapture(.camera) }
            Button("Choose Photo") { openCapture(.library) }
            if fixtureMealPhoto != nil {
                Button("Use test photo") { openCapture(.fixture) }
            }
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
        .sheet(item: $mealCapture, onDismiss: openQueuedManualEntry) { request in
            MealCaptureView(
                initialSource: request.source,
                preprocessor: photoPreprocessor,
                fixtureJPEG: fixtureMealPhoto,
                consent: consentStore,
                onManualEntry: {
                    opensManualEntryAfterCapture = true
                    mealCapture = nil
                },
                onClose: { mealCapture = nil }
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

    private func openCapture(_ source: MealPhotoSourceChoice) {
        mealCapture = MealCaptureRequest(source: source)
    }

    private func openQueuedManualEntry() {
        guard opensManualEntryAfterCapture else { return }
        opensManualEntryAfterCapture = false
        mealEditor = MealEditorRequest(meal: nil)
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
