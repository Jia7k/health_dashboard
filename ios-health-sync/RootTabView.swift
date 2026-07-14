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
    @ObservedObject var mealDraftWorkflow: MealDraftWorkflow
    let fixtureMealPhoto: Data?
    @Environment(\.scenePhase) private var scenePhase
    @State private var selection: AppTab = .today
    @State private var showsMealActions = false
    @State private var mealEditor: MealEditorRequest?
    @State private var mealCapture: MealCaptureRequest?
    @State private var opensManualEntryAfterCapture = false
    @State private var showsMealReview = false
    @State private var showsReviewCloseOptions = false
    @State private var replacementSource: MealPhotoSourceChoice?
    @State private var showsReplacementOptions = false

    init(coordinator: AppCoordinator) {
        let preferences = UserDefaultsAISettingsPreferences()
        let consent = AIConsentStore(preferences: preferences)
        let settings = AISettingsStore(preferences: preferences)
        let draftStore = VolatilePendingMealDraftStore()
        self.init(
            coordinator: coordinator,
            photoPreprocessor: PhotoPreprocessor(),
            consentStore: consent,
            aiSettings: settings,
            mealDraftWorkflow: MealDraftWorkflow(
                store: draftStore,
                consent: consent,
                analyzerFactory: { try settings.makeAnalyzer() }
            ),
            fixtureMealPhoto: nil
        )
    }

    init(
        coordinator: AppCoordinator,
        photoPreprocessor: any PhotoPreprocessing,
        consentStore: AIConsentStore,
        aiSettings: AISettingsStore,
        mealDraftWorkflow: MealDraftWorkflow,
        fixtureMealPhoto: Data?
    ) {
        _coordinator = ObservedObject(wrappedValue: coordinator)
        self.photoPreprocessor = photoPreprocessor
        _consentStore = ObservedObject(wrappedValue: consentStore)
        _aiSettings = ObservedObject(wrappedValue: aiSettings)
        _mealDraftWorkflow = ObservedObject(wrappedValue: mealDraftWorkflow)
        self.fixtureMealPhoto = fixtureMealPhoto
    }

    var body: some View {
        TabView(selection: $selection) {
            TodayView(
                coordinator: coordinator,
                onLogMeal: { showsMealActions = true },
                onReviewMealDraft: openPendingDraft
            )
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
        .confirmationDialog(
            "A meal draft already exists",
            isPresented: $showsReplacementOptions,
            titleVisibility: .visible
        ) {
            Button("Review Draft") {
                replacementSource = nil
                openPendingDraft()
            }
            Button("Discard and Replace", role: .destructive) {
                let source = replacementSource
                replacementSource = nil
                Task {
                    try? await mealDraftWorkflow.discardDraft()
                    coordinator.reloadPendingMealDraft()
                    if let source { mealCapture = MealCaptureRequest(source: source) }
                }
            }
            Button("Cancel", role: .cancel) { replacementSource = nil }
        } message: {
            Text("Only one sanitized-photo draft can be kept at a time.")
        }
        .confirmationDialog(
            "Close meal review?",
            isPresented: $showsReviewCloseOptions,
            titleVisibility: .visible
        ) {
            Button("Keep Draft") { showsMealReview = false }
            Button("Discard Draft", role: .destructive) {
                Task {
                    try? await mealDraftWorkflow.discardDraft()
                    coordinator.reloadPendingMealDraft()
                    showsMealReview = false
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Keeping the draft preserves the sanitized photo for later review.")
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
                workflow: mealDraftWorkflow,
                onManualEntry: {
                    opensManualEntryAfterCapture = true
                    mealCapture = nil
                },
                onOpenSettings: {
                    mealCapture = nil
                    selection = .more
                },
                onNeedsReview: presentMealReview,
                onClose: { mealCapture = nil }
            )
        }
        .fullScreenCover(isPresented: $showsMealReview) {
            if let draft = coordinator.pendingMealDraft,
               draft.state == .needsReview,
               draft.estimate != nil {
                MealReviewView(
                    draft: draft,
                    onConfirm: confirmMealDraft,
                    onCancel: { showsReviewCloseOptions = true },
                    onManualEntry: {
                        showsMealReview = false
                        mealEditor = MealEditorRequest(meal: nil)
                    }
                )
            }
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
        coordinator.reloadPendingMealDraft()
        if coordinator.pendingMealDraft != nil {
            replacementSource = source
            showsReplacementOptions = true
        } else {
            mealCapture = MealCaptureRequest(source: source)
        }
    }

    private func openQueuedManualEntry() {
        guard opensManualEntryAfterCapture else { return }
        opensManualEntryAfterCapture = false
        mealEditor = MealEditorRequest(meal: nil)
    }

    private func openPendingDraft() {
        coordinator.reloadPendingMealDraft()
        guard let draft = coordinator.pendingMealDraft else { return }
        if draft.state == .needsReview, draft.estimate != nil {
            showsMealReview = true
        } else {
            mealCapture = MealCaptureRequest(source: .pending)
        }
    }

    private func presentMealReview() {
        coordinator.reloadPendingMealDraft()
        mealCapture = nil
        DispatchQueue.main.async { showsMealReview = true }
    }

    private func confirmMealDraft(_ estimate: MealEstimate, timestamp: Date) -> String? {
        do {
            try coordinator.confirmMealDraft(
                reviewedEstimate: estimate,
                mealTimestamp: timestamp
            )
            mealDraftWorkflow.clearAfterConfirmation()
            showsMealReview = false
            return nil
        } catch {
            return error.localizedDescription
        }
    }
}

@MainActor
private final class VolatilePendingMealDraftStore: PendingMealDraftStoring {
    private var draft: PendingMealDraft?

    func load() throws -> PendingMealDraft? { draft }

    func save(_ draft: PendingMealDraft) throws {
        try PendingMealDraftValidator.validate(draft)
        self.draft = draft
    }

    func delete() throws {
        draft = nil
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
