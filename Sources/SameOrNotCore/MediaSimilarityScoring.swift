import Foundation

struct ImageSimilarityComparison: Sendable {
    let isSimilar: Bool
    let score: Int
    let averageDistance: Int
    let differenceDistance: Int
    let perceptualDistance: Int
    let colorDistance: Double
    let hashEvidenceCount: Int
}

struct PairKey: Hashable, Sendable {
    let left: Int
    let right: Int

    init(_ first: Int, _ second: Int) {
        self.left = min(first, second)
        self.right = max(first, second)
    }
}

enum MediaSimilarityScoring {
    static func compareImages(
        _ left: ImageSignature,
        _ right: ImageSignature,
        sensitivity: SimilaritySensitivity
    ) -> ImageSimilarityComparison {
        guard PerceptualHasher.aspectDifference(left.aspectRatio, right.aspectRatio) <= sensitivity.imageAspectTolerance else {
            return ImageSimilarityComparison(
                isSimilar: false,
                score: 0,
                averageDistance: 64,
                differenceDistance: 64,
                perceptualDistance: 64,
                colorDistance: 1,
                hashEvidenceCount: 0
            )
        }

        let averageDistance = PerceptualHasher.minimumDistance(left.averageRotationHashes, right.averageRotationHashes)
        let differenceDistance = PerceptualHasher.minimumDistance(left.differenceRotationHashes, right.differenceRotationHashes)
        let perceptualDistance = PerceptualHasher.minimumDistance(left.perceptualRotationHashes, right.perceptualRotationHashes)
        let colorDistance = PerceptualHasher.colorDistance(left.colorHistogram, right.colorHistogram)

        let averageOK = averageDistance <= sensitivity.imageHammingThreshold
        let differenceOK = differenceDistance <= sensitivity.differenceHammingThreshold
        let perceptualOK = perceptualDistance <= sensitivity.perceptualHammingThreshold
        let hashEvidenceCount = [averageOK, differenceOK, perceptualOK].filter { $0 }.count
        let colorIsHardMismatch = colorDistance > sensitivity.hardColorDistance
        let enoughHashEvidence = hashEvidenceCount >= sensitivity.requiredImageHashEvidence
        let isSimilar = enoughHashEvidence && (!colorIsHardMismatch || hashEvidenceCount == 3)

        return ImageSimilarityComparison(
            isSimilar: isSimilar,
            score: imageScore(
                averageDistance: averageDistance,
                differenceDistance: differenceDistance,
                perceptualDistance: perceptualDistance,
                colorDistance: colorDistance
            ),
            averageDistance: averageDistance,
            differenceDistance: differenceDistance,
            perceptualDistance: perceptualDistance,
            colorDistance: colorDistance,
            hashEvidenceCount: hashEvidenceCount
        )
    }

    static func imageScore(
        averageDistance: Int,
        differenceDistance: Int,
        perceptualDistance: Int,
        colorDistance: Double
    ) -> Int {
        let weightedPenalty =
            (Double(averageDistance) / 64.0) * 0.25 +
            (Double(differenceDistance) / 64.0) * 0.30 +
            (Double(perceptualDistance) / 64.0) * 0.35 +
            min(1, colorDistance) * 0.10
        return max(0, min(100, Int((1 - weightedPenalty) * 100)))
    }

    static func clusters(from indices: [Int], edges: Set<PairKey>) -> [[Int]] {
        let ordered = indices.sorted()
        var clusters: [[Int]] = []

        for index in ordered {
            if let target = clusters.indices.first(where: { clusterIndex in
                let cluster = clusters[clusterIndex]
                return !cluster.isEmpty && cluster.allSatisfy {
                    edges.contains(PairKey(index, $0))
                }
            }) {
                clusters[target].append(index)
            } else {
                clusters.append([index])
            }
        }

        return clusters.filter { $0.count > 1 }
    }
}

extension SimilaritySensitivity {
    var differenceHammingThreshold: Int {
        switch self {
        case .strict: return 6
        case .standard: return 10
        case .loose: return 16
        }
    }

    var perceptualHammingThreshold: Int {
        switch self {
        case .strict: return 8
        case .standard: return 12
        case .loose: return 18
        }
    }

    var imageCandidateHammingThreshold: Int {
        switch self {
        case .strict: return 10
        case .standard: return 16
        case .loose: return 24
        }
    }

    var differenceCandidateHammingThreshold: Int {
        switch self {
        case .strict: return 12
        case .standard: return 18
        case .loose: return 26
        }
    }

    var perceptualCandidateHammingThreshold: Int {
        switch self {
        case .strict: return 14
        case .standard: return 20
        case .loose: return 28
        }
    }

    var requiredImageHashEvidence: Int {
        switch self {
        case .strict: return 3
        case .standard, .loose: return 2
        }
    }

    var hardColorDistance: Double {
        switch self {
        case .strict: return 0.46
        case .standard: return 0.58
        case .loose: return 0.70
        }
    }

    var videoFrameSimilarityRatio: Double {
        switch self {
        case .strict: return 0.75
        case .standard: return 0.60
        case .loose: return 0.50
        }
    }

    var minimumUsefulFrameDeviation: Double {
        switch self {
        case .strict: return 5
        case .standard: return 4
        case .loose: return 3
        }
    }
}
