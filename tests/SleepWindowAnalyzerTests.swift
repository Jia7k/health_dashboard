import Foundation

private enum TestFailure: Error, CustomStringConvertible {
    case assertion(String)

    var description: String {
        switch self {
        case .assertion(let message): return message
        }
    }
}

private func expect(_ condition: @autoclosure () -> Bool, _ message: String) throws {
    if !condition() {
        throw TestFailure.assertion(message)
    }
}

private func calendar(_ timeZoneIdentifier: String = "America/Los_Angeles") -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.locale = Locale(identifier: "en_US_POSIX")
    calendar.timeZone = TimeZone(identifier: timeZoneIdentifier)!
    return calendar
}

private func date(
    _ year: Int,
    _ month: Int,
    _ day: Int,
    _ hour: Int,
    _ minute: Int = 0,
    _ second: Int = 0,
    calendar: Calendar
) -> Date {
    calendar.date(from: DateComponents(
        calendar: calendar,
        timeZone: calendar.timeZone,
        year: year,
        month: month,
        day: day,
        hour: hour,
        minute: minute,
        second: second
    ))!
}

private func sample(
    _ stage: String,
    _ start: Date,
    _ end: Date,
    source: String
) -> RawSleepSample {
    RawSleepSample(stage: stage, start: start, end: end, sourceIdentifier: source)
}

private func testDetailedWatchWinsAndClassifiesMainSleepAndNap() throws {
    let cal = calendar()
    let target = date(2026, 7, 11, 0, calendar: cal)
    let watch = "com.apple.health.watch"
    let phone = "com.apple.health.phone"
    let start = date(2026, 7, 10, 23, calendar: cal)
    let end = date(2026, 7, 11, 6, calendar: cal)

    let result = SleepWindowAnalyzer.analyze(samples: [
        sample("core", start, date(2026, 7, 11, 1, calendar: cal), source: watch),
        sample("deep", date(2026, 7, 11, 1, calendar: cal), date(2026, 7, 11, 3, calendar: cal), source: watch),
        sample("rem", date(2026, 7, 11, 3, calendar: cal), end, source: watch),
        sample("core", start, date(2026, 7, 11, 1, calendar: cal), source: watch),
        sample("unspecified", start, end, source: phone),
        sample("core", date(2026, 7, 11, 14, calendar: cal), date(2026, 7, 11, 14, 30, calendar: cal), source: watch)
    ], targetDate: target, calendar: cal)

    try expect(result.selectedSourceIdentifier == watch, "detailed Watch source should win")
    try expect(result.mainSleepMinutes == 420, "main sleep should be 420 minutes")
    try expect(result.napMinutes == 30, "nap should be 30 minutes")
    try expect(result.sleepMinutes == 450, "sleep should include main sleep and qualifying nap")
    try expect(result.coreSleepMinutes == 150, "duplicate core samples must not double count")
    try expect(result.deepSleepMinutes == 120, "deep total should be bounded union coverage")
    try expect(result.remSleepMinutes == 180, "REM total should be bounded union coverage")
    try expect(result.unspecifiedSleepMinutes == 0, "losing phone source must not be summed")
    try expect(result.sleepStart == start && result.sleepEnd == end, "main bounds should be stable")
    try expect(result.segments.allSatisfy { $0.sourceIdentifier == watch }, "only selected source segments should be returned")
}

private func testOverlapPrecedenceAndUnionInvariants() throws {
    let cal = calendar()
    let target = date(2026, 7, 11, 0, calendar: cal)
    let source = "source"
    let start = date(2026, 7, 10, 23, calendar: cal)
    let result = SleepWindowAnalyzer.analyze(samples: [
        sample("unspecified", start, date(2026, 7, 11, 1, calendar: cal), source: source),
        sample("core", date(2026, 7, 11, 0, calendar: cal), date(2026, 7, 11, 2, calendar: cal), source: source),
        sample("rem", date(2026, 7, 11, 0, 30, calendar: cal), date(2026, 7, 11, 1, 30, calendar: cal), source: source),
        sample("deep", date(2026, 7, 11, 1, calendar: cal), date(2026, 7, 11, 1, 30, calendar: cal), source: source),
        sample("awake", date(2026, 7, 11, 1, 15, calendar: cal), date(2026, 7, 11, 1, 20, calendar: cal), source: source)
    ], targetDate: target, calendar: cal)

    try expect(result.sleepMinutes == 175, "awake precedence should remove malformed overlap from the asleep union")
    try expect(result.coreSleepMinutes == 60, "core should lose overlaps to REM and deep")
    try expect(result.deepSleepMinutes == 25, "awake should take precedence over deep")
    try expect(result.remSleepMinutes == 30, "REM should take precedence over core")
    try expect(result.unspecifiedSleepMinutes == 60, "unspecified should only fill uncovered detailed-stage time")
    let stages = result.coreSleepMinutes + result.deepSleepMinutes + result.remSleepMinutes + result.unspecifiedSleepMinutes
    try expect(stages == result.sleepMinutes, "stage totals must equal included asleep union")
    try expect(result.awakeMinutes == 5 && result.longAwakenings == 1, "awake overlap should remain distinct from asleep-stage precedence")
    try expect(zip(result.segments, result.segments.dropFirst()).allSatisfy { $0.end <= $1.start }, "normalized segments must not overlap")
}

private func testLexicalSourceTieBreaks() throws {
    let cal = calendar()
    let target = date(2026, 7, 11, 0, calendar: cal)
    let start = date(2026, 7, 10, 22, calendar: cal)
    let end = date(2026, 7, 11, 0, calendar: cal)
    let result = SleepWindowAnalyzer.analyze(samples: [
        sample("core", start, end, source: "z-source"),
        sample("core", start, end, source: "a-source")
    ], targetDate: target, calendar: cal)
    try expect(result.selectedSourceIdentifier == "a-source", "exact source ties should use lexical identifier order")

    let detailedTie = SleepWindowAnalyzer.analyze(samples: [
        sample("core", start, date(2026, 7, 10, 23, calendar: cal), source: "a-short-total"),
        sample("core", start, date(2026, 7, 10, 23, calendar: cal), source: "z-long-total"),
        sample("unspecified", date(2026, 7, 10, 23, calendar: cal), end, source: "z-long-total")
    ], targetDate: target, calendar: cal)
    try expect(detailedTie.selectedSourceIdentifier == "z-long-total", "total asleep union should break detailed-coverage ties")
}

private func testNapAndEpisodeGapBoundaries() throws {
    let cal = calendar()
    let target = date(2026, 7, 11, 0, calendar: cal)
    let base = date(2026, 7, 10, 20, calendar: cal)

    let napResult = SleepWindowAnalyzer.analyze(samples: [
        sample("core", base, date(2026, 7, 10, 22, calendar: cal), source: "s"),
        sample("core", date(2026, 7, 11, 10, calendar: cal), date(2026, 7, 11, 10, 19, calendar: cal), source: "s"),
        sample("core", date(2026, 7, 11, 14, calendar: cal), date(2026, 7, 11, 14, 20, calendar: cal), source: "s")
    ], targetDate: target, calendar: cal)
    try expect(napResult.napMinutes == 20 && napResult.sleepMinutes == 140, "19-minute nap should be excluded and 20-minute nap included")

    let gaps = SleepWindowAnalyzer.analyze(samples: [
        sample("core", base, date(2026, 7, 10, 21, calendar: cal), source: "s"),
        sample("core", date(2026, 7, 10, 22, 30, calendar: cal), date(2026, 7, 10, 23, 30, calendar: cal), source: "s"),
        sample("core", date(2026, 7, 11, 1, 1, calendar: cal), date(2026, 7, 11, 1, 31, calendar: cal), source: "s")
    ], targetDate: target, calendar: cal)
    try expect(gaps.mainSleepMinutes == 120, "a 90-minute gap should join one main episode")
    try expect(gaps.napMinutes == 30, "a 91-minute gap should create a separate qualifying episode")
}

private func testNapThresholdUsesExactSeconds() throws {
    let cal = calendar()
    let target = date(2026, 7, 11, 0, calendar: cal)
    let mainStart = date(2026, 7, 10, 20, calendar: cal)
    let mainEnd = date(2026, 7, 10, 22, calendar: cal)
    let napStart = date(2026, 7, 11, 10, calendar: cal)

    func napMinutes(seconds: Int) -> Int {
        let result = SleepWindowAnalyzer.analyze(samples: [
            sample("core", mainStart, mainEnd, source: "s"),
            sample("core", napStart, napStart.addingTimeInterval(TimeInterval(seconds)), source: "s")
        ], targetDate: target, calendar: cal)
        return result.napMinutes
    }

    try expect(napMinutes(seconds: 19 * 60 + 30) == 0, "19m30 must not qualify as a nap")
    try expect(napMinutes(seconds: 19 * 60 + 59) == 0, "19m59 must not qualify as a nap")
    try expect(napMinutes(seconds: 20 * 60) == 20, "20m00 must qualify as a nap")
}

private func testAwakeBoundariesAndDeduplication() throws {
    let cal = calendar()
    let target = date(2026, 7, 11, 0, calendar: cal)
    let start = date(2026, 7, 10, 23, calendar: cal)
    let end = date(2026, 7, 11, 7, calendar: cal)
    let result = SleepWindowAnalyzer.analyze(samples: [
        sample("core", start, end, source: "s"),
        sample("awake", date(2026, 7, 11, 1, calendar: cal), date(2026, 7, 11, 1, 4, calendar: cal), source: "s"),
        sample("awake", date(2026, 7, 11, 2, calendar: cal), date(2026, 7, 11, 2, 5, calendar: cal), source: "s"),
        sample("awake", date(2026, 7, 11, 2, 2, calendar: cal), date(2026, 7, 11, 2, 7, calendar: cal), source: "s"),
        sample("awake", date(2026, 7, 11, 8, calendar: cal), date(2026, 7, 11, 8, 30, calendar: cal), source: "s")
    ], targetDate: target, calendar: cal)
    try expect(result.awakeMinutes == 11, "awake union inside main bounds should not double count overlaps")
    try expect(result.longAwakenings == 1, "4-minute awake is not long; merged 7-minute awake is one long awakening")
}

private func testAwakeningThresholdUsesExactSeconds() throws {
    let cal = calendar()
    let target = date(2026, 7, 11, 0, calendar: cal)
    let start = date(2026, 7, 10, 23, calendar: cal)
    let end = date(2026, 7, 11, 7, calendar: cal)
    let awakeStart = date(2026, 7, 11, 2, calendar: cal)

    func longAwakenings(seconds: Int) -> Int {
        SleepWindowAnalyzer.analyze(samples: [
            sample("core", start, end, source: "s"),
            sample("awake", awakeStart, awakeStart.addingTimeInterval(TimeInterval(seconds)), source: "s")
        ], targetDate: target, calendar: cal).longAwakenings
    }

    try expect(longAwakenings(seconds: 4 * 60 + 30) == 0, "4m30 must not be a long awakening")
    try expect(longAwakenings(seconds: 4 * 60 + 59) == 0, "4m59 must not be a long awakening")
    try expect(longAwakenings(seconds: 5 * 60) == 1, "5m00 must be a long awakening")
}

private func testRoundedMinuteInvariantsUseDeterministicRemainders() throws {
    let cal = calendar()
    let target = date(2026, 7, 11, 0, calendar: cal)
    let start = date(2026, 7, 10, 20, calendar: cal)
    let coreEnd = start.addingTimeInterval(30 * 60 + 30)
    let deepEnd = coreEnd.addingTimeInterval(30 * 60 + 30)
    let staged = SleepWindowAnalyzer.analyze(samples: [
        sample("core", start, coreEnd, source: "s"),
        sample("deep", coreEnd, deepEnd, source: "s")
    ], targetDate: target, calendar: cal)

    try expect(staged.sleepMinutes == 61, "total sleep should round once")
    try expect(staged.coreSleepMinutes == 31 && staged.deepSleepMinutes == 30, "equal remainders should use stable stage order")
    try expect(
        staged.coreSleepMinutes + staged.deepSleepMinutes + staged.remSleepMinutes + staged.unspecifiedSleepMinutes == staged.sleepMinutes,
        "rounded stage minutes must exactly conserve sleep minutes"
    )

    let mainEnd = start.addingTimeInterval(60 * 60 + 31)
    let napStart = date(2026, 7, 11, 10, calendar: cal)
    let episodes = SleepWindowAnalyzer.analyze(samples: [
        sample("core", start, mainEnd, source: "s"),
        sample("core", napStart, napStart.addingTimeInterval(20 * 60 + 31), source: "s")
    ], targetDate: target, calendar: cal)
    try expect(episodes.mainSleepMinutes == 61 && episodes.napMinutes == 20, "equal episode remainders should prefer main sleep deterministically")
    try expect(episodes.mainSleepMinutes + episodes.napMinutes == episodes.sleepMinutes, "main plus nap minutes must exactly conserve sleep minutes")
}

private func testSourceKeysSeparateProducersDeterministically() throws {
    let watch = SleepSourceKey.make(
        bundleIdentifier: "com.apple.Health",
        stableDeviceIdentifier: nil,
        productType: "Watch7,4",
        hardwareDescriptor: "Apple Watch",
        sourceFallback: "Health"
    )
    let phone = SleepSourceKey.make(
        bundleIdentifier: "com.apple.Health",
        stableDeviceIdentifier: nil,
        productType: "iPhone18,1",
        hardwareDescriptor: "iPhone",
        sourceFallback: "Health"
    )
    try expect(watch != phone, "product type must separate Watch and iPhone producers sharing a bundle")
    try expect(watch == SleepSourceKey.make(bundleIdentifier: "com.apple.Health", stableDeviceIdentifier: nil, productType: "Watch7,4", hardwareDescriptor: "Apple Watch", sourceFallback: "Health"), "source keys must be stable")

    let deviceA = SleepSourceKey.make(bundleIdentifier: "same", stableDeviceIdentifier: "device-a", productType: "Watch7,4", hardwareDescriptor: "same-hardware", sourceFallback: "source")
    let deviceB = SleepSourceKey.make(bundleIdentifier: "same", stableDeviceIdentifier: "device-b", productType: "Watch7,4", hardwareDescriptor: "same-hardware", sourceFallback: "source")
    try expect(deviceA != deviceB, "same-bundle and same-product producers must remain separate by stable device identity")

    let beforeUpdate = SleepSourceKey.make(bundleIdentifier: "same", stableDeviceIdentifier: "device-a", productType: "Watch7,4", hardwareDescriptor: "same-hardware", sourceFallback: "app-1.0|os-10.0")
    let afterUpdate = SleepSourceKey.make(bundleIdentifier: "same", stableDeviceIdentifier: "device-a", productType: "Watch7,4", hardwareDescriptor: "same-hardware", sourceFallback: "app-2.0|os-11.0")
    try expect(beforeUpdate == afterUpdate, "software and OS updates must not change a device-backed producer key")
    let productBeforeUpdate = SleepSourceKey.make(bundleIdentifier: "same", stableDeviceIdentifier: nil, productType: "Watch7,4", hardwareDescriptor: "same-hardware", sourceFallback: "app-1.0|os-10.0")
    let productAfterUpdate = SleepSourceKey.make(bundleIdentifier: "same", stableDeviceIdentifier: nil, productType: "Watch7,4", hardwareDescriptor: "same-hardware", sourceFallback: "app-2.0|os-11.0")
    try expect(productBeforeUpdate == productAfterUpdate, "software and OS updates must not change a product-backed producer key")
    try expect(
        SleepSourceKey.make(bundleIdentifier: "same", stableDeviceIdentifier: nil, productType: nil, hardwareDescriptor: nil, sourceFallback: "source-a") !=
        SleepSourceKey.make(bundleIdentifier: "same", stableDeviceIdentifier: nil, productType: nil, hardwareDescriptor: nil, sourceFallback: "source-b"),
        "source fallback must be deterministic when product and device are absent"
    )
}

private func testCappedTransportAllocationConservesMinutes() throws {
    let oversized = SleepWindowSummary(
        selectedSourceIdentifier: "s",
        sleepMinutes: 1_500,
        mainSleepMinutes: 1_000,
        napMinutes: 500,
        inBedMinutes: nil,
        awakeMinutes: 0,
        coreSleepMinutes: 501,
        deepSleepMinutes: 500,
        remSleepMinutes: 499,
        unspecifiedSleepMinutes: 0,
        sleepStart: nil,
        sleepEnd: nil,
        longAwakenings: 0,
        segments: []
    )
    let capped = SleepTransportAllocation.capped(oversized)
    try expect(capped.sleepMinutes == 1_440, "25-hour sleep should cap once at 1,440 minutes")
    try expect(capped.mainSleepMinutes == 960 && capped.napMinutes == 480, "main and nap should be proportionally allocated")
    try expect(capped.mainSleepMinutes + capped.napMinutes == capped.sleepMinutes, "capped main and nap must conserve total sleep")
    try expect(capped.coreSleepMinutes == 481 && capped.deepSleepMinutes == 480 && capped.remSleepMinutes == 479, "uneven stages should use deterministic largest remainders")
    try expect(capped.coreSleepMinutes + capped.deepSleepMinutes + capped.remSleepMinutes + capped.unspecifiedSleepMinutes == capped.sleepMinutes, "capped stages must conserve total sleep")

    try expect(CappedMinuteAllocation.allocate([1, 1, 2], cap: 2) == [1, 0, 1], "equal fractional remainders should use stable index order")
    try expect(CappedMinuteAllocation.allocate([7, 2, 1], cap: 7) == [5, 1, 1], "uneven proportional allocation should remain deterministic")

    let ordinary = SleepWindowSummary(
        selectedSourceIdentifier: "s",
        sleepMinutes: 100,
        mainSleepMinutes: 80,
        napMinutes: 20,
        inBedMinutes: nil,
        awakeMinutes: 0,
        coreSleepMinutes: 60,
        deepSleepMinutes: 20,
        remSleepMinutes: 20,
        unspecifiedSleepMinutes: 0,
        sleepStart: nil,
        sleepEnd: nil,
        longAwakenings: 0,
        segments: []
    )
    let preserved = SleepTransportAllocation.capped(ordinary)
    try expect(preserved.sleepMinutes == 100 && preserved.mainSleepMinutes == 80 && preserved.napMinutes == 20, "uncapped episode values must be preserved")
    try expect(preserved.coreSleepMinutes == 60 && preserved.deepSleepMinutes == 20 && preserved.remSleepMinutes == 20, "uncapped stage values must be preserved")
}

private func testAwakeningAvailabilityRequiresEvidence() throws {
    let cal = calendar()
    let start = date(2026, 7, 10, 23, calendar: cal)
    let end = date(2026, 7, 11, 7, calendar: cal)
    try expect(!SleepObservationAvailability.supportsAwakeningMetrics(segments: [
        sample("inBed", start, end, source: "s"),
        sample("unspecified", start, end, source: "s")
    ]), "in-bed and unspecified-only data cannot prove zero awakenings")
    try expect(SleepObservationAvailability.supportsAwakeningMetrics(segments: [
        sample("core", start, end, source: "s")
    ]), "a detailed stage-capable source supports a true zero")
    try expect(SleepObservationAvailability.supportsAwakeningMetrics(segments: [
        sample("unspecified", start, end, source: "s"),
        sample("awake", start.addingTimeInterval(60), start.addingTimeInterval(120), source: "s")
    ]), "observed awake data supports awakening metrics")
}

private func summary(
    source: String,
    mainMinutes: Int,
    start: Date?,
    end: Date?,
    segments: [RawSleepSample]
) -> SleepWindowSummary {
    SleepWindowSummary(
        selectedSourceIdentifier: source,
        sleepMinutes: mainMinutes,
        mainSleepMinutes: mainMinutes,
        napMinutes: 0,
        inBedMinutes: nil,
        awakeMinutes: 0,
        coreSleepMinutes: segments.filter { $0.stage == "core" }.isEmpty ? 0 : mainMinutes,
        deepSleepMinutes: 0,
        remSleepMinutes: 0,
        unspecifiedSleepMinutes: segments.filter { $0.stage == "unspecified" }.isEmpty ? 0 : mainMinutes,
        sleepStart: start,
        sleepEnd: end,
        longAwakenings: 0,
        segments: segments
    )
}

private func testSleepStartUsesInclusiveEightAMCutoff() throws {
    let cal = calendar("Asia/Singapore")
    let target = date(2026, 7, 11, 0, calendar: cal)
    try expect(SleepRecordAttribution.attributedDate(
        targetDate: target,
        sleepStart: nil,
        calendar: cal
    ) == cal.startOfDay(for: target), "a missing sleep start should use the target day")
    try expect(SleepRecordAttribution.attributedDate(
        targetDate: target,
        sleepStart: date(2026, 7, 11, 7, 59, 59, calendar: cal),
        calendar: cal
    ) == date(2026, 7, 10, 0, calendar: cal), "a sleep start before 08:00 belongs to the previous day")
    try expect(SleepRecordAttribution.attributedDate(
        targetDate: target,
        sleepStart: date(2026, 7, 11, 8, 0, 0, calendar: cal),
        calendar: cal
    ) == date(2026, 7, 10, 0, calendar: cal), "the 08:00 cutoff is inclusive")
    try expect(SleepRecordAttribution.attributedDate(
        targetDate: target,
        sleepStart: date(2026, 7, 11, 8, 0, 1, calendar: cal),
        calendar: cal
    ) == date(2026, 7, 11, 0, calendar: cal), "a sleep start after 08:00 belongs to its local date")

    let previousStart = date(2026, 7, 10, 20, calendar: cal)
    let previousEnd = date(2026, 7, 10, 23, calendar: cal)
    let short = SleepRecordCandidate(
        targetDate: date(2026, 7, 10, 0, calendar: cal),
        sleep: summary(source: "z-short", mainMinutes: 180, start: previousStart, end: previousEnd, segments: [sample("core", previousStart, previousEnd, source: "z-short")]),
        calendar: cal
    )
    let longStart = date(2026, 7, 10, 18, calendar: cal)
    let long = SleepRecordCandidate(
        targetDate: target,
        sleep: summary(source: "u-long", mainMinutes: 300, start: longStart, end: previousEnd, segments: [sample("unspecified", longStart, previousEnd, source: "u-long")]),
        calendar: cal
    )
    let collapsed = SleepRecordAttribution.collapse([short, long], calendar: cal)
    try expect(collapsed.count == 1 && collapsed[0].sleep.selectedSourceIdentifier == "u-long", "duplicate dates should prefer greatest valid main sleep")

    let detailed = SleepRecordCandidate(
        targetDate: target,
        sleep: summary(source: "z-detailed", mainMinutes: 300, start: longStart, end: previousEnd, segments: [sample("core", longStart, previousEnd, source: "z-detailed")]),
        calendar: cal
    )
    let lexical = SleepRecordCandidate(
        targetDate: target,
        sleep: summary(source: "a-detailed", mainMinutes: 300, start: longStart, end: previousEnd, segments: [sample("core", longStart, previousEnd, source: "a-detailed")]),
        calendar: cal
    )
    let preferredDetailed = SleepRecordAttribution.collapse([long, detailed], calendar: cal)
    try expect(preferredDetailed[0].sleep.selectedSourceIdentifier == "z-detailed", "detailed coverage should break equal-main ties")
    let stable = SleepRecordAttribution.collapse([detailed, lexical], calendar: cal)
    try expect(stable[0].sleep.selectedSourceIdentifier == "a-detailed", "source identity should provide a stable lexical final tie break")

    let invalidMinutes = SleepRecordCandidate(
        targetDate: target,
        sleep: summary(source: "a-invalid-minutes", mainMinutes: 999, start: nil, end: nil, segments: [sample("unspecified", longStart, previousEnd, source: "a-invalid-minutes")]),
        calendar: cal
    )
    let invalidDetailed = SleepRecordCandidate(
        targetDate: target,
        sleep: summary(source: "z-invalid-detailed", mainMinutes: 0, start: nil, end: nil, segments: [sample("core", longStart, previousEnd, source: "z-invalid-detailed")]),
        calendar: cal
    )
    let invalidPreference = SleepRecordAttribution.collapse([invalidMinutes, invalidDetailed], calendar: cal)
    try expect(invalidPreference[0].sleep.selectedSourceIdentifier == "z-invalid-detailed", "invalid main-minute counts must not outrank detailed evidence")

    let laterStart = date(2026, 7, 12, 1, calendar: cal)
    let laterEnd = date(2026, 7, 12, 7, calendar: cal)
    let later = SleepRecordCandidate(
        targetDate: date(2026, 7, 12, 12, calendar: cal),
        sleep: summary(source: "later", mainMinutes: 360, start: laterStart, end: laterEnd, segments: [sample("core", laterStart, laterEnd, source: "later")]),
        calendar: cal
    )
    let sortedUnique = SleepRecordAttribution.collapse([later, short, long], calendar: cal)
    try expect(sortedUnique.map(\.attributedDate) == [date(2026, 7, 10, 0, calendar: cal), date(2026, 7, 11, 0, calendar: cal)], "collapsed candidates must return sorted unique local dates")

    let outsideStart = date(2026, 7, 9, 20, calendar: cal)
    let outsideEnd = date(2026, 7, 9, 23, calendar: cal)
    let outsideRequestedRange = SleepRecordCandidate(
        targetDate: date(2026, 7, 10, 0, calendar: cal),
        sleep: summary(source: "outside", mainMinutes: 180, start: outsideStart, end: outsideEnd, segments: [sample("core", outsideStart, outsideEnd, source: "outside")]),
        calendar: cal
    )
    let inRangeStart = date(2026, 7, 11, 1, calendar: cal)
    let inRangeEnd = date(2026, 7, 11, 7, calendar: cal)
    let inRange = SleepRecordCandidate(
        targetDate: date(2026, 7, 11, 0, calendar: cal),
        sleep: summary(source: "in-range", mainMinutes: 360, start: inRangeStart, end: inRangeEnd, segments: [sample("core", inRangeStart, inRangeEnd, source: "in-range")]),
        calendar: cal
    )
    let rangeBounded = SleepRecordAttribution.collapse(
        [outsideRequestedRange, inRange],
        allowedDates: [date(2026, 7, 10, 0, calendar: cal), date(2026, 7, 11, 0, calendar: cal)],
        calendar: cal
    )
    try expect(rangeBounded.map(\.attributedDate) == [date(2026, 7, 10, 0, calendar: cal)], "the oldest query window must not upload a sleep attributed before the requested date range")
}

private func testDateAlignmentKeepsCurrentDayWhenEarlySleepBelongsToPreviousDay() throws {
    let cal = calendar("Asia/Singapore")
    let previousDay = date(2026, 7, 12, 0, calendar: cal)
    let currentDay = date(2026, 7, 13, 0, calendar: cal)
    let sleepStart = date(2026, 7, 13, 1, calendar: cal)
    let sleepEnd = date(2026, 7, 13, 7, calendar: cal)
    let earlySleep = SleepRecordCandidate(
        targetDate: currentDay,
        sleep: summary(
            source: "watch",
            mainMinutes: 360,
            start: sleepStart,
            end: sleepEnd,
            segments: [sample("core", sleepStart, sleepEnd, source: "watch")]
        ),
        calendar: cal
    )

    let aligned = SleepRecordAttribution.align(
        candidates: [earlySleep],
        to: [currentDay, previousDay],
        calendar: cal
    )

    try expect(aligned.map(\.date) == [previousDay, currentDay], "alignment should return every requested calendar date in ascending order")
    try expect(aligned[0].sleep.selectedSourceIdentifier == "watch", "early-morning sleep should attach to the previous date")
    let missing = SleepWindowAnalyzer.analyze(samples: [], targetDate: currentDay, calendar: cal)
    try expect(aligned[1].sleep == missing, "the current date should retain a missing sleep summary")
}

private func testFiniteMedianAndNoData() throws {
    try expect(HealthSampleStatistics.median([]) == nil, "empty samples should have no median")
    try expect(HealthSampleStatistics.median([Double.nan, Double.infinity]) == nil, "non-finite samples should have no median")
    try expect(HealthSampleStatistics.median([9, 1, 5]) == 5, "odd finite samples should be sorted before median")
    try expect(HealthSampleStatistics.median([Double.nan, 2, 8, Double.infinity]) == 5, "even median should ignore non-finite samples")
}

private func testWindowClippingAndNoData() throws {
    let cal = calendar()
    let target = date(2026, 7, 11, 0, calendar: cal)
    let result = SleepWindowAnalyzer.analyze(samples: [
        sample("core", date(2026, 7, 10, 17, calendar: cal), date(2026, 7, 10, 19, calendar: cal), source: "s"),
        sample("core", date(2026, 7, 11, 17, calendar: cal), date(2026, 7, 11, 19, calendar: cal), source: "s"),
        sample("core", date(2026, 7, 9, 10, calendar: cal), date(2026, 7, 9, 11, calendar: cal), source: "s"),
        sample("invalid", date(2026, 7, 10, 20, calendar: cal), date(2026, 7, 10, 21, calendar: cal), source: "s")
    ], targetDate: target, calendar: cal)
    try expect(result.sleepMinutes == 120, "samples should clip to previous 18:00 through target 18:00")
    try expect(result.segments.first?.start == date(2026, 7, 10, 18, calendar: cal), "leading segment should clip at window start")
    try expect(result.segments.last?.end == date(2026, 7, 11, 18, calendar: cal), "trailing segment should clip at window end")

    let empty = SleepWindowAnalyzer.analyze(samples: [], targetDate: target, calendar: cal)
    try expect(empty == SleepWindowSummary(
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
    ), "no data should return a stable zero/nil summary")
}

private func testInBedUnionIsOptionalAndIncludesObservedBounds() throws {
    let cal = calendar()
    let target = date(2026, 7, 11, 0, calendar: cal)
    let result = SleepWindowAnalyzer.analyze(samples: [
        sample("inBed", date(2026, 7, 10, 22, 30, calendar: cal), date(2026, 7, 11, 1, 30, calendar: cal), source: "s"),
        sample("inBed", date(2026, 7, 10, 22, 30, calendar: cal), date(2026, 7, 11, 1, 30, calendar: cal), source: "s"),
        sample("core", date(2026, 7, 10, 23, calendar: cal), date(2026, 7, 11, 1, calendar: cal), source: "s")
    ], targetDate: target, calendar: cal)
    try expect(result.inBedMinutes == 180, "in-bed union should include observed pre-sleep and post-sleep bounds without duplicates")

    let absent = SleepWindowAnalyzer.analyze(samples: [
        sample("core", date(2026, 7, 10, 23, calendar: cal), date(2026, 7, 11, 1, calendar: cal), source: "s")
    ], targetDate: target, calendar: cal)
    try expect(absent.inBedMinutes == nil, "in-bed minutes should be nil when Health has no in-bed samples")
}

private func testDSTCalendarBoundaries() throws {
    let cal = calendar("America/Los_Angeles")

    let springTarget = date(2026, 3, 8, 0, calendar: cal)
    let spring = SleepWindowAnalyzer.analyze(samples: [
        sample("core", date(2026, 3, 7, 18, calendar: cal), date(2026, 3, 8, 18, calendar: cal), source: "s")
    ], targetDate: springTarget, calendar: cal)
    try expect(spring.sleepMinutes == 1_380, "spring-forward 18:00 window should contain 23 real hours")

    let fallTarget = date(2026, 11, 1, 0, calendar: cal)
    let fall = SleepWindowAnalyzer.analyze(samples: [
        sample("core", date(2026, 10, 31, 18, calendar: cal), date(2026, 11, 1, 18, calendar: cal), source: "s")
    ], targetDate: fallTarget, calendar: cal)
    try expect(fall.sleepMinutes == 1_500, "fall-back 18:00 window should contain 25 real hours")
}

@main
struct SleepWindowAnalyzerTests {
    static func main() {
        do {
            try testDetailedWatchWinsAndClassifiesMainSleepAndNap()
            try testOverlapPrecedenceAndUnionInvariants()
            try testLexicalSourceTieBreaks()
            try testNapAndEpisodeGapBoundaries()
            try testNapThresholdUsesExactSeconds()
            try testAwakeBoundariesAndDeduplication()
            try testAwakeningThresholdUsesExactSeconds()
            try testRoundedMinuteInvariantsUseDeterministicRemainders()
            try testSourceKeysSeparateProducersDeterministically()
            try testCappedTransportAllocationConservesMinutes()
            try testAwakeningAvailabilityRequiresEvidence()
            try testSleepStartUsesInclusiveEightAMCutoff()
            try testDateAlignmentKeepsCurrentDayWhenEarlySleepBelongsToPreviousDay()
            try testFiniteMedianAndNoData()
            try testWindowClippingAndNoData()
            try testInBedUnionIsOptionalAndIncludesObservedBounds()
            try testDSTCalendarBoundaries()
            print("SleepWindowAnalyzerTests PASS")
        } catch {
            fputs("SleepWindowAnalyzerTests FAIL: \(error)\n", stderr)
            exit(1)
        }
    }
}
