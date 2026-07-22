import Foundation

struct SimilarityAnalysisOutcome {
    var groups: [SimilarFileGroup]
    var issues: [ScanIssue]
    var cacheHits: Int
}

enum ImageSimilarityAnalyzer {
    static func analyze(
        files: [ScannedFile],
        sensitivity: SimilaritySensitivity,
        diskScheduler: PhysicalDiskScheduler,
        exactGroupByPath: [String: String],
        cache: ScanCache?,
        control: ScanControl,
        onProgress: DuplicateScanner.ProgressHandler
    ) async throws -> SimilarityAnalysisOutcome {
        var signatures: [String: ImageSignature] = [:]
        var issues: [ScanIssue] = []
        var cacheHits = 0
        var completedCount = 0

        try await DeviceAwareTaskRunner.forEachResult(
            files: files,
            scheduler: diskScheduler,
            workload: .media,
            schedulesOperation: false,
            operation: { file in
                try await extractSignature(
                    file: file,
                    cache: cache,
                    control: control,
                    diskScheduler: diskScheduler
                )
            }
        ) { _, extraction, completed in
            if let signature = extraction.signature {
                signatures[extraction.file.id] = signature
            }
            if let issueMessage = extraction.issueMessage {
                issues.append(ScanIssue(path: extraction.file.url.path, message: issueMessage))
            }
            if extraction.cacheHit { cacheHits += 1 }
            completedCount = completed
            onProgress(ScanProgress(
                phase: .imageSimilarity,
                currentPath: extraction.file.url.path,
                discoveredFiles: files.count,
                processedCandidates: completedCount,
                totalCandidates: files.count
            ))
        }

        let usableFiles = files
            .filter { signatures[$0.id] != nil }
            .sorted { $0.url.path.localizedStandardCompare($1.url.path) == .orderedAscending }
        let groups = try await makeGroups(
            files: usableFiles,
            signatures: signatures,
            sensitivity: sensitivity,
            exactGroupByPath: exactGroupByPath,
            control: control
        )
        return SimilarityAnalysisOutcome(groups: groups, issues: issues, cacheHits: cacheHits)
    }

    private struct ImageExtractionResult: Sendable {
        let file: ScannedFile
        let signature: ImageSignature?
        let issueMessage: String?
        let cacheHit: Bool
    }

    private static func extractSignature(
        file: ScannedFile,
        cache: ScanCache?,
        control: ScanControl,
        diskScheduler: PhysicalDiskScheduler
    ) async throws -> ImageExtractionResult {
        try await control.checkpoint()
        do {
            if let cached = await cache?.imageSignature(for: file), cached.isCurrent {
                return ImageExtractionResult(file: file, signature: cached, issueMessage: nil, cacheHit: true)
            }
            let signature = try await diskScheduler.perform(
                on: file.storageDevice,
                workload: .media
            ) {
                try PerceptualHasher.imageSignature(at: file.url)
            }
            try Task.checkCancellation()
            await cache?.storeImageSignature(signature, for: file)
            return ImageExtractionResult(file: file, signature: signature, issueMessage: nil, cacheHit: false)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            return ImageExtractionResult(
                file: file,
                signature: nil,
                issueMessage: "相似图片分析：\(error.localizedDescription)",
                cacheHit: false
            )
        }
    }

    private static func makeGroups(
        files: [ScannedFile],
        signatures: [String: ImageSignature],
        sensitivity: SimilaritySensitivity,
        exactGroupByPath: [String: String],
        control: ScanControl
    ) async throws -> [SimilarFileGroup] {
        guard files.count > 1 else { return [] }
        var unionFind = UnionFind(count: files.count)
        let averageIndex = HammingBKTree()
        let differenceIndex = HammingBKTree()
        let perceptualIndex = HammingBKTree()
        var acceptedEdges = Set<PairKey>()
        var pairScores: [PairKey: Int] = [:]

        for fileIndex in files.indices {
            try await control.checkpoint()
            guard let signature = signatures[files[fileIndex].id] else { continue }
            var candidates = Set<Int>()
            for hash in signature.averageRotationHashes {
                candidates.formUnion(averageIndex.query(hash, maximumDistance: sensitivity.imageCandidateHammingThreshold))
            }
            for hash in signature.differenceRotationHashes {
                candidates.formUnion(differenceIndex.query(hash, maximumDistance: sensitivity.differenceCandidateHammingThreshold))
            }
            for hash in signature.perceptualRotationHashes {
                candidates.formUnion(perceptualIndex.query(hash, maximumDistance: sensitivity.perceptualCandidateHammingThreshold))
            }

            for candidateIndex in candidates {
                guard let candidate = signatures[files[candidateIndex].id] else { continue }
                let comparison = MediaSimilarityScoring.compareImages(signature, candidate, sensitivity: sensitivity)
                if comparison.isSimilar {
                    let pair = PairKey(fileIndex, candidateIndex)
                    acceptedEdges.insert(pair)
                    pairScores[pair] = comparison.score
                    unionFind.union(fileIndex, candidateIndex)
                }
            }
            for hash in signature.averageRotationHashes { averageIndex.insert(hash, fileIndex: fileIndex) }
            for hash in signature.differenceRotationHashes { differenceIndex.insert(hash, fileIndex: fileIndex) }
            for hash in signature.perceptualRotationHashes { perceptualIndex.insert(hash, fileIndex: fileIndex) }
        }

        let components = unionFind.components()
        var result: [SimilarFileGroup] = []

        for indices in components.values where indices.count > 1 {
            for cluster in MediaSimilarityScoring.clusters(from: indices, edges: acceptedEdges) {
                let groupFiles = cluster.map { files[$0] }.sorted { $0.url.path < $1.url.path }
                let exactIDs = Set(groupFiles.compactMap { exactGroupByPath[$0.id] })
                if exactIDs.count == 1, groupFiles.allSatisfy({ exactGroupByPath[$0.id] != nil }) {
                    continue
                }

                let score = similarityScore(indices: cluster, pairScores: pairScores)
                let evidence = imageEvidence(
                    files: groupFiles,
                    signatures: signatures,
                    sensitivity: sensitivity
                )
                result.append(SimilarFileGroup(
                    id: StableIdentifier.make(prefix: "image", components: groupFiles.map(\.id)),
                    matchIdentifier: SimilarityMatchIdentifier.image(
                        files: groupFiles,
                        signatures: signatures
                    ),
                    kind: .image,
                    files: groupFiles,
                    similarityScore: score,
                    evidence: .image(evidence)
                ))
            }
        }

        return result.sorted {
            if $0.similarityScore == $1.similarityScore { return $0.files.count > $1.files.count }
            return $0.similarityScore > $1.similarityScore
        }
    }

    private static func imageEvidence(
        files: [ScannedFile],
        signatures: [String: ImageSignature],
        sensitivity: SimilaritySensitivity
    ) -> [ImageSimilarityPairEvidence] {
        guard let reference = files.first,
              let referenceSignature = signatures[reference.id] else { return [] }
        return files.dropFirst().compactMap { candidate in
            guard let candidateSignature = signatures[candidate.id] else { return nil }
            let comparison = MediaSimilarityScoring.compareImages(
                referenceSignature,
                candidateSignature,
                sensitivity: sensitivity
            )
            return ImageSimilarityPairEvidence(
                referenceFileID: reference.id,
                candidateFileID: candidate.id,
                score: comparison.score,
                averageHashDistance: comparison.averageDistance,
                differenceHashDistance: comparison.differenceDistance,
                perceptualHashDistance: comparison.perceptualDistance,
                colorDistance: comparison.colorDistance,
                hashEvidenceCount: comparison.hashEvidenceCount,
                referenceAspectRatio: referenceSignature.aspectRatio,
                candidateAspectRatio: candidateSignature.aspectRatio
            )
        }
    }

    private static func similarityScore(indices: [Int], pairScores: [PairKey: Int]) -> Int {
        var scores: [Int] = []
        for firstOffset in indices.indices {
            for secondOffset in indices.index(after: firstOffset)..<indices.endIndex {
                if let score = pairScores[PairKey(indices[firstOffset], indices[secondOffset])] {
                    scores.append(score)
                }
            }
        }
        guard !scores.isEmpty else { return 0 }
        return scores.reduce(0, +) / scores.count
    }
}

struct UnionFind {
    private var parent: [Int]
    private var rank: [Int]

    init(count: Int) {
        parent = Array(0..<count)
        rank = [Int](repeating: 0, count: count)
    }

    mutating func find(_ value: Int) -> Int {
        if parent[value] != value { parent[value] = find(parent[value]) }
        return parent[value]
    }

    mutating func union(_ left: Int, _ right: Int) {
        let leftRoot = find(left)
        let rightRoot = find(right)
        guard leftRoot != rightRoot else { return }
        if rank[leftRoot] < rank[rightRoot] {
            parent[leftRoot] = rightRoot
        } else if rank[leftRoot] > rank[rightRoot] {
            parent[rightRoot] = leftRoot
        } else {
            parent[rightRoot] = leftRoot
            rank[leftRoot] += 1
        }
    }

    mutating func components() -> [Int: [Int]] {
        var result: [Int: [Int]] = [:]
        for index in parent.indices {
            result[find(index), default: []].append(index)
        }
        return result
    }
}

final class HammingBKTree {
    private final class Node {
        let hash: UInt64
        var fileIndices = Set<Int>()
        var children: [Int: Node] = [:]

        init(hash: UInt64, fileIndex: Int) {
            self.hash = hash
            fileIndices.insert(fileIndex)
        }
    }

    private var root: Node?

    func insert(_ hash: UInt64, fileIndex: Int) {
        guard let root else {
            self.root = Node(hash: hash, fileIndex: fileIndex)
            return
        }

        var current = root
        while true {
            let distance = (current.hash ^ hash).nonzeroBitCount
            if distance == 0 {
                current.fileIndices.insert(fileIndex)
                return
            }
            if let child = current.children[distance] {
                current = child
            } else {
                current.children[distance] = Node(hash: hash, fileIndex: fileIndex)
                return
            }
        }
    }

    func query(_ hash: UInt64, maximumDistance: Int) -> Set<Int> {
        guard let root else { return [] }
        var matches = Set<Int>()
        var stack = [root]

        while let node = stack.popLast() {
            let distance = (node.hash ^ hash).nonzeroBitCount
            if distance <= maximumDistance { matches.formUnion(node.fileIndices) }
            let minimum = max(0, distance - maximumDistance)
            let maximum = distance + maximumDistance
            for (edge, child) in node.children where edge >= minimum && edge <= maximum {
                stack.append(child)
            }
        }
        return matches
    }
}
