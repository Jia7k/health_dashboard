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
            throw mappedError(status: http.statusCode, response: http, data: data)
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
            timeoutInterval: 30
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

    private func mappedError(status: Int, response: HTTPURLResponse, data: Data) -> MealAnalysisError {
        switch status {
        case 401:
            return .authenticationRequired
        case 413:
            return .requestTooLarge
        case 429:
            return .rateLimited(retryAfterSeconds: retryAfterSeconds(response: response, data: data))
        case 422:
            return .analysisRefused
        case 504:
            return .timedOut
        case 502:
            return .invalidResponse
        case 503, 500:
            return .unavailable
        default:
            return .invalidResponse
        }
    }

    private func retryAfterSeconds(response: HTTPURLResponse, data: Data) -> Int? {
        if let rawValue = response.value(forHTTPHeaderField: "Retry-After"),
           let value = Int(rawValue),
           (1...3_600).contains(value) {
            return value
        }
        return (try? JSONDecoder().decode(ProxyErrorEnvelope.self, from: data))?.error.retryAfterSeconds
            .flatMap { (1...3_600).contains($0) ? $0 : nil }
    }

    private func isJSON(_ contentType: String?) -> Bool {
        contentType?
            .split(separator: ";", maxSplits: 1)
            .first?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased() == "application/json"
    }
}

private struct ProxyErrorEnvelope: Decodable {
    struct ProxyError: Decodable {
        let retryAfterSeconds: Int?
    }

    let error: ProxyError
}

private extension Data {
    mutating func appendUTF8(_ value: String) {
        append(contentsOf: value.utf8)
    }
}
