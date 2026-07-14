import SwiftUI

struct MealHistoryView: View {
    @ObservedObject var coordinator: AppCoordinator
    let onTakePhoto: () -> Void
    let onChoosePhoto: () -> Void
    let onUseTestPhoto: (() -> Void)?
    let onManualEntry: () -> Void
    let onEdit: (Meal) -> Void
    @State private var mealToDelete: Meal?
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 1) {
                    actionBand
                    if !coordinator.pendingMealDeletions.isEmpty {
                        deletionCleanupBand
                    }
                    if groups.isEmpty {
                        emptyBand
                    } else {
                        ForEach(groups) { group in
                            dayBand(group)
                        }
                    }
                }
                .padding(.bottom, 16)
            }
            .background(Color(uiColor: .systemBackground))
            .navigationTitle("Meals")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            .onAppear { coordinator.reloadLocalNutrition() }
            .alert("Delete meal?", isPresented: confirmsDelete) {
                Button("Delete meal", role: .destructive) { deleteSelectedMeal() }
                Button("Cancel", role: .cancel) { mealToDelete = nil }
            } message: {
                Text("This removes the meal from Fuel now and deletes its owned Health samples when available.")
            }
            .alert("Meal update failed", isPresented: showsError) {
                Button("OK", role: .cancel) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "Try again.")
            }
        }
    }

    private var actionBand: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Meal actions", systemImage: "fork.knife.circle.fill")
                .font(.headline)
                .foregroundStyle(.cyan)
            Button(action: onTakePhoto) {
                Label("Take Photo", systemImage: "camera")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .tint(.cyan)
            .foregroundStyle(.black)
            Button(action: onChoosePhoto) {
                Label("Choose Photo", systemImage: "photo.on.rectangle")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
            if let onUseTestPhoto {
                Button(action: onUseTestPhoto) {
                    Label("Use test photo", systemImage: "testtube.2")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
            }
            Button(action: onManualEntry) {
                Label("Manual Entry", systemImage: "square.and.pencil")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(uiColor: .secondarySystemBackground))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("meals.actions")
    }

    private var emptyBand: some View {
        Label("No meals logged", systemImage: "tray")
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, minHeight: 88, alignment: .leading)
            .padding(.horizontal, 16)
            .background(Color(uiColor: .tertiarySystemBackground))
            .accessibilityIdentifier("meals.empty")
    }

    private var deletionCleanupBand: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Pending Health cleanup", systemImage: "exclamationmark.arrow.trianglehead.2.clockwise.rotate.90")
                .font(.headline)
                .foregroundStyle(MealHistoryPalette.coral)
            ForEach(coordinator.pendingMealDeletions) { meal in
                VStack(alignment: .leading, spacing: 8) {
                    Text(meal.name)
                        .font(.body.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(displayDate(meal.mealDate))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(meal.lastHealthKitError ?? "Health deletion pending")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button { coordinator.retryHealthSync(mealID: meal.id) } label: {
                        Label("Retry deletion", systemImage: "arrow.clockwise")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                    .tint(.cyan)
                    .accessibilityLabel("Retry Health deletion \(meal.name)")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(uiColor: .tertiarySystemBackground))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("meals.pendingDeletion")
    }

    private func dayBand(_ group: MealDayGroup) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(displayDate(group.date))
                .font(.headline)
                .foregroundStyle(.mint)
                .padding(.bottom, 8)
            ForEach(Array(group.meals.enumerated()), id: \.element.id) { index, meal in
                if index > 0 { Divider() }
                mealRow(meal)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(uiColor: .tertiarySystemBackground))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("meals.day.\(group.date)")
    }

    private func mealRow(_ meal: Meal) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(meal.name)
                .font(.body.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
            Text("\(meal.nutrition.caloriesBest) kcal | \(meal.nutrition.caloriesLower)-\(meal.nutrition.caloriesUpper) range")
                .font(.subheadline)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("Revision \(meal.revision)")
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
            syncStatus(meal)
            HStack(spacing: 8) {
                Button { onEdit(meal) } label: {
                    Image(systemName: "pencil")
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("Edit \(meal.name)")

                if meal.lastReconciledRevision != meal.revision {
                    Button { coordinator.retryHealthSync(mealID: meal.id) } label: {
                        Image(systemName: "arrow.clockwise")
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.bordered)
                    .tint(.cyan)
                    .accessibilityLabel("Retry Health sync \(meal.name)")
                }

                Spacer(minLength: 8)

                Button(role: .destructive) { mealToDelete = meal } label: {
                    Image(systemName: "trash")
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("Delete \(meal.name)")
            }
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("meal.\(meal.id.uuidString)")
    }

    private func syncStatus(_ meal: Meal) -> some View {
        Label(syncText(meal), systemImage: syncImage(meal))
            .font(.caption.weight(.semibold))
            .foregroundStyle(syncColor(meal))
            .fixedSize(horizontal: false, vertical: true)
    }

    private var groups: [MealDayGroup] {
        Dictionary(grouping: coordinator.meals, by: \.mealDate)
            .map { date, meals in
                MealDayGroup(date: date, meals: meals.sorted { $0.capturedAt > $1.capturedAt })
            }
            .sorted { $0.date > $1.date }
    }

    private var confirmsDelete: Binding<Bool> {
        Binding(
            get: { mealToDelete != nil },
            set: { if !$0 { mealToDelete = nil } }
        )
    }

    private var showsError: Binding<Bool> {
        Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )
    }

    private func deleteSelectedMeal() {
        guard let meal = mealToDelete else { return }
        do {
            try coordinator.deleteMeal(id: meal.id)
            mealToDelete = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func syncText(_ meal: Meal) -> String {
        if meal.status == .healthKitFailed { return "Health sync failed" }
        return meal.lastReconciledRevision == meal.revision ? "Health synced" : "Health sync pending"
    }

    private func syncImage(_ meal: Meal) -> String {
        if meal.status == .healthKitFailed { return "exclamationmark.triangle.fill" }
        return meal.lastReconciledRevision == meal.revision
            ? "checkmark.circle.fill"
            : "arrow.trianglehead.2.clockwise.rotate.90"
    }

    private func syncColor(_ meal: Meal) -> Color {
        if meal.status == .healthKitFailed { return MealHistoryPalette.coral }
        return meal.lastReconciledRevision == meal.revision ? .mint : .cyan
    }

    private func displayDate(_ value: String) -> String {
        let parser = DateFormatter()
        parser.calendar = .current
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.timeZone = .current
        parser.dateFormat = "yyyy-MM-dd"
        guard let date = parser.date(from: value) else { return value }
        return date.formatted(date: .complete, time: .omitted)
    }
}

private struct MealDayGroup: Identifiable {
    var id: String { date }
    let date: String
    let meals: [Meal]
}

private enum MealHistoryPalette {
    static let coral = Color(red: 1.0, green: 0.45, blue: 0.38)
}
