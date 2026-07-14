import Foundation
import SwiftUI

enum AISettingsError: Error, Equatable, LocalizedError, Sendable {
    case invalidEndpoint
    case connectionRejected
    case connectionUnavailable

    var publicMessage: String {
        switch self {
        case .invalidEndpoint:
            return "Enter a valid HTTPS endpoint."
        case .connectionRejected:
            return "The endpoint rejected the stored token. Replace the token and try again."
        case .connectionUnavailable:
            return "The endpoint could not be reached. Check the URL and try again."
        }
    }

    var errorDescription: String? { publicMessage }
}

enum AISettingsPublicMessage {
    static let tokenSaveFailure = "The replacement token could not be saved. Try again."
    static let tokenDeleteFailure = "The stored token could not be deleted. Try again."
    static let connectionFailure = "The connection could not be tested. Try again."

    static func connectionError(_ error: Error) -> String {
        if let settingsError = error as? AISettingsError {
            return settingsError.publicMessage
        }
        guard let analysisError = error as? MealAnalysisError else {
            return connectionFailure
        }
        switch analysisError {
        case .accessTokenMissing, .authenticationRequired:
            return AISettingsError.connectionRejected.publicMessage
        case .rateLimited, .timedOut, .unavailable:
            return AISettingsError.connectionUnavailable.publicMessage
        default:
            return connectionFailure
        }
    }
}

protocol MealConnectionTesting: Sendable {
    func test(configuration: MealAnalysisConfiguration) async throws
}

struct FixtureMealConnectionTester: MealConnectionTesting {
    func test(configuration: MealAnalysisConfiguration) async throws {
        _ = try configuration.token()
    }
}

private enum BoundedMealConnectionResponseError: Error {
    case responseTooLarge
    case missingResponse
}

private final class BoundedMealConnectionResponseLoader:
    NSObject,
    URLSessionDataDelegate,
    @unchecked Sendable
{
    typealias Output = (Data, URLResponse)

    private struct CompletionResources {
        let continuation: CheckedContinuation<Output, Error>
        let task: URLSessionDataTask?
        let session: URLSession?
    }

    private let configuration: URLSessionConfiguration
    private let maximumResponseBytes: Int
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Output, Error>?
    private var task: URLSessionDataTask?
    private var session: URLSession?
    private var response: URLResponse?
    private var body = Data()
    private var isComplete = false
    private var cancellationRequested = false

    init(configuration: URLSessionConfiguration, maximumResponseBytes: Int) {
        self.configuration = configuration
        self.maximumResponseBytes = maximumResponseBytes
    }

    func data(for request: URLRequest) async throws -> Output {
        try Task.checkCancellation()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let session = URLSession(
                    configuration: configuration,
                    delegate: self,
                    delegateQueue: nil
                )
                let task = session.dataTask(with: request)
                let cancelImmediately = lock.withLock {
                    self.continuation = continuation
                    self.session = session
                    self.task = task
                    return cancellationRequested
                }
                if cancelImmediately {
                    complete(.failure(CancellationError()), cancellingTask: true)
                } else {
                    task.resume()
                }
            }
        } onCancel: {
            cancel()
        }
    }

    func urlSession(
        _: URLSession,
        dataTask _: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        let shouldAllow = lock.withLock {
            guard !isComplete else { return false }
            self.response = response
            return true
        }
        completionHandler(shouldAllow ? .allow : .cancel)
    }

    func urlSession(
        _: URLSession,
        dataTask _: URLSessionDataTask,
        didReceive data: Data
    ) {
        let exceededLimit = lock.withLock {
            guard !isComplete else { return false }
            guard data.count <= maximumResponseBytes - body.count else {
                return true
            }
            body.append(data)
            return false
        }
        if exceededLimit {
            complete(
                .failure(BoundedMealConnectionResponseError.responseTooLarge),
                cancellingTask: true
            )
        }
    }

    func urlSession(
        _: URLSession,
        task _: URLSessionTask,
        didCompleteWithError error: Error?
    ) {
        if let error {
            complete(.failure(error), cancellingTask: false)
            return
        }
        let output = lock.withLock { response.map { (body, $0) } }
        guard let output else {
            complete(
                .failure(BoundedMealConnectionResponseError.missingResponse),
                cancellingTask: false
            )
            return
        }
        complete(.success(output), cancellingTask: false)
    }

    private func cancel() {
        let canComplete = lock.withLock {
            cancellationRequested = true
            return continuation != nil
        }
        if canComplete {
            complete(.failure(CancellationError()), cancellingTask: true)
        }
    }

    private func complete(
        _ result: Result<Output, Error>,
        cancellingTask: Bool
    ) {
        let resources: CompletionResources? = lock.withLock {
            guard !isComplete, let continuation else { return nil }
            isComplete = true
            let resources = CompletionResources(
                continuation: continuation,
                task: task,
                session: session
            )
            self.continuation = nil
            task = nil
            session = nil
            response = nil
            body.removeAll(keepingCapacity: false)
            return resources
        }
        guard let resources else { return }
        if cancellingTask {
            resources.task?.cancel()
            resources.session?.invalidateAndCancel()
        } else {
            resources.session?.finishTasksAndInvalidate()
        }
        resources.continuation.resume(with: result)
    }
}

final class URLSessionMealConnectionTester: MealConnectionTesting, @unchecked Sendable {
    static let maximumResponseBytes = 16 * 1_024

    private static let verificationMessage = "The request content type is not supported."
    private let sessionConfiguration: URLSessionConfiguration

    init(urlProtocolClass: URLProtocol.Type? = nil) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        if let urlProtocolClass {
            configuration.protocolClasses = [urlProtocolClass]
        }
        sessionConfiguration = configuration
    }

    func test(configuration: MealAnalysisConfiguration) async throws {
        var request = URLRequest(url: configuration.endpoint)
        request.httpMethod = "POST"
        request.httpBody = Data("{}".utf8)
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        request.setValue("Bearer \(try configuration.token())", forHTTPHeaderField: "Authorization")

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await BoundedMealConnectionResponseLoader(
                configuration: sessionConfiguration,
                maximumResponseBytes: Self.maximumResponseBytes
            ).data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw AISettingsError.connectionUnavailable
        }
        guard let http = response as? HTTPURLResponse else {
            throw AISettingsError.connectionUnavailable
        }
        if http.statusCode == 401 || http.statusCode == 403 {
            throw AISettingsError.connectionRejected
        }
        guard
            http.statusCode == 415,
            isJSON(http.value(forHTTPHeaderField: "Content-Type")),
            isExpectedInvalidContentTypeEnvelope(data)
        else {
            throw AISettingsError.connectionUnavailable
        }
    }

    private func isExpectedInvalidContentTypeEnvelope(_ data: Data) -> Bool {
        struct Envelope: Decodable {
            struct PublicError: Decodable {
                let code: String
                let message: String
            }

            let schemaVersion: Int
            let error: PublicError
        }

        do {
            let object = try JSONSerialization.jsonObject(with: data)
            guard
                let envelope = object as? [String: Any],
                Set(envelope.keys) == ["schemaVersion", "error"],
                let error = envelope["error"] as? [String: Any],
                Set(error.keys) == ["code", "message"],
                error["message"] is String
            else {
                return false
            }
            let decoded = try JSONDecoder().decode(Envelope.self, from: data)
            return decoded.schemaVersion == 1
                && decoded.error.code == "INVALID_CONTENT_TYPE"
                && decoded.error.message == Self.verificationMessage
        } catch {
            return false
        }
    }

    private func isJSON(_ contentType: String?) -> Bool {
        contentType?
            .split(separator: ";", maxSplits: 1)
            .first?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased() == "application/json"
    }
}

@MainActor
final class AISettingsStore: ObservableObject {
    private static let endpointKey = "aiMealPhoto.endpoint"
    private static let placeholderEndpoint = URL(string: "https://configuration.invalid")!

    @Published private(set) var endpoint: URL?
    @Published private(set) var hasStoredToken = false
    @Published private(set) var statusMessage: String?
    @Published private(set) var errorMessage: String?
    @Published private(set) var isTestingConnection = false

    private let preferences: any AISettingsPreferences
    private let keychain: any KeychainStoring
    private let connectionTester: any MealConnectionTesting
    private var configurationGeneration: UInt64 = 0

    init(
        preferences: any AISettingsPreferences,
        keychain: any KeychainStoring = KeychainStore(),
        connectionTester: any MealConnectionTesting = URLSessionMealConnectionTester()
    ) {
        self.preferences = preferences
        self.keychain = keychain
        self.connectionTester = connectionTester
        if let text = preferences.object(forKey: Self.endpointKey) as? String {
            endpoint = Self.validatedEndpoint(text)
        }
        refreshTokenPresence()
    }

    var canTestConnection: Bool {
        endpoint != nil && hasStoredToken && !isTestingConnection
    }

    func endpointValidationMessage(_ text: String) -> String? {
        Self.validatedEndpoint(text) == nil ? "Enter a valid HTTPS endpoint." : nil
    }

    @discardableResult
    func saveEndpoint(_ text: String) -> Bool {
        guard let validated = Self.validatedEndpoint(text) else {
            statusMessage = nil
            errorMessage = AISettingsError.invalidEndpoint.publicMessage
            return false
        }
        endpoint = validated
        preferences.set(validated.absoluteString, forKey: Self.endpointKey)
        configurationGeneration &+= 1
        statusMessage = "Endpoint saved"
        errorMessage = nil
        return true
    }

    @discardableResult
    func replaceToken(_ token: String) -> Bool {
        do {
            try configuration.saveToken(token)
            hasStoredToken = true
            configurationGeneration &+= 1
            statusMessage = "Replacement token saved"
            errorMessage = nil
            return true
        } catch {
            refreshTokenPresence()
            statusMessage = nil
            errorMessage = AISettingsPublicMessage.tokenSaveFailure
            return false
        }
    }

    func deleteToken() {
        do {
            try configuration.deleteToken()
            hasStoredToken = false
            configurationGeneration &+= 1
            statusMessage = "Token deleted"
            errorMessage = nil
        } catch {
            refreshTokenPresence()
            statusMessage = nil
            errorMessage = AISettingsPublicMessage.tokenDeleteFailure
        }
    }

    func testConnection() async {
        guard canTestConnection, endpoint != nil else { return }
        let testedGeneration = configurationGeneration
        let testedConfiguration = configuration
        isTestingConnection = true
        statusMessage = nil
        errorMessage = nil
        defer { isTestingConnection = false }
        do {
            try await connectionTester.test(configuration: testedConfiguration)
            guard testedGeneration == configurationGeneration else { return }
            statusMessage = "Endpoint and token verified without starting analysis"
        } catch {
            guard testedGeneration == configurationGeneration else { return }
            errorMessage = AISettingsPublicMessage.connectionError(error)
        }
    }

    func clearFeedback() {
        statusMessage = nil
        errorMessage = nil
    }

    func makeAnalyzer() throws -> any MealAnalyzing {
        guard endpoint != nil else { throw MealAnalysisError.invalidEndpoint }
        guard hasStoredToken else { throw MealAnalysisError.accessTokenMissing }
        return try URLSessionMealAnalysisClient(configuration: configuration)
    }

    static func reset(preferences: any AISettingsPreferences) {
        preferences.removeObject(forKey: endpointKey)
    }

    private var configuration: MealAnalysisConfiguration {
        MealAnalysisConfiguration(
            endpoint: endpoint ?? Self.placeholderEndpoint,
            keychain: keychain
        )
    }

    private func refreshTokenPresence() {
        hasStoredToken = (try? configuration.token()) != nil
    }

    private static func validatedEndpoint(_ text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard
            !trimmed.isEmpty,
            trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
            let components = URLComponents(string: trimmed),
            components.scheme?.lowercased() == "https",
            components.host?.isEmpty == false,
            components.user == nil,
            components.password == nil,
            components.fragment == nil,
            let url = components.url
        else {
            return nil
        }
        return url
    }
}

struct AISettingsView: View {
    @ObservedObject var settings: AISettingsStore
    @ObservedObject var consent: AIConsentStore
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var endpointText: String
    @State private var tokenInput = ""
    @State private var confirmsTokenDeletion = false
    @State private var confirmsConsentRevocation = false
    @FocusState private var focusedField: Field?

    private enum Field {
        case endpoint
        case token
    }

    init(settings: AISettingsStore, consent: AIConsentStore) {
        self.settings = settings
        self.consent = consent
        _endpointText = State(initialValue: settings.endpoint?.absoluteString ?? "")
    }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 1) {
                privacyBand
                endpointBand
                tokenBand
                connectionBand
            }
            .padding(.bottom, 16)
        }
        .background(Color(uiColor: .systemBackground))
        .navigationTitle("AI Meal Photos")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { focusedField = nil }
            }
        }
        .confirmationDialog("Delete stored token?", isPresented: $confirmsTokenDeletion) {
            Button("Delete token", role: .destructive) { settings.deleteToken() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("A new token will be required before meal analysis can connect.")
        }
        .confirmationDialog("Revoke AI consent?", isPresented: $confirmsConsentRevocation) {
            Button("Revoke consent", role: .destructive) { consent.revoke() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Future photo analysis will require consent again. Confirmed local meals stay unchanged.")
        }
        .onDisappear { tokenInput = "" }
    }

    private var privacyBand: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Privacy and consent", systemImage: "hand.raised.fill")
                .font(.headline)
                .foregroundStyle(.cyan)
            Label(
                consent.hasCurrentConsent ? "AI consent granted" : "AI consent not granted",
                systemImage: consent.hasCurrentConsent ? "checkmark.shield.fill" : "shield.slash.fill"
            )
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(consent.hasCurrentConsent ? .mint : .secondary)
            .fixedSize(horizontal: false, vertical: true)
            Text("The app and proxy do not retain photos server-side. OpenAI may retain API content in abuse-monitoring logs for up to 30 days under default controls, with documented legal or safety exceptions. API data is not used to train or improve models unless the account explicitly opts in.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Link(destination: AIConsentDisclosure.dataControlsURL) {
                Label("Read OpenAI data controls", systemImage: "arrow.up.right.square")
                    .frame(minHeight: 44)
            }
            NavigationLink {
                AIConsentDetailsView()
            } label: {
                Label("Review full AI disclosure", systemImage: "doc.text.magnifyingglass")
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
            .accessibilityIdentifier("aiSettings.reviewDisclosure")
            if consent.hasCurrentConsent {
                Button(role: .destructive) { confirmsConsentRevocation = true } label: {
                    Label("Revoke AI consent", systemImage: "hand.raised.slash")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(uiColor: .secondarySystemBackground))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("aiSettings.privacy")
    }

    private var endpointBand: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Vercel endpoint", systemImage: "network")
                .font(.headline)
                .foregroundStyle(.mint)
            TextField("Vercel HTTPS endpoint", text: $endpointText)
                .textFieldStyle(.roundedBorder)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($focusedField, equals: .endpoint)
                .frame(minHeight: 44)
                .accessibilityLabel("Vercel HTTPS endpoint")
            if let validation = settings.endpointValidationMessage(endpointText) {
                Label(validation, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button {
                focusedField = nil
                settings.saveEndpoint(endpointText)
            } label: {
                Label("Save endpoint", systemImage: "checkmark")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .tint(.mint)
            .foregroundStyle(.black)
            .disabled(settings.endpointValidationMessage(endpointText) != nil)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(uiColor: .tertiarySystemBackground))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("aiSettings.endpoint")
    }

    private var tokenBand: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Access token", systemImage: "key.fill")
                .font(.headline)
                .foregroundStyle(.cyan)
            Text(settings.hasStoredToken ? "Token stored" : "No token stored")
                .font(.subheadline.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
            SecureField("Replacement token", text: $tokenInput)
                .textFieldStyle(.roundedBorder)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($focusedField, equals: .token)
                .frame(minHeight: 44)
                .accessibilityLabel("Replacement token")
            tokenActions
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(uiColor: .secondarySystemBackground))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("aiSettings.token")
    }

    @ViewBuilder
    private var tokenActions: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(spacing: 8) {
                saveTokenButton
                deleteTokenButton
            }
        } else {
            HStack(spacing: 12) {
                saveTokenButton
                deleteTokenButton
            }
        }
    }

    private var saveTokenButton: some View {
        Button {
            focusedField = nil
            settings.replaceToken(tokenInput)
            tokenInput = ""
        } label: {
            Label("Save replacement token", systemImage: "key.horizontal.fill")
                .frame(minHeight: 44)
        }
        .buttonStyle(.borderedProminent)
        .tint(.cyan)
        .foregroundStyle(.black)
        .disabled(!isTokenInputValid)
    }

    private var deleteTokenButton: some View {
        Button(role: .destructive) { confirmsTokenDeletion = true } label: {
            Label("Delete token", systemImage: "trash")
                .frame(minHeight: 44)
        }
        .buttonStyle(.bordered)
        .disabled(!settings.hasStoredToken)
    }

    private var connectionBand: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                Task { await settings.testConnection() }
            } label: {
                if settings.isTestingConnection {
                    ProgressView()
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .accessibilityLabel("Testing connection")
                } else {
                    Label("Test Connection", systemImage: "bolt.horizontal.circle")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
            }
            .buttonStyle(.bordered)
            .disabled(!settings.canTestConnection)
            .accessibilityHint("Verifies authentication without a photo, multipart parsing, or model analysis")
            if let status = settings.statusMessage {
                Label(status, systemImage: "checkmark.circle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.mint)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let error = settings.errorMessage {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(uiColor: .tertiarySystemBackground))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("aiSettings.connection")
    }

    private var isTokenInputValid: Bool {
        !tokenInput.isEmpty
            && tokenInput.rangeOfCharacter(from: .whitespacesAndNewlines) == nil
    }
}
