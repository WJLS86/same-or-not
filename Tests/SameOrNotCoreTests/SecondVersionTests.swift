import AVFoundation
import CoreGraphics
import CoreVideo
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import SameOrNotCore

@Suite("第二版分析功能")
struct SecondVersionTests {
    @Test("三级灵敏度阈值依次放宽")
    func sensitivityThresholdsIncrease() {
        #expect(SimilaritySensitivity.strict.imageHammingThreshold < SimilaritySensitivity.standard.imageHammingThreshold)
        #expect(SimilaritySensitivity.standard.imageHammingThreshold < SimilaritySensitivity.loose.imageHammingThreshold)
        #expect(SimilaritySensitivity.strict.videoDurationTolerance < SimilaritySensitivity.standard.videoDurationTolerance)
        #expect(SimilaritySensitivity.standard.videoDurationTolerance < SimilaritySensitivity.loose.videoDurationTolerance)
        #expect(SimilaritySensitivity.strict.archiveOverlapThreshold > SimilaritySensitivity.standard.archiveOverlapThreshold)
        #expect(SimilaritySensitivity.standard.archiveOverlapThreshold > SimilaritySensitivity.loose.archiveOverlapThreshold)
    }

    @Test("相似媒体分组不会通过链式关系合并未直接相似的文件")
    func mediaClustersRequirePairwiseEvidence() {
        let clusters = MediaSimilarityScoring.clusters(
            from: [0, 1, 2],
            edges: [PairKey(0, 1), PairKey(1, 2)]
        )

        #expect(clusters == [[0, 1]])
    }

    @Test("缩放和重新编码的图片识别为相似")
    func resizedAndReencodedImagesAreSimilar() async throws {
        let folder = try makeTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }

        try writePatternImage(
            to: folder.appendingPathComponent("原图.png"),
            size: 96,
            type: UTType.png.identifier as CFString,
            quality: 1
        )
        try writePatternImage(
            to: folder.appendingPathComponent("压缩版.jpg"),
            size: 320,
            type: UTType.jpeg.identifier as CFString,
            quality: 0.55
        )

        let options = ScanOptions(
            enableSimilarImages: true,
            enableSimilarVideos: false,
            enableArchiveAnalysis: false,
            sensitivity: .standard
        )
        let result = try await DuplicateScanner().scan(
            roots: [folder],
            control: ScanControl(),
            options: options
        )

        #expect(result.groups.isEmpty)
        #expect(result.similarGroups.count == 1)
        #expect(result.similarGroups[0].kind == .image)
        #expect(result.similarGroups[0].files.count == 2)
        if case .image(let evidence) = result.similarGroups[0].evidence {
            #expect(evidence.count == 1)
            #expect(evidence[0].score > 0)
            #expect(evidence[0].hashEvidenceCount >= 2)
        } else {
            Issue.record("相似图片结果应包含可解释证据")
        }
    }

    @Test("结构明显不同的图片不会判为相似")
    func visuallyDifferentImagesAreRejected() async throws {
        let folder = try makeTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }

        try writePatternImage(
            to: folder.appendingPathComponent("普通图.png"),
            size: 160,
            type: UTType.png.identifier as CFString,
            quality: 1
        )
        try writeCheckerboardImage(
            to: folder.appendingPathComponent("棋盘图.jpg"),
            size: 160,
            type: UTType.jpeg.identifier as CFString,
            quality: 0.9
        )

        let result = try await DuplicateScanner().scan(
            roots: [folder],
            control: ScanControl(),
            options: ScanOptions(
                enableSimilarImages: true,
                enableSimilarVideos: false,
                enableArchiveAnalysis: false,
                sensitivity: .standard
            )
        )

        #expect(result.groups.isEmpty)
        #expect(result.similarGroups.isEmpty)
    }

    @Test("真实图片样本可评测三级灵敏度且不会误报无关图片")
    func imageBenchmarkEvaluatesEverySensitivity() async throws {
        let folder = try makeTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }

        let originalName = "原图.png"
        let reencodedName = "压缩版.jpg"
        let differentName = "无关图.jpg"
        try writePatternImage(
            to: folder.appendingPathComponent(originalName),
            size: 96,
            type: UTType.png.identifier as CFString,
            quality: 1
        )
        try writePatternImage(
            to: folder.appendingPathComponent(reencodedName),
            size: 320,
            type: UTType.jpeg.identifier as CFString,
            quality: 0.55
        )
        try writeCheckerboardImage(
            to: folder.appendingPathComponent(differentName),
            size: 160,
            type: UTType.jpeg.identifier as CFString,
            quality: 0.9
        )

        let groundTruth = SimilarityBenchmarkGroundTruth(
            expectedSimilar: [SimilarityBenchmarkPair(originalName, reencodedName)],
            expectedDifferent: [
                SimilarityBenchmarkPair(originalName, differentName),
                SimilarityBenchmarkPair(reencodedName, differentName)
            ]
        )
        var reports: [(SimilaritySensitivity, SimilarityBenchmarkReport)] = []

        for sensitivity in SimilaritySensitivity.allCases {
            let result = try await DuplicateScanner().scan(
                roots: [folder],
                control: ScanControl(),
                options: ScanOptions(
                    enableSimilarImages: true,
                    enableSimilarVideos: false,
                    enableArchiveAnalysis: false,
                    sensitivity: sensitivity
                )
            )
            let predicted = SimilarityBenchmarkEvaluator.predictedPairs(
                from: result.similarGroups,
                identity: { $0.url.lastPathComponent }
            )
            reports.append((
                sensitivity,
                SimilarityBenchmarkEvaluator.evaluate(
                    predictedPairs: predicted,
                    groundTruth: groundTruth
                )
            ))
        }

        let strict = reports.first { $0.0 == .strict }!.1
        let standard = reports.first { $0.0 == .standard }!.1
        let loose = reports.first { $0.0 == .loose }!.1
        #expect(reports.allSatisfy { $0.1.falsePositive == 0 })
        #expect(standard.recall == 1)
        #expect(loose.recall >= standard.recall)
        #expect(standard.recall >= strict.recall)
    }

    @Test("相似媒体忽略标识不受文件改名影响")
    func similarityMatchIdentifierSurvivesRename() async throws {
        let folder = try makeTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }

        let original = folder.appendingPathComponent("原图.png")
        let reencoded = folder.appendingPathComponent("压缩版.jpg")
        try writePatternImage(
            to: original,
            size: 96,
            type: UTType.png.identifier as CFString,
            quality: 1
        )
        try writePatternImage(
            to: reencoded,
            size: 320,
            type: UTType.jpeg.identifier as CFString,
            quality: 0.55
        )
        let options = ScanOptions(
            enableSimilarImages: true,
            enableSimilarVideos: false,
            enableArchiveAnalysis: false,
            sensitivity: .standard
        )
        let firstResult = try await DuplicateScanner().scan(
            roots: [folder],
            control: ScanControl(),
            options: options
        )
        let firstIdentifier = try #require(firstResult.similarGroups.first?.matchIdentifier)

        try FileManager.default.moveItem(
            at: original,
            to: folder.appendingPathComponent("已改名原图.png")
        )
        try FileManager.default.moveItem(
            at: reencoded,
            to: folder.appendingPathComponent("已改名压缩版.jpg")
        )
        let secondResult = try await DuplicateScanner().scan(
            roots: [folder],
            control: ScanControl(),
            options: options
        )

        #expect(secondResult.similarGroups.first?.matchIdentifier == firstIdentifier)
    }

    @Test("旧版媒体签名缓存会被识别为需要刷新")
    func legacyMediaSignaturesRequireRefresh() throws {
        let legacyImage = ImageSignature(rotationHashes: [0xFF], aspectRatio: 1)
        let imageData = try JSONEncoder().encode(legacyImage)
        let decodedImage = try JSONDecoder().decode(ImageSignature.self, from: imageData)
        #expect(!decodedImage.isCurrent)
        #expect(decodedImage.rotationHashes == [0xFF])

        let legacyVideo = VideoSignature(duration: 10, aspectRatio: 16.0 / 9.0, frameHashes: [[0xAA], [0xBB], [0xCC]])
        let videoData = try JSONEncoder().encode(legacyVideo)
        let decodedVideo = try JSONDecoder().decode(VideoSignature.self, from: videoData)
        #expect(!decodedVideo.isCurrent)
        #expect(decodedVideo.frameHashes == [[0xAA], [0xBB], [0xCC]])
    }

    @Test("视频签名保留原始采样槽位")
    func videoSignatureKeepsSampleSlots() throws {
        let image = ImageSignature(
            averageRotationHashes: [1],
            differenceRotationHashes: [2],
            perceptualRotationHashes: [3],
            colorHistogram: [4, 5, 6],
            lumaStandardDeviation: 20,
            aspectRatio: 16.0 / 9.0
        )
        let signature = VideoSignature(
            duration: 60,
            aspectRatio: 16.0 / 9.0,
            frames: [
                VideoFrameSignature(sampleIndex: 1, sampleFraction: 0.20, signature: image),
                VideoFrameSignature(sampleIndex: 4, sampleFraction: 0.50, signature: image),
                VideoFrameSignature(sampleIndex: 7, sampleFraction: 0.80, signature: image)
            ]
        )

        let decoded = try JSONDecoder().decode(
            VideoSignature.self,
            from: JSONEncoder().encode(signature)
        )

        #expect(decoded.isCurrent)
        #expect(decoded.frames.map(\.sampleIndex) == [1, 4, 7])
        #expect(decoded.frames.map(\.sampleFraction) == [0.20, 0.50, 0.80])
    }

    @Test("ZIP、TAR、TAR.GZ、7Z 内部条目可与外部文件交叉匹配")
    func archiveEntriesMatchEachOtherAndLooseFile() async throws {
        let parent = try makeTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: parent) }
        let source = parent.appendingPathComponent("archive-source", isDirectory: true)
        let scanRoot = parent.appendingPathComponent("scan-root", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: scanRoot, withIntermediateDirectories: true)

        let content = Data("压缩包内外完全相同".utf8)
        try content.write(to: source.appendingPathComponent("内部一.txt"))
        try content.write(to: source.appendingPathComponent("内部二.txt"))
        try content.write(to: scanRoot.appendingPathComponent("外部.txt"))
        let tarArchive = scanRoot.appendingPathComponent("样本.tar")
        try runProcess(
            "/usr/bin/bsdtar",
            arguments: ["-cf", tarArchive.path, "-C", source.path, "内部一.txt", "内部二.txt"]
        )
        let compressedTar = scanRoot.appendingPathComponent("样本.tar.gz")
        try runProcess(
            "/usr/bin/bsdtar",
            arguments: ["-czf", compressedTar.path, "-C", source.path, "内部一.txt", "内部二.txt"]
        )
        let zipArchive = scanRoot.appendingPathComponent("样本.zip")
        try runProcess(
            "/usr/bin/zip",
            arguments: ["-q", zipArchive.path, "内部一.txt", "内部二.txt"],
            currentDirectory: source
        )
        let sevenZipArchive = scanRoot.appendingPathComponent("样本.7z")
        try runProcess(
            "/usr/bin/bsdtar",
            arguments: ["-cf", sevenZipArchive.path, "--format", "7zip", "-C", source.path, "内部一.txt", "内部二.txt"]
        )

        let options = ScanOptions(
            enableSimilarImages: false,
            enableSimilarVideos: false,
            enableArchiveAnalysis: true
        )
        let result = try await DuplicateScanner().scan(
            roots: [scanRoot],
            control: ScanControl(),
            options: options
        )

        #expect(result.analyzedArchiveCount == 4)
        #expect(result.archiveGroups.count == 1)
        #expect(result.archiveGroups[0].files.filter { $0.kind == .archiveEntry }.count == 8)
        #expect(result.archiveGroups[0].files.filter { $0.kind == .regularFile }.count == 1)
        #expect(result.archiveGroups[0].files.filter { $0.kind == .archiveEntry }.allSatisfy { $0.archiveURL != nil })
    }

    @Test("压缩包条目上限包含被过滤条目")
    func archiveEntryLimitCountsFilteredEntries() async throws {
        let parent = try makeTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: parent) }
        let scanRoot = parent.appendingPathComponent("scan-root", isDirectory: true)
        try FileManager.default.createDirectory(at: scanRoot, withIntermediateDirectories: true)
        try makeZip(
            at: scanRoot.appendingPathComponent("过滤条目.zip"),
            sourceFolder: parent.appendingPathComponent("source"),
            entries: [
                ("cover.jpg", Data("封面".utf8)),
                ("preview.jpg", Data("预览".utf8))
            ]
        )

        let result = try await DuplicateScanner().scan(
            roots: [scanRoot],
            control: ScanControl(),
            options: ScanOptions(
                enableSimilarImages: false,
                enableSimilarVideos: false,
                enableArchiveAnalysis: true,
                archiveMaximumEntryCount: 1
            )
        )

        #expect(result.analyzedArchiveCount == 0)
        #expect(result.issues.contains {
            $0.path.hasSuffix("过滤条目.zip") && $0.message.contains("条目数量")
        })
    }

    @Test("只共享封面的压缩包不会判为重复")
    func archivesSharingOnlyCoverAreNotDuplicates() async throws {
        let parent = try makeTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: parent) }
        let scanRoot = parent.appendingPathComponent("scan-root", isDirectory: true)
        try FileManager.default.createDirectory(at: scanRoot, withIntermediateDirectories: true)

        let cover = Data("完全相同的封面".utf8)
        try makeZip(
            at: scanRoot.appendingPathComponent("章节一.zip"),
            sourceFolder: parent.appendingPathComponent("source-a"),
            entries: [
                ("cover.jpg", cover),
                ("01.jpg", Data("章节一页面一".utf8)),
                ("02.jpg", Data("章节一页面二".utf8)),
                ("03.jpg", Data("章节一页面三".utf8))
            ]
        )
        try makeZip(
            at: scanRoot.appendingPathComponent("章节二.zip"),
            sourceFolder: parent.appendingPathComponent("source-b"),
            entries: [
                ("cover.jpg", cover),
                ("11.jpg", Data("章节二页面一".utf8)),
                ("12.jpg", Data("章节二页面二".utf8)),
                ("13.jpg", Data("章节二页面三".utf8))
            ]
        )

        let result = try await DuplicateScanner().scan(
            roots: [scanRoot],
            control: ScanControl(),
            options: ScanOptions(
                enableSimilarImages: false,
                enableSimilarVideos: false,
                enableArchiveAnalysis: true,
                sensitivity: .standard
            )
        )

        #expect(result.analyzedArchiveCount == 2)
        #expect(result.archiveGroups.isEmpty)
    }

    @Test("标准模式接受重合八成且双抽样一致的压缩包")
    func standardArchiveOverlapAndSampling() async throws {
        let parent = try makeTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: parent) }
        let scanRoot = parent.appendingPathComponent("scan-root", isDirectory: true)
        try FileManager.default.createDirectory(at: scanRoot, withIntermediateDirectories: true)

        let cover = Data("相同封面".utf8)
        let common = (1...8).map { Data("共同页面-\($0)".utf8) }
        var firstEntries: [(String, Data)] = [("cover.jpg", cover)]
        var secondEntries: [(String, Data)] = [("封面.jpg", cover)]
        for index in common.indices {
            firstEntries.append((String(format: "%02d-a.jpg", index + 1), common[index]))
            secondEntries.append((String(format: "%02d-b.jpg", index + 1), common[index]))
        }
        firstEntries.append(("09-a.jpg", Data("第一包独有一".utf8)))
        firstEntries.append(("10-a.jpg", Data("第一包独有二".utf8)))
        secondEntries.append(("09-b.jpg", Data("第二包独有一".utf8)))
        secondEntries.append(("10-b.jpg", Data("第二包独有二".utf8)))

        try makeZip(
            at: scanRoot.appendingPathComponent("版本甲.zip"),
            sourceFolder: parent.appendingPathComponent("source-a"),
            entries: firstEntries
        )
        try makeZip(
            at: scanRoot.appendingPathComponent("版本乙.zip"),
            sourceFolder: parent.appendingPathComponent("source-b"),
            entries: secondEntries
        )

        let result = try await DuplicateScanner().scan(
            roots: [scanRoot],
            control: ScanControl(),
            options: ScanOptions(
                enableSimilarImages: false,
                enableSimilarVideos: false,
                enableArchiveAnalysis: true,
                sensitivity: .standard
            )
        )

        #expect(result.archiveGroups.count == 8)
        #expect(result.archiveGroups.allSatisfy { $0.files.count == 2 })
    }

    @Test("不同分辨率重新编码的视频识别为相似")
    func resizedVideosAreSimilar() async throws {
        let folder = try makeTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }

        try await writePatternVideo(
            to: folder.appendingPathComponent("小尺寸.mov"),
            width: 160,
            height: 90
        )
        try await writePatternVideo(
            to: folder.appendingPathComponent("大尺寸.mov"),
            width: 320,
            height: 180
        )

        let options = ScanOptions(
            enableSimilarImages: false,
            enableSimilarVideos: true,
            enableArchiveAnalysis: false,
            sensitivity: .standard
        )
        let result = try await DuplicateScanner().scan(
            roots: [folder],
            control: ScanControl(),
            options: options
        )

        #expect(result.groups.isEmpty)
        #expect(result.similarGroups.count == 1)
        #expect(result.similarGroups[0].kind == .video)
        #expect(result.similarGroups[0].files.count == 2)
        if case .video(let evidence) = result.similarGroups[0].evidence {
            #expect(evidence.count == 1)
            #expect(evidence[0].comparedFrameCount >= 3)
            #expect(evidence[0].matchedFrameCount >= 1)
            #expect(!evidence[0].matchedSampleIndices.isEmpty)
        } else {
            Issue.record("相似视频结果应包含关键帧证据")
        }
    }

    @Test("未修改文件在第二次扫描中复用缓存")
    func secondScanUsesCache() async throws {
        let folder = try makeTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data("缓存内容".utf8).write(to: folder.appendingPathComponent("一.txt"))
        try Data("缓存内容".utf8).write(to: folder.appendingPathComponent("二.txt"))
        let cache = ScanCache(fileURL: folder.appendingPathComponent("cache.json"))
        let options = ScanOptions(
            enableSimilarImages: false,
            enableSimilarVideos: false,
            enableArchiveAnalysis: false,
            excludedExtensions: ["json"]
        )

        _ = try await DuplicateScanner().scan(
            roots: [folder],
            control: ScanControl(),
            options: options,
            cache: cache
        )
        let second = try await DuplicateScanner().scan(
            roots: [folder],
            control: ScanControl(),
            options: options,
            cache: cache
        )

        #expect(second.groups.count == 1)
        #expect(second.cacheHits >= 4)
    }

    @Test("同一磁盘内改名后仍按 inode 复用缓存")
    func renamedFileUsesInodeCache() async throws {
        let parent = try makeTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: parent) }
        let folder = parent.appendingPathComponent("files", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let firstURL = folder.appendingPathComponent("一.txt")
        let renamedURL = folder.appendingPathComponent("一-已改名.txt")
        try Data("缓存内容".utf8).write(to: firstURL)
        try Data("缓存内容".utf8).write(to: folder.appendingPathComponent("二.txt"))
        let cache = ScanCache(fileURL: parent.appendingPathComponent("cache.json"))
        let options = ScanOptions(
            enableSimilarImages: false,
            enableSimilarVideos: false,
            enableArchiveAnalysis: false
        )

        _ = try await DuplicateScanner().scan(
            roots: [folder],
            control: ScanControl(),
            options: options,
            cache: cache
        )
        try FileManager.default.moveItem(at: firstURL, to: renamedURL)
        let second = try await DuplicateScanner().scan(
            roots: [folder],
            control: ScanControl(),
            options: options,
            cache: cache
        )

        #expect(second.groups.count == 1)
        #expect(second.cacheHits >= 4)
    }

    @Test("扩展名和路径排除规则生效")
    func exclusionRulesWork() async throws {
        let folder = try makeTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let excludedFolder = folder.appendingPathComponent("不要扫描", isDirectory: true)
        try FileManager.default.createDirectory(at: excludedFolder, withIntermediateDirectories: true)
        try Data("重复".utf8).write(to: folder.appendingPathComponent("一.tmp"))
        try Data("重复".utf8).write(to: folder.appendingPathComponent("二.tmp"))
        try Data("内容".utf8).write(to: excludedFolder.appendingPathComponent("隐藏.txt"))

        let options = ScanOptions(
            enableSimilarImages: false,
            enableSimilarVideos: false,
            enableArchiveAnalysis: false,
            excludedExtensions: ["tmp"],
            excludedPaths: [excludedFolder.path]
        )
        let result = try await DuplicateScanner().scan(
            roots: [folder],
            control: ScanControl(),
            options: options
        )

        #expect(result.totalFiles == 0)
        #expect(result.groups.isEmpty)
    }

    @Test("扫描历史仅保存在本地并可清除")
    func scanHistoryPersistsAndClears() async throws {
        let folder = try makeTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("history.json")
        let store = ScanHistoryStore(fileURL: file)
        let record = ScanHistoryRecord(
            roots: ["/测试"],
            totalFiles: 12,
            exactGroupCount: 2,
            similarGroupCount: 3,
            archiveGroupCount: 1,
            nominalReclaimableSize: 1024
        )

        try await store.append(record)
        #expect(await store.all().count == 1)
        let reloaded = ScanHistoryStore(fileURL: file)
        #expect(await reloaded.all().first?.totalFiles == 12)
        try await reloaded.clear()
        #expect(await reloaded.all().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    private func writePatternImage(
        to url: URL,
        size: Int,
        type: CFString,
        quality: Double
    ) throws {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: size,
            height: size,
            bitsPerComponent: 8,
            bytesPerRow: size * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { throw TestFixtureError.creationFailed }

        context.setFillColor(CGColor(gray: 0.95, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: size, height: size))
        context.setFillColor(CGColor(red: 0.1, green: 0.2, blue: 0.8, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: size / 2, height: size / 3))
        context.setFillColor(CGColor(red: 0.9, green: 0.2, blue: 0.1, alpha: 1))
        context.fill(CGRect(x: size / 2, y: size / 3, width: size / 2, height: size * 2 / 3))
        context.setFillColor(CGColor(gray: 0.1, alpha: 1))
        context.fillEllipse(in: CGRect(x: size / 4, y: size / 3, width: size / 3, height: size / 3))

        guard let image = context.makeImage(),
              let destination = CGImageDestinationCreateWithURL(url as CFURL, type, 1, nil) else {
            throw TestFixtureError.creationFailed
        }
        let properties: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: quality]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw TestFixtureError.creationFailed }
    }

    private func writeCheckerboardImage(
        to url: URL,
        size: Int,
        type: CFString,
        quality: Double
    ) throws {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: size,
            height: size,
            bitsPerComponent: 8,
            bytesPerRow: size * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { throw TestFixtureError.creationFailed }

        let cell = max(4, size / 8)
        for y in stride(from: 0, to: size, by: cell) {
            for x in stride(from: 0, to: size, by: cell) {
                let isDark = ((x / cell) + (y / cell)).isMultiple(of: 2)
                context.setFillColor(isDark ? CGColor(gray: 0.05, alpha: 1) : CGColor(gray: 0.92, alpha: 1))
                context.fill(CGRect(x: x, y: y, width: cell, height: cell))
            }
        }
        context.setFillColor(CGColor(red: 0.95, green: 0.15, blue: 0.1, alpha: 1))
        context.fill(CGRect(x: size / 3, y: size / 3, width: size / 3, height: size / 3))

        guard let image = context.makeImage(),
              let destination = CGImageDestinationCreateWithURL(url as CFURL, type, 1, nil) else {
            throw TestFixtureError.creationFailed
        }
        let properties: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: quality]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw TestFixtureError.creationFailed }
    }

    private func writePatternVideo(to url: URL, width: Int, height: Int) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: width,
                AVVideoHeightKey: height,
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: width * height * 4
                ]
            ]
        )
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height
            ]
        )
        guard writer.canAdd(input) else { throw TestFixtureError.creationFailed }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? TestFixtureError.creationFailed }
        writer.startSession(atSourceTime: .zero)

        for frame in 0..<30 {
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(nanoseconds: 2_000_000)
            }
            let pixelBuffer = try makePixelBuffer(width: width, height: height, frame: frame)
            let time = CMTime(value: CMTimeValue(frame), timescale: 10)
            guard adaptor.append(pixelBuffer, withPresentationTime: time) else {
                throw writer.error ?? TestFixtureError.creationFailed
            }
        }

        input.markAsFinished()
        await withCheckedContinuation { continuation in
            writer.finishWriting { continuation.resume() }
        }
        guard writer.status == .completed else { throw writer.error ?? TestFixtureError.creationFailed }
    }

    private func makePixelBuffer(width: Int, height: Int, frame: Int) throws -> CVPixelBuffer {
        var optionalBuffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_32BGRA,
            nil,
            &optionalBuffer
        )
        guard status == kCVReturnSuccess, let buffer = optionalBuffer else {
            throw TestFixtureError.creationFailed
        }

        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let baseAddress = CVPixelBufferGetBaseAddress(buffer) else {
            throw TestFixtureError.creationFailed
        }
        let bytesPerRow = CVPixelBufferGetBytesPerRow(buffer)

        for y in 0..<height {
            let row = baseAddress.advanced(by: y * bytesPerRow).assumingMemoryBound(to: UInt8.self)
            for x in 0..<width {
                let offset = x * 4
                let inMovingBar = abs(x - ((frame * width / 30) % width)) < max(2, width / 20)
                let upperLeft = x < width / 2 && y < height / 2
                row[offset] = inMovingBar ? 30 : (upperLeft ? 220 : 50)
                row[offset + 1] = inMovingBar ? 240 : (upperLeft ? 80 : 190)
                row[offset + 2] = inMovingBar ? 240 : (upperLeft ? 40 : 230)
                row[offset + 3] = 255
            }
        }
        return buffer
    }

    private func runProcess(_ path: String, arguments: [String], currentDirectory: URL? = nil) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.currentDirectoryURL = currentDirectory
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        if process.terminationStatus != 0 { throw TestFixtureError.processFailed }
    }

    private func makeZip(
        at archive: URL,
        sourceFolder: URL,
        entries: [(String, Data)]
    ) throws {
        try FileManager.default.createDirectory(at: sourceFolder, withIntermediateDirectories: true)
        for (name, data) in entries {
            try data.write(to: sourceFolder.appendingPathComponent(name))
        }
        try runProcess(
            "/usr/bin/zip",
            arguments: ["-q", archive.path] + entries.map(\.0),
            currentDirectory: sourceFolder
        )
    }

    private func makeTemporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("SameOrNotV2Tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }
}

private enum TestFixtureError: Error {
    case creationFailed
    case processFailed
}
