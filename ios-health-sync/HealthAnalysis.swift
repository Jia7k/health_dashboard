import Foundation

struct SleepScoreResult: Codable, Equatable, Sendable {
    let score: Int?
    let rawScore: Double?
    let coverage: Int
    let label: String?
    let confidence: SleepConfidence
    let components: SleepScoreComponents
    let analysis: SleepAnalysis
    let drivers: [SleepDriver]
    let disclaimer: String
}

struct SleepConfidence: Codable, Equatable, Sendable {
    let score: Double
    let label: String
    let componentCoverage: Int
    let validSleepDatesInLast14: Int
    let segmentCoverage: Double?
}

struct SleepScoreComponents: Codable, Equatable, Sendable {
    let duration: SleepDurationComponent
    let continuity: SleepContinuityComponent
    let regularity: SleepRegularityComponent
    let timing: SleepTimingComponent
}

struct SleepDurationComponent: Codable, Equatable, Sendable {
    let maximum: Double
    let availableMaximum: Double
    let totalMinutes: Double?
    let minutes: Double?
    let targetMinutes: Double?
    let nightlyAdequacy: Double?
    let nightlyPoints: Double?
    let rollingValidDays: Int
    let rollingAverageMinutes: Double?
    let rollingAdequacy: Double?
    let rollingPoints: Double?
    let shortfallMinutes: Double?
    let rollingShortfallMinutes: Double?
    let points: Double?
}

struct SleepContinuityComponent: Codable, Equatable, Sendable {
    let maximum: Double
    let availableMaximum: Double
    let method: String?
    let source: String?
    let windowMinutes: Double?
    let asleepMinutes: Double?
    let awakeMinutes: Double?
    let unclassifiedMinutes: Double?
    let segmentCoverage: Double?
    let observedContinuity: Double?
    let awakePoints: Double?
    let longAwakenings: Double?
    let awakeningPoints: Double?
    let conventionalEfficiency: Double?
    let points: Double?
}

struct SleepRegularityComponent: Codable, Equatable, Sendable {
    let maximum: Double
    let availableMaximum: Double
    let sri: Double?
    let validPairs: Int?
    let validMinutePairs: Int?
    let windowDays: Int
    let points: Double?
}

struct SleepTimingComponent: Codable, Equatable, Sendable {
    let maximum: Double
    let availableMaximum: Double
    let offsetMinutes: Int?
    let offsetTransition: Bool
    let overlapMinutes: Double?
    let points: Double?
}

struct SleepAnalysis: Codable, Equatable, Sendable {
    let duration: SleepDurationAnalysis
    let schedule: SleepScheduleAnalysis
    let stages: SleepStageAnalysis
    let dataQuality: SleepDataQuality
}

struct SleepDurationAnalysis: Codable, Equatable, Sendable {
    let totalMinutes: Double?
    let mainSleepMinutes: Double?
    let rollingValidDays: Int
    let rollingAverageMinutes: Double?
    let shortfallMinutes: Double?
    let rollingShortfallMinutes: Double?
}

struct SleepScheduleAnalysis: Codable, Equatable, Sendable {
    let current: SleepScheduleObservation
    let windows: SleepScheduleWindows
}

struct SleepScheduleObservation: Codable, Equatable, Sendable {
    let bedtimeMinutes: Double?
    let wakeTimeMinutes: Double?
    let midpointMinutes: Double?
}

struct SleepScheduleWindows: Codable, Equatable, Sendable {
    let sevenDay: SleepScheduleWindow
    let twentyEightDay: SleepScheduleWindow
}

struct SleepScheduleWindow: Codable, Equatable, Sendable {
    let validNights: Int
    let bedtimeVariabilityMinutes: Double?
    let wakeTimeVariabilityMinutes: Double?
    let midpointVariabilityMinutes: Double?
}

struct SleepStageAnalysis: Codable, Equatable, Sendable {
    let current: SleepCurrentStages
    let windows: SleepStageWindows
}

struct SleepCurrentStages: Codable, Equatable, Sendable {
    let classifiedMinutes: Double?
    let classifiedCoverage: Double?
    let core: SleepCurrentStage
    let deep: SleepCurrentStage
    let rem: SleepCurrentStage
}

struct SleepCurrentStage: Codable, Equatable, Sendable {
    let minutes: Double?
    let percentage: Double?
    let differencePercentagePoints: Double?
    let comparison: String?
}

struct SleepStageWindows: Codable, Equatable, Sendable {
    let sevenDay: SleepStageWindow
    let twentyEightDay: SleepStageWindow
}

struct SleepStageWindow: Codable, Equatable, Sendable {
    let validNights: Int
    let core: SleepStageMedian
    let deep: SleepStageMedian
    let rem: SleepStageMedian
}

struct SleepStageMedian: Codable, Equatable, Sendable {
    let medianMinutes: Double?
    let medianPercentage: Double?
}

struct SleepDataQuality: Codable, Equatable, Sendable {
    let validSleepDatesInLast14: Int
    let segmentCoverage: Double?
    let rawSegmentCoverage: Double?
    let continuitySource: String?
    let classifiedStageCoverage: Double?
}

struct SleepDriver: Codable, Equatable, Sendable {
    let id: String
    let title: String
    let message: String
    let tone: String
    let points: Double
    let maximum: Double
    let lostPoints: Double
}

enum SleepScoreCalculator {
    private static let minuteMilliseconds = 60_000.0
    private static let dayMinutes = 1_440
    private static let dayMilliseconds = Double(dayMinutes) * minuteMilliseconds
    private static let sleepWindowDays = 14
    private static let minimumRegularityPairs = 7
    private static let adultMinimumSleepMinutes = 420.0
    private static let durationFloorMinutes = 240.0
    private static let durationWindowDays = 7
    private static let minimumDurationWindowSamples = 4
    private static let minimumScheduleSamples = 4
    private static let minimumStageSamples = 5
    private static let minimumClassifiedSegmentCoverage = 0.80
    private static let timingWindowStartMinutes = 120
    private static let timingWindowEndMinutes = 240
    private static let disclaimer = "Wearable estimate, not a medical assessment."
    private static let stagePriority = ["awake", "deep", "rem", "core", "unspecified", "inBed"]
    private static let asleepStages = Set(["core", "deep", "rem", "unspecified"])

    static func compute(
        record: HealthSummary?,
        history: [HealthSummary],
        sleepTargetMinutes: Int = 480
    ) -> SleepScoreResult {
        let duration = durationComponent(record, history, Double(sleepTargetMinutes))
        let continuity = continuityComponent(record)
        let regularity = regularityComponent(history, record)
        let timing = timingComponent(record)
        let components = SleepScoreComponents(
            duration: duration,
            continuity: continuity,
            regularity: regularity,
            timing: timing
        )
        let availableMaximum = [
            duration.availableMaximum,
            continuity.availableMaximum,
            regularity.availableMaximum,
            timing.availableMaximum
        ].reduce(0, +)
        let earned = [duration.points, continuity.points, regularity.points, timing.points]
            .compactMap { $0 }.reduce(0, +)
        let rawScore: Double? = duration.nightlyPoints == nil || availableMaximum < 60
            ? nil
            : 100 * earned / availableMaximum
        let preservedRawScore = rawScore.map(round10)
        let score = preservedRawScore.map { Int($0.rounded()) }
        let validSleepDates = countValidSleepDates(record, history)
        let rawSegmentCoverage = resolvedSleepIntervals(record)?.segmentCoverage
        let confidence = sleepConfidence(
            componentCoverage: availableMaximum,
            validSleepDatesInLast14: validSleepDates,
            segmentCoverage: rawSegmentCoverage
        )
        let analysis = sleepAnalysis(
            record,
            history,
            duration: duration,
            continuity: continuity,
            validSleepDatesInLast14: validSleepDates,
            rawSegmentCoverage: rawSegmentCoverage
        )

        return SleepScoreResult(
            score: score,
            rawScore: preservedRawScore,
            coverage: Int(availableMaximum),
            label: rawScore.map(sleepScoreLabel),
            confidence: confidence,
            components: components,
            analysis: analysis,
            drivers: scoreDrivers(components),
            disclaimer: disclaimer
        )
    }

    private static func durationComponent(
        _ record: HealthSummary?,
        _ history: [HealthSummary],
        _ targetMinutes: Double
    ) -> SleepDurationComponent {
        let totalMinutes = totalSleepMinutes(record)
        let nightlyAdequacy = durationAdequacy(totalMinutes)
        let targetDay = record.flatMap { dateOrdinal($0.date) }
        let totalsByDay = Dictionary(uniqueKeysWithValues: sleepHistoryThroughDate(record, history).compactMap {
            value -> (Int, Double?)? in
            dateOrdinal(value.date).map { day in (day, totalSleepMinutes(value)) }
        })
        let rollingTotals: [Double]
        if let targetDay {
            rollingTotals = (0..<durationWindowDays).compactMap {
                totalsByDay[targetDay - durationWindowDays + $0 + 1] ?? nil
            }
        } else {
            rollingTotals = []
        }
        let rollingValidDays = rollingTotals.count
        let rollingAverage = rollingTotals.isEmpty
            ? nil
            : rollingTotals.reduce(0, +) / Double(rollingTotals.count)
        let rollingAdequacy = totalMinutes == nil || rollingValidDays < minimumDurationWindowSamples
            ? nil
            : durationAdequacy(rollingAverage)
        let nightlyPoints = nightlyAdequacy.map { 20 * $0 }
        let rollingPoints = rollingAdequacy.map { 15 * $0 }

        return SleepDurationComponent(
            maximum: 35,
            availableMaximum: (nightlyPoints == nil ? 0 : 20) + (rollingPoints == nil ? 0 : 15),
            totalMinutes: totalMinutes,
            minutes: totalMinutes,
            targetMinutes: targetMinutes > 0 ? targetMinutes : nil,
            nightlyAdequacy: nightlyAdequacy,
            nightlyPoints: nightlyPoints,
            rollingValidDays: rollingValidDays,
            rollingAverageMinutes: rollingAverage,
            rollingAdequacy: rollingAdequacy,
            rollingPoints: rollingPoints,
            shortfallMinutes: totalMinutes.map { max(0, adultMinimumSleepMinutes - $0) },
            rollingShortfallMinutes: rollingTotals.isEmpty
                ? nil
                : rollingTotals.reduce(0) { $0 + max(0, adultMinimumSleepMinutes - $1) },
            points: sumAvailable([nightlyPoints, rollingPoints])
        )
    }

    private static func durationAdequacy(_ minutes: Double?) -> Double? {
        minutes.map {
            clamp(($0 - durationFloorMinutes) / (adultMinimumSleepMinutes - durationFloorMinutes), 0, 1)
        }
    }

    fileprivate static func totalSleepMinutes(_ record: HealthSummary?) -> Double? {
        guard let record else { return nil }
        let total = finiteNonNegative(record.sleepMinutes)
        if let total, total > 0 { return total }
        let main = finiteNonNegative(record.mainSleepMinutes)
        let naps = finiteNonNegative(record.napMinutes)
        if let main, main > 0 { return naps.map { main + $0 } ?? main }
        return total == 0 && hasObservedZeroSleepEvidence(record) ? 0 : nil
    }

    private static func hasObservedZeroSleepEvidence(_ record: HealthSummary) -> Bool {
        guard sleepInterval(record) != nil else { return false }
        let classified = [
            record.coreSleepMinutes,
            record.deepSleepMinutes,
            record.remSleepMinutes,
            record.unspecifiedSleepMinutes
        ].compactMap(finiteNonNegative).reduce(0, +)
        return classified > 0 || (resolvedSleepIntervals(record)?.asleepMinutes ?? 0) > 0
    }

    private static func continuityComponent(_ record: HealthSummary?) -> SleepContinuityComponent {
        let segments = resolvedSleepIntervals(record)
        let interval = sleepInterval(record)
        let mainSleepMinutes = record.flatMap { finiteNonNegative($0.mainSleepMinutes) }
        let normalizedAwakeMinutes = record.flatMap { finiteNonNegative($0.awakeMinutes) }
        let reliableSegments = segments.map {
            $0.segmentCoverage >= minimumClassifiedSegmentCoverage && $0.asleepMinutes > 0
        } ?? false
        let normalizedEvidence: ResolvedIntervals?
        if let interval, let mainSleepMinutes, mainSleepMinutes > 0, let normalizedAwakeMinutes {
            normalizedEvidence = ResolvedIntervals(
                windowMinutes: interval.minutes,
                asleepMinutes: mainSleepMinutes,
                awakeMinutes: normalizedAwakeMinutes,
                unclassifiedMinutes: max(0, interval.minutes - mainSleepMinutes - normalizedAwakeMinutes),
                segmentCoverage: 0,
                observedContinuity: clamp(mainSleepMinutes / interval.minutes, 0, 1)
            )
        } else {
            normalizedEvidence = nil
        }
        let method = reliableSegments ? "segments" : normalizedEvidence == nil ? nil : "normalized"
        let selected = reliableSegments ? segments : normalizedEvidence
        let awakePoints = selected.map { 20 * clamp((60 - $0.awakeMinutes) / 40, 0, 1) }
        let longAwakenings = record.flatMap { finiteNonNegative($0.longAwakenings) }
        let awakeningPoints = longAwakenings.map { 10 * clamp(1 - $0 / 4, 0, 1) }
        let inBed = record.flatMap { finitePositive($0.inBedMinutes) }
        let efficiency = mainSleepMinutes.flatMap { main in inBed.map { main / $0 } }.flatMap { $0 <= 1 ? $0 : nil }

        return SleepContinuityComponent(
            maximum: 30,
            availableMaximum: (awakePoints == nil ? 0 : 20) + (awakeningPoints == nil ? 0 : 10),
            method: method,
            source: method,
            windowMinutes: selected?.windowMinutes,
            asleepMinutes: selected?.asleepMinutes,
            awakeMinutes: selected?.awakeMinutes,
            unclassifiedMinutes: selected?.unclassifiedMinutes,
            segmentCoverage: reliableSegments ? segments?.segmentCoverage : nil,
            observedContinuity: selected?.observedContinuity,
            awakePoints: awakePoints,
            longAwakenings: longAwakenings,
            awakeningPoints: awakeningPoints,
            conventionalEfficiency: efficiency,
            points: sumAvailable([awakePoints, awakeningPoints])
        )
    }

    private static func resolvedSleepIntervals(_ record: HealthSummary?) -> ResolvedIntervals? {
        guard let record, let interval = sleepInterval(record), let sleepSegments = record.sleepSegments else {
            return nil
        }
        let segments = sleepSegments.compactMap { segment -> SegmentInterval? in
            guard let stage = normalizedSleepStage(segment.stage),
                  let start = timestampMilliseconds(segment.start),
                  let end = timestampMilliseconds(segment.end),
                  end > start else { return nil }
            let clippedStart = max(start, interval.start)
            let clippedEnd = min(end, interval.end)
            return clippedEnd > clippedStart
                ? SegmentInterval(stage: stage, start: clippedStart, end: clippedEnd)
                : nil
        }
        guard !segments.isEmpty else { return nil }
        let boundaries = Array(Set(segments.flatMap { [$0.start, $0.end] })).sorted()
        var durations = Dictionary(uniqueKeysWithValues: stagePriority.map { ($0, 0.0) })
        for index in 0..<(boundaries.count - 1) {
            let start = boundaries[index]
            let end = boundaries[index + 1]
            let active = segments
                .filter { $0.start <= start && $0.end >= end }
                .min { stagePriority.firstIndex(of: $0.stage)! < stagePriority.firstIndex(of: $1.stage)! }
            if let active { durations[active.stage, default: 0] += end - start }
        }
        let asleepMilliseconds = asleepStages.reduce(0) { $0 + durations[$1, default: 0] }
        let awakeMilliseconds = durations["awake", default: 0]
        let windowMilliseconds = interval.end - interval.start
        return ResolvedIntervals(
            windowMinutes: windowMilliseconds / minuteMilliseconds,
            asleepMinutes: asleepMilliseconds / minuteMilliseconds,
            awakeMinutes: awakeMilliseconds / minuteMilliseconds,
            unclassifiedMinutes: max(0, windowMilliseconds - asleepMilliseconds - awakeMilliseconds) / minuteMilliseconds,
            segmentCoverage: clamp((asleepMilliseconds + awakeMilliseconds) / windowMilliseconds, 0, 1),
            observedContinuity: clamp(asleepMilliseconds / windowMilliseconds, 0, 1)
        )
    }

    private static func regularityComponent(
        _ history: [HealthSummary],
        _ record: HealthSummary?
    ) -> SleepRegularityComponent {
        let details = record.flatMap { sleepRegularityDetails(history, sleepObservationDate($0)) }
        let points = details.map { 25 * $0.sri / 100 }
        return SleepRegularityComponent(
            maximum: 25,
            availableMaximum: points == nil ? 0 : 25,
            sri: details?.sri,
            validPairs: details?.validPairs,
            validMinutePairs: details?.validMinutePairs,
            windowDays: sleepWindowDays,
            points: points
        )
    }

    private static func sleepRegularityDetails(
        _ records: [HealthSummary],
        _ endDate: String?
    ) -> RegularityDetails? {
        guard let endDate, let endDay = dateOrdinal(endDate) else { return nil }
        let firstDay = endDay - sleepWindowDays + 1
        var windowsByDay: [Int: SleepDayWindow] = [:]
        for record in records {
            guard let day = dateOrdinal(sleepObservationDate(record)),
                  day >= firstDay, day <= endDay,
                  let window = sleepDayWindow(record, day) else { continue }
            windowsByDay[day] = window
        }
        let validDayPairs = (firstDay..<endDay).reduce(0) { count, day in
            guard let current = windowsByDay[day], let next = windowsByDay[day + 1] else { return count }
            return count + (windowsOverlapAfterOneDay(current, next) ? 1 : 0)
        }
        guard validDayPairs >= minimumRegularityPairs else { return nil }
        let minuteStates = buildMinuteStates(Array(windowsByDay.values))
        var matchingPairs = 0
        var validMinutePairs = 0
        for (minute, state) in minuteStates {
            guard let nextState = minuteStates[minute + Int64(dayMinutes)] else { continue }
            if state == nextState { matchingPairs += 1 }
            validMinutePairs += 1
        }
        guard validMinutePairs > 0 else { return nil }
        return RegularityDetails(
            sri: 100 * Double(matchingPairs) / Double(validMinutePairs),
            validPairs: validDayPairs,
            validMinutePairs: validMinutePairs
        )
    }

    private static func timingComponent(_ record: HealthSummary?) -> SleepTimingComponent {
        let interval = sleepInterval(record)
        let endLocalDate = record.flatMap { localTimestampDate($0.sleepEnd) }.flatMap(dateOrdinal)
        let offsetMinutes = record.flatMap { timestampOffsetMinutes($0.sleepEnd) }
        let offsetTransition = interval != nil && !endpointOffsetsMatch(record)
        guard let interval, let endLocalDate, let offsetMinutes, !offsetTransition else {
            return SleepTimingComponent(
                maximum: 10,
                availableMaximum: 0,
                offsetMinutes: offsetMinutes,
                offsetTransition: offsetTransition,
                overlapMinutes: nil,
                points: nil
            )
        }
        let localDayStart = Double(endLocalDate) * dayMilliseconds - Double(offsetMinutes) * minuteMilliseconds
        let windowStart = localDayStart + Double(timingWindowStartMinutes) * minuteMilliseconds
        let windowEnd = localDayStart + Double(timingWindowEndMinutes) * minuteMilliseconds
        let overlapMilliseconds = max(0, min(interval.end, windowEnd) - max(interval.start, windowStart))
        let overlapMinutes = overlapMilliseconds / minuteMilliseconds
        return SleepTimingComponent(
            maximum: 10,
            availableMaximum: 10,
            offsetMinutes: offsetMinutes,
            offsetTransition: false,
            overlapMinutes: overlapMinutes,
            points: 10 * clamp(
                overlapMinutes / Double(timingWindowEndMinutes - timingWindowStartMinutes),
                0,
                1
            )
        )
    }

    private static func countValidSleepDates(_ record: HealthSummary?, _ history: [HealthSummary]) -> Int {
        guard let record, let targetDay = dateOrdinal(record.date) else { return 0 }
        let firstDay = targetDay - sleepWindowDays + 1
        return sleepHistoryThroughDate(record, history).filter {
            guard let day = dateOrdinal($0.date) else { return false }
            return day >= firstDay && finitePositive($0.mainSleepMinutes) != nil && sleepInterval($0) != nil
        }.count
    }

    private static func sleepConfidence(
        componentCoverage: Double,
        validSleepDatesInLast14: Int,
        segmentCoverage: Double?
    ) -> SleepConfidence {
        var inputs = [
            (value: componentCoverage, weight: 0.50),
            (value: 100 * clamp(Double(validSleepDatesInLast14) / 12, 0, 1), weight: 0.30)
        ]
        if let segmentCoverage, segmentCoverage.isFinite {
            inputs.append((value: 100 * clamp(segmentCoverage, 0, 1), weight: 0.20))
        }
        let totalWeight = inputs.reduce(0) { $0 + $1.weight }
        let score = round10(inputs.reduce(0) { $0 + $1.value * $1.weight } / totalWeight)
        return SleepConfidence(
            score: score,
            label: score >= 80 ? "High" : score >= 60 ? "Medium" : "Low",
            componentCoverage: Int(componentCoverage),
            validSleepDatesInLast14: validSleepDatesInLast14,
            segmentCoverage: segmentCoverage
        )
    }

    private static func sleepAnalysis(
        _ record: HealthSummary?,
        _ history: [HealthSummary],
        duration: SleepDurationComponent,
        continuity: SleepContinuityComponent,
        validSleepDatesInLast14: Int,
        rawSegmentCoverage: Double?
    ) -> SleepAnalysis {
        let records = sleepHistoryThroughDate(record, history)
        let stages = stageAnalysis(record, records)
        let emptyObservation = SleepScheduleObservation(
            bedtimeMinutes: nil,
            wakeTimeMinutes: nil,
            midpointMinutes: nil
        )
        return SleepAnalysis(
            duration: SleepDurationAnalysis(
                totalMinutes: duration.totalMinutes,
                mainSleepMinutes: record.flatMap { finiteNonNegative($0.mainSleepMinutes) },
                rollingValidDays: duration.rollingValidDays,
                rollingAverageMinutes: duration.totalMinutes == nil ? nil : duration.rollingAverageMinutes,
                shortfallMinutes: duration.shortfallMinutes,
                rollingShortfallMinutes: duration.rollingShortfallMinutes
            ),
            schedule: SleepScheduleAnalysis(
                current: scheduleObservation(record) ?? emptyObservation,
                windows: SleepScheduleWindows(
                    sevenDay: scheduleWindow(records, record?.date, 7),
                    twentyEightDay: scheduleWindow(records, record?.date, 28)
                )
            ),
            stages: stages,
            dataQuality: SleepDataQuality(
                validSleepDatesInLast14: validSleepDatesInLast14,
                segmentCoverage: continuity.segmentCoverage,
                rawSegmentCoverage: rawSegmentCoverage,
                continuitySource: continuity.source,
                classifiedStageCoverage: stages.current.classifiedCoverage
            )
        )
    }

    private static func scheduleWindow(
        _ records: [HealthSummary],
        _ targetDate: String?,
        _ days: Int
    ) -> SleepScheduleWindow {
        let observations = recordsInWindow(records, targetDate, days).compactMap(scheduleObservation)
        let bedtimes = observations.compactMap(\.bedtimeMinutes)
        let wakeTimes = observations.compactMap(\.wakeTimeMinutes)
        let midpoints = observations.compactMap(\.midpointMinutes)
        return SleepScheduleWindow(
            validNights: observations.count,
            bedtimeVariabilityMinutes: bedtimes.count >= minimumScheduleSamples
                ? circularVariabilityMinutes(bedtimes) : nil,
            wakeTimeVariabilityMinutes: wakeTimes.count >= minimumScheduleSamples
                ? circularVariabilityMinutes(wakeTimes) : nil,
            midpointVariabilityMinutes: midpoints.count >= minimumScheduleSamples
                ? circularVariabilityMinutes(midpoints) : nil
        )
    }

    private static func scheduleObservation(_ record: HealthSummary?) -> SleepScheduleObservation? {
        guard let record,
              let interval = sleepInterval(record),
              let bedtime = localClockMinutes(record.sleepStart),
              let wakeTime = localClockMinutes(record.sleepEnd) else { return nil }
        return SleepScheduleObservation(
            bedtimeMinutes: bedtime,
            wakeTimeMinutes: wakeTime,
            midpointMinutes: endpointOffsetsMatch(record)
                ? (bedtime + interval.minutes / 2).truncatingRemainder(dividingBy: Double(dayMinutes))
                : nil
        )
    }

    private static func circularVariabilityMinutes(_ values: [Double]) -> Double? {
        guard let center = circularCenterMinutes(values) else { return nil }
        return HealthStatistics.median(values.map { shortestCircularDistance($0, center) }).map(round10)
    }

    private static func circularCenterMinutes(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let radians = values.map { 2 * Double.pi * $0 / Double(dayMinutes) }
        let sine = radians.reduce(0) { $0 + sin($1) } / Double(radians.count)
        let cosine = radians.reduce(0) { $0 + cos($1) } / Double(radians.count)
        guard abs(sine) >= Double.ulpOfOne || abs(cosine) >= Double.ulpOfOne else { return nil }
        return (atan2(sine, cosine) * Double(dayMinutes) / (2 * Double.pi) + Double(dayMinutes))
            .truncatingRemainder(dividingBy: Double(dayMinutes))
    }

    private static func shortestCircularDistance(_ first: Double, _ second: Double) -> Double {
        let difference = abs(first - second)
        return min(difference, Double(dayMinutes) - difference)
    }

    private static func stageAnalysis(
        _ record: HealthSummary?,
        _ records: [HealthSummary]
    ) -> SleepStageAnalysis {
        let sevenDay = stageWindow(records, record?.date, 7)
        let twentyEightDay = stageWindow(records, record?.date, 28)
        let current = record.flatMap(classifiedStages)
        func stage(_ name: String, _ median: SleepStageMedian) -> SleepCurrentStage {
            let values = current?.stages[name]
            return SleepCurrentStage(
                minutes: values?.minutes,
                percentage: values?.percentage,
                differencePercentagePoints: stageDifference(values?.percentage, median.medianPercentage),
                comparison: stageComparison(values?.percentage, median.medianPercentage)
            )
        }
        return SleepStageAnalysis(
            current: SleepCurrentStages(
                classifiedMinutes: current?.classifiedMinutes,
                classifiedCoverage: current?.classifiedCoverage,
                core: stage("core", twentyEightDay.core),
                deep: stage("deep", twentyEightDay.deep),
                rem: stage("rem", twentyEightDay.rem)
            ),
            windows: SleepStageWindows(sevenDay: sevenDay, twentyEightDay: twentyEightDay)
        )
    }

    private static func stageWindow(
        _ records: [HealthSummary],
        _ targetDate: String?,
        _ days: Int
    ) -> SleepStageWindow {
        let nights = recordsInWindow(records, targetDate, days).compactMap(classifiedStages)
        let canSummarize = nights.count >= minimumStageSamples
        func medianFor(_ name: String) -> SleepStageMedian {
            SleepStageMedian(
                medianMinutes: canSummarize
                    ? HealthStatistics.median(nights.compactMap { $0.stages[name]?.minutes }).map(round10)
                    : nil,
                medianPercentage: canSummarize
                    ? HealthStatistics.median(nights.compactMap { $0.stages[name]?.percentage }).map(round10)
                    : nil
            )
        }
        return SleepStageWindow(
            validNights: nights.count,
            core: medianFor("core"),
            deep: medianFor("deep"),
            rem: medianFor("rem")
        )
    }

    private static func classifiedStages(_ record: HealthSummary) -> ClassifiedStages? {
        let values = [
            "core": finiteNonNegative(record.coreSleepMinutes),
            "deep": finiteNonNegative(record.deepSleepMinutes),
            "rem": finiteNonNegative(record.remSleepMinutes)
        ]
        guard values.values.allSatisfy({ $0 != nil }) else { return nil }
        let classifiedMinutes = values.values.compactMap { $0 }.reduce(0, +)
        guard classifiedMinutes > 0 else { return nil }
        let mainSleepMinutes = finitePositive(record.mainSleepMinutes)
        return ClassifiedStages(
            classifiedMinutes: classifiedMinutes,
            classifiedCoverage: mainSleepMinutes.map { clamp(classifiedMinutes / $0, 0, 1) },
            stages: values.mapValues {
                let minutes = $0!
                return StageValues(minutes: minutes, percentage: 100 * minutes / classifiedMinutes)
            }
        )
    }

    private static func stageComparison(_ current: Double?, _ median: Double?) -> String? {
        guard let current, let median else { return nil }
        let difference = current - median
        if abs(difference) <= 3 { return "Near your 28-day median" }
        return difference > 0 ? "Above your 28-day median" : "Below your 28-day median"
    }

    private static func stageDifference(_ current: Double?, _ median: Double?) -> Double? {
        guard let current, let median else { return nil }
        return round10(current - median)
    }

    private static func scoreDrivers(_ components: SleepScoreComponents) -> [SleepDriver] {
        let candidates = [
            componentDriver("duration", "Duration", components.duration.points, components.duration.availableMaximum, durationMessage(components.duration)),
            componentDriver("continuity", "Continuity", components.continuity.points, components.continuity.availableMaximum, continuityMessage(components.continuity)),
            componentDriver("regularity", "Regularity", components.regularity.points, components.regularity.availableMaximum, regularityMessage(components.regularity)),
            componentDriver("timing", "Timing", components.timing.points, components.timing.availableMaximum, timingMessage(components.timing))
        ]
        let available = candidates.enumerated().filter { $0.element.available }
        let losses = available.filter { $0.element.driver.lostPoints > 1 }.sorted {
            $0.element.driver.lostPoints == $1.element.driver.lostPoints
                ? $0.offset < $1.offset
                : $0.element.driver.lostPoints > $1.element.driver.lostPoints
        }
        var selected = Array(losses.prefix(3))
        let selectedIDs = Set(selected.map { $0.element.driver.id })
        let positives = available.filter { !selectedIDs.contains($0.element.driver.id) }.sorted {
            $0.element.driver.points == $1.element.driver.points
                ? $0.offset < $1.offset
                : $0.element.driver.points > $1.element.driver.points
        }
        selected.append(contentsOf: positives)
        return selected.prefix(3).map { $0.element.driver }
    }

    private static func componentDriver(
        _ id: String,
        _ title: String,
        _ points: Double?,
        _ maximum: Double,
        _ message: String
    ) -> DriverCandidate {
        let available = points != nil && maximum > 0
        let resolvedPoints = points ?? 0
        let lostPoints = available ? maximum - resolvedPoints : 0
        return DriverCandidate(
            available: available,
            driver: SleepDriver(
                id: id,
                title: title,
                message: message,
                tone: !available ? "neutral" : lostPoints > 1 ? "caution" : "positive",
                points: resolvedPoints,
                maximum: maximum,
                lostPoints: lostPoints
            )
        )
    }

    private static func durationMessage(_ component: SleepDurationComponent) -> String {
        let nightlyLoss = component.nightlyPoints.map { 20 - $0 }
        let rollingLoss = component.rollingPoints.map { 15 - $0 }
        if let rollingLoss, nightlyLoss == nil || rollingLoss > nightlyLoss! {
            let relation = (component.rollingAverageMinutes ?? 0) < adultMinimumSleepMinutes
                ? "below" : "at or above"
            return "\(formatMinutes(component.rollingAverageMinutes ?? 0)) 7-day average was \(relation) the 7 h duration anchor."
        }
        guard let totalMinutes = component.totalMinutes else { return "Duration data was unavailable." }
        let relation = (component.shortfallMinutes ?? 0) > 0 ? "below" : "at or above"
        return "\(formatMinutes(totalMinutes)) was \(relation) the 7 h duration anchor."
    }

    private static func continuityMessage(_ component: SleepContinuityComponent) -> String {
        let awakeLoss = component.awakePoints.map { 20 - $0 }
        let awakeningLoss = component.awakeningPoints.map { 10 - $0 }
        if let awakeningLoss, awakeLoss == nil || awakeningLoss > awakeLoss! {
            let count = Int((component.longAwakenings ?? 0).rounded())
            let label = count == 1 ? "sustained awakening" : "sustained awakenings"
            return "\(count) \(label) \(awakeningLoss > 0 ? "reduced" : "supported") continuity."
        }
        if let awakeMinutes = component.awakeMinutes {
            return "\(displayNumber(round10(awakeMinutes))) observed awake minutes \((component.awakePoints ?? 0) < 20 ? "reduced" : "supported") continuity."
        }
        if let longAwakenings = component.longAwakenings {
            return "\(displayNumber(round10(longAwakenings))) sustained awakenings were observed."
        }
        return "Continuity data was unavailable."
    }

    private static func regularityMessage(_ component: SleepRegularityComponent) -> String {
        guard let sri = component.sri, let validPairs = component.validPairs else {
            return "Regularity data was unavailable."
        }
        let displaySRI = (sri * 100).rounded() / 100
        return "SRI \(displayNumber(displaySRI)) across \(validPairs) valid day pairs."
    }

    private static func timingMessage(_ component: SleepTimingComponent) -> String {
        guard let overlap = component.overlapMinutes else { return "Timing data was unavailable." }
        return "\(displayNumber(round10(overlap))) of 120 nighttime minutes overlapped sleep."
    }

    private static func formatMinutes(_ minutes: Double) -> String {
        let wholeMinutes = Int(minutes.rounded())
        return "\(wholeMinutes / 60) h \(wholeMinutes % 60) min"
    }

    private static func displayNumber(_ value: Double) -> String {
        value.rounded() == value ? String(Int(value)) : String(value)
    }

    private static func sleepScoreLabel(_ score: Double) -> String {
        let bounded = min(100, max(0, score))
        if bounded <= 40 { return "Very Low" }
        if bounded <= 60 { return "Low" }
        if bounded <= 80 { return "OK" }
        if bounded <= 95 { return "High" }
        return "Very High"
    }

    private static func sleepHistoryThroughDate(
        _ record: HealthSummary?,
        _ history: [HealthSummary]
    ) -> [HealthSummary] {
        guard let record, let target = dateOrdinal(record.date) else { return [] }
        var byDate: [String: HealthSummary] = [:]
        for value in history {
            guard let day = dateOrdinal(value.date), day <= target else { continue }
            byDate[value.date] = value
        }
        byDate[record.date] = record
        return byDate.values.sorted { $0.date < $1.date }
    }

    private static func recordsInWindow(
        _ records: [HealthSummary],
        _ targetDate: String?,
        _ days: Int
    ) -> [HealthSummary] {
        guard let targetDate, let targetDay = dateOrdinal(targetDate) else { return [] }
        let firstDay = targetDay - days + 1
        return records.filter {
            guard let day = dateOrdinal($0.date) else { return false }
            return day >= firstDay && day <= targetDay
        }
    }

    private static func sleepObservationDate(_ record: HealthSummary) -> String {
        localTimestampDate(record.sleepEnd) ?? record.date
    }

    private static func sleepDayWindow(_ record: HealthSummary, _ day: Int) -> SleepDayWindow? {
        guard let offset = timestampOffsetMinutes(record.sleepEnd)
                ?? timestampOffsetMinutes(record.sleepStart),
              let interval = sleepInterval(record) else { return nil }
        let windowEnd = Int64(day * dayMinutes + 18 * 60 - offset)
        let windowStart = windowEnd - Int64(dayMinutes)
        let firstSleepMinute = max(windowStart, Int64(floor(interval.start / minuteMilliseconds)))
        let lastSleepMinute = min(windowEnd, Int64(ceil(interval.end / minuteMilliseconds)))
        guard firstSleepMinute < lastSleepMinute else { return nil }
        return SleepDayWindow(
            windowStart: windowStart,
            windowEnd: windowEnd,
            sleepStart: interval.start,
            sleepEnd: interval.end
        )
    }

    private static func windowsOverlapAfterOneDay(_ current: SleepDayWindow, _ next: SleepDayWindow) -> Bool {
        let shiftedStart = current.windowStart + Int64(dayMinutes)
        let shiftedEnd = current.windowEnd + Int64(dayMinutes)
        return max(shiftedStart, next.windowStart) < min(shiftedEnd, next.windowEnd)
    }

    private static func buildMinuteStates(_ windows: [SleepDayWindow]) -> [Int64: Int] {
        var states: [Int64: Int] = [:]
        for window in windows {
            for minute in window.windowStart..<window.windowEnd where states[minute] == nil {
                states[minute] = 0
            }
        }
        for window in windows {
            let first = max(window.windowStart, Int64(floor(window.sleepStart / minuteMilliseconds)))
            let last = min(window.windowEnd, Int64(ceil(window.sleepEnd / minuteMilliseconds)))
            for minute in first..<last {
                states[minute] = 1
            }
        }
        return states
    }

    private static func sleepInterval(_ record: HealthSummary?) -> SleepInterval? {
        guard let record,
              let start = timestampMilliseconds(record.sleepStart),
              let end = timestampMilliseconds(record.sleepEnd),
              end > start else { return nil }
        let minutes = (end - start) / minuteMilliseconds
        return minutes <= Double(dayMinutes)
            ? SleepInterval(start: start, end: end, minutes: minutes)
            : nil
    }

    private static func endpointOffsetsMatch(_ record: HealthSummary?) -> Bool {
        guard let record,
              let start = timestampOffsetMinutes(record.sleepStart),
              let end = timestampOffsetMinutes(record.sleepEnd) else { return false }
        return start == end
    }

    private static func normalizedSleepStage(_ value: String) -> String? {
        let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if normalized == "inbed" { return "inBed" }
        return stagePriority.contains(normalized) ? normalized : nil
    }

    private static func dateOrdinal(_ value: String) -> Int? {
        let parts = value.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3,
              parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        guard let date = calendar.date(from: DateComponents(year: year, month: month, day: day)),
              calendar.dateComponents([.year, .month, .day], from: date)
                == DateComponents(year: year, month: month, day: day) else { return nil }
        return Int(date.timeIntervalSince1970 / 86_400)
    }

    private static func timestampMilliseconds(_ value: String?) -> Double? {
        guard let value else { return nil }
        let normalized = normalizedTimestamp(value)
        let withFractional = ISO8601DateFormatter()
        withFractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let basic = ISO8601DateFormatter()
        basic.formatOptions = [.withInternetDateTime]
        return (withFractional.date(from: normalized) ?? basic.date(from: normalized))
            .map { $0.timeIntervalSince1970 * 1_000 }
    }

    private static func normalizedTimestamp(_ value: String) -> String {
        guard value.count >= 16,
              let timeSeparator = value.firstIndex(of: "T") else { return value }
        let zoneStart: String.Index
        if value.hasSuffix("Z") {
            zoneStart = value.index(before: value.endIndex)
        } else {
            guard value.count >= 6 else { return value }
            zoneStart = value.index(value.endIndex, offsetBy: -6)
        }
        let timeStart = value.index(after: timeSeparator)
        let time = value[timeStart..<zoneStart]
        guard time.count == 5, time[time.index(time.startIndex, offsetBy: 2)] == ":" else {
            return value
        }
        return String(value[..<zoneStart]) + ":00" + String(value[zoneStart...])
    }

    private static func timestampOffsetMinutes(_ value: String?) -> Int? {
        guard let value else { return nil }
        if value.hasSuffix("Z") { return 0 }
        guard value.count >= 6 else { return nil }
        let suffix = value.suffix(6)
        guard (suffix.first == "+" || suffix.first == "-"),
              suffix[suffix.index(suffix.startIndex, offsetBy: 3)] == ":",
              let hours = Int(suffix.dropFirst().prefix(2)),
              let minutes = Int(suffix.suffix(2)),
              hours <= 23, minutes <= 59 else { return nil }
        let offset = hours * 60 + minutes
        return suffix.first == "+" ? offset : -offset
    }

    private static func localTimestampDate(_ value: String?) -> String? {
        guard let value, value.count >= 16, value[value.index(value.startIndex, offsetBy: 10)] == "T",
              timestampMilliseconds(value) != nil else { return nil }
        let date = String(value.prefix(10))
        guard dateOrdinal(date) != nil else { return nil }
        let timeStart = value.index(value.startIndex, offsetBy: 11)
        let zoneStart = value.hasSuffix("Z")
            ? value.index(before: value.endIndex)
            : value.index(value.endIndex, offsetBy: -6)
        let pieces = value[timeStart..<zoneStart].split(separator: ":", omittingEmptySubsequences: false)
        guard (pieces.count == 2 || pieces.count == 3),
              let hour = Int(pieces[0]), let minute = Int(pieces[1]),
              hour <= 23, minute <= 59,
              pieces.count == 2 || (Double(pieces[2]).map { $0 >= 0 && $0 < 60 } ?? false),
              timestampOffsetMinutes(value) != nil else { return nil }
        return date
    }

    private static func localClockMinutes(_ value: String?) -> Double? {
        guard let value,
              let suffix = value.range(
                of: #"T[0-9]{2}:[0-9]{2}(?::[0-9]{2}(?:\.[0-9]+)?)?(?:Z|[+-][0-9]{2}:[0-9]{2})$"#,
                options: .regularExpression
              ) else { return nil }
        let hourStart = value.index(after: suffix.lowerBound)
        let minuteStart = value.index(hourStart, offsetBy: 3)
        guard let hour = Int(value[hourStart..<value.index(hourStart, offsetBy: 2)]),
              let minute = Int(value[minuteStart..<value.index(minuteStart, offsetBy: 2)]),
              hour <= 23, minute <= 59 else { return nil }
        return Double(hour * 60 + minute)
    }

    private static func finiteNonNegative(_ value: Int?) -> Double? {
        guard let value, value >= 0 else { return nil }
        return Double(value)
    }

    private static func finitePositive(_ value: Int?) -> Double? {
        guard let value, value > 0 else { return nil }
        return Double(value)
    }

    private static func sumAvailable(_ values: [Double?]) -> Double? {
        let available = values.compactMap { $0 }
        return available.isEmpty ? nil : available.reduce(0, +)
    }

    private static func clamp(_ value: Double, _ minimum: Double, _ maximum: Double) -> Double {
        min(maximum, max(minimum, value))
    }

    private static func round10(_ value: Double) -> Double {
        (value * 1e10).rounded() / 1e10
    }
}

private struct SleepInterval {
    let start: Double
    let end: Double
    let minutes: Double
}

private struct SegmentInterval {
    let stage: String
    let start: Double
    let end: Double
}

private struct ResolvedIntervals {
    let windowMinutes: Double
    let asleepMinutes: Double
    let awakeMinutes: Double
    let unclassifiedMinutes: Double
    let segmentCoverage: Double
    let observedContinuity: Double
}

private struct RegularityDetails {
    let sri: Double
    let validPairs: Int
    let validMinutePairs: Int
}

private struct SleepDayWindow {
    let windowStart: Int64
    let windowEnd: Int64
    let sleepStart: Double
    let sleepEnd: Double
}

private struct StageValues {
    let minutes: Double
    let percentage: Double
}

private struct ClassifiedStages {
    let classifiedMinutes: Double
    let classifiedCoverage: Double?
    let stages: [String: StageValues]
}

private struct DriverCandidate {
    let available: Bool
    let driver: SleepDriver
}

enum RecoveryCalculator {
    enum BaselineField: String, Sendable {
        case heartRateVariabilitySDNN
        case restingHeartRate
        case averageHeartRate
        case sleepingHeartRate
        case exerciseMinutes
        case activeEnergy
    }

    private static let baselineWindowDays = 28
    private static let minimumBaselineSamples = 14
    private static let madConsistencyScale = 1.4826
    private static let disclaimer = "Recovery Context is a wellness estimate, not a medical assessment."

    static func compute(
        record: HealthSummary,
        history: [HealthSummary],
        sleepScore: SleepScoreResult
    ) -> RecoveryResult {
        compute(record: record, history: history, sleepScore: sleepScore.rawScore)
    }

    static func compute(
        record: HealthSummary,
        history: [HealthSummary],
        sleepScore: Double?
    ) -> RecoveryResult {
        let daysCollected = calibrationDays(history, targetDate: record.date)
        let maturity = round10(min(Double(daysCollected) / Double(baselineWindowDays), 1))
        let sleepPoints = sleepScore.flatMap { (0...100).contains($0) && $0.isFinite ? $0 : nil }
        let emptyHRV = unavailableHeartComponent(weight: 20)
        let emptyResting = unavailableHeartComponent(weight: 15)
        let emptyActivity = unavailableActivityComponent(date: validDate(record.date) ? record.date : nil)
        let trends = RecoveryHeartTrends(
            averageHeartRate: heartTrend(record: record, history: history, field: .averageHeartRate),
            sleepingHeartRate: heartTrend(record: record, history: history, field: .sleepingHeartRate)
        )

        guard daysCollected >= baselineWindowDays else {
            return RecoveryResult(
                status: .calibrating,
                daysCollected: daysCollected,
                daysRequired: baselineWindowDays,
                score: nil,
                availableWeight: 0,
                baselineMaturity: maturity,
                confidence: RecoveryConfidence(score: nil, label: nil),
                components: RecoveryComponents(
                    sleep: RecoveryWeightedComponent(weight: 50, points: sleepPoints),
                    heartRateVariability: emptyHRV,
                    restingHeartRate: emptyResting,
                    previousDayActivity: emptyActivity
                ),
                heartTrends: trends,
                disclaimer: disclaimer
            )
        }

        let hrv = heartComponent(
            value: record.heartRateVariabilitySDNN,
            baseline: personalBaseline(records: history, field: .heartRateVariabilitySDNN, date: record.date),
            direction: 1,
            weight: 20
        )
        let resting = heartComponent(
            value: record.restingHeartRate.map(Double.init),
            baseline: personalBaseline(records: history, field: .restingHeartRate, date: record.date),
            direction: -1,
            weight: 15
        )
        let activity = activityComponent(record: record, history: history)
        let components = RecoveryComponents(
            sleep: RecoveryWeightedComponent(weight: 50, points: sleepPoints),
            heartRateVariability: hrv,
            restingHeartRate: resting,
            previousDayActivity: activity
        )
        let weighted: [(Double, Double?)] = [
            (components.sleep.weight, components.sleep.points),
            (components.heartRateVariability.weight, components.heartRateVariability.points),
            (components.restingHeartRate.weight, components.restingHeartRate.points),
            (components.previousDayActivity.weight, components.previousDayActivity.points)
        ]
        let availableWeight = weighted.reduce(0) { $0 + ($1.1 == nil ? 0 : $1.0) }
        let weightedPoints = weighted.reduce(0) { total, component in
            total + (component.1.map { component.0 * $0 } ?? 0)
        }
        let score = availableWeight == 0 ? nil : round10(weightedPoints / availableWeight)
        let confidenceScore = round10(availableWeight * maturity)

        return RecoveryResult(
            status: .ready,
            daysCollected: daysCollected,
            daysRequired: baselineWindowDays,
            score: score,
            availableWeight: availableWeight,
            baselineMaturity: maturity,
            confidence: RecoveryConfidence(score: confidenceScore, label: confidenceLabel(confidenceScore)),
            components: components,
            heartTrends: trends,
            disclaimer: disclaimer
        )
    }

    static func personalBaseline(
        records: [HealthSummary],
        field: BaselineField,
        date: String
    ) -> PersonalBaseline? {
        guard let targetDay = dateOrdinal(date) else { return nil }
        let firstDay = targetDay - baselineWindowDays
        var valuesByDay: [Int: Double] = [:]
        for record in records {
            guard let day = dateOrdinal(record.date), day >= firstDay, day < targetDay,
                  let value = fieldValue(record, field: field), value.isFinite else { continue }
            valuesByDay[day] = value
        }
        let values = Array(valuesByDay.values)
        guard values.count >= minimumBaselineSamples,
              let center = HealthStatistics.median(values),
              let mad = HealthStatistics.medianAbsoluteDeviation(values) else { return nil }
        let proposedScale = madConsistencyScale * mad
        let canScore = mad > 0 && proposedScale.isFinite
        return PersonalBaseline(
            field: field.rawValue,
            targetDate: date,
            windowDays: baselineWindowDays,
            sampleCount: values.count,
            median: center,
            mad: mad,
            scale: canScore ? proposedScale : nil,
            canScore: canScore
        )
    }

    static func describeBaselineDeviation(value: Double?, baseline: PersonalBaseline?) -> String {
        guard let value, value.isFinite, let baseline else {
            return "Personal baseline comparison unavailable."
        }
        if let zScore = baselineRobustZ(value: value, baseline: baseline) {
            if zScore > 1 { return "Above your recent personal baseline." }
            if zScore < -1 { return "Below your recent personal baseline." }
            return "Near your recent personal baseline."
        }
        if value > baseline.median { return "Above your recent personal baseline." }
        if value < baseline.median { return "Below your recent personal baseline." }
        return "Near your recent personal baseline."
    }

    private static func calibrationDays(_ records: [HealthSummary], targetDate: String) -> Int {
        guard let targetDay = dateOrdinal(targetDate) else { return 0 }
        let firstDay = targetDay - baselineWindowDays
        let days = Set(records.compactMap { record -> Int? in
            guard let day = dateOrdinal(record.date), day >= firstDay, day < targetDay else { return nil }
            return day
        })
        return min(days.count, baselineWindowDays)
    }

    private static func heartComponent(
        value: Double?,
        baseline: PersonalBaseline?,
        direction: Double,
        weight: Double
    ) -> RecoveryHeartComponent {
        let zScore = value.flatMap { baselineRobustZ(value: $0, baseline: baseline) }
        return RecoveryHeartComponent(
            weight: weight,
            value: value?.isFinite == true ? value : nil,
            baseline: baseline,
            robustZ: zScore,
            points: zScore.map { round10(clamp(50 + direction * 20 * $0, minimum: 0, maximum: 100)) },
            description: describeBaselineDeviation(value: value, baseline: baseline)
        )
    }

    private static func heartTrend(
        record: HealthSummary,
        history: [HealthSummary],
        field: BaselineField
    ) -> RecoveryHeartTrend {
        let value = fieldValue(record, field: field)
        let baseline = personalBaseline(records: history, field: field, date: record.date)
        return RecoveryHeartTrend(
            value: value,
            baseline: baseline,
            points: nil,
            description: describeBaselineDeviation(value: value, baseline: baseline)
        )
    }

    private static func activityComponent(record: HealthSummary, history: [HealthSummary]) -> RecoveryActivityComponent {
        let date = validDate(record.date) ? record.date : nil
        let exercise = activityMetric(record: record, history: history, field: .exerciseMinutes, date: date)
        let energy = activityMetric(record: record, history: history, field: .activeEnergy, date: date)
        let deviations = [exercise, energy].compactMap { $0.available ? $0.nonnegativeDeviation : nil }
        let loadDeviation = deviations.isEmpty ? nil : deviations.reduce(0, +) / Double(deviations.count)
        return RecoveryActivityComponent(
            weight: 15,
            date: date,
            points: loadDeviation.map { round10(clamp(75 - 20 * $0, minimum: 25, maximum: 75)) },
            loadDeviation: loadDeviation.map(round10),
            metrics: RecoveryActivityMetrics(exerciseMinutes: exercise, activeEnergy: energy)
        )
    }

    private static func activityMetric(
        record: HealthSummary,
        history: [HealthSummary],
        field: BaselineField,
        date: String?
    ) -> RecoveryActivityMetric {
        let value = fieldValue(record, field: field)
        let baseline = date.flatMap { personalBaseline(records: history, field: field, date: $0) }
        let zScore = value.flatMap { baselineRobustZ(value: $0, baseline: baseline) }
        let deviation = zScore.map { round10(max($0, 0)) }
        return RecoveryActivityMetric(
            value: value,
            baseline: baseline,
            robustZ: zScore,
            nonnegativeDeviation: deviation,
            available: zScore != nil
        )
    }

    private static func unavailableHeartComponent(weight: Double) -> RecoveryHeartComponent {
        RecoveryHeartComponent(
            weight: weight,
            value: nil,
            baseline: nil,
            robustZ: nil,
            points: nil,
            description: "Personal baseline comparison unavailable."
        )
    }

    private static func unavailableActivityComponent(date: String?) -> RecoveryActivityComponent {
        let metric = RecoveryActivityMetric(
            value: nil,
            baseline: nil,
            robustZ: nil,
            nonnegativeDeviation: nil,
            available: false
        )
        return RecoveryActivityComponent(
            weight: 15,
            date: date,
            points: nil,
            loadDeviation: nil,
            metrics: RecoveryActivityMetrics(exerciseMinutes: metric, activeEnergy: metric)
        )
    }

    private static func baselineRobustZ(value: Double, baseline: PersonalBaseline?) -> Double? {
        guard value.isFinite, let baseline, baseline.canScore,
              let scale = baseline.scale, scale > 0, scale.isFinite, baseline.mad > 0 else { return nil }
        let standardized = (value - baseline.median) / baseline.mad
        guard let sharedZ = HealthStatistics.robustZScore(standardized, values: [-1, 0, 1]),
              let sharedUnit = HealthStatistics.robustZScore(1, values: [-1, 0, 1]) else { return nil }
        // Recovery's oracle specifies the rounded 1.4826 MAD scale.
        let result = sharedZ / sharedUnit / madConsistencyScale
        return result.isFinite ? round10(result) : nil
    }

    private static func fieldValue(_ record: HealthSummary, field: BaselineField) -> Double? {
        switch field {
        case .heartRateVariabilitySDNN:
            return record.heartRateVariabilitySDNN
        case .restingHeartRate:
            return record.restingHeartRate.map(Double.init)
        case .averageHeartRate:
            return record.averageHeartRate.map(Double.init)
        case .sleepingHeartRate:
            return record.sleepingHeartRate.map(Double.init)
        case .exerciseMinutes:
            return record.exerciseMinutesObserved && record.exerciseMinutes >= 0
                ? Double(record.exerciseMinutes)
                : nil
        case .activeEnergy:
            return record.activeEnergyObserved && record.activeEnergy >= 0
                ? Double(record.activeEnergy)
                : nil
        }
    }

    private static func confidenceLabel(_ score: Double) -> String {
        if score < 60 { return "Low" }
        if score < 85 { return "Medium" }
        return "High"
    }

    private static func clamp(_ value: Double, minimum: Double, maximum: Double) -> Double {
        min(maximum, max(minimum, value))
    }

    fileprivate static func dateOrdinal(_ value: String) -> Int? {
        guard value.count == 10 else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let pieces = value.split(separator: "-", omittingEmptySubsequences: false)
        guard pieces.count == 3,
              pieces[0].count == 4, pieces[1].count == 2, pieces[2].count == 2,
              let year = Int(pieces[0]), let month = Int(pieces[1]), let day = Int(pieces[2]),
              let date = calendar.date(from: DateComponents(year: year, month: month, day: day)),
              calendar.dateComponents([.year, .month, .day], from: date) == DateComponents(year: year, month: month, day: day) else {
            return nil
        }
        return Int(date.timeIntervalSince1970 / 86_400)
    }

    private static func validDate(_ value: String) -> Bool {
        dateOrdinal(value) != nil
    }

    fileprivate static func round10(_ value: Double) -> Double {
        (value * 1e10).rounded() / 1e10
    }
}

enum HabitHealthAnalyzer {
    private struct Definition {
        let id: String
        let xMetric: String
        let yMetric: String
        let alignment: String
        let method: String
    }

    private static let definitions = [
        Definition(
            id: "prior-night-sleep-score-completion",
            xMetric: "That night's Sleep Score",
            yMetric: "Same-day quest completion",
            alignment: "Sleep is assigned from episode start using the 08:00 cutoff and paired with quest completion on that attributed day.",
            method: "Spearman rho with a deterministic 1,000-iteration bootstrap confidence interval."
        ),
        Definition(
            id: "sleep-duration-completion",
            xMetric: "That night's sleep duration",
            yMetric: "Same-day quest completion",
            alignment: "Sleep duration and quest completion are paired on the same attributed sleep day.",
            method: "Spearman rho with a deterministic 1,000-iteration bootstrap confidence interval."
        ),
        Definition(
            id: "sleep-regularity-completion",
            xMetric: "That night's sleep regularity",
            yMetric: "Same-day quest completion",
            alignment: "Sleep regularity and quest completion are paired on the same attributed sleep day.",
            method: "Spearman rho with a deterministic 1,000-iteration bootstrap confidence interval."
        ),
        Definition(
            id: "exercise-next-sleep-score",
            xMetric: "Exercise minutes",
            yMetric: "That night's Sleep Score",
            alignment: "Exercise and Sleep Score are paired on the same attributed sleep day.",
            method: "Spearman rho with a deterministic 1,000-iteration bootstrap confidence interval."
        ),
        Definition(
            id: "quest-completion-next-bedtime-consistency",
            xMetric: "Quest completion",
            yMetric: "That night's bedtime consistency",
            alignment: "Quest completion and bedtime consistency are paired on the same attributed sleep day.",
            method: "Bedtime consistency is circular local-clock distance from the circular mean bedtime; association uses Spearman rho with a deterministic 1,000-iteration bootstrap confidence interval."
        )
    ]

    static func analyze(
        healthRecords: [HealthSummary],
        entries: [HabitEntry],
        startDate: String,
        endDate: String,
        sleepTargetMinutes: Int = 480
    ) -> HabitHealthAnalysis {
        let pairSets = buildPairSets(
            healthRecords: healthRecords,
            entries: entries,
            startDate: startDate,
            endDate: endDate,
            sleepTargetMinutes: sleepTargetMinutes
        )
        return HabitHealthAnalysis(relationships: definitions.enumerated().map { index, definition in
            relationship(definition, rows: pairSets[definition.id] ?? [], seed: UInt32(index + 1))
        })
    }

    static func buildPairSets(
        healthRecords: [HealthSummary],
        entries: [HabitEntry],
        startDate: String,
        endDate: String,
        sleepTargetMinutes: Int = 480
    ) -> [String: [HabitHealthPair]] {
        let records = healthRecords
            .filter { RecoveryCalculator.dateOrdinal($0.date) != nil }
            .sorted { $0.date < $1.date }
        guard let firstDay = RecoveryCalculator.dateOrdinal(startDate),
              let lastDay = RecoveryCalculator.dateOrdinal(endDate) else {
            return Dictionary(uniqueKeysWithValues: definitions.map { ($0.id, []) })
        }
        let inRange: (String) -> Bool = { date in
            guard let day = RecoveryCalculator.dateOrdinal(date) else { return false }
            return day >= firstDay && day <= lastDay
        }
        var entryByDate: [String: HabitEntry] = [:]
        for entry in entries where RecoveryCalculator.dateOrdinal(entry.date) != nil {
            entryByDate[entry.date] = entry
        }
        var scoreByDate: [String: SleepScoreResult] = [:]
        for record in records {
            scoreByDate[record.date] = SleepScoreCalculator.compute(
                record: record,
                history: records,
                sleepTargetMinutes: sleepTargetMinutes
            )
        }
        let consistency = bedtimeConsistency(records.filter { inRange($0.date) })
        let sameDatePairs: ((HealthSummary, SleepScoreResult) -> Double?) -> [HabitHealthPair] = { metric in
            records.compactMap { record in
                guard inRange(record.date), let score = scoreByDate[record.date] else { return nil }
                return pair(date: record.date, x: metric(record, score), y: completionScore(entryByDate[record.date]))
            }
        }
        let exercisePairs = records.compactMap { record -> HabitHealthPair? in
            guard inRange(record.date) else { return nil }
            let exercise = record.exerciseMinutesObserved && record.exerciseMinutes >= 0
                ? Double(record.exerciseMinutes)
                : nil
            return pair(date: record.date, x: exercise, y: scoreByDate[record.date]?.rawScore)
        }
        let bedtimePairs = entries.compactMap { entry -> HabitHealthPair? in
            guard inRange(entry.date) else { return nil }
            return pair(date: entry.date, x: completionScore(entry), y: consistency[entry.date])
        }
        return [
            "prior-night-sleep-score-completion": sameDatePairs { _, score in score.rawScore },
            "sleep-duration-completion": sameDatePairs { record, _ in
                SleepScoreCalculator.totalSleepMinutes(record)
            },
            "sleep-regularity-completion": sameDatePairs { record, score in
                SleepScoreCalculator.totalSleepMinutes(record) == nil ? nil : score.components.regularity.sri
            },
            "exercise-next-sleep-score": exercisePairs,
            "quest-completion-next-bedtime-consistency": bedtimePairs
        ]
    }

    private static func relationship(
        _ definition: Definition,
        rows: [HabitHealthPair],
        seed: UInt32
    ) -> HabitHealthRelationship {
        guard rows.count >= 28 else { return unavailable(definition, rows: rows) }
        let pairs = rows.map { ($0.x, $0.y) }
        guard let rho = HealthStatistics.spearmanCorrelation(pairs.map(\.0), pairs.map(\.1)),
              let interval = HealthStatistics.bootstrapSpearman(pairs, iterations: 1_000, seed: seed),
              interval.low > 0 || interval.high < 0 else {
            return unavailable(definition, rows: rows)
        }
        return HabitHealthRelationship(
            id: definition.id,
            xMetric: definition.xMetric,
            yMetric: definition.yMetric,
            alignment: definition.alignment,
            method: definition.method,
            sampleCount: rows.count,
            rho: RecoveryCalculator.round10(rho),
            confidenceInterval: .init(
                low: RecoveryCalculator.round10(interval.low),
                high: RecoveryCalculator.round10(interval.high)
            ),
            message: "\(definition.xMetric) was associated with \(definition.yMetric) across \(rows.count) paired dates.",
            supportingDates: rows.map(\.date)
        )
    }

    private static func unavailable(_ definition: Definition, rows: [HabitHealthPair]) -> HabitHealthRelationship {
        HabitHealthRelationship(
            id: definition.id,
            xMetric: definition.xMetric,
            yMetric: definition.yMetric,
            alignment: definition.alignment,
            method: definition.method,
            sampleCount: rows.count,
            rho: nil,
            confidenceInterval: nil,
            message: "No clear pattern yet.",
            supportingDates: rows.map(\.date)
        )
    }

    private static func pair(date: String, x: Double?, y: Double?) -> HabitHealthPair? {
        guard let x, let y, x.isFinite, y.isFinite else { return nil }
        return HabitHealthPair(date: date, x: x, y: y)
    }

    private static func completionScore(_ entry: HabitEntry?) -> Double? {
        guard let entry else { return nil }
        let active = Set(entry.activeHabitIDs)
        guard !active.isEmpty else { return nil }
        let completed = Set(entry.completedHabitIDs.filter(active.contains))
        return 100 * Double(completed.count) / Double(active.count)
    }

    private static func bedtimeConsistency(_ records: [HealthSummary]) -> [String: Double] {
        let bedtimes = records.compactMap { record -> (String, Double)? in
            localClockMinutes(record.sleepStart).map { (record.date, $0) }
        }
        guard !bedtimes.isEmpty else { return [:] }
        let radians = bedtimes.map { 2 * Double.pi * $0.1 / 1_440 }
        let sine = radians.reduce(0) { $0 + sin($1) } / Double(radians.count)
        let cosine = radians.reduce(0) { $0 + cos($1) } / Double(radians.count)
        guard abs(sine) >= Double.ulpOfOne || abs(cosine) >= Double.ulpOfOne else { return [:] }
        let centerRadians = atan2(sine, cosine)
        let center = ((centerRadians * 1_440 / (2 * Double.pi)) + 1_440).truncatingRemainder(dividingBy: 1_440)
        return Dictionary(bedtimes.map { date, minutes in
            let difference = abs(minutes - center)
            let circularDistance = min(difference, 1_440 - difference)
            return (date, RecoveryCalculator.round10(100 * (1 - circularDistance / 720)))
        }, uniquingKeysWith: { _, last in last })
    }

    private static func localClockMinutes(_ timestamp: String?) -> Double? {
        guard let timestamp else { return nil }
        let pattern = #"T(\d{2}):(\d{2})(?::\d{2}(?:\.\d+)?)?(?:Z|[+-]\d{2}:\d{2})$"#
        guard let expression = try? NSRegularExpression(pattern: pattern),
              let match = expression.firstMatch(
                in: timestamp,
                range: NSRange(timestamp.startIndex..., in: timestamp)
              ),
              let hourRange = Range(match.range(at: 1), in: timestamp),
              let minuteRange = Range(match.range(at: 2), in: timestamp),
              let hour = Int(timestamp[hourRange]), let minute = Int(timestamp[minuteRange]),
              hour <= 23, minute <= 59 else { return nil }
        return Double(hour * 60 + minute)
    }

}
