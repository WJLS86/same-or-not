import AVFoundation
import Foundation

enum VideoSimilarityAnalyzer {
    static func analyze(
        files: [ScannedFile],
        sensitivity: SimilaritySensitivity,
        performanceMode: PerformanceMode,
        exactGroupByPath: [String: String],
        cache: ScanCache?,
        control: ScanControl,
        onProgress: DuplicateScanner.ProgressHandler
    ) async throws -> SimilarityAnalysisOutcome {
        var signatures: [String: VideoSignature] = [:]
        var issues: [ScanIssue] = []
        var cacheHits = 0
        let concurrency = max(1, min(performanceMode.mediaAnalysisConcurrency, files.count))
        var completedCount = 0

        try await withThrowingTaskGroup(of: VideoExtractionResult.self) { group in
            let initialCount = min(concurrency, files.count)
            for index in 0..<initialCount {
                let file = files[index]
                group.addTask {
                    try await extractSignature(
                        file: file,
                        sensitivity: sensitivity,
                        cache: cache,
                        control: control
                    )
                }
            }

            var nextIndex = initialCount
            while let extraction = try await group.next() {
                if let signature = extraction.signature {
                    signatures[extraction.file.id] = signature
                }
                if let issueMessage = extraction.issueMessage {
                    issues.append(ScanIssue(path: extraction.file.url.path, message: issueMessage))
                }
                if extraction.cacheHit { cacheHits += 1 }

                completedCount += 1
                onProgress(ScanProgress(
                    phase: .videoSimilarity,
                    currentPath: extraction.file.url.path,
                    discoveredFiles: files.count,
                    processedCandidates: completedCount,
                    totalCandidates: files.count
                ))

                if nextIndex < files.count {
                    let file = files[nextIndex]
                    group.addTask {
                        try await extractSignature(
                            file: file,
                            sensitivity: sensitivity,
                            cache: cache,
                            control: control
                        )
                    }
                    nextIndex += 1
                }
            }
        }

        let usableFiles = files
            .filter { signatures[$0.id] != nil }
            .sorted { $0.url.path.localizedStandardCompare($1.url.path) == .orderedAscending }
        guard usableFiles.count > 1 else {
            return SimilarityAnalysisOutcome(groups: [], issues: issues, cacheHits: cacheHits)
        }

        var unionFind = UnionFind(count: usableFiles.count)
        let frameSlotCount = 9
        let averageFrameIndexes = (0..<frameSlotCount).map { _ in HammingBKTree() }
        let differenceFrameIndexes = (0..<frameSlotCount).map { _ in HammingBKTree() }
        let perceptualFrameIndexes = (0..<frameSlotCount).map { _ in HammingBKTree() }
        var acceptedEdges = Set<PairKey>()
        var pairScores: [PairKey: Int] = [:]

        for fileIndex in usableFiles.indices {
            try await control.checkpoint()
            guard let signature = signatures[usableFiles[fileIndex].id] else { continue }
            var candidates = Set<Int>()
            for frame in signature.frames where frame.sampleIndex >= 0 && frame.sampleIndex < frameSlotCount {
                let lowerSlot = max(0, frame.sampleIndex - 1)
                let upperSlot = min(frameSlotCount - 1, frame.sampleIndex + 1)
                for frameIndex in lowerSlot...upperSlot {
                    for hash in frame.signature.averageRotationHashes {
                        candidates.formUnion(averageFrameIndexes[frameIndex].query(
                            hash,
                            maximumDistance: sensitivity.imageCandidateHammingThreshold
                        ))
                    }
                    for hash in frame.signature.differenceRotationHashes {
                        candidates.formUnion(differenceFrameIndexes[frameIndex].query(
                            hash,
                            maximumDistance: sensitivity.differenceCandidateHammingThreshold
                        ))
                    }
                    for hash in frame.signature.perceptualRotationHashes {
                        candidates.formUnion(perceptualFrameIndexes[frameIndex].query(
                            hash,
                            maximumDistance: sensitivity.perceptualCandidateHammingThreshold
                        ))
                    }
                }
            }
            for candidateIndex in candidates {
                guard let candidate = signatures[usableFiles[candidateIndex].id] else { continue }
                let comparison = compareVideos(signature, candidate, sensitivity: sensitivity)
                if comparison.isSimilar {
                    let pair = PairKey(fileIndex, candidateIndex)
                    acceptedEdges.insert(pair)
                    pairScores[pair] = comparison.score
                    unionFind.union(fileIndex, candidateIndex)
                }
            }
            for frame in signature.frames where frame.sampleIndex >= 0 && frame.sampleIndex < frameSlotCount {
                for hash in frame.signature.averageRotationHashes {
                    averageFrameIndexes[frame.sampleIndex].insert(hash, fileIndex: fileIndex)
                }
                for hash in frame.signature.differenceRotationHashes {
                    differenceFrameIndexes[frame.sampleIndex].insert(hash, fileIndex: fileIndex)
                }
                for hash in frame.signature.perceptualRotationHashes {
                    perceptualFrameIndexes[frame.sampleIndex].insert(hash, fileIndex: fileIndex)
                }
            }
        }

        var groups: [SimilarFileGroup] = []
        for indices in unionFind.components().values where indices.count > 1 {
            for cluster in MediaSimilarityScoring.clusters(from: indices, edges: acceptedEdges) {
                let groupFiles = cluster.map { usableFiles[$0] }.sorted { $0.url.path < $1.url.path }
                let exactIDs = Set(groupFiles.compactMap { exactGroupByPath[$0.id] })
                if exactIDs.count == 1, groupFiles.allSatisfy({ exactGroupByPath[$0.id] != nil }) {
                    continue
                }
                groups.append(SimilarFileGroup(
                    id: StableIdentifier.make(prefix: "video", components: groupFiles.map(\.id)),
                    kind: .video,
                    files: groupFiles,
                    similarityScore: score(indices: cluster, pairScores: pairScores)
                ))
            }
        }

        groups.sort { $0.similarityScore > $1.similarityScore }
        return SimilarityAnalysisOutcome(groups: groups, issues: issues, cacheHits: cacheHits)
    }

    private struct VideoExtractionResult: Sendable {
        let file: ScannedFile
        let signature: VideoSignature?
        let issueMessage: String?
        let cacheHit: Bool
    }

    private static func extractSignature(
        file: ScannedFile,
        sensitivity: SimilaritySensitivity,
        cache: ScanCache?,
        control: ScanControl
    ) async throws -> VideoExtractionResult {
        try await control.checkpoint()
        do {
            if let cached = await cache?.videoSignature(for: file), cached.isCurrent {
                return VideoExtractionResult(file: file, signature: cached, issueMessage: nil, cacheHit: true)
            }
            let signature = try await makeSignature(file.url, sensitivity: sensitivity)
            try Task.checkCancellation()
            await cache?.storeVideoSignature(signature, for: file)
            return VideoExtractionResult(file: file, signature: signature, issueMessage: nil, cacheHit: false)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            return VideoExtractionResult(
                file: file,
                signature: nil,
                issueMessage: "相似视频分析：\(error.localizedDescription)",
                cacheHit: false
            )
        }
    }

    private static func makeSignature(_ url: URL, sensitivity: SimilaritySensitivity) async throws -> VideoSignature {
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        guard duration.isFinite, duration > 0 else {
            throw MediaAnalysisError.cannotDecode("无法读取视频时长")
        }
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw MediaAnalysisError.cannotDecode("文件中没有可解码的视频轨道")
        }

        let naturalSize = try await track.load(.naturalSize)
        let preferredTransform = try await track.load(.preferredTransform)
        let transformedSize = naturalSize.applying(preferredTransform)
        let width = abs(transformedSize.width)
        let height = abs(transformedSize.height)
        let aspect = height > 0 ? Double(width / height) : 1

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 320, height: 320)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.2, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.2, preferredTimescale: 600)
        defer { generator.cancelAllCGImageGeneration() }

        let fractions = [0.12, 0.20, 0.30, 0.40, 0.50, 0.60, 0.70, 0.80, 0.88]
        var usefulFrames: [VideoFrameSignature] = []
        for (sampleIndex, fraction) in fractions.enumerated() {
            try Task.checkCancellation()
            let time = CMTime(seconds: duration * fraction, preferredTimescale: 600)
            var actualTime = CMTime.zero
            if let image = try? generator.copyCGImage(at: time, actualTime: &actualTime) {
                let frameSignature = PerceptualHasher.signature(for: image)
                if frameSignature.lumaStandardDeviation >= sensitivity.minimumUsefulFrameDeviation {
                    usefulFrames.append(VideoFrameSignature(
                        sampleIndex: sampleIndex,
                        sampleFraction: fraction,
                        signature: frameSignature
                    ))
                }
            }
        }

        guard usefulFrames.count >= 3 else { throw MediaAnalysisError.insufficientFrames }
        return VideoSignature(duration: duration, aspectRatio: aspect, frames: usefulFrames)
    }

    private struct VideoComparison {
        let isSimilar: Bool
        let score: Int
    }

    private static func compareVideos(
        _ left: VideoSignature,
        _ right: VideoSignature,
        sensitivity: SimilaritySensitivity
    ) -> VideoComparison {
        let durationDifference = abs(left.duration - right.duration) / max(left.duration, right.duration)
        guard durationDifference <= sensitivity.videoDurationTolerance else { return VideoComparison(isSimilar: false, score: 0) }
        guard PerceptualHasher.aspectDifference(left.aspectRatio, right.aspectRatio) <= sensitivity.imageAspectTolerance else {
            return VideoComparison(isSimilar: false, score: 0)
        }
        let comparisons = alignedFrameComparisons(left.frames, right.frames, sensitivity: sensitivity)
        guard !comparisons.isEmpty else { return VideoComparison(isSimilar: false, score: 0) }
        let similarComparisons = comparisons.filter(\.isSimilar)
        let ratio = Double(similarComparisons.count) / Double(comparisons.count)
        let scoreSource = similarComparisons.isEmpty ? comparisons : similarComparisons
        let averageScore = scoreSource.reduce(0) { $0 + $1.score } / scoreSource.count
        return VideoComparison(
            isSimilar: ratio >= sensitivity.videoFrameSimilarityRatio,
            score: averageScore
        )
    }

    private static func alignedFrameComparisons(
        _ left: [VideoFrameSignature],
        _ right: [VideoFrameSignature],
        sensitivity: SimilaritySensitivity
    ) -> [ImageSimilarityComparison] {
        guard !left.isEmpty, !right.isEmpty else { return [] }
        let forward = bestFrameComparisons(from: left, to: right, sensitivity: sensitivity)
        let reverse = bestFrameComparisons(from: right, to: left, sensitivity: sensitivity)
        return forward + reverse
    }

    private static func bestFrameComparisons(
        from source: [VideoFrameSignature],
        to destination: [VideoFrameSignature],
        sensitivity: SimilaritySensitivity
    ) -> [ImageSimilarityComparison] {
        source.compactMap { sourceFrame in
            destination
                .filter { abs($0.sampleIndex - sourceFrame.sampleIndex) <= 1 }
                .map {
                    MediaSimilarityScoring.compareImages(
                        sourceFrame.signature,
                        $0.signature,
                        sensitivity: sensitivity
                    )
                }
                .max { $0.score < $1.score }
        }
    }

    private static func score(indices: [Int], pairScores: [PairKey: Int]) -> Int {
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
