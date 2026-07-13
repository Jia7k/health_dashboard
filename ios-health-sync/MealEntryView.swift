import SwiftUI

struct MealEditorRequest: Identifiable {
    let id = UUID()
    let meal: Meal?
}

enum CalorieRangeInput {
    static func firstEditOverrideValue(
        _ updatedValue: String,
        virtualValue: String
    ) -> String? {
        guard updatedValue != virtualValue else { return nil }
        return firstEditValue(updatedValue, replacingVirtualValue: virtualValue)
    }

    static func firstEditValue(
        _ updatedValue: String,
        replacingVirtualValue virtualValue: String
    ) -> String {
        var virtualIndex = virtualValue.startIndex
        var insertedValue = ""

        for character in updatedValue {
            if virtualIndex < virtualValue.endIndex,
               character == virtualValue[virtualIndex] {
                virtualValue.formIndex(after: &virtualIndex)
            } else {
                insertedValue.append(character)
            }
        }

        return virtualIndex == virtualValue.endIndex ? insertedValue : updatedValue
    }
}

struct CalorieRangeFieldState {
    private(set) var overrideValue: String?
    private var virtualValueToStrip: String?

    init(explicitValue: String? = nil) {
        overrideValue = explicitValue
    }

    mutating func beginEditing(virtualValue: String) {
        guard overrideValue == nil else { return }
        virtualValueToStrip = virtualValue
    }

    mutating func endEditing() {
        virtualValueToStrip = nil
    }

    mutating func update(_ updatedValue: String, virtualValue: String) {
        if let virtualValueToStrip {
            guard updatedValue != virtualValueToStrip else { return }
            guard !updatedValue.isEmpty else {
                overrideValue = ""
                self.virtualValueToStrip = nil
                return
            }
            let strippedValue = CalorieRangeInput.firstEditValue(
                updatedValue,
                replacingVirtualValue: virtualValueToStrip
            )
            overrideValue = strippedValue
            if strippedValue == updatedValue {
                self.virtualValueToStrip = nil
            }
            return
        }

        guard overrideValue == nil else {
            overrideValue = updatedValue
            return
        }
        guard let firstEdit = CalorieRangeInput.firstEditOverrideValue(
            updatedValue,
            virtualValue: virtualValue
        ) else {
            return
        }
        overrideValue = firstEdit
        if firstEdit != updatedValue {
            virtualValueToStrip = virtualValue
        }
    }
}

struct MealEntryView: View {
    private enum Field: Hashable {
        case name, best, lower, upper, protein, carbohydrate, fat, fibre, note
    }

    let originalMeal: Meal?
    let mealDate: String
    let onSave: (Meal) -> String?
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focusedField: Field?
    @State private var mealID: UUID
    @State private var itemID: UUID
    @State private var name: String
    @State private var bestCalories: String
    @State private var lowerCaloriesInput: CalorieRangeFieldState
    @State private var upperCaloriesInput: CalorieRangeFieldState
    @State private var protein: String
    @State private var carbohydrate: String
    @State private var fat: String
    @State private var fibre: String
    @State private var note: String
    @State private var showsValidation = false
    @State private var saveError: String?

    init(meal: Meal?, mealDate: String, onSave: @escaping (Meal) -> String?) {
        originalMeal = meal
        self.mealDate = mealDate
        self.onSave = onSave
        let values = meal?.nutrition
        _mealID = State(initialValue: meal?.id ?? UUID())
        _itemID = State(initialValue: meal?.items.first?.id ?? UUID())
        _name = State(initialValue: meal?.name ?? "")
        _bestCalories = State(initialValue: values.map { String($0.caloriesBest) } ?? "")
        _lowerCaloriesInput = State(initialValue: CalorieRangeFieldState(
            explicitValue: values.map { String($0.caloriesLower) }
        ))
        _upperCaloriesInput = State(initialValue: CalorieRangeFieldState(
            explicitValue: values.map { String($0.caloriesUpper) }
        ))
        _protein = State(initialValue: Self.string(values?.proteinGrams))
        _carbohydrate = State(initialValue: Self.string(values?.carbohydrateGrams))
        _fat = State(initialValue: Self.string(values?.fatGrams))
        _fibre = State(initialValue: Self.string(values?.fibreGrams))
        _note = State(initialValue: meal?.note ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Meal") {
                    inputRow("Name", prompt: "Required", text: $name, field: .name, accessibilityLabel: "Meal name")
                    if showsValidation, let nameError { validationMessage(nameError) }
                    inputRow("Note", prompt: "Optional", text: $note, field: .note, accessibilityLabel: "Meal note", axis: .vertical)
                }

                Section("Calories") {
                    numericRow("Best kcal", text: $bestCalories, field: .best, accessibilityLabel: "Best calories", keyboard: .numberPad)
                    if showsValidation, let bestError { validationMessage(bestError) }
                    numericRow("Lower kcal", text: lowerCaloriesBinding, field: .lower, accessibilityLabel: "Lower calories", keyboard: .numberPad)
                    numericRow("Upper kcal", text: upperCaloriesBinding, field: .upper, accessibilityLabel: "Upper calories", keyboard: .numberPad)
                    if showsValidation, let rangeError { validationMessage(rangeError) }
                }

                Section("Macros") {
                    numericRow("Protein g", text: $protein, field: .protein, accessibilityLabel: "Protein grams", keyboard: .decimalPad)
                    numericRow("Carbohydrate g", text: $carbohydrate, field: .carbohydrate, accessibilityLabel: "Carbohydrate grams", keyboard: .decimalPad)
                    numericRow("Fat g", text: $fat, field: .fat, accessibilityLabel: "Fat grams", keyboard: .decimalPad)
                    numericRow("Fibre g", text: $fibre, field: .fibre, accessibilityLabel: "Fibre grams", keyboard: .decimalPad)
                    if showsValidation, let macroError { validationMessage(macroError) }
                }

                if let saveError {
                    Section { validationMessage(saveError) }
                }
            }
            .navigationTitle(originalMeal == nil ? "Manual Entry" : "Edit meal")
            .navigationBarTitleDisplayMode(.inline)
            .onChange(of: focusedField) { previousField, field in
                if previousField == .lower {
                    lowerCaloriesInput.endEditing()
                }
                if previousField == .upper {
                    upperCaloriesInput.endEditing()
                }
                guard field != nil else { return }
                showsValidation = true
                if field == .lower {
                    lowerCaloriesInput.beginEditing(virtualValue: bestCalories)
                }
                if field == .upper {
                    upperCaloriesInput.beginEditing(virtualValue: bestCalories)
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Confirm meal") { validateAndSave() }
                        .disabled(!canSave)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { focusedField = nil }
                }
            }
        }
    }

    private var lowerCaloriesBinding: Binding<String> {
        Binding(
            get: { lowerCaloriesInput.overrideValue ?? bestCalories },
            set: { updatedValue in
                lowerCaloriesInput.update(updatedValue, virtualValue: bestCalories)
            }
        )
    }

    private var upperCaloriesBinding: Binding<String> {
        Binding(
            get: { upperCaloriesInput.overrideValue ?? bestCalories },
            set: { updatedValue in
                upperCaloriesInput.update(updatedValue, virtualValue: bestCalories)
            }
        )
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var nameError: String? {
        trimmedName.isEmpty ? "Meal name is required" : nil
    }

    private var bestValue: Int? {
        guard let value = Int(bestCalories), (1...10_000).contains(value) else { return nil }
        return value
    }

    private var bestError: String? {
        bestValue == nil ? "Best calories must be between 1 and 10,000" : nil
    }

    private var lowerValue: Int? {
        nonnegativeInteger(lowerCaloriesInput.overrideValue ?? bestCalories)
    }

    private var upperValue: Int? {
        nonnegativeInteger(upperCaloriesInput.overrideValue ?? bestCalories)
    }

    private var rangeError: String? {
        guard let lowerValue, let bestValue, let upperValue else {
            return "Lower and upper calories must be whole numbers of 0 or more"
        }
        return lowerValue <= bestValue && bestValue <= upperValue
            ? nil
            : "Calories must follow lower, best, then upper"
    }

    private var macroValues: [Double]? {
        let strings = [protein, carbohydrate, fat, fibre]
        let values = strings.map { value -> Double? in
            if value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return 0 }
            guard let parsed = Double(value), parsed.isFinite, (0...1_000).contains(parsed) else { return nil }
            return parsed
        }
        guard values.allSatisfy({ $0 != nil }) else { return nil }
        return values.compactMap { $0 }
    }

    private var macroError: String? {
        macroValues == nil ? "Macro grams must be numbers from 0 to 1,000" : nil
    }

    private var canSave: Bool {
        nameError == nil && bestError == nil && rangeError == nil && macroError == nil
    }

    private func nonnegativeInteger(_ text: String) -> Int? {
        guard let value = Int(text), value >= 0 else { return nil }
        return value
    }

    private func inputRow(
        _ label: String,
        prompt: String,
        text: Binding<String>,
        field: Field,
        accessibilityLabel: String,
        axis: Axis = .horizontal
    ) -> some View {
        LabeledContent(label) {
            TextField(prompt, text: text, axis: axis)
                .multilineTextAlignment(.trailing)
                .focused($focusedField, equals: field)
                .accessibilityLabel(accessibilityLabel)
                .accessibilityIdentifier(accessibilityLabel)
        }
    }

    private func numericRow(
        _ label: String,
        text: Binding<String>,
        field: Field,
        accessibilityLabel: String,
        keyboard: UIKeyboardType
    ) -> some View {
        LabeledContent(label) {
            TextField("0", text: text)
                .keyboardType(keyboard)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .focused($focusedField, equals: field)
                .accessibilityLabel(accessibilityLabel)
                .accessibilityIdentifier(accessibilityLabel)
        }
    }

    private func validationMessage(_ message: String) -> some View {
        Label(message, systemImage: "exclamationmark.circle.fill")
            .font(.caption)
            .foregroundStyle(MealEntryPalette.coral)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel(message)
    }

    private func validateAndSave() {
        showsValidation = true
        saveError = nil
        guard nameError == nil,
              let bestValue,
              let lowerValue,
              let upperValue,
              rangeError == nil,
              let macroValues else {
            focusFirstInvalidField()
            return
        }

        let values = NutritionValues(
            caloriesBest: bestValue,
            caloriesLower: lowerValue,
            caloriesUpper: upperValue,
            proteinGrams: macroValues[0],
            carbohydrateGrams: macroValues[1],
            fatGrams: macroValues[2],
            fibreGrams: macroValues[3]
        )
        let timestamp = Date()
        let meal = Meal(
            id: mealID,
            capturedAt: originalMeal?.capturedAt ?? timestamp,
            mealDate: originalMeal?.mealDate ?? mealDate,
            name: trimmedName,
            note: note.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
            source: originalMeal?.source ?? .manual,
            status: .confirmed,
            nutrition: values,
            confidence: originalMeal?.confidence,
            assumptions: originalMeal?.assumptions ?? [],
            clarificationAnswer: originalMeal?.clarificationAnswer,
            items: [MealItem(
                id: itemID,
                name: trimmedName,
                amount: 1,
                unit: "serving",
                nutrition: values,
                uncertaintyNote: nil
            )],
            revision: (originalMeal?.revision ?? 0) + 1,
            lastReconciledRevision: originalMeal?.lastReconciledRevision,
            healthKitSampleIDs: originalMeal?.healthKitSampleIDs ?? [],
            lastHealthKitError: nil,
            updatedAt: timestamp,
            deletedAt: nil
        )

        if let error = onSave(meal) {
            saveError = error
        } else {
            dismiss()
        }
    }

    private func focusFirstInvalidField() {
        if nameError != nil { focusedField = .name }
        else if bestError != nil { focusedField = .best }
        else if rangeError != nil { focusedField = .lower }
        else if macroValues == nil { focusedField = .protein }
    }

    private static func string(_ value: Double?) -> String {
        guard let value else { return "" }
        return value.rounded() == value ? String(Int(value)) : String(format: "%.1f", value)
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

private enum MealEntryPalette {
    static let coral = Color(red: 1.0, green: 0.45, blue: 0.38)
}
