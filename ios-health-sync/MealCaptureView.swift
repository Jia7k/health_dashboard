import PhotosUI
import SwiftUI
import UIKit

enum MealPhotoSourceChoice: Hashable, Sendable {
    case camera
    case library
    case fixture
}

struct MealCaptureRequest: Identifiable {
    let id = UUID()
    let source: MealPhotoSourceChoice
}

enum MealCaptureNote {
    static let maximumUnicodeScalars = 500

    struct LimitResult: Equatable {
        let text: String
        let didTruncate: Bool
    }

    static func limit(_ text: String) -> LimitResult {
        guard text.unicodeScalars.count > maximumUnicodeScalars else {
            return LimitResult(text: text, didTruncate: false)
        }

        var limited = ""
        limited.unicodeScalars.append(
            contentsOf: text.unicodeScalars.prefix(maximumUnicodeScalars)
        )
        return LimitResult(text: limited, didTruncate: true)
    }

    static func requestValue(_ text: String) -> String? {
        guard text.unicodeScalars.count <= maximumUnicodeScalars else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

@MainActor
final class MealPhotoPreparation: ObservableObject {
    @Published private(set) var photo: SanitizedMealPhoto?
    @Published private(set) var isProcessing = false

    private let preprocessor: any PhotoPreprocessing
    private var generation: UInt64 = 0
    private var task: Task<Void, Never>?

    init(preprocessor: any PhotoPreprocessing) {
        self.preprocessor = preprocessor
    }

    func prepare(
        _ originalData: Data,
        onPrepared: @escaping () -> Void = {},
        onFailure: @escaping (Error) -> Void = { _ in }
    ) {
        generation &+= 1
        let activeGeneration = generation
        task?.cancel()
        photo = nil
        isProcessing = true

        task = Task {
            do {
                let sanitized = try await Task.detached(priority: .userInitiated) { [preprocessor] in
                    try preprocessor.sanitize(originalData)
                }.value
                guard !Task.isCancelled, generation == activeGeneration else { return }
                photo = sanitized
                isProcessing = false
                task = nil
                onPrepared()
            } catch {
                guard !Task.isCancelled, generation == activeGeneration else { return }
                isProcessing = false
                task = nil
                onFailure(error)
            }
        }
    }

    func cancelAndClear() {
        generation &+= 1
        task?.cancel()
        task = nil
        photo = nil
        isProcessing = false
    }
}

struct MealCaptureView: View {
    let initialSource: MealPhotoSourceChoice
    let fixtureJPEG: Data?
    @ObservedObject var consent: AIConsentStore
    let onManualEntry: () -> Void
    let onClose: () -> Void

    @StateObject private var preparation: MealPhotoPreparation
    @State private var note = ""
    @State private var noteWasTruncated = false
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var showsPhotoPicker = false
    @State private var showsCamera = false
    @State private var showsConsent = false
    @State private var didOpenInitialSource = false
    @State private var errorMessage: String?
    @State private var sourceGeneration: UInt64 = 0
    @State private var loadingTask: Task<Void, Never>?

    init(
        initialSource: MealPhotoSourceChoice,
        preprocessor: any PhotoPreprocessing,
        fixtureJPEG: Data?,
        consent: AIConsentStore,
        onManualEntry: @escaping () -> Void,
        onClose: @escaping () -> Void
    ) {
        self.initialSource = initialSource
        self.fixtureJPEG = fixtureJPEG
        _consent = ObservedObject(wrappedValue: consent)
        self.onManualEntry = onManualEntry
        self.onClose = onClose
        _preparation = StateObject(
            wrappedValue: MealPhotoPreparation(preprocessor: preprocessor)
        )
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 1) {
                    sourceBand
                    photoBand
                    noteBand
                    actionBand
                }
                .padding(.bottom, 16)
            }
            .background(Color(uiColor: .systemBackground))
            .navigationTitle("Meal Photo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", action: close)
                }
            }
        }
        .preferredColorScheme(.dark)
        .photosPicker(
            isPresented: $showsPhotoPicker,
            selection: $selectedPhotoItem,
            matching: .images,
            preferredItemEncoding: .current
        )
        .fullScreenCover(isPresented: $showsCamera) {
            MealCameraPicker(
                onCapture: { image in
                    showsCamera = false
                    guard let data = image.jpegData(compressionQuality: 1) else {
                        errorMessage = PhotoPreprocessingError.invalidImage.localizedDescription
                        return
                    }
                    startPreparation(data)
                },
                onCancel: { showsCamera = false }
            )
            .ignoresSafeArea()
        }
        .sheet(isPresented: $showsConsent) {
            AIConsentView(
                consent: consent,
                onAccept: { showsConsent = false },
                onDecline: { showsConsent = false }
            )
            .interactiveDismissDisabled()
        }
        .alert("Photo unavailable", isPresented: showsError) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "Choose another photo.")
        }
        .onAppear {
            guard !didOpenInitialSource else { return }
            didOpenInitialSource = true
            DispatchQueue.main.async { open(initialSource) }
        }
        .onChange(of: selectedPhotoItem) { _, item in
            guard let item else { return }
            load(item)
        }
        .onDisappear(perform: releaseImageState)
    }

    private var sourceBand: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Photo source", systemImage: "camera.fill")
                .font(.headline)
                .foregroundStyle(.cyan)
            Button { open(.camera) } label: {
                Label("Take Photo", systemImage: "camera")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .tint(.cyan)
            .foregroundStyle(.black)
            Button { open(.library) } label: {
                Label("Choose Photo", systemImage: "photo.on.rectangle")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
            if fixtureJPEG != nil {
                Button { open(.fixture) } label: {
                    Label("Use test photo", systemImage: "testtube.2")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(uiColor: .secondarySystemBackground))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mealCapture.sources")
    }

    @ViewBuilder
    private var photoBand: some View {
        if preparation.isProcessing {
            HStack(spacing: 12) {
                ProgressView()
                Text("Removing photo metadata")
                    .font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, minHeight: 88, alignment: .leading)
            .padding(.horizontal, 16)
            .background(Color(uiColor: .tertiarySystemBackground))
            .accessibilityIdentifier("mealCapture.processing")
        } else if let photo = preparation.photo, let image = UIImage(data: photo.jpegData) {
            VStack(alignment: .leading, spacing: 12) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: 280)
                    .accessibilityLabel("Selected food photo with metadata removed")
                Label(
                    "Metadata removed | \(photo.pixelWidth) by \(photo.pixelHeight) pixels",
                    systemImage: "checkmark.shield.fill"
                )
                .font(.caption.weight(.semibold))
                .foregroundStyle(.mint)
                .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(Color(uiColor: .tertiarySystemBackground))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("mealCapture.photo")
        } else {
            Label("No photo selected", systemImage: "photo.badge.plus")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 88, alignment: .leading)
                .padding(.horizontal, 16)
                .background(Color(uiColor: .tertiarySystemBackground))
                .accessibilityIdentifier("mealCapture.empty")
        }
    }

    private var noteBand: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Optional note", systemImage: "text.alignleft")
                .font(.headline)
                .foregroundStyle(.mint)
            TextEditor(text: $note)
                .frame(minHeight: 88)
                .padding(8)
                .background(Color(uiColor: .secondarySystemBackground))
                .overlay {
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(Color.secondary.opacity(0.5), lineWidth: 1)
                }
                .accessibilityLabel("Optional meal note")
                .accessibilityIdentifier("mealCapture.note.input")
                .onChange(of: note) { _, value in
                    let result = MealCaptureNote.limit(value)
                    if result.didTruncate {
                        note = result.text
                        noteWasTruncated = true
                    } else if value.unicodeScalars.count < MealCaptureNote.maximumUnicodeScalars {
                        noteWasTruncated = false
                    }
                }
            HStack {
                if noteWasTruncated {
                    Label("Note limited to 500 characters.", systemImage: "exclamationmark.circle.fill")
                        .foregroundStyle(.yellow)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Text("\(note.unicodeScalars.count)/\(MealCaptureNote.maximumUnicodeScalars) characters")
                    .foregroundStyle(noteWasTruncated ? .yellow : .secondary)
                    .accessibilityIdentifier("mealCapture.note.counter")
            }
            .font(.caption)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(uiColor: .secondarySystemBackground))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mealCapture.note")
    }

    private var actionBand: some View {
        VStack(alignment: .leading, spacing: 10) {
            if preparation.photo != nil {
                if consent.hasCurrentConsent {
                    Label("Photo ready for analysis", systemImage: "checkmark.circle.fill")
                        .font(.headline)
                        .foregroundStyle(.mint)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("mealCapture.ready")
                } else {
                    Button { showsConsent = true } label: {
                        Label("Review AI consent", systemImage: "hand.raised.fill")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.mint)
                    .foregroundStyle(.black)
                }
            }
            Button(action: useManualEntry) {
                Label("Manual Entry", systemImage: "square.and.pencil")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("mealCapture.manualEntry")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(uiColor: .tertiarySystemBackground))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mealCapture.actions")
    }

    private var showsError: Binding<Bool> {
        Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )
    }

    private func open(_ source: MealPhotoSourceChoice) {
        switch source {
        case .camera:
            guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
                errorMessage = "Camera is unavailable. Choose a photo or use Manual Entry."
                return
            }
            showsCamera = true
        case .library:
            showsPhotoPicker = true
        case .fixture:
            guard let fixtureJPEG else {
                errorMessage = "The test photo is unavailable."
                return
            }
            startPreparation(fixtureJPEG)
        }
    }

    private func load(_ item: PhotosPickerItem) {
        sourceGeneration &+= 1
        let activeGeneration = sourceGeneration
        loadingTask?.cancel()
        preparation.cancelAndClear()
        loadingTask = Task {
            defer { selectedPhotoItem = nil }
            do {
                guard let data = try await item.loadTransferable(type: Data.self) else {
                    throw PhotoPreprocessingError.invalidImage
                }
                guard !Task.isCancelled, sourceGeneration == activeGeneration else { return }
                preparation.prepare(
                    data,
                    onPrepared: presentConsentIfNeeded,
                    onFailure: showPreparationError
                )
            } catch {
                guard !Task.isCancelled, sourceGeneration == activeGeneration else { return }
                errorMessage = error.localizedDescription
            }
        }
    }

    private func startPreparation(_ originalData: Data) {
        sourceGeneration &+= 1
        loadingTask?.cancel()
        loadingTask = nil
        errorMessage = nil
        preparation.prepare(
            originalData,
            onPrepared: presentConsentIfNeeded,
            onFailure: showPreparationError
        )
    }

    private func presentConsentIfNeeded() {
        if !consent.hasCurrentConsent {
            showsConsent = true
        }
    }

    private func showPreparationError(_ error: Error) {
        errorMessage = error.localizedDescription
    }

    private func releaseImageState() {
        sourceGeneration &+= 1
        loadingTask?.cancel()
        loadingTask = nil
        selectedPhotoItem = nil
        preparation.cancelAndClear()
        note = ""
        noteWasTruncated = false
    }

    private func close() {
        releaseImageState()
        onClose()
    }

    private func useManualEntry() {
        releaseImageState()
        onManualEntry()
    }
}

struct MealCameraPicker: UIViewControllerRepresentable {
    let onCapture: (UIImage) -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onCapture: onCapture, onCancel: onCancel)
    }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.cameraCaptureMode = .photo
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_: UIImagePickerController, context _: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onCapture: (UIImage) -> Void
        let onCancel: () -> Void

        init(onCapture: @escaping (UIImage) -> Void, onCancel: @escaping () -> Void) {
            self.onCapture = onCapture
            self.onCancel = onCancel
        }

        func imagePickerController(
            _: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            guard let image = info[.originalImage] as? UIImage else {
                onCancel()
                return
            }
            onCapture(image)
        }

        func imagePickerControllerDidCancel(_: UIImagePickerController) {
            onCancel()
        }
    }
}

enum FixtureMealPhoto {
    static func makeJPEG() -> Data {
        let size = CGSize(width: 640, height: 480)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.jpegData(withCompressionQuality: 0.9) { context in
            UIColor(red: 0.07, green: 0.11, blue: 0.16, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor(white: 0.92, alpha: 1).setFill()
            context.cgContext.fillEllipse(in: CGRect(x: 110, y: 30, width: 420, height: 420))
            UIColor(red: 0.93, green: 0.48, blue: 0.24, alpha: 1).setFill()
            context.cgContext.fillEllipse(in: CGRect(x: 180, y: 110, width: 180, height: 150))
            UIColor(red: 0.20, green: 0.68, blue: 0.46, alpha: 1).setFill()
            context.cgContext.fillEllipse(in: CGRect(x: 330, y: 215, width: 120, height: 95))
            UIColor(red: 0.95, green: 0.82, blue: 0.42, alpha: 1).setFill()
            context.cgContext.fillEllipse(in: CGRect(x: 210, y: 275, width: 155, height: 95))
        }
    }
}
