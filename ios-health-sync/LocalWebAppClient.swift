import Foundation

enum HealthImportBatcher {
    static let maximumBodyBytes = 900_000

    static func encodedBatches(for records: [HealthSummary]) throws -> [Data] {
        let encoder = JSONEncoder()
        guard !records.isEmpty else {
            return [try encoder.encode(HealthImportPayload(records: []))]
        }

        var batches: [Data] = []
        var currentRecords: [HealthSummary] = []
        var currentData: Data?

        for record in records {
            let candidateRecords = currentRecords + [record]
            let candidateData = try encoder.encode(HealthImportPayload(records: candidateRecords))
            if candidateData.count <= maximumBodyBytes {
                currentRecords = candidateRecords
                currentData = candidateData
                continue
            }

            guard let completedData = currentData else {
                throw LocalWebAppSyncError.uploadFailed
            }
            batches.append(completedData)

            let singleRecordData = try encoder.encode(HealthImportPayload(records: [record]))
            guard singleRecordData.count <= maximumBodyBytes else {
                throw LocalWebAppSyncError.uploadFailed
            }
            currentRecords = [record]
            currentData = singleRecordData
        }

        if let currentData {
            batches.append(currentData)
        }
        return batches
    }
}

struct HealthImportResponseAccumulator {
    private var imported = 0
    private var records: [HealthSummary] = []

    mutating func include(_ batchResponse: HealthImportResponse) {
        imported += batchResponse.imported
        records = batchResponse.records
    }

    var response: HealthImportResponse {
        HealthImportResponse(imported: imported, records: records)
    }
}

struct LocalWebAppClient {
    func checkServer(at endpoint: String) async throws {
        let url = try schemaURL(from: endpoint)
        var request = URLRequest(url: url)
        request.timeoutInterval = 8

        let (_, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw LocalWebAppSyncError.connectionFailed
        }
    }

    func upload(_ records: [HealthSummary], to endpoint: String) async throws -> HealthImportResponse {
        guard let url = URL(string: endpoint) else {
            throw LocalWebAppSyncError.invalidEndpoint
        }

        let encodedBatches = try HealthImportBatcher.encodedBatches(for: records)
        var accumulator = HealthImportResponseAccumulator()

        for body in encodedBatches {
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.timeoutInterval = 20
            request.setValue("application/json", forHTTPHeaderField: "content-type")
            request.httpBody = body

            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                throw LocalWebAppSyncError.uploadFailed
            }

            let batchResponse = try JSONDecoder().decode(HealthImportResponse.self, from: data)
            accumulator.include(batchResponse)
        }

        return accumulator.response
    }

    private func schemaURL(from endpoint: String) throws -> URL {
        guard var components = URLComponents(string: endpoint), components.scheme != nil, components.host != nil else {
            throw LocalWebAppSyncError.invalidEndpoint
        }

        components.path = "/api/health/schema"
        components.query = nil

        guard let url = components.url else {
            throw LocalWebAppSyncError.invalidEndpoint
        }

        return url
    }
}

enum LocalWebAppSyncError: LocalizedError {
    case invalidEndpoint
    case connectionFailed
    case uploadFailed

    var errorDescription: String? {
        switch self {
        case .invalidEndpoint:
            return "Enter a valid import endpoint URL."
        case .connectionFailed:
            return "The web app server did not respond."
        case .uploadFailed:
            return "The web app did not accept the Health import."
        }
    }
}
