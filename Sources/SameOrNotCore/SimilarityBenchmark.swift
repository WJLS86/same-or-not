import Foundation

public struct SimilarityBenchmarkPair: Hashable, Codable, Sendable {
    public let first: String
    public let second: String

    public init(_ left: String, _ right: String) {
        if left <= right {
            first = left
            second = right
        } else {
            first = right
            second = left
        }
    }
}

public struct SimilarityBenchmarkGroundTruth: Sendable {
    public let expectedSimilar: Set<SimilarityBenchmarkPair>
    public let expectedDifferent: Set<SimilarityBenchmarkPair>

    public init(
        expectedSimilar: Set<SimilarityBenchmarkPair>,
        expectedDifferent: Set<SimilarityBenchmarkPair>
    ) {
        self.expectedSimilar = expectedSimilar
        self.expectedDifferent = expectedDifferent.subtracting(expectedSimilar)
    }
}

public struct SimilarityBenchmarkReport: Equatable, Sendable {
    public let truePositive: Int
    public let falsePositive: Int
    public let falseNegative: Int
    public let trueNegative: Int

    public var precision: Double {
        ratio(truePositive, truePositive + falsePositive)
    }

    public var recall: Double {
        ratio(truePositive, truePositive + falseNegative)
    }

    public var specificity: Double {
        ratio(trueNegative, trueNegative + falsePositive)
    }

    public var f1Score: Double {
        let denominator = precision + recall
        return denominator == 0 ? 0 : 2 * precision * recall / denominator
    }

    private func ratio(_ numerator: Int, _ denominator: Int) -> Double {
        denominator == 0 ? 1 : Double(numerator) / Double(denominator)
    }
}

public enum SimilarityBenchmarkEvaluator {
    public static func predictedPairs(
        from groups: [SimilarFileGroup],
        identity: (ScannedFile) -> String = { $0.id }
    ) -> Set<SimilarityBenchmarkPair> {
        var result = Set<SimilarityBenchmarkPair>()
        for group in groups {
            let identifiers = group.files.map(identity)
            guard identifiers.count > 1 else { continue }
            for leftIndex in identifiers.indices {
                for rightIndex in identifiers.index(after: leftIndex)..<identifiers.endIndex {
                    result.insert(SimilarityBenchmarkPair(
                        identifiers[leftIndex],
                        identifiers[rightIndex]
                    ))
                }
            }
        }
        return result
    }

    public static func evaluate(
        predictedPairs: Set<SimilarityBenchmarkPair>,
        groundTruth: SimilarityBenchmarkGroundTruth
    ) -> SimilarityBenchmarkReport {
        SimilarityBenchmarkReport(
            truePositive: predictedPairs.intersection(groundTruth.expectedSimilar).count,
            falsePositive: predictedPairs.intersection(groundTruth.expectedDifferent).count,
            falseNegative: groundTruth.expectedSimilar.subtracting(predictedPairs).count,
            trueNegative: groundTruth.expectedDifferent.subtracting(predictedPairs).count
        )
    }
}
