import SwiftData
import SwiftUI

struct MoreView: View {
    @ObservedObject var coordinator: AppCoordinator
    @Environment(\.modelContext) private var modelContext
    @State private var sleepTargetMinutes = AppProfile.default.sleepTargetMinutes
    @State private var savedTargetMinutes: Int?
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 1) {
                    trendsBand
                    healthBand
                    sleepTargetBand
                    aboutBand
                    disclaimerBand
                }
                .padding(.bottom, 16)
            }
            .background(Color(uiColor: .systemBackground))
            .navigationTitle("More")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            .task { loadProfile() }
            .alert("Settings update failed", isPresented: showsError) {
                Button("OK", role: .cancel) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "Try again.")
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

            Button("Save sleep target") { saveProfile() }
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
        .background(Color(uiColor: .tertiarySystemBackground))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("more.about")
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
        .background(Color(uiColor: .secondarySystemBackground))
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

    private var showsError: Binding<Bool> {
        Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )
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
            sleepTargetMinutes = try store.loadProfile().sleepTargetMinutes
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func saveProfile() {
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
}

private enum MorePalette {
    static let coral = Color(red: 1.0, green: 0.45, blue: 0.38)
}
