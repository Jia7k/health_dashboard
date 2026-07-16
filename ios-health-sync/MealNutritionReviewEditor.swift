import SwiftUI
import UIKit

struct MealNutritionReviewEditor: View {
    private static let autosaveErrorAnchor = "mealNutritionEditor.autosave.error.anchor"

    let onSave: (ReviewedMealEstimate, Date, String?) -> Void
    let onReviewItems: (ReviewedMealEstimate, Date, String?) -> Void
    let onAutosave: (ReviewedMealEstimate, Date, String?) -> String?
    let onCancel: () -> Void

    @Environment(\.scenePhase) private var scenePhase
    @State private var review: ReviewedMealEstimate
    @State private var timestamp: Date
    @State private var note: String
    @State private var lower: String
    @State private var best: String
    @State private var upper: String
    @State private var protein: String
    @State private var carbs: String
    @State private var fat: String
    @State private var fibre: String
    @State private var backgroundSaveError: String?
    @State private var pendingAutosaveErrorPresentation = false
    @State private var autosaveErrorPresentationRequest = 0
    @FocusState private var focusedField: EditorField?
    @AccessibilityFocusState private var focusedError: EditorErrorFocus?

    init(
        review: ReviewedMealEstimate,
        timestamp: Date,
        note: String?,
        onSave: @escaping (ReviewedMealEstimate, Date, String?) -> Void,
        onReviewItems: @escaping (ReviewedMealEstimate, Date, String?) -> Void,
        onAutosave: @escaping (ReviewedMealEstimate, Date, String?) -> String?,
        onCancel: @escaping () -> Void
    ) {
        self.onSave = onSave
        self.onReviewItems = onReviewItems
        self.onAutosave = onAutosave
        self.onCancel = onCancel
        let values = review.effectiveNutrition
        _review = State(initialValue: review)
        _timestamp = State(initialValue: timestamp)
        _note = State(initialValue: note ?? "")
        _lower = State(initialValue: String(values.caloriesLower))
        _best = State(initialValue: String(values.caloriesBest))
        _upper = State(initialValue: String(values.caloriesUpper))
        _protein = State(initialValue: String(values.proteinGrams))
        _carbs = State(initialValue: String(values.carbohydrateGrams))
        _fat = State(initialValue: String(values.fatGrams))
        _fibre = State(initialValue: String(values.fibreGrams))
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                Form {
                    Section("Meal") {
                        labeledTextField(
                            "Meal name",
                            text: $review.estimate.mealName,
                            identifier: "mealNutritionEditor.mealName",
                            focus: .mealName
                        )
                        if let message = errors.mealName {
                            fieldError(message, identifier: "mealNutritionEditor.mealName.error")
                                .accessibilityFocused($focusedError, equals: .mealName)
                        }
                        DatePicker(
                            "Local meal time",
                            selection: $timestamp,
                            displayedComponents: [.date, .hourAndMinute]
                        )
                        .datePickerStyle(.compact)
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("mealNutritionEditor.timestamp")
                        labeledTextEditor(
                            "Optional note",
                            text: $note,
                            identifier: "mealNutritionEditor.note"
                        )
                        if let message = errors.note {
                            fieldError(message, identifier: "mealNutritionEditor.note.error")
                                .accessibilityFocused($focusedError, equals: .note)
                        }
                    }

                    Section("Estimated calories") {
                        integerField(
                            "Lower",
                            text: $lower,
                            identifier: "mealNutritionEditor.caloriesLower",
                            focus: .lower
                        )
                        integerField(
                            "Best",
                            text: $best,
                            identifier: "mealNutritionEditor.caloriesBest",
                            focus: .best
                        )
                        integerField(
                            "Upper",
                            text: $upper,
                            identifier: "mealNutritionEditor.caloriesUpper",
                            focus: .upper
                        )
                        if let message = errors.calories {
                            fieldError(message, identifier: "mealNutritionEditor.calories.error")
                                .accessibilityFocused($focusedError, equals: .calories)
                        }
                    }

                    Section("Estimated macros") {
                        decimalField(
                            "Protein (g)",
                            text: $protein,
                            identifier: "mealNutritionEditor.protein",
                            focus: .protein
                        )
                        decimalField(
                            "Carbohydrates (g)",
                            text: $carbs,
                            identifier: "mealNutritionEditor.carbs",
                            focus: .carbs
                        )
                        decimalField(
                            "Fat (g)",
                            text: $fat,
                            identifier: "mealNutritionEditor.fat",
                            focus: .fat
                        )
                        decimalField(
                            "Fibre (g)",
                            text: $fibre,
                            identifier: "mealNutritionEditor.fibre",
                            focus: .fibre
                        )
                        if let message = errors.macros {
                            fieldError(message, identifier: "mealNutritionEditor.macros.error")
                                .accessibilityFocused($focusedError, equals: .macros)
                        }
                    }

                    Section("Detected items") {
                        Button(
                            "Review \(review.estimate.items.count) detected items",
                            action: reviewItems
                        )
                        .frame(minHeight: 44)
                        .disabled(!errors.isEmpty)
                        .accessibilityIdentifier("mealNutritionEditor.items")
                    }

                    if let backgroundSaveError {
                        Section {
                            fieldError(
                                backgroundSaveError,
                                identifier: "mealNutritionEditor.autosave.error"
                            )
                            .accessibilityFocused($focusedError, equals: .autosave)
                        }
                        .id(Self.autosaveErrorAnchor)
                    }
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: autosaveErrorPresentationRequest) { _, _ in
                    revealAutosaveError(using: proxy)
                }
            }
            .navigationTitle("Edit Meal Values")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .disabled(!errors.isEmpty)
                        .accessibilityIdentifier("mealNutritionEditor.save")
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { focusedField = nil }
                }
            }
        }
        .preferredColorScheme(.dark)
        .interactiveDismissDisabled()
        .onChange(of: errors) { oldErrors, newErrors in
            announceFirstNewError(from: oldErrors, to: newErrors)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background,
               let output = validatedOutput() {
                backgroundSaveError = onAutosave(output.review, timestamp, output.note)
                pendingAutosaveErrorPresentation = backgroundSaveError != nil
            }
            if phase == .active,
               pendingAutosaveErrorPresentation,
               backgroundSaveError != nil {
                pendingAutosaveErrorPresentation = false
                DispatchQueue.main.async {
                    autosaveErrorPresentationRequest += 1
                }
            }
        }
    }

    private var errors: EditorErrors {
        let trimmedName = review.estimate.mealName
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let parsedLower = Int(lower)
        let parsedBest = Int(best)
        let parsedUpper = Int(upper)
        let parsedMacros = [protein, carbs, fat, fibre].compactMap(Double.init)

        let calorieError: String?
        if let parsedLower, let parsedBest, let parsedUpper,
           parsedLower >= 0,
           (1...10_000).contains(parsedBest),
           (1...12_000).contains(parsedUpper),
           parsedLower <= parsedBest,
           parsedBest <= parsedUpper {
            calorieError = nil
        } else {
            calorieError = "Use ordered lower, best, and upper calories; best is 1 to 10,000 and upper is at most 12,000."
        }

        return EditorErrors(
            mealName: trimmedName.isEmpty
                || review.estimate.mealName.unicodeScalars.count > 200
                ? "Enter a meal name up to 200 characters."
                : nil,
            note: note.unicodeScalars.count > MealCaptureNote.maximumUnicodeScalars
                ? "Keep the optional note to 500 characters."
                : nil,
            calories: calorieError,
            macros: parsedMacros.count == 4
                && parsedMacros.allSatisfy { $0.isFinite && (0...1_000).contains($0) }
                ? nil
                : "Each macro must be from 0 to 1,000 grams."
        )
    }

    private func labeledTextField(
        _ title: String,
        text: Binding<String>,
        identifier: String,
        focus: EditorField
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline.weight(.semibold))
            TextField(title, text: text)
                .focused($focusedField, equals: focus)
                .frame(minHeight: 44)
                .accessibilityLabel(title)
                .accessibilityIdentifier(identifier)
        }
    }

    private func integerField(
        _ title: String,
        text: Binding<String>,
        identifier: String,
        focus: EditorField
    ) -> some View {
        labeledNumericField(
            title,
            text: text,
            identifier: identifier,
            keyboardType: .numberPad,
            focus: focus
        )
    }

    private func decimalField(
        _ title: String,
        text: Binding<String>,
        identifier: String,
        focus: EditorField
    ) -> some View {
        labeledNumericField(
            title,
            text: text,
            identifier: identifier,
            keyboardType: .decimalPad,
            focus: focus
        )
    }

    private func labeledNumericField(
        _ title: String,
        text: Binding<String>,
        identifier: String,
        keyboardType: UIKeyboardType,
        focus: EditorField
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline.weight(.semibold))
            TextField(title, text: text)
                .keyboardType(keyboardType)
                .focused($focusedField, equals: focus)
                .frame(minHeight: 44)
                .accessibilityLabel(title)
                .accessibilityIdentifier(identifier)
        }
    }

    private func labeledTextEditor(
        _ title: String,
        text: Binding<String>,
        identifier: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline.weight(.semibold))
            TextEditor(text: text)
                .focused($focusedField, equals: .note)
                .frame(minHeight: 96)
                .accessibilityLabel(title)
                .accessibilityIdentifier(identifier)
        }
    }

    private func fieldError(_ message: String, identifier: String) -> some View {
        Label(message, systemImage: "exclamationmark.circle.fill")
            .font(.caption)
            .foregroundStyle(.yellow)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier(identifier)
    }

    private func announceFirstNewError(from oldErrors: EditorErrors, to newErrors: EditorErrors) {
        guard oldErrors.isEmpty, !newErrors.isEmpty,
              let first = newErrors.first else { return }
        focusedError = first.focus
        UIAccessibility.post(notification: .announcement, argument: first.message)
    }

    private func revealAutosaveError(using proxy: ScrollViewProxy) {
        guard let backgroundSaveError else { return }
        proxy.scrollTo(Self.autosaveErrorAnchor, anchor: .center)
        DispatchQueue.main.async {
            focusedError = .autosave
            UIAccessibility.post(
                notification: .announcement,
                argument: backgroundSaveError
            )
        }
    }

    private func validatedOutput() -> (review: ReviewedMealEstimate, note: String?)? {
        guard errors.isEmpty,
              let lower = Int(lower),
              let best = Int(best),
              let upper = Int(upper),
              let protein = Double(protein),
              let carbs = Double(carbs),
              let fat = Double(fat),
              let fibre = Double(fibre) else {
            return nil
        }
        var output = review
        output.estimate.mealName = output.estimate.mealName
            .trimmingCharacters(in: .whitespacesAndNewlines)
        output.nutritionOverride = NutritionValues(
            caloriesBest: best,
            caloriesLower: lower,
            caloriesUpper: upper,
            proteinGrams: protein,
            carbohydrateGrams: carbs,
            fatGrams: fat,
            fibreGrams: fibre
        )
        guard let validated = try? ReviewedMealEstimateValidator.validated(output) else {
            return nil
        }
        return (validated, MealCaptureNote.requestValue(note))
    }

    private func save() {
        guard let output = validatedOutput() else { return }
        onSave(output.review, timestamp, output.note)
    }

    private func reviewItems() {
        guard let output = validatedOutput() else { return }
        onReviewItems(output.review, timestamp, output.note)
    }
}

private struct EditorErrors: Equatable {
    let mealName: String?
    let note: String?
    let calories: String?
    let macros: String?

    var isEmpty: Bool {
        mealName == nil && note == nil && calories == nil && macros == nil
    }

    var first: (focus: EditorErrorFocus, message: String)? {
        if let mealName { return (.mealName, mealName) }
        if let note { return (.note, note) }
        if let calories { return (.calories, calories) }
        if let macros { return (.macros, macros) }
        return nil
    }
}

private enum EditorErrorFocus: Hashable {
    case mealName
    case note
    case calories
    case macros
    case autosave
}

private enum EditorField: Hashable {
    case mealName
    case note
    case lower
    case best
    case upper
    case protein
    case carbs
    case fat
    case fibre
}
