import Foundation

public enum SimilaritySensitivity: String, CaseIterable, Codable, Sendable {
    case strict = "严格"
    case standard = "标准"
    case loose = "宽松"

    var imageHammingThreshold: Int {
        switch self {
        case .strict: return 4
        case .standard: return 8
        case .loose: return 14
        }
    }

    var imageAspectTolerance: Double {
        switch self {
        case .strict: return 0.035
        case .standard: return 0.08
        case .loose: return 0.16
        }
    }

    var videoDurationTolerance: Double {
        switch self {
        case .strict: return 0.015
        case .standard: return 0.04
        case .loose: return 0.10
        }
    }

    var archiveOverlapThreshold: Double {
        switch self {
        case .strict: return 1.0
        case .standard: return 0.8
        case .loose: return 0.5
        }
    }

    var archiveMinimumMatchCount: Int {
        switch self {
        case .strict: return 1
        case .standard: return 2
        case .loose: return 1
        }
    }
}

public enum KeepRule: String, CaseIterable, Codable, Sendable {
    case shortestPath = "路径最短"
    case newest = "修改时间最新"
    case oldest = "修改时间最早"
    case preferredFolder = "优先指定文件夹"
}

public enum PerformanceMode: String, CaseIterable, Codable, Sendable {
    case energySaver = "节能"
    case balanced = "平衡"
    case maximum = "极速"

    var baseDelayNanoseconds: UInt64 {
        switch self {
        case .energySaver: return 5_000_000
        case .balanced, .maximum: return 0
        }
    }

}

public struct ScanOptions: Codable, Equatable, Sendable {
    public var enableSimilarImages: Bool
    public var enableSimilarVideos: Bool
    public var enableArchiveAnalysis: Bool
    public var sensitivity: SimilaritySensitivity
    public var performanceMode: PerformanceMode
    public var minimumFileSize: Int64
    public var maximumFileSize: Int64?
    public var includeHiddenFiles: Bool
    public var excludedExtensions: [String]
    public var excludedPaths: [String]
    public var archiveMaximumEntrySize: Int64
    public var archiveMaximumTotalSize: Int64
    public var archiveMaximumEntryCount: Int
    public var ignoreArchiveJunkEntries: Bool
    public var ignoreArchiveWeakEvidenceEntries: Bool
    public var storageMediumOverrides: [String: StorageMediumType]

    public init(
        enableSimilarImages: Bool = true,
        enableSimilarVideos: Bool = true,
        enableArchiveAnalysis: Bool = true,
        sensitivity: SimilaritySensitivity = .standard,
        performanceMode: PerformanceMode = .balanced,
        minimumFileSize: Int64 = 0,
        maximumFileSize: Int64? = nil,
        includeHiddenFiles: Bool = false,
        excludedExtensions: [String] = [],
        excludedPaths: [String] = [],
        archiveMaximumEntrySize: Int64 = 5 * 1_024 * 1_024 * 1_024,
        archiveMaximumTotalSize: Int64 = 20 * 1_024 * 1_024 * 1_024,
        archiveMaximumEntryCount: Int = 100_000,
        ignoreArchiveJunkEntries: Bool = true,
        ignoreArchiveWeakEvidenceEntries: Bool = true,
        storageMediumOverrides: [String: StorageMediumType] = [:]
    ) {
        self.enableSimilarImages = enableSimilarImages
        self.enableSimilarVideos = enableSimilarVideos
        self.enableArchiveAnalysis = enableArchiveAnalysis
        self.sensitivity = sensitivity
        self.performanceMode = performanceMode
        self.minimumFileSize = minimumFileSize
        self.maximumFileSize = maximumFileSize
        self.includeHiddenFiles = includeHiddenFiles
        self.excludedExtensions = excludedExtensions
        self.excludedPaths = excludedPaths
        self.archiveMaximumEntrySize = archiveMaximumEntrySize
        self.archiveMaximumTotalSize = archiveMaximumTotalSize
        self.archiveMaximumEntryCount = archiveMaximumEntryCount
        self.ignoreArchiveJunkEntries = ignoreArchiveJunkEntries
        self.ignoreArchiveWeakEvidenceEntries = ignoreArchiveWeakEvidenceEntries
        self.storageMediumOverrides = storageMediumOverrides
    }

    private enum CodingKeys: String, CodingKey {
        case enableSimilarImages
        case enableSimilarVideos
        case enableArchiveAnalysis
        case sensitivity
        case performanceMode
        case minimumFileSize
        case maximumFileSize
        case includeHiddenFiles
        case excludedExtensions
        case excludedPaths
        case archiveMaximumEntrySize
        case archiveMaximumTotalSize
        case archiveMaximumEntryCount
        case ignoreArchiveJunkEntries
        case ignoreArchiveWeakEvidenceEntries
        case storageMediumOverrides
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            enableSimilarImages: try values.decodeIfPresent(Bool.self, forKey: .enableSimilarImages) ?? true,
            enableSimilarVideos: try values.decodeIfPresent(Bool.self, forKey: .enableSimilarVideos) ?? true,
            enableArchiveAnalysis: try values.decodeIfPresent(Bool.self, forKey: .enableArchiveAnalysis) ?? true,
            sensitivity: try values.decodeIfPresent(SimilaritySensitivity.self, forKey: .sensitivity) ?? .standard,
            performanceMode: try values.decodeIfPresent(PerformanceMode.self, forKey: .performanceMode) ?? .balanced,
            minimumFileSize: try values.decodeIfPresent(Int64.self, forKey: .minimumFileSize) ?? 0,
            maximumFileSize: try values.decodeIfPresent(Int64.self, forKey: .maximumFileSize),
            includeHiddenFiles: try values.decodeIfPresent(Bool.self, forKey: .includeHiddenFiles) ?? false,
            excludedExtensions: try values.decodeIfPresent([String].self, forKey: .excludedExtensions) ?? [],
            excludedPaths: try values.decodeIfPresent([String].self, forKey: .excludedPaths) ?? [],
            archiveMaximumEntrySize: try values.decodeIfPresent(Int64.self, forKey: .archiveMaximumEntrySize) ?? 5 * 1_024 * 1_024 * 1_024,
            archiveMaximumTotalSize: try values.decodeIfPresent(Int64.self, forKey: .archiveMaximumTotalSize) ?? 20 * 1_024 * 1_024 * 1_024,
            archiveMaximumEntryCount: try values.decodeIfPresent(Int.self, forKey: .archiveMaximumEntryCount) ?? 100_000,
            ignoreArchiveJunkEntries: try values.decodeIfPresent(Bool.self, forKey: .ignoreArchiveJunkEntries) ?? true,
            ignoreArchiveWeakEvidenceEntries: try values.decodeIfPresent(Bool.self, forKey: .ignoreArchiveWeakEvidenceEntries) ?? true,
            storageMediumOverrides: try values.decodeIfPresent([String: StorageMediumType].self, forKey: .storageMediumOverrides) ?? [:]
        )
    }
}

public enum SimilarMediaKind: String, Codable, Sendable {
    case image = "相似图片"
    case video = "相似视频"
}

public struct ImageSimilarityPairEvidence: Hashable, Sendable {
    public let referenceFileID: String
    public let candidateFileID: String
    public let score: Int
    public let averageHashDistance: Int
    public let differenceHashDistance: Int
    public let perceptualHashDistance: Int
    public let colorDistance: Double
    public let hashEvidenceCount: Int
    public let referenceAspectRatio: Double
    public let candidateAspectRatio: Double

    public init(
        referenceFileID: String,
        candidateFileID: String,
        score: Int,
        averageHashDistance: Int,
        differenceHashDistance: Int,
        perceptualHashDistance: Int,
        colorDistance: Double,
        hashEvidenceCount: Int,
        referenceAspectRatio: Double,
        candidateAspectRatio: Double
    ) {
        self.referenceFileID = referenceFileID
        self.candidateFileID = candidateFileID
        self.score = score
        self.averageHashDistance = averageHashDistance
        self.differenceHashDistance = differenceHashDistance
        self.perceptualHashDistance = perceptualHashDistance
        self.colorDistance = colorDistance
        self.hashEvidenceCount = hashEvidenceCount
        self.referenceAspectRatio = referenceAspectRatio
        self.candidateAspectRatio = candidateAspectRatio
    }
}

public struct VideoSimilarityPairEvidence: Hashable, Sendable {
    public let referenceFileID: String
    public let candidateFileID: String
    public let score: Int
    public let matchedFrameCount: Int
    public let comparedFrameCount: Int
    public let comparedSampleIndices: [Int]
    public let matchedSampleIndices: [Int]
    public let referenceDuration: Double
    public let candidateDuration: Double
    public let referenceAspectRatio: Double
    public let candidateAspectRatio: Double

    public init(
        referenceFileID: String,
        candidateFileID: String,
        score: Int,
        matchedFrameCount: Int,
        comparedFrameCount: Int,
        comparedSampleIndices: [Int],
        matchedSampleIndices: [Int],
        referenceDuration: Double,
        candidateDuration: Double,
        referenceAspectRatio: Double,
        candidateAspectRatio: Double
    ) {
        self.referenceFileID = referenceFileID
        self.candidateFileID = candidateFileID
        self.score = score
        self.matchedFrameCount = matchedFrameCount
        self.comparedFrameCount = comparedFrameCount
        self.comparedSampleIndices = comparedSampleIndices
        self.matchedSampleIndices = matchedSampleIndices
        self.referenceDuration = referenceDuration
        self.candidateDuration = candidateDuration
        self.referenceAspectRatio = referenceAspectRatio
        self.candidateAspectRatio = candidateAspectRatio
    }
}

public enum SimilarityGroupEvidence: Hashable, Sendable {
    case image([ImageSimilarityPairEvidence])
    case video([VideoSimilarityPairEvidence])
}

public struct SimilarFileGroup: Identifiable, Hashable, Sendable {
    public let id: String
    public let matchIdentifier: String
    public let kind: SimilarMediaKind
    public let files: [ScannedFile]
    public let similarityScore: Int
    public let evidence: SimilarityGroupEvidence?

    public init(
        id: String,
        matchIdentifier: String? = nil,
        kind: SimilarMediaKind,
        files: [ScannedFile],
        similarityScore: Int,
        evidence: SimilarityGroupEvidence? = nil
    ) {
        self.id = id
        self.matchIdentifier = matchIdentifier ?? id
        self.kind = kind
        self.files = files
        self.similarityScore = similarityScore
        self.evidence = evidence
    }
}

public struct SimilarFolderMember: Identifiable, Hashable, Sendable {
    public let id: String
    public let url: URL
    public let name: String
    public let fileCount: Int
    public let totalSize: Int64
    public let fileSystemIdentifier: String

    public init(
        url: URL,
        fileCount: Int,
        totalSize: Int64,
        fileSystemIdentifier: String? = nil
    ) {
        self.id = url.standardizedFileURL.path
        self.url = url.standardizedFileURL
        self.name = url.lastPathComponent.isEmpty ? url.path : url.lastPathComponent
        self.fileCount = fileCount
        self.totalSize = totalSize
        self.fileSystemIdentifier = fileSystemIdentifier ?? "path:\(url.standardizedFileURL.path)"
    }
}

public struct SimilarFolderGroup: Identifiable, Hashable, Sendable {
    public let id: String
    public let matchIdentifier: String
    public let normalizedName: String
    public let members: [SimilarFolderMember]
    public let similarityScore: Int

    public init(
        id: String,
        matchIdentifier: String? = nil,
        normalizedName: String,
        members: [SimilarFolderMember],
        similarityScore: Int
    ) {
        self.id = id
        self.matchIdentifier = matchIdentifier ?? id
        self.normalizedName = normalizedName
        self.members = members
        self.similarityScore = similarityScore
    }
}

public struct ImageSignature: Codable, Hashable, Sendable {
    public static let currentVersion = 2

    public let version: Int
    public let averageRotationHashes: [UInt64]
    public let differenceRotationHashes: [UInt64]
    public let perceptualRotationHashes: [UInt64]
    public let colorHistogram: [UInt8]
    public let lumaStandardDeviation: Double
    public let aspectRatio: Double

    public var rotationHashes: [UInt64] { averageRotationHashes }

    var isCurrent: Bool {
        version >= Self.currentVersion &&
            !averageRotationHashes.isEmpty &&
            !differenceRotationHashes.isEmpty &&
            !perceptualRotationHashes.isEmpty &&
            !colorHistogram.isEmpty
    }

    public init(rotationHashes: [UInt64], aspectRatio: Double) {
        self.version = 1
        self.averageRotationHashes = rotationHashes
        self.differenceRotationHashes = []
        self.perceptualRotationHashes = []
        self.colorHistogram = []
        self.lumaStandardDeviation = 0
        self.aspectRatio = aspectRatio
    }

    public init(
        averageRotationHashes: [UInt64],
        differenceRotationHashes: [UInt64],
        perceptualRotationHashes: [UInt64],
        colorHistogram: [UInt8],
        lumaStandardDeviation: Double,
        aspectRatio: Double,
        version: Int = ImageSignature.currentVersion
    ) {
        self.version = version
        self.averageRotationHashes = averageRotationHashes
        self.differenceRotationHashes = differenceRotationHashes
        self.perceptualRotationHashes = perceptualRotationHashes
        self.colorHistogram = colorHistogram
        self.lumaStandardDeviation = lumaStandardDeviation
        self.aspectRatio = aspectRatio
    }

    private enum CodingKeys: String, CodingKey {
        case version
        case averageRotationHashes
        case differenceRotationHashes
        case perceptualRotationHashes
        case colorHistogram
        case lumaStandardDeviation
        case aspectRatio
        case rotationHashes
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let averageHashes = try values.decodeIfPresent([UInt64].self, forKey: .averageRotationHashes)
            ?? values.decodeIfPresent([UInt64].self, forKey: .rotationHashes)
            ?? []
        self.version = try values.decodeIfPresent(Int.self, forKey: .version) ?? 1
        self.averageRotationHashes = averageHashes
        self.differenceRotationHashes = try values.decodeIfPresent([UInt64].self, forKey: .differenceRotationHashes) ?? []
        self.perceptualRotationHashes = try values.decodeIfPresent([UInt64].self, forKey: .perceptualRotationHashes) ?? []
        self.colorHistogram = try values.decodeIfPresent([UInt8].self, forKey: .colorHistogram) ?? []
        self.lumaStandardDeviation = try values.decodeIfPresent(Double.self, forKey: .lumaStandardDeviation) ?? 0
        self.aspectRatio = try values.decodeIfPresent(Double.self, forKey: .aspectRatio) ?? 1
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(version, forKey: .version)
        try values.encode(averageRotationHashes, forKey: .averageRotationHashes)
        try values.encode(differenceRotationHashes, forKey: .differenceRotationHashes)
        try values.encode(perceptualRotationHashes, forKey: .perceptualRotationHashes)
        try values.encode(colorHistogram, forKey: .colorHistogram)
        try values.encode(lumaStandardDeviation, forKey: .lumaStandardDeviation)
        try values.encode(aspectRatio, forKey: .aspectRatio)
    }
}

public struct VideoFrameSignature: Codable, Hashable, Sendable {
    public let sampleIndex: Int
    public let sampleFraction: Double
    public let signature: ImageSignature

    public init(sampleIndex: Int, sampleFraction: Double, signature: ImageSignature) {
        self.sampleIndex = sampleIndex
        self.sampleFraction = sampleFraction
        self.signature = signature
    }
}

public struct VideoSignature: Codable, Hashable, Sendable {
    public static let currentVersion = 3

    public let version: Int
    public let duration: Double
    public let aspectRatio: Double
    public let frames: [VideoFrameSignature]

    public var frameSignatures: [ImageSignature] { frames.map(\.signature) }
    public var frameHashes: [[UInt64]] { frameSignatures.map(\.averageRotationHashes) }

    var isCurrent: Bool {
        version >= Self.currentVersion &&
            frames.count >= 3 &&
            Set(frames.map(\.sampleIndex)).count == frames.count &&
            frames.allSatisfy { $0.sampleIndex >= 0 && $0.signature.isCurrent }
    }

    public init(duration: Double, aspectRatio: Double, frameHashes: [[UInt64]]) {
        self.version = 1
        self.duration = duration
        self.aspectRatio = aspectRatio
        self.frames = frameHashes.enumerated().map { index, hashes in
            VideoFrameSignature(
                sampleIndex: index,
                sampleFraction: 0,
                signature: ImageSignature(rotationHashes: hashes, aspectRatio: aspectRatio)
            )
        }
    }

    public init(
        duration: Double,
        aspectRatio: Double,
        frames: [VideoFrameSignature],
        version: Int = VideoSignature.currentVersion
    ) {
        self.version = version
        self.duration = duration
        self.aspectRatio = aspectRatio
        self.frames = frames
    }

    public init(
        duration: Double,
        aspectRatio: Double,
        frameSignatures: [ImageSignature],
        version: Int = VideoSignature.currentVersion
    ) {
        let denominator = max(1, frameSignatures.count - 1)
        self.init(
            duration: duration,
            aspectRatio: aspectRatio,
            frames: frameSignatures.enumerated().map { index, signature in
                VideoFrameSignature(
                    sampleIndex: index,
                    sampleFraction: Double(index) / Double(denominator),
                    signature: signature
                )
            },
            version: version
        )
    }

    private enum CodingKeys: String, CodingKey {
        case version
        case duration
        case aspectRatio
        case frames
        case frameSignatures
        case frameHashes
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.version = try values.decodeIfPresent(Int.self, forKey: .version) ?? 1
        self.duration = try values.decodeIfPresent(Double.self, forKey: .duration) ?? 0
        let decodedAspectRatio = try values.decodeIfPresent(Double.self, forKey: .aspectRatio) ?? 1
        self.aspectRatio = decodedAspectRatio
        if let frames = try values.decodeIfPresent([VideoFrameSignature].self, forKey: .frames) {
            self.frames = frames
        } else if let signatures = try values.decodeIfPresent([ImageSignature].self, forKey: .frameSignatures) {
            self.frames = signatures.enumerated().map { index, signature in
                VideoFrameSignature(sampleIndex: index, sampleFraction: 0, signature: signature)
            }
        } else {
            let frameHashes = try values.decodeIfPresent([[UInt64]].self, forKey: .frameHashes) ?? []
            self.frames = frameHashes.enumerated().map { index, hashes in
                VideoFrameSignature(
                    sampleIndex: index,
                    sampleFraction: 0,
                    signature: ImageSignature(rotationHashes: hashes, aspectRatio: decodedAspectRatio)
                )
            }
        }
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(version, forKey: .version)
        try values.encode(duration, forKey: .duration)
        try values.encode(aspectRatio, forKey: .aspectRatio)
        try values.encode(frames, forKey: .frames)
    }
}

public struct ArchiveEntrySignature: Codable, Hashable, Sendable {
    public let path: String
    public let size: Int64
    public let contentHash: String
    public let ordinal: Int

    public init(path: String, size: Int64, contentHash: String, ordinal: Int = 0) {
        self.path = path
        self.size = size
        self.contentHash = contentHash
        self.ordinal = ordinal
    }
}

public enum ArchiveContentKind: String, Hashable, Sendable {
    case regularFile
    case archiveEntry
}

public struct ArchiveContentItem: Identifiable, Hashable, Sendable {
    public let id: String
    public let kind: ArchiveContentKind
    public let name: String
    public let location: String
    public let size: Int64
    public let contentHash: String
    public let fileURL: URL?
    public let archiveURL: URL?

    public init(
        id: String,
        kind: ArchiveContentKind,
        name: String,
        location: String,
        size: Int64,
        contentHash: String,
        fileURL: URL?,
        archiveURL: URL? = nil
    ) {
        self.id = id
        self.kind = kind
        self.name = name
        self.location = location
        self.size = size
        self.contentHash = contentHash
        self.fileURL = fileURL
        self.archiveURL = archiveURL
    }
}

public struct ArchiveDuplicateGroup: Identifiable, Hashable, Sendable {
    public let id: String
    public let files: [ArchiveContentItem]

    public var fileSize: Int64 { files.first?.size ?? 0 }

    public init(id: String, files: [ArchiveContentItem]) {
        self.id = id
        self.files = files
    }
}

public struct ScanHistoryRecord: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public let date: Date
    public let roots: [String]
    public let totalFiles: Int
    public let exactGroupCount: Int
    public let similarGroupCount: Int
    public let archiveGroupCount: Int
    public let nominalReclaimableSize: Int64

    public init(
        id: UUID = UUID(),
        date: Date = Date(),
        roots: [String],
        totalFiles: Int,
        exactGroupCount: Int,
        similarGroupCount: Int,
        archiveGroupCount: Int,
        nominalReclaimableSize: Int64
    ) {
        self.id = id
        self.date = date
        self.roots = roots
        self.totalFiles = totalFiles
        self.exactGroupCount = exactGroupCount
        self.similarGroupCount = similarGroupCount
        self.archiveGroupCount = archiveGroupCount
        self.nominalReclaimableSize = nominalReclaimableSize
    }
}
