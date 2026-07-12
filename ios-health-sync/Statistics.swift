import Foundation

enum HealthStatistics {
    struct ConfidenceInterval: Codable, Equatable, Sendable {
        let low: Double
        let high: Double
    }

    private static let consistencyFactor = 0.6744897501960817

    static func median(_ values: [Double]) -> Double? {
        let sorted = values.filter(\.isFinite).sorted()
        guard !sorted.isEmpty else { return nil }
        let middle = sorted.count / 2
        guard sorted.count.isMultiple(of: 2) else { return sorted[middle] }
        return finiteMidpoint(sorted[middle - 1], sorted[middle])
    }

    static func medianAbsoluteDeviation(_ values: [Double]) -> Double? {
        let finite = values.filter(\.isFinite)
        guard let center = median(finite) else { return nil }
        return median(finite.map { abs($0 - center) })
    }

    static func robustZScore(_ value: Double, values: [Double]) -> Double? {
        guard value.isFinite,
              let center = median(values),
              let deviation = medianAbsoluteDeviation(values),
              deviation > 0 else { return nil }
        return consistencyFactor * (value - center) / deviation
    }

    static func averageRanks(_ values: [Double]) -> [Double]? {
        guard values.allSatisfy(\.isFinite) else { return nil }
        let order = values.enumerated().sorted {
            $0.element == $1.element ? $0.offset < $1.offset : $0.element < $1.element
        }
        var ranks = Array(repeating: 0.0, count: values.count)
        var start = 0
        while start < order.count {
            var end = start + 1
            while end < order.count, order[end].element == order[start].element {
                end += 1
            }
            let rank = Double(start + 1 + end) / 2
            for index in start..<end {
                ranks[order[index].offset] = rank
            }
            start = end
        }
        return ranks
    }

    static func spearmanCorrelation(_ xs: [Double], _ ys: [Double]) -> Double? {
        guard xs.count == ys.count, xs.count >= 2,
              let xRanks = averageRanks(xs),
              let yRanks = averageRanks(ys) else { return nil }
        return pearsonCorrelation(xRanks, yRanks)
    }

    static func bootstrapSpearman(
        _ pairs: [(Double, Double)],
        iterations: Int = 1_000,
        seed: UInt32 = 1
    ) -> ConfidenceInterval? {
        let validPairs = pairs.filter { $0.0.isFinite && $0.1.isFinite }
        guard validPairs.count >= 3,
              spearmanCorrelation(validPairs.map(\.0), validPairs.map(\.1)) != nil,
              iterations >= 1 else { return nil }

        var random = Mulberry32(seed: seed)
        var correlations: [Double] = []
        correlations.reserveCapacity(iterations)
        for _ in 0..<iterations {
            let sample = (0..<validPairs.count).map { _ in
                validPairs[Int(random.next() * Double(validPairs.count))]
            }
            if let correlation = spearmanCorrelation(sample.map(\.0), sample.map(\.1)) {
                correlations.append(correlation)
            }
        }
        guard !correlations.isEmpty else { return nil }
        correlations.sort()
        let lowIndex = Int(floor(Double(correlations.count - 1) * 0.025))
        let highIndex = Int(floor(Double(correlations.count - 1) * 0.975))
        return ConfidenceInterval(low: correlations[lowIndex], high: correlations[highIndex])
    }

    private static func finiteMidpoint(_ lower: Double, _ upper: Double) -> Double {
        (lower < 0) == (upper < 0)
            ? lower + (upper - lower) / 2
            : (lower + upper) / 2
    }

    private static func pearsonCorrelation(_ xs: [Double], _ ys: [Double]) -> Double? {
        let xMean = xs.reduce(0, +) / Double(xs.count)
        let yMean = ys.reduce(0, +) / Double(ys.count)
        var numerator = 0.0
        var xVariance = 0.0
        var yVariance = 0.0
        for index in xs.indices {
            let xDelta = xs[index] - xMean
            let yDelta = ys[index] - yMean
            numerator += xDelta * yDelta
            xVariance += xDelta * xDelta
            yVariance += yDelta * yDelta
        }
        guard xVariance != 0, yVariance != 0 else { return nil }
        return min(1, max(-1, numerator / sqrt(xVariance * yVariance)))
    }
}

private struct Mulberry32 {
    private var state: UInt32

    init(seed: UInt32) {
        state = seed
    }

    mutating func next() -> Double {
        state &+= 0x6d2b79f5
        var value = state
        value = (value ^ (value >> 15)) &* (value | 1)
        value ^= value &+ ((value ^ (value >> 7)) &* (value | 61))
        return Double(value ^ (value >> 14)) / 4_294_967_296
    }
}
