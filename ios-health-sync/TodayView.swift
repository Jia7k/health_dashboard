import SwiftUI

struct TodayView: View {
    @ObservedObject var coordinator: AppCoordinator
    let onLogMeal: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 1) {
                    freshnessBand
                    readinessBand
                    metricsBand
                    missionsBand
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
                    .accessibilityIdentifier("today.refresh")
                }
            }
            .refreshable {
                await coordinator.refresh()
            }
        }
    }

    private var freshnessBand: some View {
        HStack(alignment: .center, spacing: 12) {
            freshnessIcon
                .frame(width: 20)
                .foregroundStyle(freshnessColor)

            VStack(alignment: .leading, spacing: 2) {
                Text(freshnessTitle)
                    .font(.subheadline.weight(.semibold))
                Text(freshnessDetail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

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
        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color(uiColor: .secondarySystemBackground))
        .accessibilityElement(children: .contain)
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
                color: .cyan
            )

            Divider()
                .frame(minHeight: 76)

            MetricColumn(
                title: "Steps",
                value: steps,
                detail: "today",
                color: .mint
            )

            Divider()
                .frame(minHeight: 76)

            MetricColumn(
                title: "Move",
                value: exercise,
                detail: "minutes",
                color: DashboardPalette.coral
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
                    isComplete: (coordinator.snapshot?.health?.steps ?? -1) >= 8_000
                )
                Divider()
                MissionRow(
                    title: "Train your rhythm",
                    status: exerciseMissionStatus,
                    systemImage: "figure.strengthtraining.traditional",
                    isComplete: exerciseMinutes.map { $0 >= 30 } ?? false
                )
                Divider()
                MissionRow(
                    title: "Restore overnight",
                    status: sleepMissionStatus,
                    systemImage: "bed.double.fill",
                    isComplete: sleepMinutes.map { $0 >= 480 } ?? false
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
        HStack(spacing: 12) {
            Rectangle()
                .fill(.cyan)
                .frame(width: 3)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 8) {
                sectionHeader("Fuel", systemImage: "fork.knife", color: .cyan)

                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("No nutrition data")
                            .font(.body.weight(.medium))
                        Text("Meals are not counted yet")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 8)

                    Button("Log meal", action: onLogMeal)
                        .buttonStyle(.borderedProminent)
                        .tint(.cyan)
                        .foregroundStyle(.black)
                        .frame(minHeight: 44)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(16)
        .background(Color(uiColor: .secondarySystemBackground))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("today.fuel")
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
        coordinator.snapshot?.sleep.score.map(String.init) ?? "No data"
    }

    private var steps: String {
        coordinator.snapshot?.health?.steps.formatted() ?? "No data"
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
        guard let steps = coordinator.snapshot?.health?.steps else { return "No data" }
        return "\(steps.formatted()) of 8,000 steps"
    }

    private var exerciseMissionStatus: String {
        exerciseMinutes.map { "\($0) of 30 minutes" } ?? "No data"
    }

    private var sleepMissionStatus: String {
        guard let minutes = sleepMinutes else { return "No data" }
        return "\(minutes / 60)h \(minutes % 60)m of 8h"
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
                .foregroundStyle(.tertiary)
                .lineLimit(2)
                .minimumScaleFactor(0.55)
        }
        .frame(maxWidth: .infinity, minHeight: 80, alignment: .topLeading)
        .padding(.horizontal, 12)
        .accessibilityElement(children: .combine)
    }
}

private struct MissionRow: View {
    let title: String
    let status: String
    let systemImage: String
    let isComplete: Bool

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: isComplete ? "checkmark.square.fill" : systemImage)
                .foregroundStyle(isComplete ? .mint : .secondary)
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
        .accessibilityElement(children: .combine)
        .accessibilityValue(isComplete ? "Complete" : "In progress")
    }
}

private enum DashboardPalette {
    static let coral = Color(red: 1, green: 0.43, blue: 0.36)
}
