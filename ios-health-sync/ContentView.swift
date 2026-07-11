import SwiftUI

struct ContentView: View {
    @State private var endpoint = "http://192.168.0.209:3000/api/health/import"
    @State private var daysToSync = 120.0
    @State private var summaries: [HealthSummary] = []
    @State private var status = "Ready"
    @State private var isWorking = false

    private let healthKit = HealthKitClient()
    private let webApp = LocalWebAppClient()

    var body: some View {
        NavigationStack {
            Form {
                Section("Web app") {
                    TextField("Import endpoint", text: $endpoint)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    Stepper("\(Int(daysToSync)) days", value: $daysToSync, in: 1...180, step: 1)
                }

                Section("Sync") {
                    Button {
                        Task { await testServerConnection() }
                    } label: {
                        Text("Test server connection")
                    }
                    .disabled(isWorking)

                    Button {
                        Task { await requestAccessAndSync() }
                    } label: {
                        HStack {
                            if isWorking {
                                ProgressView()
                            }
                            Text(isWorking ? "Syncing" : "Request Health access and sync")
                        }
                    }
                    .disabled(isWorking)

                    Text(status)
                        .foregroundStyle(.secondary)
                }

                if !summaries.isEmpty {
                    Section("Recent summaries") {
                        ForEach(summaries.suffix(7)) { summary in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(summary.date)
                                    .font(.headline)
                                Text("\(summary.sleepMinutes) min sleep, \(summary.steps) steps, \(summary.exerciseMinutes) min exercise")
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Health Sync")
        }
    }

    private func testServerConnection() async {
        isWorking = true
        status = "Testing server connection..."

        do {
            try await webApp.checkServer(at: endpoint)
            status = "Connected to the web app. Ready to sync."
        } catch {
            status = "Cannot reach web app: \(error.localizedDescription)"
        }

        isWorking = false
    }

    private func requestAccessAndSync() async {
        isWorking = true
        status = "Requesting Apple Health permission..."

        do {
            try await healthKit.requestAuthorization()
            status = "Reading Health data..."

            let records = try await healthKit.summariesForRecentDays(Int(daysToSync))
            summaries = records
            status = "Uploading \(records.count) days..."

            let response = try await webApp.upload(records, to: endpoint)
            status = "Imported \(response.imported) days into the web app."
        } catch {
            status = error.localizedDescription
        }

        isWorking = false
    }
}
