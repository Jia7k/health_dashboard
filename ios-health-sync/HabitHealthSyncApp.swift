import SwiftUI
import SwiftData

private actor FixtureMealAnalyzer: MealAnalyzing {
    private var failsNextRequest: Bool

    init(failFirstRequest: Bool) {
        failsNextRequest = failFirstRequest
    }

    func analyze(_ request: MealAnalysisRequest) async throws -> MealEstimate {
        if failsNextRequest {
            failsNextRequest = false
            throw MealAnalysisError.unavailable
        }
        return Self.estimate(requestID: request.requestId)
    }

    nonisolated static var mealTimestamp: Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Singapore")!
        return calendar.date(from: DateComponents(
            year: 2026,
            month: 7,
            day: 13,
            hour: 12,
            minute: 30
        ))!
    }

    nonisolated static func estimate(requestID: UUID) -> MealEstimate {
        let first = EstimatedMealItem(
            id: UUID(uuidString: "40000000-0000-4000-8000-000000000101")!,
            name: "Chicken rice",
            portionDescription: "one plate",
            nutrition: NutritionValues(
                caloriesBest: 350,
                caloriesLower: 300,
                caloriesUpper: 400,
                proteinGrams: 20,
                carbohydrateGrams: 45,
                fatGrams: 10,
                fibreGrams: 4
            ),
            assumptions: ["Skin partly eaten"]
        )
        let second = EstimatedMealItem(
            id: UUID(uuidString: "40000000-0000-4000-8000-000000000102")!,
            name: "Cucumber",
            portionDescription: "small side",
            nutrition: NutritionValues(
                caloriesBest: 150,
                caloriesLower: 100,
                caloriesUpper: 200,
                proteinGrams: 5,
                carbohydrateGrams: 20,
                fatGrams: 3,
                fibreGrams: 2
            ),
            assumptions: []
        )
        return MealEstimate(
            schemaVersion: 1,
            requestId: requestID,
            mealName: "Chicken rice",
            items: [first, second],
            nutrition: NutritionValues(
                caloriesBest: 500,
                caloriesLower: 400,
                caloriesUpper: 600,
                proteinGrams: 25,
                carbohydrateGrams: 65,
                fatGrams: 13,
                fibreGrams: 6
            ),
            confidence: .medium,
            confidenceReasons: ["Portion is visible"],
            assumptions: ["Standard preparation"],
            clarification: MealClarification(
                question: "How much rice?",
                impactDescription: "Rice changes calories most.",
                options: ["Half plate", "Standard plate"],
                selectedAnswer: nil
            ),
            warnings: ["Single photo estimate"]
        )
    }

    nonisolated static func pendingDraft(jpeg: Data) -> PendingMealDraft {
        let draftID = UUID(uuidString: "40000000-0000-4000-8000-000000000001")!
        let requestID = UUID(uuidString: "40000000-0000-4000-8000-000000000002")!
        return PendingMealDraft(
            id: draftID,
            requestId: requestID,
            mealTimestamp: mealTimestamp,
            note: "Less rice",
            sanitizedJPEG: jpeg,
            estimate: estimate(requestID: requestID),
            state: .needsReview,
            lastPublicErrorCode: nil,
            createdAt: mealTimestamp.addingTimeInterval(-60),
            updatedAt: mealTimestamp
        )
    }
}

@MainActor
struct AppLaunchDependencies {
    private static let fixtureAIPreferencesSuite = "com.local.HabitHealthSync.fixture.ai"
    private static let fixtureAIKeychainService = "com.local.HabitHealthSync.fixture.ai"

    let container: ModelContainer
    let health: any HealthDataProviding
    let nutritionHealth: any NutritionHealthProviding
    let store: any AppStoring
    let mealStore: any MealStoring
    let pendingDraftStore: any PendingMealDraftStoring
    let mealDraftConfirmation: MealDraftConfirmationService
    let reconciler: MealHealthKitReconciler
    let cache: any DashboardCaching
    let photoPreprocessor: any PhotoPreprocessing
    let consentStore: AIConsentStore
    let aiSettings: AISettingsStore
    let fixtureMealPhoto: Data?
    let fixtureMealAnalyzer: (any MealAnalyzing)?

    static func make(
        launchArguments: [String],
        liveHealth: () -> any HealthDataProviding = { HealthKitClient() }
    ) -> AppLaunchDependencies {
        TemporaryMealPhotoFile.scavengeStaleFiles()
        let fixturePhotoMode = launchArguments.contains("-FixtureMealPhoto")
        let fixtureMode = launchArguments.contains("-FixtureDashboard")
            || launchArguments.contains("-FixtureMissingActivity")
            || launchArguments.contains("-FixtureNoSleep")
            || launchArguments.contains("-FixtureNoDashboard")
            || fixturePhotoMode
        let aiDependencies = makeAIDependencies(
            launchArguments: launchArguments,
            fixtureMode: fixtureMode
        )
        let fixtureMealPhoto = fixturePhotoMode ? FixtureMealPhoto.makeJPEG() : nil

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
                let pendingDraftStore = SwiftDataPendingMealDraftStore(container: container)
                if launchArguments.contains("-FixtureNutritionMeal") {
                    try mealStore.save(FixtureNutritionMeal.visualQA())
                }
                if launchArguments.contains("-FixturePendingMealDraft"),
                   let fixtureMealPhoto {
                    try pendingDraftStore.save(
                        FixtureMealAnalyzer.pendingDraft(jpeg: fixtureMealPhoto)
                    )
                }
                let nutritionHealth = FixtureNutritionHealthProvider(mode: nutritionMode)
                return AppLaunchDependencies(
                    container: container,
                    health: FixtureHealthRepository(mode: mode),
                    nutritionHealth: nutritionHealth,
                    store: SwiftDataAppStore(container: container),
                    mealStore: mealStore,
                    pendingDraftStore: pendingDraftStore,
                    mealDraftConfirmation: MealDraftConfirmationService(container: container),
                    reconciler: MealHealthKitReconciler(
                        health: nutritionHealth,
                        store: mealStore
                    ),
                    cache: MemoryDashboardCache(),
                    photoPreprocessor: PhotoPreprocessor(),
                    consentStore: aiDependencies.consent,
                    aiSettings: aiDependencies.settings,
                    fixtureMealPhoto: fixtureMealPhoto,
                    fixtureMealAnalyzer: fixturePhotoMode
                        ? FixtureMealAnalyzer(
                            failFirstRequest: launchArguments.contains("-FixtureMealAnalysisFailOnce")
                        )
                        : nil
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
        let pendingDraftStore = SwiftDataPendingMealDraftStore(container: container)
        return AppLaunchDependencies(
            container: container,
            health: liveHealth,
            nutritionHealth: nutritionHealth,
            store: SwiftDataAppStore(container: container),
            mealStore: mealStore,
            pendingDraftStore: pendingDraftStore,
            mealDraftConfirmation: MealDraftConfirmationService(container: container),
            reconciler: MealHealthKitReconciler(
                health: nutritionHealth,
                store: mealStore
            ),
            cache: FileDashboardCache.applicationSupport(),
            photoPreprocessor: PhotoPreprocessor(),
            consentStore: aiDependencies.consent,
            aiSettings: aiDependencies.settings,
            fixtureMealPhoto: nil,
            fixtureMealAnalyzer: nil
        )
    }

    private static func makeAIDependencies(
        launchArguments: [String],
        fixtureMode: Bool
    ) -> (consent: AIConsentStore, settings: AISettingsStore) {
        let preferences: any AISettingsPreferences
        let keychain: any KeychainStoring
        let connectionTester: any MealConnectionTesting

        if fixtureMode {
            guard let defaults = UserDefaults(suiteName: fixtureAIPreferencesSuite) else {
                fatalError("Unable to create the fixture AI preferences store.")
            }
            preferences = UserDefaultsAISettingsPreferences(defaults: defaults)
            keychain = NamespacedKeychainStore(
                base: KeychainStore(),
                service: fixtureAIKeychainService
            )
            connectionTester = FixtureMealConnectionTester()
            if launchArguments.contains("-FixtureMealPhoto"),
               launchArguments.contains("-ResetFixtureStore") {
                AIConsentStore.reset(preferences: preferences)
                AISettingsStore.reset(preferences: preferences)
                do {
                    try MealAnalysisConfiguration(
                        endpoint: URL(string: "https://configuration.invalid")!,
                        keychain: keychain
                    ).deleteToken()
                } catch {
                    fatalError("Unable to reset the fixture AI token.")
                }
            }
        } else {
            preferences = UserDefaultsAISettingsPreferences()
            keychain = KeychainStore()
            connectionTester = URLSessionMealConnectionTester()
        }

        return (
            AIConsentStore(preferences: preferences),
            AISettingsStore(
                preferences: preferences,
                keychain: keychain,
                connectionTester: connectionTester
            )
        )
    }
}

@main
struct HabitHealthSyncApp: App {
    private let container: ModelContainer
    private let photoPreprocessor: any PhotoPreprocessing
    private let fixtureMealPhoto: Data?
    @StateObject private var coordinator: AppCoordinator
    @StateObject private var consentStore: AIConsentStore
    @StateObject private var aiSettings: AISettingsStore
    @StateObject private var mealDraftWorkflow: MealDraftWorkflow

    init() {
        let launchArguments = ProcessInfo.processInfo.arguments
        let dependencies = AppLaunchDependencies.make(launchArguments: launchArguments)
        container = dependencies.container
        photoPreprocessor = dependencies.photoPreprocessor
        fixtureMealPhoto = dependencies.fixtureMealPhoto
        let coordinator = AppCoordinator(
            health: dependencies.health,
            store: dependencies.store,
            cache: dependencies.cache,
            mealStore: dependencies.mealStore,
            nutritionHealth: dependencies.nutritionHealth,
            reconciler: dependencies.reconciler,
            pendingDraftStore: dependencies.pendingDraftStore,
            mealDraftConfirmation: dependencies.mealDraftConfirmation,
            launchArguments: dependencies.fixtureMealPhoto == nil
                ? launchArguments
                : launchArguments + ["-FixtureDashboard"]
        )
        let settings = dependencies.aiSettings
        let analyzer = dependencies.fixtureMealAnalyzer
        let workflow = MealDraftWorkflow(
            store: dependencies.pendingDraftStore,
            consent: dependencies.consentStore,
            analyzerFactory: {
                if let analyzer { return analyzer }
                return try settings.makeAnalyzer()
            },
            now: analyzer == nil
                ? { Date() }
                : { FixtureMealAnalyzer.mealTimestamp },
            localeIdentifier: analyzer == nil
                ? { Locale.current.identifier }
                : { "en-SG" },
            timeZoneIdentifier: analyzer == nil
                ? { TimeZone.current.identifier }
                : { "Asia/Singapore" },
            onDraftChange: { [weak coordinator] in
                coordinator?.reloadPendingMealDraft()
            }
        )
        _coordinator = StateObject(wrappedValue: coordinator)
        _consentStore = StateObject(wrappedValue: dependencies.consentStore)
        _aiSettings = StateObject(wrappedValue: settings)
        _mealDraftWorkflow = StateObject(wrappedValue: workflow)
    }

    var body: some Scene {
        WindowGroup {
            RootTabView(
                coordinator: coordinator,
                photoPreprocessor: photoPreprocessor,
                consentStore: consentStore,
                aiSettings: aiSettings,
                mealDraftWorkflow: mealDraftWorkflow,
                fixtureMealPhoto: fixtureMealPhoto
            )
        }
        .modelContainer(container)
    }
}
