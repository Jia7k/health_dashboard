import Foundation

struct RawSleepSample: Equatable, Sendable {
    let stage: String
    let start: Date
    let end: Date
    let sourceIdentifier: String
}

struct SleepWindowSummary: Equatable, Sendable {
    let selectedSourceIdentifier: String?
    let sleepMinutes: Int
    let mainSleepMinutes: Int
    let napMinutes: Int
    let inBedMinutes: Int?
    let awakeMinutes: Int
    let coreSleepMinutes: Int
    let deepSleepMinutes: Int
    let remSleepMinutes: Int
    let unspecifiedSleepMinutes: Int
    let sleepStart: Date?
    let sleepEnd: Date?
    let longAwakenings: Int
    let segments: [RawSleepSample]
}

enum SleepSourceKey {
    static func make(
        bundleIdentifier: String,
        stableDeviceIdentifier: String?,
        productType: String?,
        hardwareDescriptor: String?,
        sourceFallback: String
    ) -> String {
        let bundle = normalized(bundleIdentifier) ?? "unknown-bundle"
        var components = [component("bundle", bundle)]
        if let stableDeviceIdentifier = normalized(stableDeviceIdentifier) {
            components.append(component("device", stableDeviceIdentifier))
            if let productType = normalized(productType) {
                components.append(component("product", productType))
            }
            return components.joined(separator: "|")
        }

        if let productType = normalized(productType) {
            components.append(component("product", productType))
        }
        if let hardwareDescriptor = normalized(hardwareDescriptor) {
            components.append(component("hardware", hardwareDescriptor))
        }
        if components.count > 1 {
            return components.joined(separator: "|")
        }

        components.append(component("source", normalized(sourceFallback) ?? bundle))
        return components.joined(separator: "|")
    }

    private static func normalized(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    private static func component(_ label: String, _ value: String) -> String {
        "\(label):\(value.utf8.count):\(value)"
    }
}

enum SleepObservationAvailability {
    static func supportsAwakeningMetrics(segments: [RawSleepSample]) -> Bool {
        segments.contains { ["awake", "core", "deep", "rem"].contains($0.stage) }
    }
}

enum HealthSampleStatistics {
    static func median(_ values: [Double]) -> Double? {
        let finite = values.filter(\.isFinite).sorted()
        guard !finite.isEmpty else { return nil }
        let middle = finite.count / 2
        if finite.count.isMultiple(of: 2) {
            return finite[middle - 1] / 2 + finite[middle] / 2
        }
        return finite[middle]
    }
}

enum CappedMinuteAllocation {
    static func allocate(_ values: [Int], cap: Int) -> [Int] {
        let nonnegative = values.map { max(0, $0) }
        let total = nonnegative.reduce(0, +)
        let target = min(max(0, cap), total)
        guard total > target, total > 0 else { return nonnegative }

        let exact = nonnegative.map { Double($0) * Double(target) / Double(total) }
        let floors = exact.map { Int($0.rounded(.down)) }
        let additions = target - floors.reduce(0, +)
        let ranked = exact.indices.sorted {
            let lhsRemainder = exact[$0] - Double(floors[$0])
            let rhsRemainder = exact[$1] - Double(floors[$1])
            if lhsRemainder != rhsRemainder { return lhsRemainder > rhsRemainder }
            return $0 < $1
        }
        let promoted = Set(ranked.prefix(additions))
        return floors.indices.map { floors[$0] + (promoted.contains($0) ? 1 : 0) }
    }
}

struct SleepTransportMinutes: Equatable, Sendable {
    let sleepMinutes: Int
    let mainSleepMinutes: Int
    let napMinutes: Int
    let coreSleepMinutes: Int
    let deepSleepMinutes: Int
    let remSleepMinutes: Int
    let unspecifiedSleepMinutes: Int
}

enum SleepTransportAllocation {
    static func capped(_ summary: SleepWindowSummary, limit: Int = 1_440) -> SleepTransportMinutes {
        let total = max(0, summary.sleepMinutes)
        guard total > limit else {
            return SleepTransportMinutes(
                sleepMinutes: total,
                mainSleepMinutes: max(0, summary.mainSleepMinutes),
                napMinutes: max(0, summary.napMinutes),
                coreSleepMinutes: max(0, summary.coreSleepMinutes),
                deepSleepMinutes: max(0, summary.deepSleepMinutes),
                remSleepMinutes: max(0, summary.remSleepMinutes),
                unspecifiedSleepMinutes: max(0, summary.unspecifiedSleepMinutes)
            )
        }

        let cappedTotal = max(0, limit)
        let episodes = CappedMinuteAllocation.allocate(
            [summary.mainSleepMinutes, summary.napMinutes],
            cap: cappedTotal
        )
        let stages = CappedMinuteAllocation.allocate(
            [
                summary.coreSleepMinutes,
                summary.deepSleepMinutes,
                summary.remSleepMinutes,
                summary.unspecifiedSleepMinutes
            ],
            cap: cappedTotal
        )
        return SleepTransportMinutes(
            sleepMinutes: cappedTotal,
            mainSleepMinutes: episodes[0],
            napMinutes: episodes[1],
            coreSleepMinutes: stages[0],
            deepSleepMinutes: stages[1],
            remSleepMinutes: stages[2],
            unspecifiedSleepMinutes: stages[3]
        )
    }
}

struct SleepRecordCandidate: Equatable, Sendable {
    let targetDate: Date
    let attributedDate: Date
    let sleep: SleepWindowSummary

    init(targetDate: Date, sleep: SleepWindowSummary, calendar: Calendar) {
        self.targetDate = targetDate
        self.attributedDate = SleepRecordAttribution.attributedDate(
            targetDate: targetDate,
            sleepStart: sleep.sleepStart,
            calendar: calendar
        )
        self.sleep = sleep
    }
}

struct SleepDateAlignment: Equatable, Sendable {
    let date: Date
    let sleep: SleepWindowSummary
}

enum SleepRecordAttribution {
    static func attributedDate(targetDate: Date, sleepStart: Date?, calendar: Calendar) -> Date {
        guard let sleepStart else { return calendar.startOfDay(for: targetDate) }
        let startOfDay = calendar.startOfDay(for: sleepStart)
        let cutoff = calendar.date(bySettingHour: 8, minute: 0, second: 0, of: sleepStart)!
        return sleepStart <= cutoff
            ? calendar.date(byAdding: .day, value: -1, to: startOfDay)!
            : startOfDay
    }

    static func collapse(
        _ candidates: [SleepRecordCandidate],
        allowedDates: [Date]? = nil,
        calendar: Calendar
    ) -> [SleepRecordCandidate] {
        let selectedCandidates: [SleepRecordCandidate]
        if let allowedDates {
            let allowed = Set(allowedDates.map { calendar.startOfDay(for: $0) })
            selectedCandidates = candidates.filter {
                allowed.contains(calendar.startOfDay(for: $0.attributedDate))
            }
        } else {
            selectedCandidates = candidates
        }

        let grouped = Dictionary(grouping: selectedCandidates) { calendar.startOfDay(for: $0.attributedDate) }
        return grouped.compactMap { _, duplicates in
            duplicates.sorted(by: isPreferred).first
        }.sorted {
            if $0.attributedDate != $1.attributedDate {
                return $0.attributedDate < $1.attributedDate
            }
            return stableIdentifier($0) < stableIdentifier($1)
        }
    }

    static func align(
        candidates: [SleepRecordCandidate],
        to requestedDates: [Date],
        calendar: Calendar
    ) -> [SleepDateAlignment] {
        let dates = Array(Set(requestedDates.map { calendar.startOfDay(for: $0) })).sorted()
        let selected = collapse(candidates, allowedDates: dates, calendar: calendar)
        let sleepByDate = Dictionary(uniqueKeysWithValues: selected.map {
            (calendar.startOfDay(for: $0.attributedDate), $0.sleep)
        })

        return dates.map { date in
            SleepDateAlignment(
                date: date,
                sleep: sleepByDate[date] ?? SleepWindowAnalyzer.analyze(
                    samples: [],
                    targetDate: date,
                    calendar: calendar
                )
            )
        }
    }

    private static func isPreferred(_ lhs: SleepRecordCandidate, _ rhs: SleepRecordCandidate) -> Bool {
        let lhsValid = hasValidMainSleep(lhs.sleep)
        let rhsValid = hasValidMainSleep(rhs.sleep)
        if lhsValid != rhsValid { return lhsValid }
        if lhsValid && lhs.sleep.mainSleepMinutes != rhs.sleep.mainSleepMinutes {
            return lhs.sleep.mainSleepMinutes > rhs.sleep.mainSleepMinutes
        }

        let lhsDetailed = detailedCoverage(lhs.sleep)
        let rhsDetailed = detailedCoverage(rhs.sleep)
        if lhsDetailed != rhsDetailed { return lhsDetailed > rhsDetailed }

        let lhsIdentifier = stableIdentifier(lhs)
        let rhsIdentifier = stableIdentifier(rhs)
        if lhsIdentifier != rhsIdentifier { return lhsIdentifier < rhsIdentifier }
        return lhs.targetDate < rhs.targetDate
    }

    private static func hasValidMainSleep(_ sleep: SleepWindowSummary) -> Bool {
        guard sleep.mainSleepMinutes > 0,
              let start = sleep.sleepStart,
              let end = sleep.sleepEnd else { return false }
        return start < end
    }

    private static func detailedCoverage(_ sleep: SleepWindowSummary) -> TimeInterval {
        sleep.segments.reduce(0) { partial, segment in
            guard ["core", "deep", "rem"].contains(segment.stage) else { return partial }
            return partial + max(0, segment.end.timeIntervalSince(segment.start))
        }
    }

    private static func stableIdentifier(_ candidate: SleepRecordCandidate) -> String {
        candidate.sleep.selectedSourceIdentifier ?? ""
    }
}

enum SleepWindowAnalyzer {
    private static let asleepStages: Set<String> = ["core", "deep", "rem", "unspecified"]
    private static let detailedStages: Set<String> = ["core", "deep", "rem"]
    private static let validStages: Set<String> = ["inBed", "awake", "core", "deep", "rem", "unspecified"]
    // This is a deterministic corruption policy for malformed overlaps, not a physiological claim.
    private static let stagePriority = ["awake", "deep", "rem", "core", "unspecified", "inBed"]

    static func analyze(samples: [RawSleepSample], targetDate: Date, calendar: Calendar) -> SleepWindowSummary {
        guard let window = window(for: targetDate, calendar: calendar) else {
            return emptySummary
        }

        let clipped = samples.compactMap { sample -> RawSleepSample? in
            guard validStages.contains(sample.stage) else { return nil }
            let start = max(sample.start, window.start)
            let end = min(sample.end, window.end)
            guard start < end else { return nil }
            return RawSleepSample(
                stage: sample.stage,
                start: start,
                end: end,
                sourceIdentifier: sample.sourceIdentifier
            )
        }

        guard !clipped.isEmpty else { return emptySummary }

        let grouped = Dictionary(grouping: clipped, by: \RawSleepSample.sourceIdentifier)
        let candidates = grouped.map { source, sourceSamples in
            let normalized = normalize(sourceSamples)
            return SourceCandidate(
                identifier: source,
                rawSamples: sourceSamples,
                normalizedSamples: normalized,
                detailedCoverage: duration(of: normalized.filter { detailedStages.contains($0.stage) }),
                asleepCoverage: duration(of: normalized.filter { asleepStages.contains($0.stage) })
            )
        }

        guard let selected = candidates.sorted(by: isPreferredSource).first else {
            return emptySummary
        }

        let asleep = selected.normalizedSamples.filter { asleepStages.contains($0.stage) }
        let inBedSamples = selected.rawSamples.filter { $0.stage == "inBed" }
        let inBedDuration = inBedSamples.isEmpty ? nil : duration(of: union(inBedSamples))
        let episodes = buildEpisodes(from: asleep)
        guard let main = episodes.sorted(by: isPreferredEpisode).first else {
            return SleepWindowSummary(
                selectedSourceIdentifier: selected.identifier,
                sleepMinutes: 0,
                mainSleepMinutes: 0,
                napMinutes: 0,
                inBedMinutes: inBedDuration.map(minutes),
                awakeMinutes: 0,
                coreSleepMinutes: 0,
                deepSleepMinutes: 0,
                remSleepMinutes: 0,
                unspecifiedSleepMinutes: 0,
                sleepStart: nil,
                sleepEnd: nil,
                longAwakenings: 0,
                segments: selected.normalizedSamples
            )
        }

        let naps = episodes.filter { episode in
            episode != main && episode.asleepDuration >= 20 * 60
        }
        let includedEpisodes = [main] + naps
        let includedAsleep = includedEpisodes.flatMap(\.samples)
        let awakeInMain = intersect(
            selected.normalizedSamples.filter { $0.stage == "awake" },
            with: DateInterval(start: main.start, end: main.end)
        )

        let stageMinutes = allocateMinutes([
            ("core", duration(of: includedAsleep.filter { $0.stage == "core" })),
            ("deep", duration(of: includedAsleep.filter { $0.stage == "deep" })),
            ("rem", duration(of: includedAsleep.filter { $0.stage == "rem" })),
            ("unspecified", duration(of: includedAsleep.filter { $0.stage == "unspecified" }))
        ])
        let episodeMinutes = allocateMinutes([
            ("main", main.asleepDuration),
            ("nap", naps.reduce(0) { $0 + $1.asleepDuration })
        ])
        let totalSleepMinutes = stageMinutes.values.reduce(0, +)

        return SleepWindowSummary(
            selectedSourceIdentifier: selected.identifier,
            sleepMinutes: totalSleepMinutes,
            mainSleepMinutes: episodeMinutes["main", default: 0],
            napMinutes: episodeMinutes["nap", default: 0],
            inBedMinutes: inBedDuration.map(minutes),
            awakeMinutes: minutes(duration(of: awakeInMain)),
            coreSleepMinutes: stageMinutes["core", default: 0],
            deepSleepMinutes: stageMinutes["deep", default: 0],
            remSleepMinutes: stageMinutes["rem", default: 0],
            unspecifiedSleepMinutes: stageMinutes["unspecified", default: 0],
            sleepStart: main.start,
            sleepEnd: main.end,
            longAwakenings: awakeInMain.filter { $0.end.timeIntervalSince($0.start) >= 5 * 60 }.count,
            segments: selected.normalizedSamples
        )
    }

    private static var emptySummary: SleepWindowSummary {
        SleepWindowSummary(
            selectedSourceIdentifier: nil,
            sleepMinutes: 0,
            mainSleepMinutes: 0,
            napMinutes: 0,
            inBedMinutes: nil,
            awakeMinutes: 0,
            coreSleepMinutes: 0,
            deepSleepMinutes: 0,
            remSleepMinutes: 0,
            unspecifiedSleepMinutes: 0,
            sleepStart: nil,
            sleepEnd: nil,
            longAwakenings: 0,
            segments: []
        )
    }

    private static func window(for targetDate: Date, calendar: Calendar) -> DateInterval? {
        let day = calendar.dateComponents([.era, .year, .month, .day], from: targetDate)
        guard let targetStart = calendar.date(from: day),
              let targetEnd = calendar.date(bySettingHour: 18, minute: 0, second: 0, of: targetStart),
              let previousDay = calendar.date(byAdding: .day, value: -1, to: targetStart),
              let windowStart = calendar.date(bySettingHour: 18, minute: 0, second: 0, of: previousDay) else {
            return nil
        }
        return DateInterval(start: windowStart, end: targetEnd)
    }

    private static func normalize(_ samples: [RawSleepSample]) -> [RawSleepSample] {
        let boundaries = Array(Set(samples.flatMap { [$0.start, $0.end] })).sorted()
        guard boundaries.count >= 2 else { return [] }

        var result: [RawSleepSample] = []
        for index in 0..<(boundaries.count - 1) {
            let start = boundaries[index]
            let end = boundaries[index + 1]
            guard start < end else { continue }

            let coveringStages = Set(samples.compactMap { sample in
                sample.start < end && sample.end > start ? sample.stage : nil
            })
            guard let stage = stagePriority.first(where: coveringStages.contains),
                  let source = samples.first?.sourceIdentifier else { continue }

            let interval = RawSleepSample(stage: stage, start: start, end: end, sourceIdentifier: source)
            if let last = result.last, last.stage == interval.stage, last.end == interval.start {
                result[result.count - 1] = RawSleepSample(
                    stage: last.stage,
                    start: last.start,
                    end: interval.end,
                    sourceIdentifier: last.sourceIdentifier
                )
            } else {
                result.append(interval)
            }
        }
        return result
    }

    private static func buildEpisodes(from samples: [RawSleepSample]) -> [Episode] {
        guard let first = samples.first else { return [] }
        var episodes: [Episode] = []
        var current = Episode(start: first.start, end: first.end, samples: [first])

        for sample in samples.dropFirst() {
            if sample.start.timeIntervalSince(current.end) <= 90 * 60 {
                current.end = max(current.end, sample.end)
                current.samples.append(sample)
            } else {
                episodes.append(current)
                current = Episode(start: sample.start, end: sample.end, samples: [sample])
            }
        }
        episodes.append(current)
        return episodes
    }

    private static func union(_ samples: [RawSleepSample]) -> [RawSleepSample] {
        let sorted = samples.sorted {
            $0.start == $1.start ? $0.end < $1.end : $0.start < $1.start
        }
        guard let first = sorted.first else { return [] }
        var result = [first]
        for sample in sorted.dropFirst() {
            let last = result[result.count - 1]
            if sample.start <= last.end {
                result[result.count - 1] = RawSleepSample(
                    stage: last.stage,
                    start: last.start,
                    end: max(last.end, sample.end),
                    sourceIdentifier: last.sourceIdentifier
                )
            } else {
                result.append(sample)
            }
        }
        return result
    }

    private static func intersect(_ samples: [RawSleepSample], with bounds: DateInterval) -> [RawSleepSample] {
        samples.compactMap { intersection($0, with: bounds) }
    }

    private static func intersection(_ sample: RawSleepSample, with bounds: DateInterval) -> RawSleepSample? {
        let start = max(sample.start, bounds.start)
        let end = min(sample.end, bounds.end)
        guard start < end else { return nil }
        return RawSleepSample(stage: sample.stage, start: start, end: end, sourceIdentifier: sample.sourceIdentifier)
    }

    private static func duration(of samples: [RawSleepSample]) -> TimeInterval {
        samples.reduce(0) { $0 + max(0, $1.end.timeIntervalSince($1.start)) }
    }

    private static func minutes(_ duration: TimeInterval) -> Int {
        max(0, Int((duration / 60).rounded()))
    }

    private static func allocateMinutes(_ durations: [(key: String, seconds: TimeInterval)]) -> [String: Int] {
        let normalized = durations.enumerated().map { index, item in
            let seconds = item.seconds.isFinite ? max(0, item.seconds) : 0
            let exactMinutes = seconds / 60
            return Allocation(
                key: item.key,
                index: index,
                minutes: Int(exactMinutes.rounded(.down)),
                remainder: exactMinutes - exactMinutes.rounded(.down)
            )
        }
        let target = minutes(durations.reduce(0) { partial, item in
            partial + (item.seconds.isFinite ? max(0, item.seconds) : 0)
        })
        let floorTotal = normalized.reduce(0) { $0 + $1.minutes }
        let additions = max(0, target - floorTotal)
        let ranked = normalized.sorted {
            if $0.remainder != $1.remainder { return $0.remainder > $1.remainder }
            return $0.index < $1.index
        }
        let promoted = Set(ranked.prefix(additions).map(\.index))
        return Dictionary(uniqueKeysWithValues: normalized.map { allocation in
            (allocation.key, allocation.minutes + (promoted.contains(allocation.index) ? 1 : 0))
        })
    }

    private static func isPreferredSource(_ lhs: SourceCandidate, _ rhs: SourceCandidate) -> Bool {
        if lhs.detailedCoverage != rhs.detailedCoverage {
            return lhs.detailedCoverage > rhs.detailedCoverage
        }
        if lhs.asleepCoverage != rhs.asleepCoverage {
            return lhs.asleepCoverage > rhs.asleepCoverage
        }
        return lhs.identifier < rhs.identifier
    }

    private static func isPreferredEpisode(_ lhs: Episode, _ rhs: Episode) -> Bool {
        if lhs.asleepDuration != rhs.asleepDuration {
            return lhs.asleepDuration > rhs.asleepDuration
        }
        if lhs.start != rhs.start {
            return lhs.start < rhs.start
        }
        return lhs.end < rhs.end
    }
}

private struct SourceCandidate {
    let identifier: String
    let rawSamples: [RawSleepSample]
    let normalizedSamples: [RawSleepSample]
    let detailedCoverage: TimeInterval
    let asleepCoverage: TimeInterval
}

private struct Episode: Equatable {
    var start: Date
    var end: Date
    var samples: [RawSleepSample]

    var asleepDuration: TimeInterval {
        samples.reduce(0) { $0 + max(0, $1.end.timeIntervalSince($1.start)) }
    }
}

private struct Allocation {
    let key: String
    let index: Int
    let minutes: Int
    let remainder: Double
}
