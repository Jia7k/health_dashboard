import Foundation
import HealthKit

private struct IndexedTaskOutput<Value: Sendable>: Sendable {
    let index: Int
    let value: Value
}

private struct DietaryQuantityDescriptor {
    let nutrient: DietaryNutrient
    let identifier: HKQuantityTypeIdentifier
    let unit: HKUnit
}

struct CumulativeQuantityObservation: Equatable, Sendable {
    let value: Double
    let observed: Bool

    static let unobserved = CumulativeQuantityObservation(value: 0, observed: false)

    static func from(sum: Double?) -> CumulativeQuantityObservation {
        guard let sum, sum.isFinite else { return .unobserved }
        return CumulativeQuantityObservation(value: max(0, sum), observed: true)
    }
}

enum BoundedTaskGroup {
    static func map<Inputs: Collection, Output: Sendable>(
        _ inputs: Inputs,
        maximumConcurrency: Int,
        operation: @escaping @Sendable (Inputs.Element) async throws -> Output
    ) async throws -> [Output] where Inputs.Element: Sendable {
        precondition(maximumConcurrency > 0, "maximumConcurrency must be greater than zero")

        let inputArray = Array(inputs)
        guard !inputArray.isEmpty else { return [] }

        return try await withThrowingTaskGroup(of: IndexedTaskOutput<Output>.self) { group in
            let initialCount = min(maximumConcurrency, inputArray.count)
            for index in 0..<initialCount {
                try Task.checkCancellation()
                let input = inputArray[index]
                group.addTask {
                    IndexedTaskOutput(index: index, value: try await operation(input))
                }
            }

            var nextIndex = initialCount
            var results: [IndexedTaskOutput<Output>] = []
            results.reserveCapacity(inputArray.count)

            while let result = try await group.next() {
                results.append(result)
                guard nextIndex < inputArray.count else { continue }

                try Task.checkCancellation()
                let index = nextIndex
                let input = inputArray[index]
                group.addTask {
                    IndexedTaskOutput(index: index, value: try await operation(input))
                }
                nextIndex += 1
            }

            return results.sorted { $0.index < $1.index }.map(\.value)
        }
    }
}

final class HealthKitClient: @unchecked Sendable {
    private let store = HKHealthStore()
    private let calendar = Calendar.current

    private var dietaryQuantityDescriptors: [DietaryQuantityDescriptor] {
        [
            DietaryQuantityDescriptor(
                nutrient: .energy,
                identifier: .dietaryEnergyConsumed,
                unit: .kilocalorie()
            ),
            DietaryQuantityDescriptor(
                nutrient: .protein,
                identifier: .dietaryProtein,
                unit: .gram()
            ),
            DietaryQuantityDescriptor(
                nutrient: .carbohydrate,
                identifier: .dietaryCarbohydrates,
                unit: .gram()
            ),
            DietaryQuantityDescriptor(
                nutrient: .fat,
                identifier: .dietaryFatTotal,
                unit: .gram()
            ),
            DietaryQuantityDescriptor(
                nutrient: .fibre,
                identifier: .dietaryFiber,
                unit: .gram()
            )
        ]
    }

    private var readTypes: Set<HKObjectType> {
        var types = Set<HKObjectType>()

        [
            HKObjectType.quantityType(forIdentifier: .stepCount),
            HKObjectType.quantityType(forIdentifier: .activeEnergyBurned),
            HKObjectType.quantityType(forIdentifier: .appleExerciseTime),
            HKObjectType.quantityType(forIdentifier: .restingHeartRate),
            HKObjectType.quantityType(forIdentifier: .heartRate),
            HKObjectType.quantityType(forIdentifier: .heartRateVariabilitySDNN),
            HKObjectType.categoryType(forIdentifier: .sleepAnalysis),
            HKObjectType.workoutType()
        ].compactMap { $0 }.forEach { types.insert($0) }

        dietaryQuantityDescriptors
            .compactMap { HKObjectType.quantityType(forIdentifier: $0.identifier) }
            .forEach { types.insert($0) }

        return types
    }

    private var writeTypes: Set<HKSampleType> {
        var types = Set<HKSampleType>()
        dietaryQuantityDescriptors
            .compactMap { HKObjectType.quantityType(forIdentifier: $0.identifier) }
            .forEach { types.insert($0) }
        return types
    }

    func requestAuthorization() async throws {
        guard HKHealthStore.isHealthDataAvailable() else {
            throw HealthKitSyncError.healthDataUnavailable
        }

        try await store.requestAuthorization(toShare: writeTypes, read: readTypes)
    }

    func dietarySnapshot(in interval: DateInterval) async throws -> DietaryHealthSnapshot {
        var references: [DietarySampleReference] = []
        for descriptor in dietaryQuantityDescriptors {
            references.append(contentsOf: try await dietarySamples(descriptor, in: interval))
        }

        return try DietarySnapshotAggregator.snapshot(from: references)
    }

    func samplesForMeal(id: UUID) async throws -> [DietarySampleReference] {
        let predicate = ownedMealPredicate(id: id)
        var references: [DietarySampleReference] = []

        for descriptor in dietaryQuantityDescriptors {
            let samples = try await dietarySamples(descriptor, matching: predicate)
            references.append(contentsOf: samples.compactMap { sample in
                let value = sample.quantity.doubleValue(for: descriptor.unit)
                guard value.isFinite else { return nil }
                return DietarySampleReference(
                    sampleID: sample.uuid,
                    nutrient: descriptor.nutrient,
                    value: value,
                    mealID: id,
                    revision: NutritionMetadata.revisionValue(
                        from: sample.metadata?[NutritionMetadata.revision]
                    )
                )
            })
        }
        return references
    }

    func saveDietarySamples(for meal: Meal) async throws -> [DietarySampleReference] {
        guard meal.revision >= 1,
              (1...10_000).contains(meal.nutrition.caloriesBest),
              dietaryMacroValues(for: meal).allSatisfy({ $0.isFinite && (0...1_000).contains($0) }) else {
            throw HealthKitSyncError.invalidDietaryMeal
        }

        let metadata: [String: Any] = [
            NutritionMetadata.mealID: meal.id.uuidString,
            NutritionMetadata.revision: NSNumber(value: meal.revision),
            NutritionMetadata.source: meal.source.rawValue
        ]
        var samples: [HKQuantitySample] = []
        var references: [DietarySampleReference] = []

        for descriptor in dietaryQuantityDescriptors {
            let value = dietaryValue(for: descriptor.nutrient, in: meal)
            if descriptor.nutrient != .energy, value == 0 { continue }
            guard let type = HKObjectType.quantityType(forIdentifier: descriptor.identifier) else {
                throw HealthKitSyncError.dietaryTypeUnavailable
            }

            let sample = HKQuantitySample(
                type: type,
                quantity: HKQuantity(unit: descriptor.unit, doubleValue: value),
                start: meal.capturedAt,
                end: meal.capturedAt,
                metadata: metadata
            )
            samples.append(sample)
            references.append(DietarySampleReference(
                sampleID: sample.uuid,
                nutrient: descriptor.nutrient,
                value: value,
                mealID: meal.id,
                revision: meal.revision
            ))
        }

        try await store.save(samples)
        return references
    }

    func deleteDietarySamples(_ references: [DietarySampleReference]) async throws {
        guard !references.isEmpty else { return }
        guard let mealID = references.first?.mealID,
              references.allSatisfy({
                  $0.mealID == mealID && ($0.revision.map { $0 >= 1 } ?? false)
              }) else {
            throw HealthKitSyncError.invalidDietaryReferences
        }

        let mealPredicate = ownedMealPredicate(id: mealID)
        var samplesToDelete: [HKQuantitySample] = []

        for descriptor in dietaryQuantityDescriptors {
            let nutrientReferences = references.filter { $0.nutrient == descriptor.nutrient }
            guard !nutrientReferences.isEmpty else { continue }
            let sampleIDs = Set(nutrientReferences.map(\.sampleID))
            let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
                mealPredicate,
                HKQuery.predicateForObjects(with: sampleIDs)
            ])
            let samples = try await dietarySamples(descriptor, matching: predicate)
            samplesToDelete.append(contentsOf: samples.filter { sampleIDs.contains($0.uuid) })
        }

        if !samplesToDelete.isEmpty {
            try await store.delete(samplesToDelete)
        }
    }

    func summariesForRecentDays(_ count: Int) async throws -> [HealthSummary] {
        let days = max(1, min(count, 180))
        let today = calendar.startOfDay(for: Date())
        let targetDates = stride(from: days - 1, through: 0, by: -1).compactMap { offset in
            calendar.date(byAdding: .day, value: -offset, to: today)
        }

        let candidates = try await BoundedTaskGroup.map(targetDates, maximumConcurrency: 4) { targetDate in
            let sleep = try await self.sleepSummary(for: targetDate)
            return SleepRecordCandidate(targetDate: targetDate, sleep: sleep, calendar: self.calendar)
        }
        let aligned = SleepRecordAttribution.align(
            candidates: candidates,
            to: targetDates,
            calendar: calendar
        )

        let summaries = try await BoundedTaskGroup.map(aligned, maximumConcurrency: 4) { record in
            try await self.summary(for: record.date, sleep: record.sleep)
        }
        return summaries.sorted { $0.date < $1.date }
    }

    private func summary(for date: Date, sleep: SleepWindowSummary) async throws -> HealthSummary {
        async let stepsResult = cumulativeQuantity(.stepCount, unit: .count(), for: date)
        async let exerciseResult = cumulativeQuantity(.appleExerciseTime, unit: .minute(), for: date)
        async let energyResult = cumulativeQuantity(.activeEnergyBurned, unit: .kilocalorie(), for: date)
        async let restingHeartRateResult = averageQuantity(.restingHeartRate, unit: heartRateUnit, for: date)
        async let averageHeartRateResult = averageQuantity(.heartRate, unit: heartRateUnit, for: date)

        let mainSleepInterval = sleepInterval(from: sleep)
        async let sleepingHeartRateResult = medianQuantity(
            .heartRate,
            unit: heartRateUnit,
            overlapping: mainSleepInterval
        )
        async let heartRateVariabilityResult = medianQuantity(
            .heartRateVariabilitySDNN,
            unit: HKUnit.secondUnit(with: .milli),
            overlapping: mainSleepInterval
        )

        let hasSleep = sleep.sleepStart != nil && sleep.sleepEnd != nil
        let selectedStages = Set(sleep.segments.map(\.stage))
        let hasAwakeningCoverage = hasSleep && SleepObservationAvailability.supportsAwakeningMetrics(
            segments: sleep.segments
        )
        let transportSleep = SleepTransportAllocation.capped(sleep)
        let steps = try await stepsResult
        let exercise = try await exerciseResult
        let energy = try await energyResult

        return HealthSummary(
            date: isoDate(date),
            sleepMinutes: transportSleep.sleepMinutes,
            mainSleepMinutes: hasSleep ? transportSleep.mainSleepMinutes : nil,
            napMinutes: hasSleep ? transportSleep.napMinutes : nil,
            inBedMinutes: sleep.inBedMinutes.map { clamp($0, to: 0...1_440) },
            awakeMinutes: hasAwakeningCoverage ? clamp(sleep.awakeMinutes, to: 0...1_440) : nil,
            coreSleepMinutes: optionalStageMinutes("core", in: selectedStages, value: transportSleep.coreSleepMinutes),
            deepSleepMinutes: optionalStageMinutes("deep", in: selectedStages, value: transportSleep.deepSleepMinutes),
            remSleepMinutes: optionalStageMinutes("rem", in: selectedStages, value: transportSleep.remSleepMinutes),
            unspecifiedSleepMinutes: optionalStageMinutes("unspecified", in: selectedStages, value: transportSleep.unspecifiedSleepMinutes),
            sleepStart: sleep.sleepStart.map(isoTimestamp),
            sleepEnd: sleep.sleepEnd.map(isoTimestamp),
            longAwakenings: hasAwakeningCoverage ? clamp(sleep.longAwakenings, to: 0...100) : nil,
            sleepSegments: sleep.selectedSourceIdentifier == nil ? nil : sleep.segments.map { segment in
                SleepSegment(start: isoTimestamp(segment.start), end: isoTimestamp(segment.end), stage: segment.stage)
            },
            steps: clamp(Int(steps.value.rounded()), to: 0...100_000),
            stepsObserved: steps.observed,
            exerciseMinutes: clamp(Int(exercise.value.rounded()), to: 0...1_440),
            exerciseMinutesObserved: exercise.observed,
            activeEnergy: clamp(Int(energy.value.rounded()), to: 0...10_000),
            activeEnergyObserved: energy.observed,
            restingHeartRate: roundedHeartRate(try await restingHeartRateResult, range: 20...220),
            averageHeartRate: roundedHeartRate(try await averageHeartRateResult, range: 20...240),
            sleepingHeartRate: roundedHeartRate(try await sleepingHeartRateResult, range: 20...220),
            heartRateVariabilitySDNN: roundedHRV(try await heartRateVariabilityResult),
            source: "healthkit"
        )
    }

    private func cumulativeQuantity(
        _ identifier: HKQuantityTypeIdentifier,
        unit: HKUnit,
        for date: Date
    ) async throws -> CumulativeQuantityObservation {
        guard let type = HKObjectType.quantityType(forIdentifier: identifier) else { return .unobserved }
        let predicate = dayPredicate(for: date)

        return try await executeQuery { state in
            let query = HKStatisticsQuery(
                quantityType: type,
                quantitySamplePredicate: predicate,
                options: .cumulativeSum
            ) { _, statistics, error in
                if let error {
                    if self.isNoDataError(error) {
                        state.resume(returning: .unobserved)
                        return
                    }
                    state.resume(throwing: error)
                    return
                }

                let sum = statistics?.sumQuantity()?.doubleValue(for: unit)
                state.resume(returning: .from(sum: sum))
            }
            return query
        }
    }

    private func dietarySamples(
        _ descriptor: DietaryQuantityDescriptor,
        in interval: DateInterval
    ) async throws -> [DietarySampleReference] {
        guard let type = HKObjectType.quantityType(forIdentifier: descriptor.identifier) else {
            return []
        }
        let predicate = HKQuery.predicateForSamples(
            withStart: interval.start,
            end: interval.end,
            options: .strictStartDate
        )

        return try await executeQuery { state in
            let query = HKSampleQuery(
                sampleType: type,
                predicate: predicate,
                limit: HKObjectQueryNoLimit,
                sortDescriptors: nil
            ) { _, samples, error in
                if let error {
                    if self.isNoDataError(error) {
                        state.resume(returning: [])
                        return
                    }
                    state.resume(throwing: error)
                    return
                }

                let references = (samples as? [HKQuantitySample] ?? []).compactMap { sample -> DietarySampleReference? in
                    let value = sample.quantity.doubleValue(for: descriptor.unit)
                    guard value.isFinite else { return nil }
                    let metadata = self.ownedNutritionMetadata(for: sample)
                    return DietarySampleReference(
                        sampleID: sample.uuid,
                        nutrient: descriptor.nutrient,
                        value: value,
                        mealID: metadata.mealID,
                        revision: metadata.revision
                    )
                }
                state.resume(returning: references)
            }
            return query
        }
    }

    private func dietarySamples(
        _ descriptor: DietaryQuantityDescriptor,
        matching predicate: NSPredicate
    ) async throws -> [HKQuantitySample] {
        guard let type = HKObjectType.quantityType(forIdentifier: descriptor.identifier) else {
            throw HealthKitSyncError.dietaryTypeUnavailable
        }

        return try await executeQuery { state in
            let query = HKSampleQuery(
                sampleType: type,
                predicate: predicate,
                limit: HKObjectQueryNoLimit,
                sortDescriptors: nil
            ) { _, samples, error in
                if let error {
                    if self.isNoDataError(error) {
                        state.resume(returning: [])
                        return
                    }
                    state.resume(throwing: error)
                    return
                }
                state.resume(returning: samples as? [HKQuantitySample] ?? [])
            }
            return query
        }
    }

    private func ownedNutritionMetadata(
        for sample: HKQuantitySample
    ) -> (mealID: UUID?, revision: Int?) {
        guard sample.sourceRevision.source.bundleIdentifier == Bundle.main.bundleIdentifier else {
            return (nil, nil)
        }
        let mealID = (sample.metadata?[NutritionMetadata.mealID] as? String)
            .flatMap(UUID.init(uuidString:))
        let revision = NutritionMetadata.revisionValue(
            from: sample.metadata?[NutritionMetadata.revision]
        )
        return (mealID, revision)
    }

    private func ownedMealPredicate(id: UUID) -> NSPredicate {
        NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForObjects(from: HKSource.default()),
            HKQuery.predicateForObjects(
                withMetadataKey: NutritionMetadata.mealID,
                operatorType: .equalTo,
                value: id.uuidString
            )
        ])
    }

    private func dietaryValue(for nutrient: DietaryNutrient, in meal: Meal) -> Double {
        switch nutrient {
        case .energy:
            return Double(meal.nutrition.caloriesBest)
        case .protein:
            return meal.nutrition.proteinGrams
        case .carbohydrate:
            return meal.nutrition.carbohydrateGrams
        case .fat:
            return meal.nutrition.fatGrams
        case .fibre:
            return meal.nutrition.fibreGrams
        }
    }

    private func dietaryMacroValues(for meal: Meal) -> [Double] {
        [
            meal.nutrition.proteinGrams,
            meal.nutrition.carbohydrateGrams,
            meal.nutrition.fatGrams,
            meal.nutrition.fibreGrams
        ]
    }

    private func averageQuantity(
        _ identifier: HKQuantityTypeIdentifier,
        unit: HKUnit,
        for date: Date
    ) async throws -> Double? {
        guard let type = HKObjectType.quantityType(forIdentifier: identifier) else { return nil }
        let predicate = dayPredicate(for: date)

        return try await executeQuery { state in
            let query = HKStatisticsQuery(
                quantityType: type,
                quantitySamplePredicate: predicate,
                options: .discreteAverage
            ) { _, statistics, error in
                if let error {
                    if self.isNoDataError(error) {
                        state.resume(returning: nil)
                        return
                    }
                    state.resume(throwing: error)
                    return
                }

                let value = statistics?.averageQuantity()?.doubleValue(for: unit)
                state.resume(returning: value?.isFinite == true ? value : nil)
            }
            return query
        }
    }

    private func sleepSummary(for date: Date) async throws -> SleepWindowSummary {
        guard let type = HKObjectType.categoryType(forIdentifier: .sleepAnalysis),
              let window = sleepWindow(for: date) else {
            return SleepWindowAnalyzer.analyze(samples: [], targetDate: date, calendar: calendar)
        }
        let predicate = HKQuery.predicateForSamples(withStart: window.start, end: window.end, options: [])

        let rawSamples: [RawSleepSample] = try await executeQuery { state in
            let query = HKSampleQuery(
                sampleType: type,
                predicate: predicate,
                limit: HKObjectQueryNoLimit,
                sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: true)]
            ) { _, samples, error in
                if let error {
                    if self.isNoDataError(error) {
                        state.resume(returning: [])
                        return
                    }
                    state.resume(throwing: error)
                    return
                }

                let mapped = (samples as? [HKCategorySample] ?? []).compactMap { sample -> RawSleepSample? in
                    guard let stage = self.sleepStage(for: sample.value) else { return nil }
                    return RawSleepSample(
                        stage: stage,
                        start: sample.startDate,
                        end: sample.endDate,
                        sourceIdentifier: self.sourceKey(for: sample)
                    )
                }
                state.resume(returning: mapped)
            }
            return query
        }

        return SleepWindowAnalyzer.analyze(samples: rawSamples, targetDate: date, calendar: calendar)
    }

    private func medianQuantity(
        _ identifier: HKQuantityTypeIdentifier,
        unit: HKUnit,
        overlapping interval: DateInterval?
    ) async throws -> Double? {
        guard let interval,
              interval.start < interval.end,
              let type = HKObjectType.quantityType(forIdentifier: identifier) else {
            return nil
        }
        let predicate = HKQuery.predicateForSamples(
            withStart: interval.start,
            end: interval.end,
            options: []
        )

        return try await executeQuery { state in
            let query = HKSampleQuery(
                sampleType: type,
                predicate: predicate,
                limit: HKObjectQueryNoLimit,
                sortDescriptors: nil
            ) { _, samples, error in
                if let error {
                    if self.isNoDataError(error) {
                        state.resume(returning: nil)
                        return
                    }
                    state.resume(throwing: error)
                    return
                }

                let values = (samples as? [HKQuantitySample] ?? [])
                    .filter { $0.startDate < interval.end && $0.endDate > interval.start }
                    .map { $0.quantity.doubleValue(for: unit) }
                    .filter(\.isFinite)
                    .sorted()
                state.resume(returning: HealthSampleStatistics.median(values))
            }
            return query
        }
    }

    private func sleepStage(for value: Int) -> String? {
        switch value {
        case HKCategoryValueSleepAnalysis.inBed.rawValue:
            return "inBed"
        case HKCategoryValueSleepAnalysis.awake.rawValue:
            return "awake"
        case HKCategoryValueSleepAnalysis.asleepUnspecified.rawValue:
            return "unspecified"
        case HKCategoryValueSleepAnalysis.asleepCore.rawValue:
            return "core"
        case HKCategoryValueSleepAnalysis.asleepDeep.rawValue:
            return "deep"
        case HKCategoryValueSleepAnalysis.asleepREM.rawValue:
            return "rem"
        default:
            return nil
        }
    }

    private func sourceKey(for sample: HKCategorySample) -> String {
        let revision = sample.sourceRevision
        let source = revision.source
        return SleepSourceKey.make(
            bundleIdentifier: source.bundleIdentifier,
            stableDeviceIdentifier: stableDeviceIdentifier(for: sample.device),
            productType: revision.productType,
            hardwareDescriptor: hardwareDescriptor(for: sample.device),
            sourceFallback: source.bundleIdentifier
        )
    }

    private func stableDeviceIdentifier(for device: HKDevice?) -> String? {
        guard let device else { return nil }
        let fields = [
            lengthPrefixed("local", device.localIdentifier),
            lengthPrefixed("udi", device.udiDeviceIdentifier)
        ].compactMap { $0 }
        return fields.isEmpty ? nil : fields.joined(separator: "|")
    }

    private func hardwareDescriptor(for device: HKDevice?) -> String? {
        guard let device else { return nil }
        let fields = [
            lengthPrefixed("model", device.model),
            lengthPrefixed("hardware", device.hardwareVersion),
            lengthPrefixed("manufacturer", device.manufacturer)
        ].compactMap { $0 }
        return fields.isEmpty ? nil : fields.joined(separator: "|")
    }

    private func lengthPrefixed(_ label: String, _ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
            return nil
        }
        return "\(label):\(value.utf8.count):\(value)"
    }

    private func sleepWindow(for date: Date) -> DateInterval? {
        let day = calendar.startOfDay(for: date)
        guard let end = calendar.date(bySettingHour: 18, minute: 0, second: 0, of: day),
              let previousDay = calendar.date(byAdding: .day, value: -1, to: day),
              let start = calendar.date(bySettingHour: 18, minute: 0, second: 0, of: previousDay) else {
            return nil
        }
        return DateInterval(start: start, end: end)
    }

    private func sleepInterval(from summary: SleepWindowSummary) -> DateInterval? {
        guard let start = summary.sleepStart, let end = summary.sleepEnd, start < end else { return nil }
        return DateInterval(start: start, end: end)
    }

    private func optionalStageMinutes(_ stage: String, in stages: Set<String>, value: Int) -> Int? {
        stages.contains(stage) ? value : nil
    }

    private func roundedHeartRate(_ value: Double?, range: ClosedRange<Int>) -> Int? {
        guard let value, value.isFinite else { return nil }
        return clamp(Int(value.rounded()), to: range)
    }

    private func roundedHRV(_ value: Double?) -> Double? {
        guard let value, value.isFinite else { return nil }
        return min(500, max(1, (value * 10).rounded() / 10))
    }

    private func clamp(_ value: Int, to range: ClosedRange<Int>) -> Int {
        min(range.upperBound, max(range.lowerBound, value))
    }

    private var heartRateUnit: HKUnit {
        HKUnit.count().unitDivided(by: .minute())
    }

    private func executeQuery<Value: Sendable>(
        _ makeQuery: @escaping (HealthQueryState<Value>) -> HKQuery
    ) async throws -> Value {
        let state = HealthQueryState<Value>(store: store)
        return try await withTaskCancellationHandler(operation: {
            try await withCheckedThrowingContinuation { continuation in
                state.install(continuation)
                state.start(makeQuery(state))
            }
        }, onCancel: {
            state.cancel()
        })
    }

    private func isNoDataError(_ error: Error) -> Bool {
        let nsError = error as NSError
        return nsError.domain == HKError.errorDomain && nsError.code == HKError.Code.errorNoData.rawValue
    }

    private func dayPredicate(for date: Date) -> NSPredicate {
        let start = calendar.startOfDay(for: date)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? date
        return HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
    }

    private func isoDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    private func isoTimestamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ssXXX"
        return formatter.string(from: date)
    }
}

extension HealthKitClient: HealthDataProviding {}
extension HealthKitClient: NutritionHealthProviding {}

private final class HealthQueryState<Value: Sendable>: @unchecked Sendable {
    private let lock = NSRecursiveLock()
    private let store: HKHealthStore
    private var continuation: CheckedContinuation<Value, Error>?
    private var query: HKQuery?
    private var completion: Result<Value, Error>?

    init(store: HKHealthStore) {
        self.store = store
    }

    func install(_ continuation: CheckedContinuation<Value, Error>) {
        lock.lock()
        if let completion {
            lock.unlock()
            continuation.resume(with: completion)
            return
        }
        self.continuation = continuation
        lock.unlock()
    }

    func start(_ query: HKQuery) {
        lock.lock()
        guard completion == nil else {
            lock.unlock()
            store.stop(query)
            return
        }
        self.query = query
        store.execute(query)
        lock.unlock()
    }

    func resume(returning value: Value) {
        finish(.success(value))
    }

    func resume(throwing error: Error) {
        finish(.failure(error))
    }

    func cancel() {
        lock.lock()
        guard completion == nil else {
            lock.unlock()
            return
        }
        let result: Result<Value, Error> = .failure(CancellationError())
        completion = result
        let query = self.query
        self.query = nil
        let continuation = self.continuation
        self.continuation = nil
        lock.unlock()

        if let query {
            store.stop(query)
        }
        continuation?.resume(with: result)
    }

    private func finish(_ result: Result<Value, Error>) {
        lock.lock()
        guard completion == nil else {
            lock.unlock()
            return
        }
        completion = result
        query = nil
        let continuation = self.continuation
        self.continuation = nil
        lock.unlock()
        continuation?.resume(with: result)
    }
}

enum HealthKitSyncError: LocalizedError {
    case healthDataUnavailable
    case dietaryTypeUnavailable
    case invalidDietaryMeal
    case invalidDietaryReferences

    var errorDescription: String? {
        switch self {
        case .healthDataUnavailable:
            return "Health data is not available on this device."
        case .dietaryTypeUnavailable:
            return "A required dietary HealthKit type is unavailable."
        case .invalidDietaryMeal:
            return "The meal contains invalid dietary values."
        case .invalidDietaryReferences:
            return "The dietary HealthKit references are invalid."
        }
    }
}
