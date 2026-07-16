import Foundation

protocol MealAnalyzing: Sendable {
    func analyze(_ request: MealAnalysisRequest) async throws -> MealEstimate
}

enum MealAnalysisV1ResponseLimit {
    // A schema-saturated v1 payload with six-byte JSON escapes is under 2.1 MiB.
    // Four MiB stays bounded while covering numeric and encoder representation variance.
    static let maximumBytes = 4 * 1_024 * 1_024
}

enum BoundedNoRedirectURLSessionLoaderError: Error, Sendable {
    case missingResponse
    case redirectRejected
    case responseTooLarge
}

final class BoundedNoRedirectURLSessionLoader:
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
        task _: URLSessionTask,
        willPerformHTTPRedirection _: HTTPURLResponse,
        newRequest _: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
        complete(
            .failure(BoundedNoRedirectURLSessionLoaderError.redirectRejected),
            cancellingTask: true
        )
    }

    func urlSession(
        _: URLSession,
        dataTask _: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        let expectedLength = response.expectedContentLength
        guard expectedLength < 0 || expectedLength <= Int64(maximumResponseBytes) else {
            completionHandler(.cancel)
            complete(
                .failure(BoundedNoRedirectURLSessionLoaderError.responseTooLarge),
                cancellingTask: true
            )
            return
        }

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
                .failure(BoundedNoRedirectURLSessionLoaderError.responseTooLarge),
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
                .failure(BoundedNoRedirectURLSessionLoaderError.missingResponse),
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

actor URLSessionMealAnalysisClient: MealAnalyzing {
    private static let maximumImageBytes = 2 * 1_024 * 1_024

    private let configuration: MealAnalysisConfiguration
    private let sessionConfiguration: URLSessionConfiguration
    private var isAnalysisRunning = false

    init(
        configuration: MealAnalysisConfiguration,
        urlProtocolClass: URLProtocol.Type? = nil
    ) throws {
        guard configuration.endpoint.host != nil,
              configuration.endpoint.scheme?.lowercased() == "https" || urlProtocolClass != nil else {
            throw MealAnalysisError.invalidEndpoint
        }

        let sessionConfiguration = URLSessionConfiguration.ephemeral
        sessionConfiguration.urlCache = nil
        sessionConfiguration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        sessionConfiguration.httpCookieStorage = nil
        sessionConfiguration.httpShouldSetCookies = false
        sessionConfiguration.urlCredentialStorage = nil
        if let urlProtocolClass {
            sessionConfiguration.protocolClasses = [urlProtocolClass]
        }
        self.configuration = configuration
        self.sessionConfiguration = sessionConfiguration
    }

    func analyze(_ request: MealAnalysisRequest) async throws -> MealEstimate {
        guard !isAnalysisRunning else {
            throw MealAnalysisError.analysisAlreadyRunning
        }
        isAnalysisRunning = true
        defer { isAnalysisRunning = false }

        let urlRequest = try makeURLRequest(for: request)
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await BoundedNoRedirectURLSessionLoader(
                configuration: sessionConfiguration,
                maximumResponseBytes: MealAnalysisV1ResponseLimit.maximumBytes
            ).data(for: urlRequest)
        } catch is BoundedNoRedirectURLSessionLoaderError {
            throw MealAnalysisError.invalidResponse
        } catch let error as URLError {
            if error.code == .cancelled, Task.isCancelled {
                throw CancellationError()
            }
            switch error.code {
            case .timedOut:
                throw MealAnalysisError.timedOut
            default:
                throw MealAnalysisError.unavailable
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw MealAnalysisError.unavailable
        }

        guard let http = response as? HTTPURLResponse else {
            throw MealAnalysisError.invalidResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            let error = try StrictProxyErrorDecoder().decode(
                data,
                status: http.statusCode,
                retryAfterHeader: http.value(forHTTPHeaderField: "Retry-After")
            )
            throw error
        }
        guard isJSON(http.value(forHTTPHeaderField: "Content-Type")) else {
            throw MealAnalysisError.invalidResponse
        }
        return try StrictMealResponseDecoder().decode(data, expectedRequestId: request.requestId)
    }

    private func makeURLRequest(for value: MealAnalysisRequest) throws -> URLRequest {
        guard value.jpegData.count <= Self.maximumImageBytes,
              value.jpegData.starts(with: [0xff, 0xd8, 0xff]),
              (value.note?.unicodeScalars.count ?? 0) <= 500,
              !value.locale.isEmpty,
              let timeZone = TimeZone(identifier: value.timeZone) else {
            if value.jpegData.count > Self.maximumImageBytes {
                throw MealAnalysisError.requestTooLarge
            }
            throw MealAnalysisError.invalidRequest
        }

        let boundary = "HabitHealthSync-\(UUID().uuidString)"
        let fields = [
            ("note", value.note ?? ""),
            ("locale", value.locale),
            ("timeZone", value.timeZone),
            ("mealTimestamp", formattedTimestamp(value.mealTimestamp, timeZone: timeZone)),
            ("requestId", value.requestId.uuidString.lowercased())
        ]
        var body = Data()
        for (name, fieldValue) in fields {
            body.appendUTF8("--\(boundary)\r\n")
            body.appendUTF8("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n")
            body.appendUTF8(fieldValue)
            body.appendUTF8("\r\n")
        }
        body.appendUTF8("--\(boundary)\r\n")
        body.appendUTF8("Content-Disposition: form-data; name=\"image\"; filename=\"meal.jpg\"\r\n")
        body.appendUTF8("Content-Type: image/jpeg\r\n\r\n")
        body.append(value.jpegData)
        body.appendUTF8("\r\n--\(boundary)--\r\n")

        var request = URLRequest(
            url: configuration.endpoint,
            cachePolicy: .reloadIgnoringLocalAndRemoteCacheData,
            timeoutInterval: 60
        )
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        request.setValue("Bearer \(try configuration.token())", forHTTPHeaderField: "Authorization")
        return request
    }

    private func formattedTimestamp(_ date: Date, timeZone: TimeZone) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = timeZone
        return formatter.string(from: date)
    }

    private func isJSON(_ contentType: String?) -> Bool {
        contentType?
            .split(separator: ";", maxSplits: 1)
            .first?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased() == "application/json"
    }
}

private struct StrictProxyErrorDecoder {
    private static let schemaVersion = 1
    private static let envelopeKeys: Set<String> = ["schemaVersion", "error"]
    private static let errorKeys: Set<String> = ["code", "message"]
    private static let rateLimitedErrorKeys: Set<String> = ["code", "message", "retryAfterSeconds"]

    func decode(_ data: Data, status: Int, retryAfterHeader: String?) throws -> MealAnalysisError {
        do {
            let object = try JSONSerialization.jsonObject(with: data)
            guard let envelope = object as? [String: Any] else {
                throw MealAnalysisError.invalidResponse
            }
            guard Set(envelope.keys) == Self.envelopeKeys,
                  let rawError = envelope["error"] as? [String: Any] else {
                throw MealAnalysisError.invalidResponse
            }
            let rawErrorKeys = Set(rawError.keys)
            guard rawErrorKeys == Self.errorKeys || rawErrorKeys == Self.rateLimitedErrorKeys else {
                throw MealAnalysisError.invalidResponse
            }

            let version = try JSONDecoder()
                .decode(SchemaVersionEnvelope.self, from: data)
                .schemaVersion
            guard version == Self.schemaVersion else {
                throw MealAnalysisError.updateRequired
            }
            guard let rawCode = rawError["code"] as? String,
                  rawError["message"] is String,
                  let code = ProxyErrorCode(rawValue: rawCode),
                  code.status == status else {
                throw MealAnalysisError.invalidResponse
            }

            let retryAfterSeconds: Int?
            switch rawErrorKeys {
            case Self.errorKeys:
                retryAfterSeconds = nil
            case Self.rateLimitedErrorKeys where code == .rateLimited:
                let value = try JSONDecoder()
                    .decode(RetryAfterEnvelope.self, from: data)
                    .error.retryAfterSeconds
                guard (1...3_600).contains(value) else {
                    throw MealAnalysisError.invalidResponse
                }
                retryAfterSeconds = value
            default:
                throw MealAnalysisError.invalidResponse
            }

            return code.mealAnalysisError(
                retryAfterSeconds: boundedRetryAfterHeader(retryAfterHeader) ?? retryAfterSeconds
            )
        } catch let error as MealAnalysisError {
            if status == 429,
               !declaresProxySchemaVersion(data),
               case .invalidResponse = error {
                return .rateLimited(
                    retryAfterSeconds: boundedRetryAfterHeader(retryAfterHeader)
                )
            }
            throw error
        } catch {
            if status == 429, !declaresProxySchemaVersion(data) {
                return .rateLimited(
                    retryAfterSeconds: boundedRetryAfterHeader(retryAfterHeader)
                )
            }
            throw MealAnalysisError.invalidResponse
        }
    }

    private struct SchemaVersionEnvelope: Decodable {
        let schemaVersion: Int
    }

    private struct RetryAfterEnvelope: Decodable {
        struct ProxyError: Decodable {
            let retryAfterSeconds: Int
        }

        let error: ProxyError
    }

    private func boundedRetryAfterHeader(_ rawValue: String?) -> Int? {
        guard let rawValue,
              let value = Int(rawValue),
              (1...3_600).contains(value) else {
            return nil
        }
        return value
    }

    private func declaresProxySchemaVersion(_ data: Data) -> Bool {
        if let object = try? JSONSerialization.jsonObject(with: data),
           let envelope = object as? [String: Any],
           envelope.keys.contains("schemaVersion") {
            return true
        }
        return data.range(of: Data("\"schemaVersion\"".utf8)) != nil
    }
}

private enum ProxyErrorCode: String {
    case authenticationRequired = "AUTH_REQUIRED"
    case methodNotAllowed = "METHOD_NOT_ALLOWED"
    case invalidContentType = "INVALID_CONTENT_TYPE"
    case invalidRequest = "INVALID_REQUEST"
    case requestTooLarge = "REQUEST_TOO_LARGE"
    case rateLimited = "RATE_LIMITED"
    case analysisRefused = "ANALYSIS_REFUSED"
    case upstreamTimeout = "UPSTREAM_TIMEOUT"
    case upstreamUnavailable = "UPSTREAM_UNAVAILABLE"
    case invalidModelOutput = "INVALID_MODEL_OUTPUT"
    case internalError = "INTERNAL_ERROR"

    var status: Int {
        switch self {
        case .authenticationRequired: 401
        case .methodNotAllowed: 405
        case .invalidContentType: 415
        case .invalidRequest: 400
        case .requestTooLarge: 413
        case .rateLimited: 429
        case .analysisRefused: 422
        case .upstreamTimeout: 504
        case .upstreamUnavailable: 503
        case .invalidModelOutput: 502
        case .internalError: 500
        }
    }

    func mealAnalysisError(retryAfterSeconds: Int?) -> MealAnalysisError {
        switch self {
        case .authenticationRequired:
            return .authenticationRequired
        case .methodNotAllowed, .invalidContentType, .invalidRequest:
            return .invalidRequest
        case .requestTooLarge:
            return .requestTooLarge
        case .rateLimited:
            return .rateLimited(retryAfterSeconds: retryAfterSeconds)
        case .analysisRefused:
            return .analysisRefused
        case .upstreamTimeout:
            return .timedOut
        case .upstreamUnavailable, .internalError:
            return .unavailable
        case .invalidModelOutput:
            return .invalidResponse
        }
    }
}

private extension Data {
    mutating func appendUTF8(_ value: String) {
        append(contentsOf: value.utf8)
    }
}
