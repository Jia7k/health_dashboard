import SwiftData
import SwiftUI

struct MoreView: View {
    @ObservedObject var coordinator: AppCoordinator
    @ObservedObject var aiSettings: AISettingsStore
    @ObservedObject var consentStore: AIConsentStore
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var sleepTargetMinutes = AppProfile.default.sleepTargetMinutes
    @State private var savedTargetMinutes: Int?
    @State private var calorieGoalText = ""
    @State private var calorieGoalSettings = CalorieGoalSettings()
    @State private var isUpdatingCalorieGoalProgrammatically = false
    @State private var errorMessage: String?
    @FocusState private var isCalorieGoalFocused: Bool

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 1) {
                    trendsBand
                    healthBand
                    sleepTargetBand
                    calorieGoalBand
                    aiMealPhotoBand
                    aboutBand
                    disclaimerBand
                }
                .padding(.bottom, 16)
            }
            .background(Color(uiColor: .systemBackground))
            .navigationTitle("More")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { isCalorieGoalFocused = false }
                }
            }
            .task { loadProfile() }
            .alert("Settings update failed", isPresented: showsError) {
                Button("OK", role: .cancel) {
                    errorMessage = nil
                    calorieGoalSettings.dismissError()
                }
            } message: {
                Text(displayedErrorMessage ?? "Try again.")
            }
        }
    }

    private var trendsBand: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Trends", systemImage: "chart.line.uptrend.xyaxis")
                .font(.headline)
                .foregroundStyle(.cyan)
            if let snapshot = coordinator.snapshot {
                settingsRow("Guild progress", value: "Level \(snapshot.progress.level) · \(snapshot.progress.totalXP) XP")
                settingsRow("Sleep coverage", value: "\(snapshot.sleep.coverage)%")
                settingsRow("Recovery", value: recoverySummary(snapshot))
            } else {
                Text("No data")
                    .foregroundStyle(.secondary)
            }
            settingsRow("Meal sync", value: mealSyncSummary)
                .accessibilityIdentifier("more.mealSync")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(uiColor: .secondarySystemBackground))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("more.trends")
    }

    private var healthBand: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Health access", systemImage: "heart.text.square.fill")
                .font(.headline)
                .foregroundStyle(.mint)
            Text("Refresh permission status and local dashboard data.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                Task { await coordinator.refresh() }
            } label: {
                Label("Refresh Health permissions and data", systemImage: "arrow.clockwise")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .tint(.mint)
            .foregroundStyle(.black)
            .accessibilityHint("Requests Health access when needed and updates the dashboard")
            Text(freshnessText)
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("more.freshness")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(uiColor: .tertiarySystemBackground))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("more.health")
    }

    private var sleepTargetBand: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Sleep target", systemImage: "target")
                .font(.headline)
                .foregroundStyle(MorePalette.coral)
            HStack(spacing: 12) {
                Button {
                    sleepTargetMinutes = max(420, sleepTargetMinutes - 15)
                    savedTargetMinutes = nil
                } label: {
                    Image(systemName: "minus")
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.bordered)
                .disabled(sleepTargetMinutes == 420)
                .accessibilityLabel("Decrease sleep target")

                Text(targetDisplay)
                    .font(.title3.bold())
                    .monospacedDigit()
                    .frame(maxWidth: .infinity)
                    .fixedSize(horizontal: false, vertical: true)

                Button {
                    sleepTargetMinutes = min(540, sleepTargetMinutes + 15)
                    savedTargetMinutes = nil
                } label: {
                    Image(systemName: "plus")
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.bordered)
                .disabled(sleepTargetMinutes == 540)
                .accessibilityLabel("Increase sleep target")
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Sleep target")
            .accessibilityValue(targetAccessibilityValue)
            .accessibilityIdentifier("more.sleepTarget")

            Button("Save sleep target") { saveSleepTarget() }
                .buttonStyle(.bordered)
                .frame(maxWidth: .infinity, minHeight: 44)
            if savedTargetMinutes == sleepTargetMinutes {
                Label("Sleep target saved", systemImage: "checkmark.circle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.mint)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(uiColor: .secondarySystemBackground))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("more.profile")
    }

    private var calorieGoalBand: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Fuel target", systemImage: "flame.fill")
                .font(.headline)
                .foregroundStyle(.orange)
            Text("A display target you choose, not a recommendation.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 6) {
                Text("Daily calorie goal")
                    .font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("more.calorieGoal.label")
                TextField("500-10,000 kcal", text: $calorieGoalText)
                    .keyboardType(.numberPad)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .focused($isCalorieGoalFocused)
                    .accessibilityLabel("Daily calorie goal")
                    .accessibilityIdentifier("more.calorieGoal.field")
                    .onChange(of: calorieGoalText) { _, _ in
                        if isUpdatingCalorieGoalProgrammatically {
                            isUpdatingCalorieGoalProgrammatically = false
                        } else {
                            calorieGoalSettings.clearStatus()
                        }
                    }
                Text("Whole number from 500 to 10,000 kcal.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let validationMessage = calorieGoalValidationMessage {
                Label(validationMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(MorePalette.coral)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("more.calorieGoal.validation")
            }

            calorieGoalActions

            if let status = calorieGoalSettings.status {
                Label(status, systemImage: "checkmark.circle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.mint)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("more.calorieGoal.status")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(uiColor: .tertiarySystemBackground))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("more.calorieGoal")
    }

    @ViewBuilder
    private var calorieGoalActions: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(spacing: 8) {
                calorieGoalSaveButton
                calorieGoalClearButton
            }
        } else {
            HStack(spacing: 12) {
                calorieGoalSaveButton
                calorieGoalClearButton
            }
        }
    }

    private var calorieGoalSaveButton: some View {
        Button(action: saveCalorieGoal) {
            Label("Save", systemImage: "checkmark")
                .frame(minHeight: 44)
        }
        .buttonStyle(.borderedProminent)
        .tint(.orange)
        .foregroundStyle(.black)
        .disabled(calorieGoalValidationMessage != nil)
        .accessibilityIdentifier("more.calorieGoal.save")
    }

    private var calorieGoalClearButton: some View {
        Button(action: clearCalorieGoal) {
            Label("Clear", systemImage: "xmark")
                .frame(minHeight: 44)
        }
        .buttonStyle(.bordered)
        .accessibilityIdentifier("more.calorieGoal.clear")
    }

    private var aboutBand: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("About", systemImage: "info.circle")
                .font(.headline)
                .foregroundStyle(.cyan)
            settingsRow("App version", value: appVersion)
            settingsRow("Data freshness", value: freshnessText)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(uiColor: .secondarySystemBackground))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("more.about")
    }

    private var aiMealPhotoBand: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("AI meal photos", systemImage: "camera.metering.matrix")
                .font(.headline)
                .foregroundStyle(.mint)
            settingsRow(
                "Consent",
                value: consentStore.hasCurrentConsent ? "Granted" : "Not granted"
            )
            settingsRow(
                "Connection setup",
                value: aiConnectionSummary
            )
            NavigationLink {
                AISettingsView(settings: aiSettings, consent: consentStore)
            } label: {
                Label("AI meal photo settings", systemImage: "chevron.right")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("more.aiMealPhotos.open")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(uiColor: .secondarySystemBackground))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("more.aiMealPhotos")
    }

    private var disclaimerBand: some View {
        Label(
            "For general wellness only. This app does not diagnose medical conditions.",
            systemImage: "cross.case"
        )
        .font(.caption)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(uiColor: .tertiarySystemBackground))
        .accessibilityIdentifier("more.disclaimer")
    }

    private var store: SwiftDataAppStore {
        SwiftDataAppStore(container: modelContext.container)
    }

    private var targetDisplay: String {
        "\(sleepTargetMinutes / 60) hr \(sleepTargetMinutes % 60) min"
    }

    private var targetAccessibilityValue: String {
        "\(sleepTargetMinutes / 60) hours \(sleepTargetMinutes % 60) minutes"
    }

    private var freshnessText: String {
        switch coordinator.freshness {
        case .loading: return "Refresh in progress"
        case .cached: return "Showing saved dashboard"
        case .fresh: return "Dashboard is current"
        case .failed: return "Refresh failed"
        }
    }

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    }

    private var mealSyncSummary: String {
        let failed = coordinator.meals.filter { $0.status == .healthKitFailed }.count
            + coordinator.pendingMealDeletions.filter { $0.lastHealthKitError != nil }.count
        let pending = coordinator.meals.filter {
            $0.status == .confirmed && $0.lastReconciledRevision != $0.revision
        }.count + coordinator.pendingMealDeletions.filter { $0.lastHealthKitError == nil }.count
        if failed > 0 { return "\(failed) failed" }
        if pending > 0 { return "\(pending) pending" }
        return coordinator.meals.isEmpty ? "No meals" : "Current"
    }

    private var aiConnectionSummary: String {
        switch (aiSettings.endpoint != nil, aiSettings.hasStoredToken) {
        case (true, true): return "Endpoint and token stored"
        case (true, false): return "Token needed"
        case (false, true): return "Endpoint needed"
        case (false, false): return "Not configured"
        }
    }

    private var calorieGoalValidationMessage: String? {
        switch CalorieGoalInput.parse(calorieGoalText) {
        case .success:
            return nil
        case .failure:
            return "Enter a whole number from 500 to 10,000 kcal."
        }
    }

    private var showsError: Binding<Bool> {
        Binding(
            get: { displayedErrorMessage != nil },
            set: { isPresented in
                guard !isPresented else { return }
                errorMessage = nil
                calorieGoalSettings.dismissError()
            }
        )
    }

    private var displayedErrorMessage: String? {
        calorieGoalSettings.errorMessage ?? errorMessage
    }

    private func settingsRow(_ title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.subheadline.weight(.medium))
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func recoverySummary(_ snapshot: DashboardSnapshot) -> String {
        guard let recovery = snapshot.recovery else { return "No data" }
        if recovery.status == .calibrating {
            return "Calibrating personal baseline"
        }
        return recovery.score.map { "\(Int($0.rounded())) readiness" } ?? "No data"
    }

    private func loadProfile() {
        do {
            let profile = try store.loadProfile()
            sleepTargetMinutes = profile.sleepTargetMinutes
            calorieGoalText = profile.dailyCalorieGoal.map(String.init) ?? ""
            calorieGoalSettings.clearStatus()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func saveSleepTarget() {
        do {
            var profile = try store.loadProfile()
            profile.sleepTargetMinutes = sleepTargetMinutes
            profile.updatedAt = Date()
            try store.saveProfile(profile)
            savedTargetMinutes = sleepTargetMinutes
            Task { await coordinator.refresh() }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func saveCalorieGoal() {
        guard case let .success(goal) = CalorieGoalInput.parse(calorieGoalText) else { return }
        persistCalorieGoal(goal)
    }

    private func clearCalorieGoal() {
        persistCalorieGoal(nil)
    }

    private func persistCalorieGoal(_ goal: Int?) {
        guard calorieGoalSettings.persist(goal: goal, store: store) else { return }
        let updatedText = goal.map(String.init) ?? ""
        if calorieGoalText != updatedText {
            isUpdatingCalorieGoalProgrammatically = true
            calorieGoalText = updatedText
        }
        coordinator.reloadLocalNutrition()
    }
}

@MainActor
struct CalorieGoalSettings {
    private(set) var status: String?
    private(set) var errorMessage: String?

    mutating func persist(
        goal: Int?,
        store: any AppStoring,
        now: () -> Date = { Date() }
    ) -> Bool {
        status = nil
        errorMessage = nil
        do {
            var profile = try store.loadProfile()
            profile.dailyCalorieGoal = goal
            profile.updatedAt = now()
            try store.saveProfile(profile)
            status = goal == nil ? "Fuel target cleared" : "Fuel target saved"
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    mutating func clearStatus() {
        status = nil
    }

    mutating func dismissError() {
        errorMessage = nil
    }
}

enum CalorieGoalInput {
    enum ValidationError: Error, Equatable {
        case invalid
    }

    static func parse(_ text: String) -> Result<Int?, ValidationError> {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .success(nil) }
        guard
            trimmed.unicodeScalars.allSatisfy({ CharacterSet.decimalDigits.contains($0) }),
            let goal = Int(trimmed),
            (500...10_000).contains(goal)
        else {
            return .failure(.invalid)
        }
        return .success(goal)
    }
}

private enum MorePalette {
    static let coral = Color(red: 1.0, green: 0.45, blue: 0.38)
}
