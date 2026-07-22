import Foundation

public enum FileCategory: String, CaseIterable, Codable, Sendable {
    case image = "图片"
    case video = "视频"
    case audio = "音频"
    case archive = "压缩包"
    case document = "文档"
    case other = "其他"

    public static func infer(from url: URL) -> FileCategory {
        let ext = url.pathExtension.lowercased()

        if imageExtensions.contains(ext) { return .image }
        if videoExtensions.contains(ext) { return .video }
        if audioExtensions.contains(ext) { return .audio }
        if archiveExtensions.contains(ext) { return .archive }
        if documentExtensions.contains(ext) { return .document }
        return .other
    }

    private static let imageExtensions: Set<String> = [
        "jpg", "jpeg", "png", "heic", "heif", "gif", "webp", "tif", "tiff",
        "bmp", "raw", "dng", "cr2", "cr3", "nef", "arw", "orf", "rw2", "svg"
    ]

    private static let videoExtensions: Set<String> = [
        "mp4", "mov", "mkv", "avi", "m4v", "wmv", "flv", "webm", "mpeg", "mpg", "mts", "m2ts"
    ]

    private static let audioExtensions: Set<String> = [
        "mp3", "aac", "wav", "flac", "m4a", "aiff", "aif", "ogg", "opus", "wma", "ape"
    ]

    private static let archiveExtensions: Set<String> = [
        "zip", "rar", "7z", "tar", "gz", "gzip", "bz2", "xz", "tgz", "tbz", "dmg", "iso"
    ]

    private static let documentExtensions: Set<String> = [
        "pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "txt", "rtf", "md", "pages", "numbers", "key"
    ]
}

public enum StorageDeviceKind: String, Codable, Hashable, Sendable {
    case internalDrive
    case externalOrRemovable
    case network
    case unknown
}

public enum StorageMediumType: String, CaseIterable, Codable, Hashable, Sendable {
    case solidState
    case rotational
    case unknown

    public var displayName: String {
        switch self {
        case .solidState: return "SSD 固态硬盘"
        case .rotational: return "机械硬盘"
        case .unknown: return "介质未识别"
        }
    }
}

public struct StorageDeviceProfile: Codable, Hashable, Sendable {
    public let identifier: String
    public let kind: StorageDeviceKind
    public let displayName: String
    public let mediumType: StorageMediumType

    public init(
        identifier: String,
        kind: StorageDeviceKind,
        displayName: String,
        mediumType: StorageMediumType = .unknown
    ) {
        self.identifier = identifier
        self.kind = kind
        self.displayName = displayName
        self.mediumType = mediumType
    }

    public static func unknown(for url: URL, fileSystemIdentifier: String) -> StorageDeviceProfile {
        let volumeComponent: String
        if url.path.hasPrefix("/Volumes/") {
            volumeComponent = url.pathComponents.dropFirst(2).first ?? "外部位置"
        } else {
            volumeComponent = "/"
        }
        let device = fileSystemIdentifier.hasPrefix("path:")
            ? "path:\(volumeComponent)"
            : "device:\(fileSystemIdentifier.split(separator: ":").first.map(String.init) ?? fileSystemIdentifier)"
        return StorageDeviceProfile(
            identifier: device,
            kind: .unknown,
            displayName: volumeComponent,
            mediumType: .unknown
        )
    }

    private enum CodingKeys: String, CodingKey {
        case identifier
        case kind
        case displayName
        case mediumType
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            identifier: try values.decode(String.self, forKey: .identifier),
            kind: try values.decode(StorageDeviceKind.self, forKey: .kind),
            displayName: try values.decode(String.self, forKey: .displayName),
            mediumType: try values.decodeIfPresent(StorageMediumType.self, forKey: .mediumType) ?? .unknown
        )
    }
}

public struct ScannedFile: Identifiable, Hashable, Sendable {
    public let url: URL
    public let size: Int64
    public let allocatedSize: Int64?
    public let modificationDate: Date?
    public let category: FileCategory
    public let fileSystemIdentifier: String
    public let storageDevice: StorageDeviceProfile

    public var id: String { url.path }
    public var name: String { url.lastPathComponent }

    public init(
        url: URL,
        size: Int64,
        allocatedSize: Int64?,
        modificationDate: Date?,
        category: FileCategory,
        fileSystemIdentifier: String,
        storageDevice: StorageDeviceProfile? = nil
    ) {
        self.url = url
        self.size = size
        self.allocatedSize = allocatedSize
        self.modificationDate = modificationDate
        self.category = category
        self.fileSystemIdentifier = fileSystemIdentifier
        self.storageDevice = storageDevice ?? .unknown(for: url, fileSystemIdentifier: fileSystemIdentifier)
    }
}

public struct DuplicateGroup: Identifiable, Hashable, Sendable {
    public let id: String
    public let contentHash: String
    public let files: [ScannedFile]

    public var fileSize: Int64 { files.first?.size ?? 0 }
    public var nominalReclaimableSize: Int64 {
        guard files.count > 1 else { return 0 }
        return fileSize * Int64(files.count - 1)
    }

    public init(id: String, contentHash: String, files: [ScannedFile]) {
        self.id = id
        self.contentHash = contentHash
        self.files = files
    }
}

public struct ScanIssue: Identifiable, Hashable, Sendable {
    public let id = UUID()
    public let path: String
    public let message: String

    public init(path: String, message: String) {
        self.path = path
        self.message = message
    }
}

public struct ScanResult: Sendable {
    public let groups: [DuplicateGroup]
    public let similarGroups: [SimilarFileGroup]
    public let similarFolderGroups: [SimilarFolderGroup]
    public let archiveGroups: [ArchiveDuplicateGroup]
    public let totalFiles: Int
    public let candidateFiles: Int
    public let analyzedArchiveCount: Int
    public let cacheHits: Int
    public let issues: [ScanIssue]

    public var duplicateFileCount: Int {
        groups.reduce(0) { $0 + max(0, $1.files.count - 1) }
    }

    public var nominalReclaimableSize: Int64 {
        groups.reduce(0) { $0 + $1.nominalReclaimableSize }
    }

    public init(
        groups: [DuplicateGroup],
        similarGroups: [SimilarFileGroup] = [],
        similarFolderGroups: [SimilarFolderGroup] = [],
        archiveGroups: [ArchiveDuplicateGroup] = [],
        totalFiles: Int,
        candidateFiles: Int,
        analyzedArchiveCount: Int = 0,
        cacheHits: Int = 0,
        issues: [ScanIssue]
    ) {
        self.groups = groups
        self.similarGroups = similarGroups
        self.similarFolderGroups = similarFolderGroups
        self.archiveGroups = archiveGroups
        self.totalFiles = totalFiles
        self.candidateFiles = candidateFiles
        self.analyzedArchiveCount = analyzedArchiveCount
        self.cacheHits = cacheHits
        self.issues = issues
    }
}

public enum FolderComparisonItemKind: String, Hashable, Sendable {
    case file = "文件"
    case folder = "文件夹"
}

public struct FolderComparisonMember: Identifiable, Hashable, Sendable {
    public let id: String
    public let kind: FolderComparisonItemKind
    public let url: URL
    public let rootURL: URL
    public let relativePath: String
    public let size: Int64
    public let fileCount: Int
    public let folderCount: Int
    public let modificationDate: Date?

    public var name: String {
        url.lastPathComponent.isEmpty ? url.path : url.lastPathComponent
    }

    public init(
        id: String,
        kind: FolderComparisonItemKind,
        url: URL,
        rootURL: URL,
        relativePath: String,
        size: Int64,
        fileCount: Int,
        folderCount: Int,
        modificationDate: Date?
    ) {
        self.id = id
        self.kind = kind
        self.url = url
        self.rootURL = rootURL
        self.relativePath = relativePath
        self.size = size
        self.fileCount = fileCount
        self.folderCount = folderCount
        self.modificationDate = modificationDate
    }
}

public struct FolderComparisonGroup: Identifiable, Hashable, Sendable {
    public let id: String
    public let kind: FolderComparisonItemKind
    public let contentSignature: String
    public let members: [FolderComparisonMember]

    public var itemSize: Int64 { members.first?.size ?? 0 }

    public var nominalReclaimableSize: Int64 {
        guard members.count > 1 else { return 0 }
        return itemSize * Int64(members.count - 1)
    }

    public init(
        id: String,
        kind: FolderComparisonItemKind,
        contentSignature: String,
        members: [FolderComparisonMember]
    ) {
        self.id = id
        self.kind = kind
        self.contentSignature = contentSignature
        self.members = members
    }
}

public struct FolderComparisonResult: Sendable {
    public let fileGroups: [FolderComparisonGroup]
    public let folderGroups: [FolderComparisonGroup]
    public let totalFiles: Int
    public let totalFolders: Int
    public let comparedRoots: [URL]
    public let cacheHits: Int
    public let issues: [ScanIssue]

    public var duplicateFileCount: Int {
        fileGroups.reduce(0) { $0 + max(0, $1.members.count - 1) }
    }

    public var duplicateFolderCount: Int {
        folderGroups.reduce(0) { $0 + max(0, $1.members.count - 1) }
    }

    public var nominalReclaimableSize: Int64 {
        fileGroups.reduce(0) { $0 + $1.nominalReclaimableSize }
            + folderGroups.reduce(0) { $0 + $1.nominalReclaimableSize }
    }

    public init(
        fileGroups: [FolderComparisonGroup],
        folderGroups: [FolderComparisonGroup],
        totalFiles: Int,
        totalFolders: Int,
        comparedRoots: [URL],
        cacheHits: Int = 0,
        issues: [ScanIssue]
    ) {
        self.fileGroups = fileGroups
        self.folderGroups = folderGroups
        self.totalFiles = totalFiles
        self.totalFolders = totalFolders
        self.comparedRoots = comparedRoots
        self.cacheHits = cacheHits
        self.issues = issues
    }
}

public struct ScanProgress: Sendable {
    public enum Phase: String, Sendable {
        case enumerating = "正在查找文件"
        case sampling = "正在初步比较"
        case hashing = "正在精确比较"
        case verifying = "正在最终复核"
        case imageSimilarity = "正在分析相似图片"
        case videoSimilarity = "正在分析相似视频"
        case archiveAnalysis = "正在分析压缩包"
        case archiveContentMatching = "正在匹配压缩包内容"
        case folderComparisonEnumerating = "正在读取对比文件夹"
        case folderComparisonHashing = "正在计算跨文件夹指纹"
        case folderComparisonMatching = "正在匹配重复文件夹"
        case finished = "扫描完成"
    }

    public let phase: Phase
    public let currentPath: String
    public let discoveredFiles: Int
    public let processedCandidates: Int
    public let totalCandidates: Int

    public var fractionCompleted: Double? {
        guard totalCandidates > 0, phase != .enumerating else { return nil }
        return min(1, Double(processedCandidates) / Double(totalCandidates))
    }

    public init(
        phase: Phase,
        currentPath: String = "",
        discoveredFiles: Int = 0,
        processedCandidates: Int = 0,
        totalCandidates: Int = 0
    ) {
        self.phase = phase
        self.currentPath = currentPath
        self.discoveredFiles = discoveredFiles
        self.processedCandidates = processedCandidates
        self.totalCandidates = totalCandidates
    }
}
