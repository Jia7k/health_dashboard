import SwiftUI

struct TodayView: View {
    @ObservedObject var coordinator: AppCoordinator
    let onLogMeal: () -> Void
    let onReviewMealDraft: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 1) {
                    freshnessBand
                    readinessBand
                    metricsBand
                    missionsBand
                    if coordinator.pendingDraftRestorationIssue != nil {
                        pendingDraftRestorationBand
                    }
                    if coordinator.pendingMealDraft != nil { pendingMealDraftBand }
                    fuelBand
                }
                .padding(.bottom, 16)
            }
            .background(Color(uiColor: .systemBackground))
            .navigationTitle("Good Day Guild")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        refresh()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Refresh dashboard")
                    .accessibilityValue(coordinator.freshness.refreshAccessibilityValue)
                    .accessibilityIdentifier("today.refresh")
                }
            }
            .refreshable {
                await coordinator.refresh()
            }
        }
    }

    private var freshnessBand: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                accessibilityFreshnessContent
            } else {
                standardFreshnessContent
            }
        }
        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color(uiColor: .secondarySystemBackground))
        .accessibilityElement(children: .contain)
    }

    private var standardFreshnessContent: some View {
        HStack(alignment: .center, spacing: 12) {
            freshnessIcon
                .frame(width: 20)
                .foregroundStyle(freshnessColor)
                .accessibilityIdentifier("today.freshness.icon")

            VStack(alignment: .leading, spacing: 2) {
                Text(freshnessTitle)
                    .font(.subheadline.weight(.semibold))
                    .accessibilityIdentifier("today.freshness.title")
                Text(freshnessDetail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("today.freshness.detail")
            }

            Spacer(minLength: 8)

            retryButton
        }
    }

    private var accessibilityFreshnessContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                freshnessIcon
                    .frame(width: 44)
                    .frame(minHeight: 44)
                    .foregroundStyle(freshnessColor)
                    .accessibilityIdentifier("today.freshness.icon")
                Text(freshnessTitle)
                    .font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("today.freshness.title")
            }
            Text(freshnessDetail)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("today.freshness.detail")
            retryButton
        }
    }

    @ViewBuilder
    private var retryButton: some View {
        if case .failed = coordinator.freshness {
            Button("Retry") {
                refresh()
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)
            .frame(minHeight: 44)
            .accessibilityHint("Attempts to load the dashboard again")
        }
    }

    private var readinessBand: some View {
        HStack(spacing: 12) {
            Rectangle()
                .fill(.mint)
                .frame(width: 3)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 12) {
                sectionHeader("Readiness", systemImage: "bolt.heart.fill", color: .mint)

                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(readinessValue)
                        .font(.title.bold())
                        .monospacedDigit()
                        .foregroundStyle(.mint)
                        .lineLimit(1)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(readinessLabel)
                            .font(.headline)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(progressLabel)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(16)
        .background(Color(uiColor: .secondarySystemBackground))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("today.readiness")
    }

    private var metricsBand: some View {
        HStack(alignment: .top, spacing: 0) {
            MetricColumn(
                title: "Sleep",
                value: sleepScore,
                detail: "score / 100",
                color: .cyan,
                accessibilityValue: DashboardMetricAccessibility.sleep(score: sleepScoreValue),
                valueIdentifier: "today.metric.sleep.value"
            )

            Divider()
                .frame(minHeight: 76)

            MetricColumn(
                title: "Steps",
                value: steps,
                detail: "today",
                color: .mint,
                accessibilityValue: DashboardMetricAccessibility.steps(count: stepsCount),
                valueIdentifier: "today.metric.steps.value"
            )

            Divider()
                .frame(minHeight: 76)

            MetricColumn(
                title: "Move",
                value: exercise,
                detail: "minutes",
                color: DashboardPalette.coral,
                accessibilityValue: DashboardMetricAccessibility.move(minutes: exerciseMinutes),
                valueIdentifier: "today.metric.move.value"
            )
        }
        .frame(maxWidth: .infinity, minHeight: 108, alignment: .top)
        .padding(.vertical, 14)
        .background(Color(uiColor: .tertiarySystemBackground))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("today.metrics")
    }

    private var missionsBand: some View {
        HStack(spacing: 12) {
            Rectangle()
                .fill(DashboardPalette.coral)
                .frame(width: 3)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 0) {
                sectionHeader(
                    "Daily missions",
                    systemImage: "flag.checkered",
                    color: DashboardPalette.coral
                )
                .padding(.bottom, 8)

                MissionRow(
                    title: "Move with purpose",
                    status: stepsMissionStatus,
                    systemImage: "figure.walk",
                    state: missionState(value: stepsCount, target: 8_000),
                    identifier: "today.mission.steps"
                )
                Divider()
                MissionRow(
                    title: "Train your rhythm",
                    status: exerciseMissionStatus,
                    systemImage: "figure.strengthtraining.traditional",
                    state: missionState(value: exerciseMinutes, target: 30),
                    identifier: "today.mission.exercise"
                )
                Divider()
                MissionRow(
                    title: "Restore overnight",
                    status: sleepMissionStatus,
                    systemImage: "bed.double.fill",
                    state: missionState(value: sleepMinutes, target: 480),
                    identifier: "today.mission.sleep"
                )
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(16)
        .background(Color(uiColor: .secondarySystemBackground))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("today.missions")
    }

    private var fuelBand: some View {
        FuelView(
            nutrition: coordinator.dailyNutrition,
            meals: coordinator.meals,
            mealDate: coordinator.currentMealDate,
            onLogMeal: onLogMeal
        )
    }

    private var pendingMealDraftBand: some View {
        Button(action: onReviewMealDraft) {
            HStack(spacing: 12) {
                Image(systemName: "doc.text.magnifyingglass")
                    .frame(width: 44, height: 44)
                    .foregroundStyle(.yellow)
                VStack(alignment: .leading, spacing: 3) {
                    Text(pendingDraftTitle)
                        .font(.subheadline.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Estimated values remain outside Fuel until confirmation.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color(uiColor: .tertiarySystemBackground))
        .accessibilityLabel(pendingDraftTitle)
        .accessibilityHint("Opens the pending estimated meal draft")
        .accessibilityIdentifier("today.pendingMealDraft")
    }

    private var pendingDraftRestorationBand: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch coordinator.pendingDraftRestorationIssue {
            case .storageUnavailable:
                Label("Meal draft storage is temporarily unavailable.", systemImage: "externaldrive.badge.exclamationmark")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.yellow)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    coordinator.reloadPendingMealDraft()
                } label: {
                    Label("Retry Meal Draft", systemImage: "arrow.clockwise")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
            case .corruptDraftDiscarded:
                Label("A damaged meal draft was discarded before it could be analyzed.", systemImage: "trash.slash")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.yellow)
                    .fixedSize(horizontal: false, vertical: true)
            case nil:
                EmptyView()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(uiColor: .secondarySystemBackground))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("today.pendingDraftRestoration")
    }

    private var pendingDraftTitle: String {
        coordinator.pendingMealDraft?.state == .needsReview
            ? "Meal draft waiting for review"
            : "Meal draft waiting to retry"
    }

    private func sectionHeader(_ title: String, systemImage: String, color: Color) -> some View {
        Label(title, systemImage: systemImage)
            .font(.headline)
            .foregroundStyle(color)
    }

    @ViewBuilder
    private var freshnessIcon: some View {
        switch coordinator.freshness {
        case .loading:
            ProgressView()
        case .cached:
            Image(systemName: "internaldrive.fill")
        case .fresh:
            Image(systemName: "checkmark.circle.fill")
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill")
        }
    }

    private var freshnessColor: Color {
        switch coordinator.freshness {
        case .loading, .cached:
            return .cyan
        case .fresh:
            return .mint
        case .failed:
            return DashboardPalette.coral
        }
    }

    private var freshnessTitle: String {
        switch coordinator.freshness {
        case .loading:
            return "Preparing today's command"
        case .cached:
            return "Showing saved dashboard"
        case .fresh:
            return "Dashboard is current"
        case .failed:
            return "Refresh failed"
        }
    }

    private var freshnessDetail: String {
        switch coordinator.freshness {
        case .loading:
            return "Loading health and mission data"
        case .cached:
            return "Refreshing when health data is available"
        case .fresh:
            return "Updated from your local health data"
        case .failed:
            return coordinator.errorMessage ?? "Try again to update this dashboard"
        }
    }

    private var readinessValue: String {
        coordinator.snapshot?.recovery?.score.map { String(Int($0.rounded())) } ?? "No data"
    }

    private var readinessLabel: String {
        guard let recovery = coordinator.snapshot?.recovery else { return "Personal baseline" }
        if recovery.status == .calibrating {
            return "Calibrating personal baseline"
        }
        return recovery.confidence.label ?? "Personal baseline"
    }

    private var progressLabel: String {
        guard let progress = coordinator.snapshot?.progress else {
            return "Level and rank unavailable"
        }
        return "Level \(progress.level) · \(progress.rank)"
    }

    private var sleepScore: String {
        sleepScoreValue.map(String.init) ?? "No data"
    }

    private var sleepScoreValue: Int? {
        coordinator.snapshot?.sleep.score
    }

    private var steps: String {
        stepsCount?.formatted() ?? "No data"
    }

    private var stepsCount: Int? {
        guard let health = coordinator.snapshot?.health, health.stepsObserved else {
            return nil
        }
        return health.steps
    }

    private var exerciseMinutes: Int? {
        guard let health = coordinator.snapshot?.health, health.exerciseMinutesObserved else {
            return nil
        }
        return health.exerciseMinutes
    }

    private var exercise: String {
        exerciseMinutes.map(String.init) ?? "No data"
    }

    private var sleepMinutes: Int? {
        coordinator.snapshot?.health?.mainSleepMinutes
            ?? coordinator.snapshot?.sleep.components.duration.minutes.map { Int($0.rounded()) }
    }

    private var stepsMissionStatus: String {
        guard let steps = stepsCount else { return "No data" }
        return "\(steps.formatted()) of 8,000 steps"
    }

    private var exerciseMissionStatus: String {
        exerciseMinutes.map { "\($0) of 30 minutes" } ?? "No data"
    }

    private var sleepMissionStatus: String {
        guard let minutes = sleepMinutes else { return "No data" }
        return "\(minutes / 60)h \(minutes % 60)m of 8h"
    }

    private func missionState(value: Int?, target: Int) -> MissionState {
        guard let value else { return .unavailable }
        return value >= target ? .complete : .inProgress
    }

    private func refresh() {
        Task {
            await coordinator.refresh()
        }
    }
}

private struct MetricColumn: View {
    let title: String
    let value: String
    let detail: String
    let color: Color
    let accessibilityValue: String
    let valueIdentifier: String

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.45)
            Text(value)
                .font(.title3.bold())
                .monospacedDigit()
                .foregroundStyle(color)
                .lineLimit(2)
                .minimumScaleFactor(0.45)
            Text(detail)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .minimumScaleFactor(0.55)
        }
        .frame(maxWidth: .infinity, minHeight: 80, alignment: .topLeading)
        .padding(.horizontal, 12)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(accessibilityValue)
        .accessibilityIdentifier(valueIdentifier)
    }
}

enum DashboardMetricAccessibility {
    static func sleep(score: Int?) -> String {
        guard let score else { return "No data" }
        return "\(score), score out of 100"
    }

    static func steps(count: Int?) -> String {
        guard let count else { return "No data" }
        return count == 1 ? "1 step today" : "\(count.formatted()) steps today"
    }

    static func move(minutes: Int?) -> String {
        guard let minutes else { return "No data" }
        return minutes == 1 ? "1 minute" : "\(minutes) minutes"
    }
}

enum MissionState: Equatable {
    case complete
    case inProgress
    case unavailable

    var accessibilityValue: String {
        switch self {
        case .complete:
            return "Complete"
        case .inProgress:
            return "In progress"
        case .unavailable:
            return "No data"
        }
    }
}

private struct MissionRow: View {
    let title: String
    let status: String
    let systemImage: String
    let state: MissionState
    let identifier: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: state == .complete ? "checkmark.square.fill" : systemImage)
                .foregroundStyle(state == .complete ? .mint : .secondary)
                .frame(width: 24)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.body.weight(.medium))
                Text(status)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)
        }
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title), \(status)")
        .accessibilityValue(state.accessibilityValue)
        .accessibilityIdentifier(identifier)
    }
}

private enum DashboardPalette {
    static let coral = Color(red: 1, green: 0.43, blue: 0.36)
}
