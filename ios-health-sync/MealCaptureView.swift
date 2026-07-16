import AVFoundation
import CoreTransferable
import ImageIO
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

enum MealPhotoSourceChoice: Hashable, Sendable {
    case camera
    case library
    case fixture
    case pending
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
    private var pendingRequest: Request?
    private var activeWorker: Task<SanitizedMealPhoto, Error>?
    private var activeWorkerID: UUID?
    private var activeGeneration: UInt64?
    private var activeCallbacks: Callbacks?
    private var completionTask: Task<Void, Never>?

    private struct Request {
        let input: MealPhotoInput
        let generation: UInt64
        let preservesCurrentPhoto: Bool
        let callbacks: Callbacks
    }

    private struct Callbacks {
        let onPrepared: () -> Void
        let onFailure: (Error) -> Void
    }

    init(preprocessor: any PhotoPreprocessing) {
        self.preprocessor = preprocessor
    }

    var isReadyForAnalysis: Bool {
        photo != nil && !isProcessing
    }

    func prepare(
        _ originalData: Data,
        preservesCurrentPhoto: Bool = false,
        onPrepared: @escaping () -> Void = {},
        onFailure: @escaping (Error) -> Void = { _ in }
    ) {
        prepare(
            .encodedData(originalData),
            preservesCurrentPhoto: preservesCurrentPhoto,
            onPrepared: onPrepared,
            onFailure: onFailure
        )
    }

    func prepare(
        _ input: MealPhotoInput,
        preservesCurrentPhoto: Bool = false,
        onPrepared: @escaping () -> Void = {},
        onFailure: @escaping (Error) -> Void = { _ in }
    ) {
        generation &+= 1
        activeWorker?.cancel()
        activeCallbacks = nil
        pendingRequest = Request(
            input: input,
            generation: generation,
            preservesCurrentPhoto: preservesCurrentPhoto,
            callbacks: Callbacks(onPrepared: onPrepared, onFailure: onFailure)
        )
        if !preservesCurrentPhoto {
            photo = nil
        }
        isProcessing = true
        startPendingRequestIfPossible()
    }

    private func startPendingRequestIfPossible() {
        guard activeWorker == nil, let request = pendingRequest else { return }
        pendingRequest = nil
        let workerID = UUID()
        let input = request.input
        let requestGeneration = request.generation
        let worker = Task.detached(priority: .userInitiated) { [preprocessor] in
            try preprocessor.sanitize(input)
        }
        activeWorker = worker
        activeWorkerID = workerID
        activeGeneration = requestGeneration
        activeCallbacks = request.callbacks
        completionTask = Task { [weak self] in
            let result = await worker.result
            self?.finishWorker(workerID, generation: requestGeneration, result: result)
        }
    }

    private func finishWorker(
        _ workerID: UUID,
        generation requestGeneration: UInt64,
        result: Result<SanitizedMealPhoto, Error>
    ) {
        guard activeWorkerID == workerID else { return }
        let callbacks = activeCallbacks
        activeWorker = nil
        activeWorkerID = nil
        activeGeneration = nil
        activeCallbacks = nil
        completionTask = nil

        if pendingRequest != nil {
            startPendingRequestIfPossible()
            return
        }
        guard requestGeneration == generation else {
            isProcessing = false
            return
        }

        isProcessing = false
        switch result {
        case let .success(sanitized):
            photo = sanitized
            callbacks?.onPrepared()
        case let .failure(error):
            guard !(error is CancellationError) else { return }
            callbacks?.onFailure(error)
        }
    }

    func cancelAndClear() {
        generation &+= 1
        pendingRequest = nil
        activeCallbacks = nil
        activeWorker?.cancel()
        photo = nil
        isProcessing = false
    }

    deinit {
        activeWorker?.cancel()
        completionTask?.cancel()
    }
}

enum MealDraftWorkflowError: Error, Equatable, LocalizedError {
    case consentRequired
    case replacementRequiresConfirmation
    case analysisAlreadyRunning
    case draftUnavailable

    var errorDescription: String? {
        switch self {
        case .consentRequired:
            return "Current AI consent is required before analysis."
        case .replacementRequiresConfirmation:
            return "Review or discard the existing meal draft first."
        case .analysisAlreadyRunning:
            return "A meal analysis is already running."
        case .draftUnavailable:
            return "The meal draft is unavailable."
        }
    }
}

enum MealDraftPublicMessage {
    static let storageFailure = "Meal draft changes could not be saved. Try again."
    static let confirmationFailure = "The meal could not be confirmed. Try again."
    static let photoFailure = "That photo could not be prepared. Choose another photo or use Manual Entry."

    static func captureError(_ error: Error) -> String {
        if let error = error as? PhotoPreprocessingError {
            switch error {
            case .invalidImage:
                return "That photo could not be read. Choose another photo or use Manual Entry."
            case .encodedInputTooLarge:
                return "That photo file is too large. Choose a smaller photo or use Manual Entry."
            case .imageDimensionsTooLarge:
                return "That photo has too many pixels. Choose a smaller photo or use Manual Entry."
            case .imageTooComplex:
                return "That photo is too complex. Choose another photo or use Manual Entry."
            }
        }
        if let error = error as? MealDraftWorkflowError {
            switch error {
            case .consentRequired:
                return "Current AI consent is required before analysis."
            case .replacementRequiresConfirmation:
                return "Review or discard the existing meal draft first."
            case .analysisAlreadyRunning:
                return "A meal analysis is already running."
            case .draftUnavailable:
                return "The meal draft is unavailable. Try again."
            }
        }
        return photoFailure
    }

    static func workflowError(_ error: Error) -> String {
        if error is MealDraftWorkflowError {
            return captureError(error)
        }
        return storageFailure
    }
}

@MainActor
final class MealDraftWorkflow: ObservableObject {
    typealias AnalyzerFactory = @MainActor () throws -> any MealAnalyzing

    @Published private(set) var draft: PendingMealDraft?
    @Published private(set) var isAnalyzing = false

    private let store: any PendingMealDraftStoring
    private let consent: AIConsentStore
    private let analyzerFactory: AnalyzerFactory
    private let now: () -> Date
    private let localeIdentifier: () -> String
    private let timeZoneIdentifier: () -> String
    private let makeUUID: () -> UUID
    private let onDraftChange: (PendingMealDraft?) -> Void
    private var generation: UInt64 = 0
    private var analysisTask: Task<Void, Never>?
    private var validatedDraftAwaitingPersistence: PendingMealDraft?

    init(
        store: any PendingMealDraftStoring,
        initialDraft: PendingMealDraft? = nil,
        consent: AIConsentStore,
        analyzerFactory: @escaping AnalyzerFactory,
        now: @escaping () -> Date = { Date() },
        localeIdentifier: @escaping () -> String = { Locale.current.identifier },
        timeZoneIdentifier: @escaping () -> String = { TimeZone.current.identifier },
        makeUUID: @escaping () -> UUID = { UUID() },
        onDraftChange: @escaping (PendingMealDraft?) -> Void = { _ in }
    ) {
        self.store = store
        self.consent = consent
        self.analyzerFactory = analyzerFactory
        self.now = now
        self.localeIdentifier = localeIdentifier
        self.timeZoneIdentifier = timeZoneIdentifier
        self.makeUUID = makeUUID
        self.onDraftChange = onDraftChange
        draft = initialDraft
    }

    var captureTimestamp: Date { now() }

    func synchronizeRestoredDraft(_ restoredDraft: PendingMealDraft?) {
        guard analysisTask == nil else { return }
        if !sameDraftPayload(restoredDraft, validatedDraftAwaitingPersistence) {
            validatedDraftAwaitingPersistence = nil
        }
        draft = restoredDraft
    }

    func submit(
        sanitizedJPEG: Data,
        note: String?,
        mealTimestamp: Date
    ) throws {
        guard analysisTask == nil else {
            throw MealDraftWorkflowError.analysisAlreadyRunning
        }
        guard draft == nil else {
            throw MealDraftWorkflowError.replacementRequiresConfirmation
        }
        guard consent.hasCurrentConsent else {
            throw MealDraftWorkflowError.consentRequired
        }
        let normalizedNote: String?
        if let note {
            guard note.unicodeScalars.count <= MealCaptureNote.maximumUnicodeScalars else {
                throw PendingMealDraftValidationError.invalidNote
            }
            let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
            normalizedNote = trimmed.isEmpty ? nil : trimmed
        } else {
            normalizedNote = nil
        }
        let timestamp = now()
        let draft = PendingMealDraft(
            id: makeUUID(),
            requestId: makeUUID(),
            mealTimestamp: mealTimestamp,
            note: normalizedNote,
            sanitizedJPEG: sanitizedJPEG,
            estimate: nil,
            nutritionOverride: nil,
            state: .captured,
            lastPublicErrorCode: nil,
            createdAt: timestamp,
            updatedAt: timestamp
        )
        try PendingMealDraftValidator.validate(draft)
        try store.save(draft)
        publish(draft)
        try startUpload()
    }

    func retry() throws {
        guard analysisTask == nil else {
            throw MealDraftWorkflowError.analysisAlreadyRunning
        }
        if try persistValidatedDraftIfNeeded() { return }
        guard let draft, draft.state == .captured || draft.state == .failed else {
            throw MealDraftWorkflowError.draftUnavailable
        }
        guard consent.hasCurrentConsent else {
            try failCurrentDraft(code: .consentRequired)
            throw MealDraftWorkflowError.consentRequired
        }
        try startUpload()
    }

    func persistReview(
        reviewedEstimate: ReviewedMealEstimate,
        mealTimestamp: Date,
        note: String?
    ) throws {
        guard var persisted = draft,
              persisted.state == .needsReview,
              persisted.estimate != nil else {
            throw MealDraftWorkflowError.draftUnavailable
        }
        let reviewed = try ReviewedMealEstimateValidator.recalculated(reviewedEstimate)
        guard reviewed.estimate.requestId == persisted.requestId else {
            throw PendingMealDraftValidationError.invalidEstimate
        }
        let normalizedNote: String?
        if let note {
            guard note.unicodeScalars.count <= MealCaptureNote.maximumUnicodeScalars else {
                throw PendingMealDraftValidationError.invalidNote
            }
            let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
            normalizedNote = trimmed.isEmpty ? nil : trimmed
        } else {
            normalizedNote = nil
        }
        persisted.estimate = reviewed.estimate
        persisted.nutritionOverride = reviewed.nutritionOverride
        persisted.mealTimestamp = mealTimestamp
        persisted.note = normalizedNote
        persisted.lastPublicErrorCode = nil
        persisted.updatedAt = now()
        try PendingMealDraftValidator.validate(persisted)
        try store.save(persisted)
        publish(persisted)
    }

    func persistReview(
        reviewedEstimate: MealEstimate,
        mealTimestamp: Date
    ) throws {
        guard let draft else {
            throw MealDraftWorkflowError.draftUnavailable
        }
        try persistReview(
            reviewedEstimate: ReviewedMealEstimate(
                estimate: reviewedEstimate,
                nutritionOverride: draft.nutritionOverride
            ),
            mealTimestamp: mealTimestamp,
            note: draft.note
        )
    }

    func waitForCurrentAnalysis() async {
        let task = analysisTask
        await task?.value
    }

    func keepDraftAndCancel() async throws {
        generation &+= 1
        let task = analysisTask
        task?.cancel()
        await task?.value
        analysisTask = nil
        isAnalyzing = false
        if try persistValidatedDraftIfNeeded() { return }
        guard var draft else { return }
        if draft.state == .uploading {
            draft.state = .captured
            draft.lastPublicErrorCode = nil
            draft.updatedAt = now()
            try store.save(draft)
            publish(draft)
        }
    }

    func discardDraft() async throws {
        generation &+= 1
        let task = analysisTask
        task?.cancel()
        await task?.value
        analysisTask = nil
        isAnalyzing = false
        try store.delete()
        validatedDraftAwaitingPersistence = nil
        publish(nil)
    }

    func clearAfterConfirmation() {
        generation &+= 1
        analysisTask?.cancel()
        analysisTask = nil
        isAnalyzing = false
        validatedDraftAwaitingPersistence = nil
        publish(nil)
    }

    private func startUpload() throws {
        guard analysisTask == nil else {
            throw MealDraftWorkflowError.analysisAlreadyRunning
        }
        guard var draft else { throw MealDraftWorkflowError.draftUnavailable }
        guard consent.hasCurrentConsent else {
            try failCurrentDraft(code: .consentRequired)
            throw MealDraftWorkflowError.consentRequired
        }

        let analyzer: any MealAnalyzing
        do {
            analyzer = try analyzerFactory()
        } catch {
            try failCurrentDraft(code: publicCode(for: error))
            return
        }
        draft.state = .uploading
        draft.estimate = nil
        draft.nutritionOverride = nil
        draft.lastPublicErrorCode = nil
        draft.updatedAt = now()
        try store.save(draft)
        publish(draft)

        generation &+= 1
        let activeGeneration = generation
        let request = MealAnalysisRequest(
            requestId: draft.requestId,
            jpegData: draft.sanitizedJPEG,
            note: draft.note,
            locale: localeIdentifier(),
            timeZone: timeZoneIdentifier(),
            mealTimestamp: draft.mealTimestamp
        )
        isAnalyzing = true
        let task = Task { [weak self] in
            let result: Result<MealEstimate, Error>
            do {
                result = .success(try await analyzer.analyze(request))
            } catch {
                result = .failure(error)
            }
            self?.finishAnalysis(
                result,
                requestID: request.requestId,
                generation: activeGeneration
            )
        }
        analysisTask = task
    }

    private func finishAnalysis(
        _ result: Result<MealEstimate, Error>,
        requestID: UUID,
        generation activeGeneration: UInt64
    ) {
        guard activeGeneration == generation else { return }
        defer {
            analysisTask = nil
            isAnalyzing = false
        }
        guard var draft, draft.requestId == requestID else { return }

        switch result {
        case let .success(estimate):
            let validatedEstimate: MealEstimate
            do {
                validatedEstimate = try MealEstimateValidator.recalculated(estimate)
                guard validatedEstimate.requestId == requestID else {
                    throw MealAnalysisError.invalidResponse
                }
                draft.estimate = validatedEstimate
                draft.nutritionOverride = nil
                draft.state = .needsReview
                draft.lastPublicErrorCode = nil
                draft.updatedAt = now()
                try PendingMealDraftValidator.validate(draft)
            } catch {
                persistFailure(.invalidResponse, draft: draft)
                return
            }
            do {
                try store.save(draft)
                validatedDraftAwaitingPersistence = nil
                publish(draft)
            } catch {
                validatedDraftAwaitingPersistence = draft
                publishRetryableFallback(from: draft)
            }
        case let .failure(error):
            if error is CancellationError {
                draft.state = .captured
                draft.lastPublicErrorCode = nil
                draft.updatedAt = now()
                do {
                    try store.save(draft)
                    publish(draft)
                } catch {
                    publishRetryableFallback(from: draft)
                }
            } else {
                persistFailure(publicCode(for: error), draft: draft)
            }
        }
    }

    private func failCurrentDraft(code: MealAnalysisPublicErrorCode) throws {
        guard let draft else { throw MealDraftWorkflowError.draftUnavailable }
        var failed = draft
        failed.state = .failed
        failed.estimate = nil
        failed.nutritionOverride = nil
        failed.lastPublicErrorCode = code.rawValue
        failed.updatedAt = now()
        try store.save(failed)
        publish(failed)
    }

    private func persistFailure(
        _ code: MealAnalysisPublicErrorCode,
        draft: PendingMealDraft
    ) {
        validatedDraftAwaitingPersistence = nil
        var failed = draft
        failed.state = .failed
        failed.estimate = nil
        failed.nutritionOverride = nil
        failed.lastPublicErrorCode = code.rawValue
        failed.updatedAt = now()
        do {
            try store.save(failed)
            publish(failed)
        } catch {
            publishRetryableFallback(from: draft)
        }
    }

    private func publishRetryableFallback(from draft: PendingMealDraft) {
        var retryable = draft
        retryable.state = .captured
        retryable.estimate = nil
        retryable.nutritionOverride = nil
        retryable.lastPublicErrorCode = nil
        retryable.updatedAt = now()
        publish(retryable)
    }

    private func persistValidatedDraftIfNeeded() throws -> Bool {
        guard let validatedDraftAwaitingPersistence else { return false }
        guard sameDraftPayload(draft, validatedDraftAwaitingPersistence) else {
            self.validatedDraftAwaitingPersistence = nil
            return false
        }
        try store.save(validatedDraftAwaitingPersistence)
        self.validatedDraftAwaitingPersistence = nil
        publish(validatedDraftAwaitingPersistence)
        return true
    }

    private func sameDraftPayload(
        _ lhs: PendingMealDraft?,
        _ rhs: PendingMealDraft?
    ) -> Bool {
        guard let lhs, let rhs else { return lhs == nil && rhs == nil }
        return lhs.id == rhs.id
            && lhs.requestId == rhs.requestId
            && lhs.mealTimestamp == rhs.mealTimestamp
            && lhs.note == rhs.note
            && lhs.sanitizedJPEG == rhs.sanitizedJPEG
    }

    private func publicCode(for error: Error) -> MealAnalysisPublicErrorCode {
        guard let error = error as? MealAnalysisError else { return .unavailable }
        switch error {
        case .invalidEndpoint, .accessTokenMissing:
            return .configurationRequired
        case .authenticationRequired:
            return .authenticationRequired
        case .requestTooLarge:
            return .requestTooLarge
        case .rateLimited:
            return .rateLimited
        case .analysisRefused:
            return .analysisRefused
        case .timedOut:
            return .timedOut
        case .unavailable, .analysisAlreadyRunning:
            return .unavailable
        case .invalidRequest, .invalidResponse:
            return .invalidResponse
        case .updateRequired:
            return .updateRequired
        }
    }

    private func publish(_ draft: PendingMealDraft?) {
        self.draft = draft
        onDraftChange(draft)
    }
}

private struct BoundedMealPhotoTransfer: Transferable {
    let file: TemporaryMealPhotoFile

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(
            importedContentType: .image,
            shouldAttemptToOpenInPlace: true
        ) { received in
            BoundedMealPhotoTransfer(
                file: try TemporaryMealPhotoFile.copying(received.file)
            )
        }
    }
}

enum MealDraftExitDestination: Equatable {
    case close
    case manualEntry
}

struct MealPreparedPhotoExitIntent {
    private(set) var destination: MealDraftExitDestination?

    var isPresented: Bool {
        get { destination != nil }
        set {
            if !newValue {
                destination = nil
            }
        }
    }

    mutating func request(_ destination: MealDraftExitDestination) {
        self.destination = destination
    }

    mutating func consumeDestination() -> MealDraftExitDestination? {
        defer { destination = nil }
        return destination
    }
}

struct MealCaptureView: View {
    let initialSource: MealPhotoSourceChoice
    let fixtureJPEG: Data?
    @ObservedObject var consent: AIConsentStore
    @ObservedObject var workflow: MealDraftWorkflow
    let onManualEntry: () -> Void
    let onOpenSettings: () -> Void
    let onNeedsReview: () -> Void
    let onClose: () -> Void

    @StateObject private var preparation: MealPhotoPreparation
    @State private var note = ""
    @State private var noteWasTruncated = false
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var showsPhotoPicker = false
    @State private var showsCamera = false
    @State private var opensPhotoPickerAfterCamera = false
    @State private var showsConsent = false
    @State private var didOpenInitialSource = false
    @State private var errorMessage: String?
    @State private var sourceGeneration: UInt64 = 0
    @State private var loadingTask: Task<Void, Never>?
    @State private var showsDraftCloseOptions = false
    @State private var showsPreparedPhotoCloseOptions = false
    @State private var showsReplacePhotoOptions = false
    @State private var showsCameraAccessRecovery = false
    @State private var showsCameraUnavailable = false
    @State private var draftExitDestination: MealDraftExitDestination?
    @State private var preparedPhotoExitIntent = MealPreparedPhotoExitIntent()

    init(
        initialSource: MealPhotoSourceChoice,
        preprocessor: any PhotoPreprocessing,
        fixtureJPEG: Data?,
        consent: AIConsentStore,
        workflow: MealDraftWorkflow,
        onManualEntry: @escaping () -> Void,
        onOpenSettings: @escaping () -> Void,
        onNeedsReview: @escaping () -> Void,
        onClose: @escaping () -> Void
    ) {
        self.initialSource = initialSource
        self.fixtureJPEG = fixtureJPEG
        _consent = ObservedObject(wrappedValue: consent)
        _workflow = ObservedObject(wrappedValue: workflow)
        self.onManualEntry = onManualEntry
        self.onOpenSettings = onOpenSettings
        self.onNeedsReview = onNeedsReview
        self.onClose = onClose
        _preparation = StateObject(
            wrappedValue: MealPhotoPreparation(preprocessor: preprocessor)
        )
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 1) {
                    if workflow.draft == nil, preparation.photo == nil, !preparation.isProcessing {
                        sourceBand
                    }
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
        .fullScreenCover(
            isPresented: $showsCamera,
            onDismiss: openQueuedPhotoPicker
        ) {
            if let fixtureJPEG {
                FixtureMealCameraView(
                    jpegData: fixtureJPEG,
                    onCapture: finishCameraCapture,
                    onChoosePhoto: handOffCameraToLibrary,
                    onCancel: { showsCamera = false }
                )
            } else {
                MealCameraPicker(
                    onCapture: finishCameraCapture,
                    onFailure: { error in
                        showsCamera = false
                        errorMessage = MealDraftPublicMessage.captureError(error)
                    },
                    onChoosePhoto: handOffCameraToLibrary,
                    onCancel: { showsCamera = false }
                )
            }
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
        .alert("Camera access needed", isPresented: $showsCameraAccessRecovery) {
            Button("Open Settings") {
                guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                UIApplication.shared.open(url)
            }
            Button("Choose Photo") { showsPhotoPicker = true }
            Button("Manual Entry") { useManualEntry() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Allow camera access in Settings, choose a photo, or log the meal manually.")
        }
        .alert("Camera unavailable", isPresented: $showsCameraUnavailable) {
            Button("Choose Photo") { showsPhotoPicker = true }
            Button("Manual Entry") { useManualEntry() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Use a photo from your library or log the meal manually.")
        }
        .confirmationDialog(
            "Close meal draft?",
            isPresented: $showsDraftCloseOptions,
            titleVisibility: .visible
        ) {
            Button("Keep Draft") {
                Task {
                    do {
                        try await workflow.keepDraftAndCancel()
                        completeDraftExit()
                    } catch {
                        cancelDraftExit()
                        errorMessage = MealDraftPublicMessage.storageFailure
                    }
                }
            }
            Button("Discard Draft", role: .destructive) {
                Task {
                    do {
                        try await workflow.discardDraft()
                        completeDraftExit()
                    } catch {
                        cancelDraftExit()
                        errorMessage = MealDraftPublicMessage.storageFailure
                    }
                }
            }
            Button("Cancel", role: .cancel, action: cancelDraftExit)
        } message: {
            Text("The sanitized photo exists only in this pending draft until you confirm or discard it.")
        }
        .confirmationDialog(
            "Replace prepared photo?",
            isPresented: $showsReplacePhotoOptions,
            titleVisibility: .visible
        ) {
            Button("Take New Photo") {
                open(.camera)
            }
            Button("Choose Different Photo") {
                open(.library)
            }
            Button("Cancel") {}
        } message: {
            Text("The current sanitized photo will be removed. Your optional note stays in place.")
        }
        .confirmationDialog(
            "Discard prepared photo?",
            isPresented: $showsPreparedPhotoCloseOptions,
            titleVisibility: .visible
        ) {
            Button(role: .destructive) {
                completePreparedPhotoExit()
            } label: {
                Text("Discard Photo")
            }
            .accessibilityIdentifier("mealCapture.discardPreparedPhoto")
            Button("Keep Editing") {
                cancelPreparedPhotoExit()
            }
        } message: {
            Text("The sanitized photo has not been analyzed or logged.")
        }
        .onAppear {
            synchronizePersistedDraftFields()
            guard !didOpenInitialSource else { return }
            didOpenInitialSource = true
            DispatchQueue.main.async { open(initialSource) }
        }
        .onChange(of: selectedPhotoItem) { _, item in
            guard let item else { return }
            load(item)
        }
        .onChange(of: showsPreparedPhotoCloseOptions) { _, isPresented in
            preparedPhotoExitIntent.isPresented = isPresented
        }
        .onChange(of: workflow.draft?.state) { _, state in
            guard let state else { return }
            switch state {
            case .uploading:
                announce("Analyzing")
            case .failed:
                announce(publicErrorTitle(workflow.draft?.lastPublicErrorCode))
            case .needsReview:
                announce("Meal estimate ready for review")
                if draftExitDestination == nil, !preparedPhotoExitIntent.isPresented {
                    onNeedsReview()
                }
            case .captured:
                break
            }
        }
        .onChange(of: workflow.draft?.id) { _, _ in
            synchronizePersistedDraftFields()
        }
        .onDisappear(perform: releaseImageState)
        .interactiveDismissDisabled(workflow.draft != nil || preparation.photo != nil)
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
            .disabled(workflow.draft != nil)
            Button { open(.library) } label: {
                Label("Choose Photo", systemImage: "photo.on.rectangle")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
            .disabled(workflow.draft != nil)
            if fixtureJPEG != nil {
                Button { open(.fixture) } label: {
                    Label("Use test photo", systemImage: "testtube.2")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
                .disabled(workflow.draft != nil)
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
        if let draft = workflow.draft, let image = UIImage(data: draft.sanitizedJPEG) {
            VStack(alignment: .leading, spacing: 12) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: 280)
                    .accessibilityLabel("Persisted sanitized food photo used for Retry")
                Label("Persisted sanitized photo used for Retry", systemImage: "checkmark.shield.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.mint)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(Color(uiColor: .tertiarySystemBackground))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("mealCapture.photo")
        } else if preparation.isProcessing {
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
                Button {
                    showsReplacePhotoOptions = true
                } label: {
                    Label(
                        "Replace Photo",
                        systemImage: "arrow.triangle.2.circlepath.camera"
                    )
                    .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("mealCapture.replacePhoto")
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
                .disabled(workflow.draft != nil)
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
            if let draft = workflow.draft {
                draftStatus(draft)
            } else if preparation.isReadyForAnalysis {
                if consent.hasCurrentConsent {
                    Label("Photo ready for analysis", systemImage: "checkmark.circle.fill")
                        .font(.headline)
                        .foregroundStyle(.mint)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("mealCapture.ready")
                    Button(action: analyzePreparedPhoto) {
                        Label("Analyze Meal", systemImage: "sparkles")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.mint)
                    .foregroundStyle(.black)
                    .accessibilityIdentifier("mealCapture.analyze")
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
            openCamera()
        case .library:
            showsPhotoPicker = true
        case .fixture:
            guard let fixtureJPEG else {
                errorMessage = "The test photo is unavailable."
                return
            }
            startPreparation(.encodedData(fixtureJPEG))
        case .pending:
            break
        }
    }

    private func openCamera() {
        if fixtureJPEG != nil {
            showsCamera = true
            return
        }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .denied, .restricted:
            showsCameraAccessRecovery = true
        case .authorized, .notDetermined:
            guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
                showsCameraUnavailable = true
                return
            }
            showsCamera = true
        @unknown default:
            showsCameraUnavailable = true
        }
    }

    private func finishCameraCapture(_ input: MealPhotoInput) {
        showsCamera = false
        startPreparation(input)
    }

    private func handOffCameraToLibrary() {
        opensPhotoPickerAfterCamera = true
        showsCamera = false
    }

    private func openQueuedPhotoPicker() {
        guard opensPhotoPickerAfterCamera else { return }
        opensPhotoPickerAfterCamera = false
        showsPhotoPicker = true
    }

    private func load(_ item: PhotosPickerItem) {
        sourceGeneration &+= 1
        let activeGeneration = sourceGeneration
        loadingTask?.cancel()
        loadingTask = Task {
            defer { selectedPhotoItem = nil }
            do {
                guard let transfer = try await item.loadTransferable(
                    type: BoundedMealPhotoTransfer.self
                ) else {
                    throw PhotoPreprocessingError.invalidImage
                }
                guard !Task.isCancelled, sourceGeneration == activeGeneration else { return }
                preparation.prepare(
                    .temporaryFile(transfer.file),
                    preservesCurrentPhoto: preparation.photo != nil,
                    onPrepared: photoPrepared,
                    onFailure: showPreparationError
                )
            } catch {
                guard !Task.isCancelled, sourceGeneration == activeGeneration else { return }
                errorMessage = MealDraftPublicMessage.captureError(error)
            }
        }
    }

    private func startPreparation(_ input: MealPhotoInput) {
        sourceGeneration &+= 1
        loadingTask?.cancel()
        loadingTask = nil
        errorMessage = nil
        preparation.prepare(
            input,
            preservesCurrentPhoto: preparation.photo != nil,
            onPrepared: photoPrepared,
            onFailure: showPreparationError
        )
    }

    private func photoPrepared() {
        announce("Photo ready for analysis")
        presentConsentIfNeeded()
    }

    private func presentConsentIfNeeded() {
        guard preparation.isReadyForAnalysis else { return }
        if !consent.hasCurrentConsent {
            showsConsent = true
        }
    }

    private func showPreparationError(_ error: Error) {
        errorMessage = MealDraftPublicMessage.captureError(error)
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
        requestDraftExit(.close)
    }

    private func useManualEntry() {
        requestDraftExit(.manualEntry)
    }

    private func requestDraftExit(_ destination: MealDraftExitDestination) {
        if workflow.draft != nil {
            draftExitDestination = destination
            showsDraftCloseOptions = true
            return
        }
        if preparation.photo != nil {
            preparedPhotoExitIntent.request(destination)
            showsPreparedPhotoCloseOptions = true
            return
        }
        completeDraftExit(destination)
    }

    private func completePreparedPhotoExit() {
        guard let destination = preparedPhotoExitIntent.consumeDestination() else { return }
        showsPreparedPhotoCloseOptions = false
        completeDraftExit(destination)
    }

    private func cancelPreparedPhotoExit() {
        preparedPhotoExitIntent.isPresented = false
        showsPreparedPhotoCloseOptions = false
    }

    private func completeDraftExit(_ destination: MealDraftExitDestination? = nil) {
        guard let destination = destination ?? draftExitDestination else { return }
        draftExitDestination = nil
        releaseImageState()
        switch destination {
        case .close:
            onClose()
        case .manualEntry:
            onManualEntry()
        }
    }

    private func cancelDraftExit() {
        draftExitDestination = nil
        if workflow.draft?.state == .needsReview {
            DispatchQueue.main.async { onNeedsReview() }
        }
    }

    private func announce(_ message: String) {
        UIAccessibility.post(notification: .announcement, argument: message)
    }

    @ViewBuilder
    private func draftStatus(_ draft: PendingMealDraft) -> some View {
        switch draft.state {
        case .uploading:
            HStack(spacing: 12) {
                ProgressView()
                    .accessibilityIdentifier("mealCapture.analysis")
                Text("Analyzing sanitized photo")
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .captured:
            Label("Meal draft ready to analyze", systemImage: "clock.fill")
                .font(.headline)
                .foregroundStyle(.cyan)
                .fixedSize(horizontal: false, vertical: true)
            Button(action: retryDraft) {
                Label("Analyze Draft", systemImage: "sparkles")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .tint(.cyan)
            .foregroundStyle(.black)
            .accessibilityIdentifier("mealCapture.retry")
        case .failed:
            Label(publicErrorTitle(draft.lastPublicErrorCode), systemImage: "exclamationmark.triangle.fill")
                .font(.headline)
                .foregroundStyle(.yellow)
                .fixedSize(horizontal: false, vertical: true)
            Button(action: retryDraft) {
                Label("Retry", systemImage: "arrow.clockwise")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .tint(.cyan)
            .foregroundStyle(.black)
            .accessibilityIdentifier("mealCapture.retry")
            if draft.lastPublicErrorCode == MealAnalysisPublicErrorCode.configurationRequired.rawValue
                || draft.lastPublicErrorCode == MealAnalysisPublicErrorCode.authenticationRequired.rawValue {
                Button(action: onOpenSettings) {
                    Label("AI Settings", systemImage: "gearshape")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
            }
        case .needsReview:
            Button(action: onNeedsReview) {
                Label("Review Estimate", systemImage: "list.bullet.clipboard")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .tint(.mint)
            .foregroundStyle(.black)
        }
    }

    private func analyzePreparedPhoto() {
        guard preparation.isReadyForAnalysis, let photo = preparation.photo else { return }
        guard note.unicodeScalars.count <= MealCaptureNote.maximumUnicodeScalars else {
            errorMessage = "The optional note is too long."
            return
        }
        let requestNote = MealCaptureNote.requestValue(note)
        do {
            try workflow.submit(
                sanitizedJPEG: photo.jpegData,
                note: requestNote,
                mealTimestamp: workflow.captureTimestamp
            )
            preparation.cancelAndClear()
            note = ""
            noteWasTruncated = false
        } catch MealDraftWorkflowError.consentRequired {
            showsConsent = true
        } catch {
            errorMessage = MealDraftPublicMessage.workflowError(error)
        }
    }

    private func retryDraft() {
        do {
            try workflow.retry()
        } catch MealDraftWorkflowError.consentRequired {
            showsConsent = true
        } catch {
            errorMessage = MealDraftPublicMessage.workflowError(error)
        }
    }

    private func synchronizePersistedDraftFields() {
        guard let draft = workflow.draft else { return }
        note = draft.note ?? ""
        noteWasTruncated = false
    }

    private func publicErrorTitle(_ rawCode: String?) -> String {
        switch rawCode.flatMap(MealAnalysisPublicErrorCode.init(rawValue:)) {
        case .configurationRequired:
            return "Analysis needs AI Settings"
        case .authenticationRequired:
            return "Analysis authentication failed"
        case .requestTooLarge:
            return "Analysis request is too large"
        case .rateLimited:
            return "Analysis is rate limited"
        case .analysisRefused:
            return "Analysis was not available for this photo"
        case .timedOut:
            return "Analysis timed out"
        case .invalidResponse:
            return "Analysis response was invalid"
        case .updateRequired:
            return "Analysis requires an app update"
        case .consentRequired:
            return "Analysis needs current consent"
        case .unavailable, .none:
            return "Analysis unavailable"
        }
    }
}

struct MealCameraPicker: UIViewControllerRepresentable {
    let onCapture: (MealPhotoInput) -> Void
    let onFailure: (Error) -> Void
    let onChoosePhoto: () -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(
            onCapture: onCapture,
            onFailure: onFailure,
            onChoosePhoto: onChoosePhoto,
            onCancel: onCancel
        )
    }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.cameraCaptureMode = .photo
        picker.mediaTypes = [UTType.image.identifier]
        picker.allowsEditing = false
        picker.cameraDevice = .rear
        picker.cameraFlashMode = .off
        picker.showsCameraControls = false
        picker.delegate = context.coordinator

        let controller = MealCameraOverlayController(
            isFlashAvailable: UIImagePickerController.isFlashAvailable(for: .rear),
            canSwitchCamera: UIImagePickerController.isCameraDeviceAvailable(.front),
            onClose: onCancel,
            onChoosePhoto: onChoosePhoto,
            onFlashModeChanged: { [weak picker] mode in
                picker?.cameraFlashMode = mode.uiKitMode
            },
            onCameraPositionChanged: { [weak picker, weak coordinator = context.coordinator] position in
                let device = position.uiKitDevice
                guard UIImagePickerController.isCameraDeviceAvailable(device) else { return }
                picker?.cameraDevice = device
                coordinator?.overlayController?.updateFlashAvailability(
                    UIImagePickerController.isFlashAvailable(for: device)
                )
            },
            onCapture: { [weak picker] in picker?.takePicture() }
        )
        let host = UIHostingController(rootView: MealCameraOverlayView(controller: controller))
        host.view.backgroundColor = .clear
        host.view.frame = picker.view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        picker.addChild(host)
        picker.cameraOverlayView = host.view
        host.didMove(toParent: picker)
        context.coordinator.overlayController = controller
        context.coordinator.overlayHost = host
        return picker
    }

    func updateUIViewController(_: UIImagePickerController, context _: Context) {}

    static func dismantleUIViewController(
        _ picker: UIImagePickerController,
        coordinator: Coordinator
    ) {
        picker.cameraOverlayView = nil
        picker.delegate = nil
        coordinator.overlayHost?.willMove(toParent: nil)
        coordinator.overlayHost?.removeFromParent()
        coordinator.overlayController = nil
        coordinator.overlayHost = nil
    }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        var overlayController: MealCameraOverlayController?
        var overlayHost: UIHostingController<MealCameraOverlayView>?
        let onCapture: (MealPhotoInput) -> Void
        let onFailure: (Error) -> Void
        let onChoosePhoto: () -> Void
        let onCancel: () -> Void

        init(
            onCapture: @escaping (MealPhotoInput) -> Void,
            onFailure: @escaping (Error) -> Void,
            onChoosePhoto: @escaping () -> Void,
            onCancel: @escaping () -> Void
        ) {
            self.onCapture = onCapture
            self.onFailure = onFailure
            self.onChoosePhoto = onChoosePhoto
            self.onCancel = onCancel
        }

        func imagePickerController(
            _: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            if let sourceURL = info[.imageURL] as? URL {
                do {
                    onCapture(.temporaryFile(try TemporaryMealPhotoFile.copying(sourceURL)))
                } catch {
                    onFailure(error)
                }
                return
            }
            guard
                let image = info[.originalImage] as? UIImage,
                let cgImage = image.cgImage
            else {
                onFailure(PhotoPreprocessingError.invalidImage)
                return
            }
            onCapture(.cameraImage(
                cgImage,
                orientation: Self.cgOrientation(image.imageOrientation)
            ))
        }

        func imagePickerControllerDidCancel(_: UIImagePickerController) {
            onCancel()
        }

        private static func cgOrientation(
            _ orientation: UIImage.Orientation
        ) -> CGImagePropertyOrientation {
            switch orientation {
            case .up: return .up
            case .upMirrored: return .upMirrored
            case .down: return .down
            case .downMirrored: return .downMirrored
            case .left: return .left
            case .leftMirrored: return .leftMirrored
            case .right: return .right
            case .rightMirrored: return .rightMirrored
            @unknown default: return .up
            }
        }
    }
}

enum FixtureMealPhoto {
    static func makeJPEG() -> Data {
        let size = CGSize(width: 640, height: 480)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let image = renderer.image { context in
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
        return ImageIOJPEGEncoder().encode(image.cgImage!, quality: 0.9)!
    }
}
