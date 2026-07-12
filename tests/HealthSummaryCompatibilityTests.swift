import Foundation

private func require(_ condition: @autoclosure () -> Bool, _ message: String) {
    guard condition() else {
        fputs("HealthSummaryCompatibilityTests FAIL: \(message)\n", stderr)
        exit(1)
    }
}

@main
struct HealthSummaryCompatibilityTests {
    static func main() throws {
        let legacy = """
        {
          "date": "2026-07-10",
          "sleepMinutes": 420,
          "steps": 6000,
          "exerciseMinutes": 30,
          "activeEnergy": 450,
          "restingHeartRate": 62,
          "source": "healthkit",
          "futureServerField": { "ignored": true }
        }
        """.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(HealthSummary.self, from: legacy)
        require(decoded.mainSleepMinutes == nil, "legacy missing sleep fields must decode as nil")
        require(decoded.awakeMinutes == nil && decoded.longAwakenings == nil, "legacy missing awakening fields must decode as nil")
        require(decoded.averageHeartRate == nil && decoded.sleepingHeartRate == nil, "legacy missing heart fields must decode as nil")
        require(decoded.heartRateVariabilitySDNN == nil, "legacy missing HRV must decode as nil")
        require(decoded.restingHeartRate == 62, "legacy resting HR must remain compatible")

        let normalizedServerFixture = """
        {
          "imported": 1,
          "records": [{
            "date": "2026-07-11",
            "sleepMinutes": 0,
            "mainSleepMinutes": null,
            "napMinutes": null,
            "inBedMinutes": null,
            "awakeMinutes": null,
            "coreSleepMinutes": null,
            "deepSleepMinutes": null,
            "remSleepMinutes": null,
            "unspecifiedSleepMinutes": null,
            "sleepStart": null,
            "sleepEnd": null,
            "longAwakenings": null,
            "sleepSegments": [],
            "steps": 0,
            "exerciseMinutes": 0,
            "activeEnergy": 0,
            "restingHeartRate": null,
            "averageHeartRate": null,
            "sleepingHeartRate": null,
            "heartRateVariabilitySDNN": 57,
            "source": "healthkit",
            "importedAt": "2026-07-11T08:30:00.000Z",
            "futureNormalizedField": true
          }]
        }
        """.data(using: .utf8)!
        let normalized = try JSONDecoder().decode(HealthImportResponse.self, from: normalizedServerFixture)
        require(normalized.imported == 1 && normalized.records.count == 1, "literal normalized server response must decode")
        let normalizedRecord = normalized.records[0]
        require(normalizedRecord.sleepMinutes == 0 && normalizedRecord.steps == 0, "required legacy zero fields must remain zero")
        require(normalizedRecord.mainSleepMinutes == nil && normalizedRecord.awakeMinutes == nil, "explicit null sleep optionals must remain nil")
        require(normalizedRecord.restingHeartRate == nil && normalizedRecord.averageHeartRate == nil, "explicit null heart optionals must remain nil")
        require(normalizedRecord.sleepSegments == [], "literal empty server segments must remain empty")
        require(normalizedRecord.heartRateVariabilitySDNN == 57, "integer-valued server HRV must decode as Double")
        require(normalizedRecord.source == "healthkit", "required source must decode exactly")

        let segment = SleepSegment(
            start: "2026-07-10T23:00:00+08:00",
            end: "2026-07-11T06:00:00+08:00",
            stage: "core"
        )
        let record = HealthSummary(
            date: "2026-07-11",
            sleepMinutes: 420,
            mainSleepMinutes: 420,
            napMinutes: 0,
            inBedMinutes: 450,
            awakeMinutes: nil,
            coreSleepMinutes: 420,
            deepSleepMinutes: nil,
            remSleepMinutes: nil,
            unspecifiedSleepMinutes: nil,
            sleepStart: segment.start,
            sleepEnd: segment.end,
            longAwakenings: nil,
            sleepSegments: [segment],
            steps: 6000,
            exerciseMinutes: 30,
            activeEnergy: 450,
            restingHeartRate: nil,
            averageHeartRate: nil,
            sleepingHeartRate: nil,
            heartRateVariabilitySDNN: nil,
            source: "healthkit"
        )
        let encodedRecord = try JSONEncoder().encode(record)
        let encodedObject = try JSONSerialization.jsonObject(with: encodedRecord) as? [String: Any]
        require(encodedObject?["exerciseMinutesObserved"] == nil, "exercise provenance must stay off the wire")
        require(encodedObject?["activeEnergyObserved"] == nil, "energy provenance must stay off the wire")
        let decodedRecord = try JSONDecoder().decode(HealthSummary.self, from: encodedRecord)
        require(decodedRecord == record, "direct HealthSummary must retain full equality through JSON")

        let response = HealthImportResponse(imported: 1, records: [record])
        let responseRoundTrip = try JSONDecoder().decode(
            HealthImportResponse.self,
            from: JSONEncoder().encode(response)
        )
        require(responseRoundTrip.imported == 1, "server response count must round-trip")
        require(responseRoundTrip.records.count == 1, "server response records must round-trip")
        require(responseRoundTrip.records[0].sleepSegments == [segment], "offset-bearing segments must round-trip")
        require(responseRoundTrip.records[0].awakeMinutes == nil, "explicitly unavailable awakening data must remain nil")
        print("HealthSummaryCompatibilityTests PASS")
    }
}
