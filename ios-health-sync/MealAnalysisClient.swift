import Foundation

protocol MealAnalyzing: Sendable {
    func analyze(_ request: MealAnalysisRequest) async throws -> MealEstimate
}

actor URLSessionMealAnalysisClient: MealAnalyzing {
    private static let maximumImageBytes = 2 * 1_024 * 1_024

    private let configuration: MealAnalysisConfiguration
    private let session: URLSession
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
        session = URLSession(configuration: sessionConfiguration)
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
            (data, response) = try await session.data(for: urlRequest)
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
            throw error
        } catch {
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
