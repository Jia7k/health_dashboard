import SwiftUI

struct MealReviewView: View {
    let draft: PendingMealDraft
    let externalError: String?
    let onConfirm: (MealEstimate, Date) -> String?
    let onSaveDraft: (MealEstimate, Date) -> String?
    let onDiscardDraft: () async -> String?
    let onClose: () -> Void
    let onManualEntry: () -> Void
    let onRetry: (() -> Void)?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.scenePhase) private var scenePhase
    @State private var estimate: MealEstimate
    @State private var mealTimestamp: Date
    @State private var editingItem: MealItemEditRequest?
    @State private var editingProvenance = false
    @State private var confirmationError: String?
    @State private var showsCloseOptions = false

    init(
        draft: PendingMealDraft,
        externalError: String? = nil,
        onConfirm: @escaping (MealEstimate, Date) -> String?,
        onSaveDraft: @escaping (MealEstimate, Date) -> String?,
        onDiscardDraft: @escaping () async -> String?,
        onClose: @escaping () -> Void,
        onManualEntry: @escaping () -> Void,
        onRetry: (() -> Void)? = nil
    ) {
        self.draft = draft
        self.externalError = externalError
        self.onConfirm = onConfirm
        self.onSaveDraft = onSaveDraft
        self.onDiscardDraft = onDiscardDraft
        self.onClose = onClose
        self.onManualEntry = onManualEntry
        self.onRetry = onRetry
        _estimate = State(initialValue: draft.estimate ?? Self.emptyEstimate(requestID: draft.requestId))
        _mealTimestamp = State(initialValue: draft.mealTimestamp)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 1) {
                    mealBand
                    totalsBand
                    confidenceBand
                    itemsBand
                    if estimate.clarification != nil { clarificationBand }
                    contextBand
                    actionBand
                }
                .padding(.bottom, 16)
            }
            .background(Color(uiColor: .systemBackground))
            .navigationTitle("Review Estimate")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Color(uiColor: .systemBackground), for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text("Review Estimate")
                        .font(.headline)
                        .foregroundStyle(.white)
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: cancelReview)
                        .foregroundStyle(.white)
                }
            }
        }
        .preferredColorScheme(.dark)
        .sheet(item: $editingItem) { request in
            MealEstimatedItemEditor(
                item: request.item,
                onSave: { item in
                    if let index = request.index, estimate.items.indices.contains(index) {
                        estimate.items[index] = item
                    } else if estimate.items.count < 30 {
                        estimate.items.append(item)
                    }
                    recalculateTotals()
                    editingItem = nil
                },
                onCancel: { editingItem = nil }
            )
        }
        .sheet(isPresented: $editingProvenance) {
            MealEstimatedProvenanceEditor(
                estimate: estimate,
                onSave: { confidence, reasons, assumptions, warnings in
                    estimate.confidence = confidence
                    estimate.confidenceReasons = reasons
                    estimate.assumptions = assumptions
                    estimate.warnings = warnings
                    editingProvenance = false
                },
                onCancel: { editingProvenance = false }
            )
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { saveReviewDraft() }
        }
        .confirmationDialog(
            "Close meal review?",
            isPresented: $showsCloseOptions,
            titleVisibility: .visible
        ) {
            Button("Keep Draft") {
                saveReviewDraft()
                if confirmationError == nil { onClose() }
            }
            Button("Discard Draft", role: .destructive) {
                Task {
                    if let message = await onDiscardDraft() {
                        confirmationError = message
                    } else {
                        onClose()
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Keeping the draft preserves the sanitized photo for later review.")
        }
        .interactiveDismissDisabled()
    }

    private var mealBand: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Estimated meal", systemImage: "fork.knife")
                .font(.headline)
                .foregroundStyle(.cyan)
            TextField("Meal name", text: $estimate.mealName)
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel("Estimated meal name")
                .accessibilityIdentifier("mealReview.mealName")
            mealTimePicker
            if let mealNameError {
                fieldError(mealNameError, identifier: "mealReview.mealName.error")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(uiColor: .secondarySystemBackground))
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var mealTimePicker: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 8) {
                Text("Estimated local meal time")
                    .fixedSize(horizontal: false, vertical: true)
                DatePicker(
                    "Estimated local meal time",
                    selection: $mealTimestamp,
                    displayedComponents: [.date, .hourAndMinute]
                )
                .labelsHidden()
                .accessibilityLabel("Estimated local meal time")
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .accessibilityIdentifier("mealReview.timestamp")
        } else {
            DatePicker(
                "Estimated local meal time",
                selection: $mealTimestamp,
                displayedComponents: [.date, .hourAndMinute]
            )
            .datePickerStyle(.compact)
            .frame(minHeight: 44)
            .accessibilityIdentifier("mealReview.timestamp")
        }
    }

    private var totalsBand: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Estimated total", systemImage: "chart.bar.fill")
                .font(.headline)
                .foregroundStyle(.mint)
            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 8) { totalBest; totalRange }
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: 24) {
                        totalBest
                        totalRange
                    }
                }
            }
            macroSummary
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(uiColor: .tertiarySystemBackground))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mealReview.totals")
    }

    private var totalBest: some View {
        Text("\(estimate.nutrition.caloriesBest) kcal")
            .font(.title2.bold())
            .monospacedDigit()
            .foregroundStyle(.mint)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var totalRange: some View {
        Text("\(estimate.nutrition.caloriesLower)-\(estimate.nutrition.caloriesUpper) kcal estimated range")
            .font(.title2.bold())
            .monospacedDigit()
            .foregroundStyle(.cyan)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var macroSummary: some View {
        Text(
            "Estimated Protein \(macro(estimate.nutrition.proteinGrams)) g | "
                + "Carbohydrate \(macro(estimate.nutrition.carbohydrateGrams)) g | "
                + "Fat \(macro(estimate.nutrition.fatGrams)) g | "
                + "Fibre \(macro(estimate.nutrition.fibreGrams)) g"
        )
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var confidenceBand: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Estimated \(estimate.confidence.rawValue.capitalized) confidence", systemImage: "eye.fill")
                .font(.headline)
                .foregroundStyle(.yellow)
            ForEach(Array(estimate.confidenceReasons.enumerated()), id: \.offset) { index, reason in
                Label(reason, systemImage: "info.circle")
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("mealReview.confidenceReason.\(index)")
            }
            Button {
                editingProvenance = true
            } label: {
                Label("Edit Estimated Provenance", systemImage: "slider.horizontal.3")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("mealReview.provenance.edit")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(uiColor: .secondarySystemBackground))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mealReview.confidence")
    }

    private var itemsBand: some View {
        VStack(alignment: .leading, spacing: 0) {
            Label("Estimated items", systemImage: "list.bullet.rectangle")
                .font(.headline)
                .foregroundStyle(.cyan)
                .padding(.bottom, 8)
            ForEach(Array(estimate.items.enumerated()), id: \.element.id) { index, item in
                if index > 0 { Divider() }
                itemRow(item, index: index)
            }
            Button(action: addEstimatedItem) {
                Label("Add Estimated Item", systemImage: "plus.circle")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
            .disabled(estimate.items.count >= 30)
            .padding(.top, 8)
            .accessibilityIdentifier("mealReview.item.add")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(uiColor: .tertiarySystemBackground))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mealReview.items")
    }

    private func itemRow(_ item: EstimatedMealItem, index: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.name)
                        .font(.body.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(item.portionDescription)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Button {
                    editingItem = MealItemEditRequest(index: index, item: item)
                } label: {
                    Image(systemName: "pencil")
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("Edit estimated item \(item.name)")
                .accessibilityIdentifier("mealReview.item.\(index).edit")
                Button {
                    removeEstimatedItem(at: index)
                } label: {
                    Image(systemName: "trash")
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.bordered)
                .disabled(estimate.items.count <= 1)
                .accessibilityLabel("Remove estimated item \(item.name)")
                .accessibilityIdentifier("mealReview.item.\(index).remove")
            }
            Text(
                "\(item.nutrition.caloriesBest) kcal estimated; "
                    + "\(item.nutrition.caloriesLower)-\(item.nutrition.caloriesUpper) range"
            )
            .monospacedDigit()
            .foregroundStyle(.mint)
            .fixedSize(horizontal: false, vertical: true)
            Text("Protein \(macro(item.nutrition.proteinGrams)) g")
            Text("Carbohydrate \(macro(item.nutrition.carbohydrateGrams)) g")
            Text("Fat \(macro(item.nutrition.fatGrams)) g")
            Text("Fibre \(macro(item.nutrition.fibreGrams)) g")
            ForEach(Array(item.assumptions.enumerated()), id: \.offset) { assumptionIndex, assumption in
                Label(assumption, systemImage: "questionmark.circle")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("mealReview.item.\(index).assumption.\(assumptionIndex)")
            }
        }
        .padding(.vertical, 10)
    }

    private var clarificationBand: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let clarification = estimate.clarification {
                Label("Clarification", systemImage: "questionmark.bubble.fill")
                    .font(.headline)
                    .foregroundStyle(.yellow)
                Text(clarification.question)
                    .font(.body.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Text(clarification.impactDescription)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(clarification.options, id: \.self) { option in
                    Button { selectClarification(option) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: clarification.selectedAnswer == option
                                ? "checkmark.circle.fill"
                                : "circle")
                            Text(option)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel(option)
                }
                if let selected = clarification.selectedAnswer {
                    Text("Selected: \(selected)")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.mint)
                }
                Text("Selection records context only. Edit item values to change estimated nutrition.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(uiColor: .secondarySystemBackground))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mealReview.clarificationBand")
    }

    private var contextBand: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !estimate.assumptions.isEmpty {
                Label("Estimated assumptions", systemImage: "text.badge.checkmark")
                    .font(.headline)
                    .foregroundStyle(.cyan)
                ForEach(Array(estimate.assumptions.enumerated()), id: \.offset) { index, assumption in
                    Text(assumption)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("mealReview.assumption.\(index)")
                }
            }
            if !estimate.warnings.isEmpty {
                Label("Estimated warnings", systemImage: "exclamationmark.triangle.fill")
                    .font(.headline)
                    .foregroundStyle(.yellow)
                    .padding(.top, estimate.assumptions.isEmpty ? 0 : 6)
                ForEach(Array(estimate.warnings.enumerated()), id: \.offset) { index, warning in
                    Text(warning)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("mealReview.warning.\(index)")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(uiColor: .tertiarySystemBackground))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mealReview.context")
    }

    private var actionBand: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let validationMessage {
                fieldError(validationMessage, identifier: "mealReview.validation.error")
            }
            if let confirmationError {
                fieldError(confirmationError, identifier: "mealReview.confirmation.error")
            }
            if let externalError {
                fieldError(externalError, identifier: "mealReview.persistence.error")
            }
            if let onRetry {
                Button(action: onRetry) {
                    Label("Retry", systemImage: "arrow.clockwise")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
            }
            Button(action: useManualEntry) {
                Label("Manual Entry", systemImage: "square.and.pencil")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
            Button(action: confirm) {
                Label("Confirm Meal", systemImage: "checkmark.circle.fill")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .tint(.mint)
            .foregroundStyle(.black)
            .disabled(validationMessage != nil)
            .accessibilityIdentifier("mealReview.confirm")
            Button("Cancel", action: cancelReview)
                .frame(maxWidth: .infinity, minHeight: 44)
                .buttonStyle(.bordered)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(uiColor: .secondarySystemBackground))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mealReview.actions")
    }

    private var mealNameError: String? {
        let count = estimate.mealName.unicodeScalars.count
        return count == 0 || count > 200
            || estimate.mealName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Enter an estimated meal name up to 200 characters."
            : nil
    }

    private var validationMessage: String? {
        if let mealNameError { return mealNameError }
        do {
            _ = try MealEstimateValidator.recalculated(estimate)
            return nil
        } catch {
            return "Review the highlighted estimated values before confirming."
        }
    }

    private func recalculateTotals() {
        do {
            estimate = try MealEstimateValidator.recalculated(estimate)
            confirmationError = nil
        } catch {
            confirmationError = "The edited estimated totals are outside the supported range."
        }
    }

    private func selectClarification(_ option: String) {
        guard var clarification = estimate.clarification,
              clarification.options.contains(option) else { return }
        clarification.selectedAnswer = option
        estimate.clarification = clarification
    }

    private func addEstimatedItem() {
        guard estimate.items.count < 30 else { return }
        editingItem = MealItemEditRequest(index: nil, item: EstimatedMealItem(
            id: UUID(),
            name: "New estimated item",
            portionDescription: "one serving",
            nutrition: NutritionValues(
                caloriesBest: 1,
                caloriesLower: 0,
                caloriesUpper: 1,
                proteinGrams: 0,
                carbohydrateGrams: 0,
                fatGrams: 0,
                fibreGrams: 0
            ),
            assumptions: []
        ))
    }

    private func removeEstimatedItem(at index: Int) {
        guard estimate.items.count > 1, estimate.items.indices.contains(index) else { return }
        estimate.items.remove(at: index)
        recalculateTotals()
    }

    private func cancelReview() {
        showsCloseOptions = true
    }

    private func saveReviewDraft() {
        do {
            let reviewed = try MealEstimateValidator.recalculated(estimate)
            confirmationError = onSaveDraft(reviewed, mealTimestamp)
        } catch {
            confirmationError = "Review the estimated values before saving the draft."
        }
    }

    private func useManualEntry() {
        saveReviewDraft()
        if confirmationError == nil { onManualEntry() }
    }

    private func confirm() {
        do {
            let reviewed = try MealEstimateValidator.recalculated(estimate)
            confirmationError = onConfirm(reviewed, mealTimestamp)
        } catch {
            confirmationError = "Review the estimated values before confirming."
        }
    }

    private func macro(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...1)))
    }

    private func fieldError(_ message: String, identifier: String) -> some View {
        Label(message, systemImage: "exclamationmark.circle.fill")
            .font(.caption)
            .foregroundStyle(.yellow)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier(identifier)
    }

    private static func emptyEstimate(requestID: UUID) -> MealEstimate {
        MealEstimate(
            schemaVersion: 1,
            requestId: requestID,
            mealName: "",
            items: [],
            nutrition: .zero,
            confidence: .low,
            confidenceReasons: [],
            assumptions: [],
            clarification: nil,
            warnings: []
        )
    }
}

private struct MealItemEditRequest: Identifiable {
    let index: Int?
    let item: EstimatedMealItem
    var id: UUID { item.id }
}

private struct MealEstimatedProvenanceEditor: View {
    let onSave: (EstimateConfidence, [String], [String], [String]) -> Void
    let onCancel: () -> Void

    @State private var confidence: EstimateConfidence
    @State private var confidenceReasons: String
    @State private var assumptions: String
    @State private var warnings: String

    init(
        estimate: MealEstimate,
        onSave: @escaping (EstimateConfidence, [String], [String], [String]) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.onSave = onSave
        self.onCancel = onCancel
        _confidence = State(initialValue: estimate.confidence)
        _confidenceReasons = State(initialValue: estimate.confidenceReasons.joined(separator: "\n"))
        _assumptions = State(initialValue: estimate.assumptions.joined(separator: "\n"))
        _warnings = State(initialValue: estimate.warnings.joined(separator: "\n"))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Estimated confidence")
                        .font(.subheadline.weight(.semibold))
                    Picker("Estimated confidence", selection: $confidence) {
                        Text("High").tag(EstimateConfidence.high)
                        Text("Medium").tag(EstimateConfidence.medium)
                        Text("Low").tag(EstimateConfidence.low)
                    }
                    .pickerStyle(.segmented)
                    .frame(minHeight: 44)
                    provenanceField(
                        "Estimated confidence reasons",
                        text: $confidenceReasons,
                        identifier: "mealProvenance.confidenceReasons"
                    )
                    provenanceField(
                        "Estimated assumptions",
                        text: $assumptions,
                        identifier: "mealProvenance.assumptions"
                    )
                    provenanceField(
                        "Estimated warnings",
                        text: $warnings,
                        identifier: "mealProvenance.warnings"
                    )
                    if let validationError {
                        Label(validationError, systemImage: "exclamationmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.yellow)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
            }
            .background(Color(uiColor: .systemBackground))
            .navigationTitle("Edit Estimated Provenance")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save Estimated Provenance", action: save)
                        .disabled(validationError != nil)
                }
            }
        }
        .preferredColorScheme(.dark)
        .interactiveDismissDisabled()
    }

    private var validationError: String? {
        let reasons = values(confidenceReasons)
        let assumptions = values(assumptions)
        let warnings = values(warnings)
        guard (1...20).contains(reasons.count),
              reasons.allSatisfy({ bounded($0, maximum: 500) }) else {
            return "Use 1 to 20 nonempty estimated confidence reasons of 500 characters each."
        }
        guard assumptions.count <= 20,
              assumptions.allSatisfy({ bounded($0, maximum: 500) }) else {
            return "Use up to 20 nonempty estimated assumptions of 500 characters each."
        }
        guard warnings.count <= 20,
              warnings.allSatisfy({ bounded($0, maximum: 100) }) else {
            return "Use up to 20 nonempty estimated warnings of 100 characters each."
        }
        return nil
    }

    private func provenanceField(
        _ title: String,
        text: Binding<String>,
        identifier: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
            TextEditor(text: text)
                .frame(minHeight: 112)
                .padding(8)
                .background(Color(uiColor: .secondarySystemBackground))
                .overlay {
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(Color.secondary.opacity(0.5), lineWidth: 1)
                }
                .accessibilityLabel(title)
                .accessibilityIdentifier(identifier)
        }
    }

    private func values(_ text: String) -> [String] {
        text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private func bounded(_ value: String, maximum: Int) -> Bool {
        (1...maximum).contains(value.unicodeScalars.count)
            && !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func save() {
        guard validationError == nil else { return }
        onSave(
            confidence,
            values(confidenceReasons),
            values(assumptions),
            values(warnings)
        )
    }
}

private struct MealEstimatedItemEditor: View {
    let onSave: (EstimatedMealItem) -> Void
    let onCancel: () -> Void

    @State private var item: EstimatedMealItem
    @State private var name: String
    @State private var portion: String
    @State private var caloriesBest: String
    @State private var caloriesLower: String
    @State private var caloriesUpper: String
    @State private var protein: String
    @State private var carbohydrate: String
    @State private var fat: String
    @State private var fibre: String
    @State private var assumptions: String

    init(
        item: EstimatedMealItem,
        onSave: @escaping (EstimatedMealItem) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.onSave = onSave
        self.onCancel = onCancel
        _item = State(initialValue: item)
        _name = State(initialValue: item.name)
        _portion = State(initialValue: item.portionDescription)
        _caloriesBest = State(initialValue: String(item.nutrition.caloriesBest))
        _caloriesLower = State(initialValue: String(item.nutrition.caloriesLower))
        _caloriesUpper = State(initialValue: String(item.nutrition.caloriesUpper))
        _protein = State(initialValue: String(item.nutrition.proteinGrams))
        _carbohydrate = State(initialValue: String(item.nutrition.carbohydrateGrams))
        _fat = State(initialValue: String(item.nutrition.fatGrams))
        _fibre = State(initialValue: String(item.nutrition.fibreGrams))
        _assumptions = State(initialValue: item.assumptions.joined(separator: "\n"))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    textField("Estimated item name", text: $name, identifier: "mealItem.name")
                    if let message = errors.name {
                        error(message, identifier: "mealItem.name.error")
                    }
                    textField("Estimated portion", text: $portion, identifier: "mealItem.portion")
                    if let message = errors.portion {
                        error(message, identifier: "mealItem.portion.error")
                    }
                    integerField("Estimated calories best", text: $caloriesBest, identifier: "mealItem.caloriesBest")
                    if errors.best != nil {
                        error(errors.best!, identifier: "mealItem.caloriesBest.error")
                    }
                    integerField("Estimated calories lower", text: $caloriesLower, identifier: "mealItem.caloriesLower")
                    if errors.lower != nil {
                        error(errors.lower!, identifier: "mealItem.caloriesLower.error")
                    }
                    integerField("Estimated calories upper", text: $caloriesUpper, identifier: "mealItem.caloriesUpper")
                    if errors.upper != nil {
                        error(errors.upper!, identifier: "mealItem.caloriesUpper.error")
                    }
                    decimalField("Estimated protein grams", text: $protein, identifier: "mealItem.protein")
                    decimalField("Estimated carbohydrate grams", text: $carbohydrate, identifier: "mealItem.carbohydrate")
                    decimalField("Estimated fat grams", text: $fat, identifier: "mealItem.fat")
                    decimalField("Estimated fibre grams", text: $fibre, identifier: "mealItem.fibre")
                    if let macroError = errors.macros {
                        error(macroError, identifier: "mealItem.macros.error")
                    }
                    Text("Estimated assumptions, one per line")
                        .font(.subheadline.weight(.semibold))
                    TextEditor(text: $assumptions)
                        .frame(minHeight: 100)
                        .padding(8)
                        .background(Color(uiColor: .secondarySystemBackground))
                        .overlay {
                            RoundedRectangle(cornerRadius: 6)
                                .stroke(Color.secondary.opacity(0.5), lineWidth: 1)
                        }
                        .accessibilityIdentifier("mealItem.assumptions")
                    if let assumptionsError = errors.assumptions {
                        error(assumptionsError, identifier: "mealItem.assumptions.error")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
            }
            .background(Color(uiColor: .systemBackground))
            .navigationTitle("Edit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save Item", action: save)
                        .disabled(!errors.isEmpty)
                }
            }
        }
        .preferredColorScheme(.dark)
        .interactiveDismissDisabled()
    }

    private var errors: ItemEditorErrors {
        let lower = Int(caloriesLower)
        let best = Int(caloriesBest)
        let upper = Int(caloriesUpper)
        let parsedMacros = [protein, carbohydrate, fat, fibre].compactMap(Double.init)
        let assumptions = assumptionValues
        let rangeIsOrdered = lower != nil && best != nil && upper != nil
            && lower! <= best! && best! <= upper!
        return ItemEditorErrors(
            name: textError(name, maximum: 200),
            portion: textError(portion, maximum: 500),
            lower: lower != nil && (0...5_000).contains(lower!)
                ? nil
                : "Enter lower calories from 0 to 5,000.",
            best: best != nil && (1...5_000).contains(best!) && rangeIsOrdered
                ? nil
                : "Best calories must be from 1 to 5,000 and inside the range.",
            upper: upper != nil && (1...5_000).contains(upper!)
                ? nil
                : "Enter upper calories from 1 to 5,000.",
            macros: parsedMacros.count == 4
                && parsedMacros.allSatisfy({ $0.isFinite && (0...1_000).contains($0) })
                ? nil
                : "Each estimated macro must be from 0 to 1,000 grams.",
            assumptions: assumptions.count <= 20
                && assumptions.allSatisfy({ (1...500).contains($0.unicodeScalars.count) })
                ? nil
                : "Use up to 20 nonempty assumptions of 500 characters each.",
            rangeIsOrdered: rangeIsOrdered
        )
    }

    private var assumptionValues: [String] {
        assumptions
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private func save() {
        guard errors.isEmpty,
              let lower = Int(caloriesLower),
              let best = Int(caloriesBest),
              let upper = Int(caloriesUpper),
              let protein = Double(protein),
              let carbohydrate = Double(carbohydrate),
              let fat = Double(fat),
              let fibre = Double(fibre) else { return }
        item.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        item.portionDescription = portion.trimmingCharacters(in: .whitespacesAndNewlines)
        item.nutrition = NutritionValues(
            caloriesBest: best,
            caloriesLower: lower,
            caloriesUpper: upper,
            proteinGrams: protein,
            carbohydrateGrams: carbohydrate,
            fatGrams: fat,
            fibreGrams: fibre
        )
        item.assumptions = assumptionValues
        onSave(item)
    }

    private func textField(_ title: String, text: Binding<String>, identifier: String) -> some View {
        labeledField(title, text: text, identifier: identifier, keyboardType: .default)
    }

    private func integerField(_ title: String, text: Binding<String>, identifier: String) -> some View {
        labeledField(title, text: text, identifier: identifier, keyboardType: .numberPad)
    }

    private func decimalField(_ title: String, text: Binding<String>, identifier: String) -> some View {
        labeledField(title, text: text, identifier: identifier, keyboardType: .decimalPad)
    }

    private func labeledField(
        _ title: String,
        text: Binding<String>,
        identifier: String,
        keyboardType: UIKeyboardType
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
            TextField(title, text: text)
                .keyboardType(keyboardType)
                .textFieldStyle(.roundedBorder)
                .frame(minHeight: 44)
                .accessibilityLabel(title)
                .accessibilityIdentifier(identifier)
        }
    }

    private func textError(_ value: String, maximum: Int) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty || value.unicodeScalars.count > maximum
            ? "Enter a nonempty estimated value up to \(maximum) characters."
            : nil
    }

    private func error(_ message: String, identifier: String) -> some View {
        Label(message, systemImage: "exclamationmark.circle.fill")
            .font(.caption)
            .foregroundStyle(.yellow)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier(identifier)
    }
}

private struct ItemEditorErrors {
    let name: String?
    let portion: String?
    let lower: String?
    let best: String?
    let upper: String?
    let macros: String?
    let assumptions: String?
    let rangeIsOrdered: Bool

    var isEmpty: Bool {
        name == nil
            && portion == nil
            && lower == nil
            && best == nil
            && upper == nil
            && macros == nil
            && assumptions == nil
            && rangeIsOrdered
    }
}
