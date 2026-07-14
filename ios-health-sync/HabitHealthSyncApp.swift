import SwiftUI
import SwiftData

@MainActor
struct AppLaunchDependencies {
    private static let fixtureAIPreferencesSuite = "com.local.HabitHealthSync.fixture.ai"
    private static let fixtureAIKeychainService = "com.local.HabitHealthSync.fixture.ai"

    let container: ModelContainer
    let health: any HealthDataProviding
    let nutritionHealth: any NutritionHealthProviding
    let store: any AppStoring
    let mealStore: any MealStoring
    let reconciler: MealHealthKitReconciler
    let cache: any DashboardCaching
    let photoPreprocessor: any PhotoPreprocessing
    let consentStore: AIConsentStore
    let aiSettings: AISettingsStore
    let fixtureMealPhoto: Data?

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
                if launchArguments.contains("-FixtureNutritionMeal") {
                    try mealStore.save(FixtureNutritionMeal.visualQA())
                }
                let nutritionHealth = FixtureNutritionHealthProvider(mode: nutritionMode)
                return AppLaunchDependencies(
                    container: container,
                    health: FixtureHealthRepository(mode: mode),
                    nutritionHealth: nutritionHealth,
                    store: SwiftDataAppStore(container: container),
                    mealStore: mealStore,
                    reconciler: MealHealthKitReconciler(
                        health: nutritionHealth,
                        store: mealStore
                    ),
                    cache: MemoryDashboardCache(),
                    photoPreprocessor: PhotoPreprocessor(),
                    consentStore: aiDependencies.consent,
                    aiSettings: aiDependencies.settings,
                    fixtureMealPhoto: fixtureMealPhoto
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
        return AppLaunchDependencies(
            container: container,
            health: liveHealth,
            nutritionHealth: nutritionHealth,
            store: SwiftDataAppStore(container: container),
            mealStore: mealStore,
            reconciler: MealHealthKitReconciler(
                health: nutritionHealth,
                store: mealStore
            ),
            cache: FileDashboardCache.applicationSupport(),
            photoPreprocessor: PhotoPreprocessor(),
            consentStore: aiDependencies.consent,
            aiSettings: aiDependencies.settings,
            fixtureMealPhoto: nil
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

    init() {
        let launchArguments = ProcessInfo.processInfo.arguments
        let dependencies = AppLaunchDependencies.make(launchArguments: launchArguments)
        container = dependencies.container
        photoPreprocessor = dependencies.photoPreprocessor
        fixtureMealPhoto = dependencies.fixtureMealPhoto
        _coordinator = StateObject(wrappedValue: AppCoordinator(
            health: dependencies.health,
            store: dependencies.store,
            cache: dependencies.cache,
            mealStore: dependencies.mealStore,
            nutritionHealth: dependencies.nutritionHealth,
            reconciler: dependencies.reconciler,
            launchArguments: dependencies.fixtureMealPhoto == nil
                ? launchArguments
                : launchArguments + ["-FixtureDashboard"]
        ))
        _consentStore = StateObject(wrappedValue: dependencies.consentStore)
        _aiSettings = StateObject(wrappedValue: dependencies.aiSettings)
    }

    var body: some Scene {
        WindowGroup {
            RootTabView(
                coordinator: coordinator,
                photoPreprocessor: photoPreprocessor,
                consentStore: consentStore,
                aiSettings: aiSettings,
                fixtureMealPhoto: fixtureMealPhoto
            )
        }
        .modelContainer(container)
    }
}
