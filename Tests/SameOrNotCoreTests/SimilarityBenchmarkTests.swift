import Foundation
import SameOrNotCore
import Testing

@Suite("相似度基准评测")
struct SimilarityBenchmarkTests {
    @Test("按标注配对统计精确率、召回率和 F1")
    func reportsClassificationMetrics() {
        let positive = SimilarityBenchmarkPair("原图", "压缩图")
        let negativeA = SimilarityBenchmarkPair("原图", "无关图")
        let negativeB = SimilarityBenchmarkPair("压缩图", "无关图")
        let report = SimilarityBenchmarkEvaluator.evaluate(
            predictedPairs: [positive, negativeA],
            groundTruth: SimilarityBenchmarkGroundTruth(
                expectedSimilar: [positive],
                expectedDifferent: [negativeA, negativeB]
            )
        )

        #expect(report.truePositive == 1)
        #expect(report.falsePositive == 1)
        #expect(report.falseNegative == 0)
        #expect(report.trueNegative == 1)
        #expect(report.precision == 0.5)
        #expect(report.recall == 1)
        #expect(abs(report.f1Score - 2.0 / 3.0) < 0.000_001)
    }

    @Test("未标注的候选不会被错误计入误判")
    func ignoresUnlabelledPairs() {
        let report = SimilarityBenchmarkEvaluator.evaluate(
            predictedPairs: [SimilarityBenchmarkPair("未知 A", "未知 B")],
            groundTruth: SimilarityBenchmarkGroundTruth(
                expectedSimilar: [SimilarityBenchmarkPair("A", "B")],
                expectedDifferent: [SimilarityBenchmarkPair("A", "C")]
            )
        )

        #expect(report.truePositive == 0)
        #expect(report.falsePositive == 0)
        #expect(report.falseNegative == 1)
        #expect(report.trueNegative == 1)
    }
}
