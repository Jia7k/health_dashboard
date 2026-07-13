import SwiftUI

struct SleepView: View {
    @ObservedObject var coordinator: AppCoordinator
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 1) {
                    summaryBand
                    componentsBand
                    stagesBand
                    scheduleBand
                    driversBand
                    disclaimerBand
                }
                .padding(.bottom, 16)
            }
            .background(Color(uiColor: .systemBackground))
            .navigationTitle("Sleep")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
        }
    }

    private var summaryBand: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Sleep score", systemImage: "moon.stars.fill")
                .font(.headline)
                .foregroundStyle(.cyan)
            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 12) { summaryMetrics }
                } else {
                    HStack(alignment: .top, spacing: 8) { summaryMetrics }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(uiColor: .secondarySystemBackground))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sleep.summary")
    }

    @ViewBuilder
    private var summaryMetrics: some View {
        SleepMetric(title: "Sleep score", value: sleep.score.map(String.init) ?? "No data", tint: .cyan)
        SleepMetric(title: "Coverage", value: missingSleep ? "No data" : "\(sleep.coverage)%", tint: .mint)
        SleepMetric(title: "Confidence", value: missingSleep ? "No data" : sleep.confidence.label, tint: SleepPalette.coral)
    }

    private var componentsBand: some View {
        VStack(alignment: .leading, spacing: 0) {
            Label("Night detail", systemImage: "bed.double.fill")
                .font(.headline)
                .foregroundStyle(.mint)
                .padding(.bottom, 8)
            SleepDetailRow(
                title: "Duration",
                value: durationText,
                detail: "Compared with your saved sleep target"
            )
            Divider()
            SleepDetailRow(
                title: "Observed continuity",
                value: percentFraction(sleep.components.continuity.observedContinuity),
                detail: "Observed asleep time within the recorded sleep window"
            )
            Divider()
            SleepDetailRow(
                title: "Regularity",
                value: percentWhole(sleep.components.regularity.sri),
                detail: "Personal schedule consistency across recent valid nights"
            )
            Divider()
            SleepDetailRow(
                title: "Timing",
                value: minutesText(sleep.components.timing.overlapMinutes),
                detail: "Observed overlap with the configured daytime schedule window"
            )
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(uiColor: .tertiarySystemBackground))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sleep.components")
    }

    private var stagesBand: some View {
        VStack(alignment: .leading, spacing: 0) {
            Label("Sleep stages", systemImage: "chart.bar.xaxis")
                .font(.headline)
                .foregroundStyle(SleepPalette.coral)
            Text("Sleep stages are descriptive estimates")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
                .padding(.bottom, 8)
            stageRow("Core", stage: sleep.analysis.stages.current.core)
            Divider()
            stageRow("Deep", stage: sleep.analysis.stages.current.deep)
            Divider()
            stageRow("REM", stage: sleep.analysis.stages.current.rem)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(uiColor: .secondarySystemBackground))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sleep.stages")
    }

    private var scheduleBand: some View {
        VStack(alignment: .leading, spacing: 0) {
            Label("Schedule comparison", systemImage: "calendar")
                .font(.headline)
                .foregroundStyle(.cyan)
                .padding(.bottom, 8)
            scheduleWindow("7-day schedule", sleep.analysis.schedule.windows.sevenDay)
            Divider()
            scheduleWindow("28-day schedule", sleep.analysis.schedule.windows.twentyEightDay)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(uiColor: .tertiarySystemBackground))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sleep.schedule")
    }

    private var driversBand: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Neutral drivers", systemImage: "list.bullet.clipboard")
                .font(.headline)
                .foregroundStyle(.mint)
            if missingSleep || sleep.drivers.isEmpty {
                Text("No data")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(Array(sleep.drivers.enumerated()), id: \.offset) { _, driver in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(driver.title)
                            .font(.subheadline.weight(.semibold))
                        Text(driver.message)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(uiColor: .secondarySystemBackground))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sleep.drivers")
    }

    private var disclaimerBand: some View {
        Label("Wearable estimate, not a medical assessment.", systemImage: "info.circle")
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(Color(uiColor: .tertiarySystemBackground))
            .accessibilityIdentifier("sleep.disclaimer")
    }

    private var sleep: SleepScoreResult {
        if !missingSleep, let snapshot = coordinator.snapshot { return snapshot.sleep }
        return SleepScoreCalculator.compute(record: nil, history: [])
    }

    private var missingSleep: Bool {
        ProcessInfo.processInfo.arguments.contains("-FixtureNoSleep")
            || coordinator.snapshot?.health == nil
    }

    private var durationText: String {
        guard !missingSleep, let minutes = sleep.components.duration.totalMinutes else { return "No data" }
        let rounded = Int(minutes.rounded())
        return "\(rounded / 60) hr \(rounded % 60) min"
    }

    private func stageRow(_ title: String, stage: SleepCurrentStage) -> some View {
        SleepDetailRow(
            title: title,
            value: stageValue(stage),
            detail: stage.comparison ?? "No comparison data"
        )
    }

    private func scheduleWindow(_ title: String, _ window: SleepScheduleWindow) -> some View {
        let value = missingSleep || window.validNights == 0
            ? "No data"
            : "\(window.validNights) valid nights"
        let detail = "Bedtime \(variationText(window.bedtimeVariabilityMinutes)) · "
            + "wake \(variationText(window.wakeTimeVariabilityMinutes)) · "
            + "midpoint \(variationText(window.midpointVariabilityMinutes))"
        return SleepDetailRow(
            title: title,
            value: value,
            detail: missingSleep ? "No data" : detail
        )
    }

    private func variationText(_ value: Double?) -> String {
        value.map { "\(Int($0.rounded())) min" } ?? "No data"
    }

    private func stageValue(_ stage: SleepCurrentStage) -> String {
        guard !missingSleep, let minutes = stage.minutes, let percentage = stage.percentage else {
            return "No data"
        }
        return "\(Int(minutes.rounded())) min · \(Int(percentage.rounded()))%"
    }

    private func percentFraction(_ value: Double?) -> String {
        guard !missingSleep, let value else { return "No data" }
        return "\(Int((value * 100).rounded()))%"
    }

    private func percentWhole(_ value: Double?) -> String {
        guard !missingSleep, let value else { return "No data" }
        return "\(Int(value.rounded()))%"
    }

    private func minutesText(_ value: Double?) -> String {
        guard !missingSleep, let value else { return "No data" }
        return "\(Int(value.rounded())) min"
    }
}

private struct SleepMetric: View {
    let title: String
    let value: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title3.bold())
                .monospacedDigit()
                .foregroundStyle(tint)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
        .accessibilityElement(children: .contain)
    }
}

private struct SleepDetailRow: View {
    let title: String
    let value: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.subheadline.weight(.semibold))
            Text(value)
                .font(.body.weight(.medium))
                .monospacedDigit()
                .foregroundStyle(value == "No data" ? .secondary : .primary)
                .fixedSize(horizontal: false, vertical: true)
            Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: 68, alignment: .leading)
        .padding(.vertical, 6)
        .accessibilityElement(children: .contain)
    }
}

private enum SleepPalette {
    static let coral = Color(red: 1.0, green: 0.45, blue: 0.38)
}
