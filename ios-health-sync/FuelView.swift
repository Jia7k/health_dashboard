import Foundation
import SwiftUI

struct FuelView: View {
    let nutrition: DailyNutrition
    let meals: [Meal]
    let mealDate: String
    let onLogMeal: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Rectangle()
                .fill(.cyan)
                .frame(width: 3)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 12) {
                Label("Fuel", systemImage: "fork.knife")
                    .font(.headline)
                    .foregroundStyle(.cyan)

                calorieAndActionContent
                macroContent

                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        provenanceLabel
                        syncLabel
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        provenanceLabel
                        syncLabel
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(16)
        .background(Color(uiColor: .secondarySystemBackground))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("today.fuel")
    }

    @ViewBuilder
    private var calorieAndActionContent: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 12) {
                calorieSummary
                logMealButton
            }
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 16) {
                    calorieSummary
                    Spacer(minLength: 8)
                    logMealButton
                }
                VStack(alignment: .leading, spacing: 12) {
                    calorieSummary
                    logMealButton
                }
            }
        }
    }

    private var calorieSummary: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(nutrition.values.caloriesBest) kcal")
                .font(.title2.bold())
                .monospacedDigit()
                .foregroundStyle(.cyan)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("fuel.calories")
            Text("\(nutrition.values.caloriesLower)-\(nutrition.values.caloriesUpper) estimated range")
                .font(.subheadline.weight(.medium))
                .monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("fuel.range")
            if let goalPresentation = FuelGoalPresentation(nutrition: nutrition) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(goalPresentation.text)
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                        .fixedSize(horizontal: false, vertical: true)
                    ProgressView(value: goalPresentation.progress)
                        .tint(.orange)
                        .accessibilityLabel("Fuel target progress")
                        .accessibilityValue(goalPresentation.accessibilityValue)
                        .accessibilityIdentifier("fuel.goalProgress")
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var logMealButton: some View {
        Button(action: onLogMeal) {
            logMealButtonLabel
        }
        .buttonStyle(.borderedProminent)
        .tint(.cyan)
        .foregroundStyle(.black)
    }

    @ViewBuilder
    private var logMealButtonLabel: some View {
        if dynamicTypeSize.isAccessibilitySize {
            Label("Log meal", systemImage: "plus.circle.fill")
                .frame(maxWidth: .infinity, minHeight: 44)
        } else {
            Label("Log meal", systemImage: "plus.circle.fill")
                .frame(minHeight: 44)
        }
    }

    @ViewBuilder
    private var macroContent: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(spacing: 8) {
                macroRow("Protein", value: nutrition.values.proteinGrams, color: .mint)
                macroRow("Carbs", value: nutrition.values.carbohydrateGrams, color: .cyan)
                macroRow("Fat", value: nutrition.values.fatGrams, color: FuelPalette.coral)
                macroRow("Fibre", value: nutrition.values.fibreGrams, color: .mint)
            }
        } else {
            HStack(alignment: .top, spacing: 8) {
                macroMetric("Protein", value: nutrition.values.proteinGrams, color: .mint)
                macroMetric("Carbs", value: nutrition.values.carbohydrateGrams, color: .cyan)
                macroMetric("Fat", value: nutrition.values.fatGrams, color: FuelPalette.coral)
                macroMetric("Fibre", value: nutrition.values.fibreGrams, color: .mint)
            }
        }
    }

    private func macroMetric(_ title: String, value: Double, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("\(formatted(value)) g")
                .font(.subheadline.bold())
                .monospacedDigit()
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func macroRow(_ title: String, value: Double, color: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title)
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text("\(formatted(value)) g")
                .fontWeight(.bold)
                .monospacedDigit()
                .foregroundStyle(color)
        }
        .frame(maxWidth: .infinity, minHeight: 44)
        .accessibilityElement(children: .combine)
    }

    private var provenanceLabel: some View {
        Label(provenanceText, systemImage: "cross.case.fill")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("fuel.provenance")
    }

    private var syncLabel: some View {
        Label(syncText, systemImage: syncSystemImage)
            .font(.caption.weight(.semibold))
            .foregroundStyle(syncColor)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("fuel.sync")
    }

    private var provenanceText: String {
        switch nutrition.provenance {
        case .healthKit: return "Health"
        case .healthKitPlusPending: return "Health + pending"
        case .appMeals: return "App meals"
        }
    }

    private var currentMeals: [Meal] {
        meals.filter { $0.mealDate == mealDate }
    }

    private var failedCount: Int {
        currentMeals.filter { $0.status == .healthKitFailed }.count
    }

    private var pendingCount: Int {
        currentMeals.filter {
            $0.status == .confirmed && $0.lastReconciledRevision != $0.revision
        }.count
    }

    private var syncText: String {
        if failedCount > 0 {
            return failedCount == 1 ? "1 meal failed Health sync" : "\(failedCount) meals failed Health sync"
        }
        if pendingCount > 0 {
            return pendingCount == 1 ? "1 meal pending Health sync" : "\(pendingCount) meals pending Health sync"
        }
        return currentMeals.isEmpty ? "No meals logged" : "All meals synced"
    }

    private var syncSystemImage: String {
        if failedCount > 0 { return "exclamationmark.triangle.fill" }
        if pendingCount > 0 { return "arrow.trianglehead.2.clockwise.rotate.90" }
        return currentMeals.isEmpty ? "tray" : "checkmark.circle.fill"
    }

    private var syncColor: Color {
        if failedCount > 0 { return FuelPalette.coral }
        if pendingCount > 0 { return .cyan }
        return currentMeals.isEmpty ? .secondary : .mint
    }

    private func formatted(_ value: Double) -> String {
        value.rounded() == value ? String(Int(value)) : String(format: "%.1f", value)
    }
}

struct FuelGoalPresentation: Equatable {
    let current: Int
    let goal: Int

    init?(nutrition: DailyNutrition) {
        guard let goal = nutrition.goal, goal > 0 else { return nil }
        current = nutrition.values.caloriesBest
        self.goal = goal
    }

    var progress: Double {
        min(max(Double(current) / Double(goal), 0), 1)
    }

    var overage: Int {
        guard current > goal else { return 0 }
        return current - goal
    }

    var text: String {
        let summary = "\(current.formatted()) of \(goal.formatted()) kcal"
        guard overage > 0 else { return summary }
        return "\(summary) - \(overage.formatted()) kcal over"
    }

    var accessibilityValue: String {
        let summary = "\(current.formatted()) of \(goal.formatted()) kilocalories"
        guard overage > 0 else { return summary }
        return "\(summary), \(overage.formatted()) kilocalories over goal"
    }
}

private enum FuelPalette {
    static let coral = Color(red: 1.0, green: 0.45, blue: 0.38)
}
