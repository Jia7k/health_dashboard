import SwiftData
import SwiftUI

struct QuestsView: View {
    @ObservedObject var coordinator: AppCoordinator
    @Environment(\.modelContext) private var modelContext
    @State private var habits: [Habit] = []
    @State private var entries: [HabitEntry] = []
    @State private var editor: QuestEditorState?
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 1) {
                    summaryBand
                    activeQuestsBand
                    archiveBand
                }
                .padding(.bottom, 16)
            }
            .background(Color(uiColor: .systemBackground))
            .navigationTitle("Quests")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        editor = QuestEditorState(habit: nil)
                    } label: {
                        Image(systemName: "plus")
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Add quest")
                    .accessibilityIdentifier("quests.add")
                }
            }
            .task { loadAndSeedFixtureIfNeeded() }
            .sheet(item: $editor) { state in
                QuestEditorSheet(
                    state: state,
                    onSave: saveQuest,
                    onArchive: archiveQuest
                )
            }
            .alert("Quest update failed", isPresented: showsError) {
                Button("OK", role: .cancel) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "Try again.")
            }
        }
    }

    private var summaryBand: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "flag.checkered")
                .foregroundStyle(QuestPalette.coral)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text("Daily quest board")
                    .font(.headline)
                Text("Complete active habits to earn 25 XP each.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("\(coordinator.snapshot?.progress.totalXP ?? 0) total XP")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(QuestPalette.coral)
                    .accessibilityIdentifier("quests.totalXP")
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(uiColor: .secondarySystemBackground))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("quests.summary")
    }

    private var activeQuestsBand: some View {
        VStack(alignment: .leading, spacing: 0) {
            Label("Active quests", systemImage: "checklist")
                .font(.headline)
                .foregroundStyle(.mint)
                .padding(.bottom, 8)

            if activeHabits.isEmpty {
                Text("No active quests")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
            } else {
                ForEach(Array(activeHabits.enumerated()), id: \.element.id) { index, habit in
                    if index > 0 { Divider() }
                    QuestRow(
                        habit: habit,
                        completed: completedHabitIDs.contains(habit.id),
                        streak: Gamification.streak(
                            entries: entries,
                            habitID: habit.id,
                            through: selectedDate
                        ),
                        onToggle: { toggle(habit) },
                        onEdit: { editor = QuestEditorState(habit: habit) }
                    )
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(uiColor: .secondarySystemBackground))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("quests.active")
    }

    private var archiveBand: some View {
        HStack(spacing: 12) {
            Image(systemName: "archivebox")
                .foregroundStyle(.cyan)
                .frame(width: 28)
                .accessibilityHidden(true)
            Text("\(archivedHabits.count) archived quest\(archivedHabits.count == 1 ? "" : "s")")
                .font(.subheadline.weight(.medium))
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
        .padding(.horizontal, 16)
        .background(Color(uiColor: .tertiarySystemBackground))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("quests.archiveSummary")
    }

    private var activeHabits: [Habit] { habits.filter(\.active) }
    private var archivedHabits: [Habit] { habits.filter { !$0.active } }

    private var selectedDate: String {
        if let selectedDate = coordinator.snapshot?.selectedDate {
            return selectedDate
        }
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-FixtureDashboard") || arguments.contains("-FixtureMissingActivity") {
            return FixtureHealthRepository.selectedDate
        }
        let formatter = DateFormatter()
        formatter.calendar = .current
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: Date())
    }

    private var completedHabitIDs: Set<String> {
        Set(entries.first(where: { $0.date == selectedDate })?.completedHabitIDs ?? [])
    }

    private var store: SwiftDataAppStore {
        SwiftDataAppStore(container: modelContext.container)
    }

    private var showsError: Binding<Bool> {
        Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )
    }

    private func loadAndSeedFixtureIfNeeded() {
        do {
            var loaded = try store.loadHabits()
            let arguments = ProcessInfo.processInfo.arguments
            if loaded.isEmpty,
               arguments.contains("-FixtureDashboard"),
               arguments.contains("-ResetFixtureStore") {
                try store.saveHabit(Habit(
                    id: "fixture-morning-walk",
                    name: "Morning walk",
                    category: "Movement",
                    active: true,
                    createdAt: Date(timeIntervalSince1970: 1_700_000_000),
                    archivedAt: nil
                ))
                loaded = try store.loadHabits()
            }
            habits = loaded
            entries = try store.loadEntries()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func toggle(_ habit: Habit) {
        do {
            let completed = completedHabitIDs.contains(habit.id)
            try store.setCompletion(habitID: habit.id, date: selectedDate, completed: !completed)
            entries = try store.loadEntries()
            Task { await coordinator.refresh() }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func saveQuest(name: String, category: String, original: Habit?) -> String? {
        do {
            let habit = Habit(
                id: original?.id ?? "quest-\(UUID().uuidString.lowercased())",
                name: name,
                category: category,
                active: true,
                createdAt: original?.createdAt ?? Date(),
                archivedAt: nil
            )
            try store.saveHabit(habit)
            habits = try store.loadHabits()
            entries = try store.loadEntries()
            editor = nil
            Task { await coordinator.refresh() }
            return nil
        } catch {
            return questErrorMessage(error)
        }
    }

    private func archiveQuest(_ habit: Habit) -> String? {
        do {
            var archived = habit
            archived.active = false
            archived.archivedAt = Date()
            try store.saveHabit(archived)
            habits = try store.loadHabits()
            entries = try store.loadEntries()
            editor = nil
            Task { await coordinator.refresh() }
            return nil
        } catch {
            return questErrorMessage(error)
        }
    }

    private func questErrorMessage(_ error: Error) -> String {
        switch error as? AppStoreError {
        case .invalidHabitName:
            return "Name must contain 1 to 256 characters"
        case .invalidHabitCategory:
            return "Category must contain 1 to 128 characters"
        case .invalidHabitID:
            return "This quest could not be saved"
        default:
            return error.localizedDescription
        }
    }
}

private struct QuestRow: View {
    let habit: Habit
    let completed: Bool
    let streak: Gamification.Streak
    let onToggle: () -> Void
    let onEdit: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Button(action: onToggle) {
                Image(systemName: completed ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .foregroundStyle(completed ? .mint : .secondary)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("\(completed ? "Uncomplete" : "Complete") \(habit.name)")
            .accessibilityValue(completed ? "Completed" : "Not completed")

            VStack(alignment: .leading, spacing: 6) {
                Text(habit.name)
                    .font(.body.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Text(habit.category)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { streakLabels }
                    VStack(alignment: .leading, spacing: 2) { streakLabels }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button(action: onEdit) {
                Image(systemName: "pencil")
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Edit \(habit.name)")
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("quest.\(habit.id)")
    }

    @ViewBuilder
    private var streakLabels: some View {
        Text("\(streak.current) day streak")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.mint)
        Text("Best: \(streak.best) day\(streak.best == 1 ? "" : "s")")
            .font(.caption)
            .foregroundStyle(.secondary)
        Text("+25 XP")
            .font(.caption.weight(.semibold))
            .foregroundStyle(QuestPalette.coral)
    }
}

private struct QuestEditorState: Identifiable {
    let id = UUID()
    let habit: Habit?
}

private struct QuestEditorSheet: View {
    let state: QuestEditorState
    let onSave: (String, String, Habit?) -> String?
    let onArchive: (Habit) -> String?
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var category: String
    @State private var nameError: String?
    @State private var categoryError: String?
    @State private var storeError: String?
    @State private var confirmsArchive = false
    @State private var confirmsDiscard = false
    private let initialName: String
    private let initialCategory: String

    init(
        state: QuestEditorState,
        onSave: @escaping (String, String, Habit?) -> String?,
        onArchive: @escaping (Habit) -> String?
    ) {
        self.state = state
        self.onSave = onSave
        self.onArchive = onArchive
        let initialName = state.habit?.name ?? ""
        let initialCategory = state.habit?.category ?? ""
        self.initialName = initialName
        self.initialCategory = initialCategory
        _name = State(initialValue: initialName)
        _category = State(initialValue: initialCategory)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Quest details") {
                    TextField("Name", text: $name)
                        .textInputAutocapitalization(.sentences)
                        .accessibilityLabel("Quest name")
                        .accessibilityIdentifier("quest.editor.name")
                    if let nameError {
                        validationMessage(nameError)
                    }
                    TextField("Category", text: $category)
                        .textInputAutocapitalization(.words)
                        .accessibilityLabel("Quest category")
                        .accessibilityIdentifier("quest.editor.category")
                    if let categoryError {
                        validationMessage(categoryError)
                    }
                    if let storeError {
                        validationMessage(storeError)
                    }
                }

                if state.habit != nil {
                    Section {
                        Button("Archive quest", role: .destructive) {
                            confirmsArchive = true
                        }
                        .frame(minHeight: 44)
                    } footer: {
                        Text("Past quest entries remain in your history.")
                    }
                }
            }
            .navigationTitle(state.habit == nil ? "Add quest" : "Edit quest")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { cancel() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save quest") { validateAndSave() }
                }
            }
            .interactiveDismissDisabled(isDirty)
            .alert("Archive quest?", isPresented: $confirmsArchive) {
                Button("Confirm archive", role: .destructive) { archive() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This removes the quest from the active board while preserving its history.")
            }
            .alert("Discard changes?", isPresented: $confirmsDiscard) {
                Button("Keep Editing", role: .cancel) {}
                Button("Discard Changes", role: .destructive) { dismiss() }
            } message: {
                Text("Your quest edits will not be saved.")
            }
        }
    }

    private var isDirty: Bool {
        name != initialName || category != initialCategory
    }

    private func cancel() {
        if isDirty {
            confirmsDiscard = true
        } else {
            dismiss()
        }
    }

    private func validateAndSave() {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedCategory = category.trimmingCharacters(in: .whitespacesAndNewlines)
        nameError = trimmedName.isEmpty ? "Name is required" : nil
        categoryError = trimmedCategory.isEmpty ? "Category is required" : nil
        guard nameError == nil, categoryError == nil else { return }
        storeError = onSave(trimmedName, trimmedCategory, state.habit)
    }

    private func archive() {
        guard let habit = state.habit else { return }
        storeError = onArchive(habit)
    }

    private func validationMessage(_ message: String) -> some View {
        Label(message, systemImage: "exclamationmark.circle.fill")
            .font(.caption)
            .foregroundStyle(QuestPalette.coral)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private enum QuestPalette {
    static let coral = Color(red: 1.0, green: 0.45, blue: 0.38)
}
