import CArchive
import CryptoKit
import Foundation

struct ArchiveAnalysisOutcome {
    var issues: [ScanIssue]
    var analyzedArchiveCount: Int
    var cacheHits: Int
}

enum ArchiveAnalyzer {
    private static let streamChunkSize = 1024 * 1024

    static func analyze(
        archives: [ScannedFile],
        contentIndex: ArchiveContentIndex,
        options: ScanOptions,
        diskScheduler: PhysicalDiskScheduler,
        cache: ScanCache?,
        control: ScanControl,
        onProgress: DuplicateScanner.ProgressHandler
    ) async throws -> ArchiveAnalysisOutcome {
        var issues: [ScanIssue] = []
        var analyzedCount = 0
        var cacheHits = 0

        try await DeviceAwareTaskRunner.forEachResult(
            files: archives,
            scheduler: diskScheduler,
            workload: .archive,
            schedulesOperation: false,
            operation: { archive in
                try await inspectOutcome(
                    archive,
                    options: options,
                    cache: cache,
                    control: control,
                    diskScheduler: diskScheduler
                )
            }
        ) { archive, outcome, completed in
            if let entries = outcome.entries {
                analyzedCount += 1
                do {
                    try contentIndex.insertArchiveEntries(entries, archive: archive)
                } catch {
                    issues.append(ScanIssue(
                        path: archive.url.path,
                        message: "压缩包索引：\(error.localizedDescription)"
                    ))
                }
            }
            if outcome.cacheHit { cacheHits += 1 }
            if let errorMessage = outcome.errorMessage {
                issues.append(ScanIssue(
                    path: archive.url.path,
                    message: "压缩包分析：\(errorMessage)"
                ))
            }
            onProgress(ScanProgress(
                phase: .archiveAnalysis,
                currentPath: archive.url.path,
                discoveredFiles: archives.count,
                processedCandidates: completed,
                totalCandidates: archives.count
            ))
        }

        return ArchiveAnalysisOutcome(
            issues: issues,
            analyzedArchiveCount: analyzedCount,
            cacheHits: cacheHits
        )
    }

    private struct ArchiveInspectionOutcome: Sendable {
        let entries: [ArchiveEntrySignature]?
        let cacheHit: Bool
        let errorMessage: String?
    }

    private static func inspectOutcome(
        _ archive: ScannedFile,
        options: ScanOptions,
        cache: ScanCache?,
        control: ScanControl,
        diskScheduler: PhysicalDiskScheduler
    ) async throws -> ArchiveInspectionOutcome {
        try await control.checkpoint()
        do {
            if shouldUseArchiveCache(options: options),
               let cached = await cache?.archiveEntries(for: archive) {
                return ArchiveInspectionOutcome(
                    entries: filterCachedEntries(cached, options: options),
                    cacheHit: true,
                    errorMessage: nil
                )
            }
            let entries = try await diskScheduler.perform(
                on: archive.storageDevice,
                workload: .archive
            ) {
                try await inspectArchive(
                    archive,
                    options: options,
                    control: control
                )
            }
            await cache?.storeArchiveEntries(entries, for: archive)
            return ArchiveInspectionOutcome(entries: entries, cacheHit: false, errorMessage: nil)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            return ArchiveInspectionOutcome(entries: nil, cacheHit: false, errorMessage: error.localizedDescription)
        }
    }

    /// 每个压缩包只打开一次，按存档顺序读取所有条目。对固实 RAR/7Z 尤其重要：
    /// 旧实现为每个条目重新启动 bsdtar，可能反复解码同一个压缩包。
    private static func inspectArchive(
        _ archive: ScannedFile,
        options: ScanOptions,
        control: ScanControl
    ) async throws -> [ArchiveEntrySignature] {
        guard let reader = archive_read_new() else {
            throw ArchiveAnalysisError.commandFailed("无法初始化系统 libarchive")
        }
        defer {
            archive_read_close(reader)
            archive_read_free(reader)
        }

        guard archive_read_support_filter_all(reader) >= ARCHIVE_WARN,
              archive_read_support_format_all(reader) >= ARCHIVE_WARN else {
            throw ArchiveAnalysisError.commandFailed(errorMessage(reader))
        }

        let openStatus = archive.url.withUnsafeFileSystemRepresentation { path in
            archive_read_open_filename(reader, path, 64 * 1024)
        }
        guard openStatus >= ARCHIVE_WARN else {
            throw ArchiveAnalysisError.commandFailed(errorMessage(reader))
        }

        var results: [ArchiveEntrySignature] = []
        results.reserveCapacity(min(options.archiveMaximumEntryCount, 1_024))
        var totalSize: Int64 = 0
        var visitedEntryCount = 0
        var ordinal = 0
        var entryPointer: OpaquePointer?
        var buffer = [UInt8](repeating: 0, count: streamChunkSize)

        while true {
            try await control.checkpoint()
            entryPointer = nil
            let headerStatus = archive_read_next_header(reader, &entryPointer)
            if headerStatus == ARCHIVE_EOF { break }
            guard headerStatus >= ARCHIVE_WARN, let entry = entryPointer else {
                throw ArchiveAnalysisError.commandFailed(errorMessage(reader))
            }
            visitedEntryCount += 1
            guard visitedEntryCount <= options.archiveMaximumEntryCount else {
                throw ArchiveAnalysisError.tooManyEntries(options.archiveMaximumEntryCount)
            }

            guard archive_entry_filetype(entry) == AE_IFREG else {
                _ = archive_read_data_skip(reader)
                continue
            }
            guard let rawPath = archive_entry_pathname(entry) else {
                _ = archive_read_data_skip(reader)
                continue
            }
            var entryPath = String(cString: rawPath)
            while entryPath.hasPrefix("./") { entryPath.removeFirst(2) }
            guard !entryPath.isEmpty,
                  !entryPath.unicodeScalars.contains(where: { $0.value < 32 }) else {
                _ = archive_read_data_skip(reader)
                continue
            }
            if options.ignoreArchiveJunkEntries, isJunkEntry(entryPath) {
                _ = archive_read_data_skip(reader)
                continue
            }
            if options.ignoreArchiveWeakEvidenceEntries, isWeakEvidenceEntry(entryPath) {
                _ = archive_read_data_skip(reader)
                continue
            }

            var hasher = SHA256()
            var entrySize: Int64 = 0
            while true {
                try await control.checkpoint()
                let readCount = buffer.withUnsafeMutableBytes { bytes in
                    archive_read_data(reader, bytes.baseAddress, bytes.count)
                }
                if readCount == 0 { break }
                guard readCount > 0 else {
                    throw ArchiveAnalysisError.commandFailed(errorMessage(reader))
                }

                entrySize += Int64(readCount)
                guard entrySize <= options.archiveMaximumEntrySize else {
                    throw ArchiveAnalysisError.entrySizeLimit(entryPath, options.archiveMaximumEntrySize)
                }
                totalSize += Int64(readCount)
                guard totalSize <= options.archiveMaximumTotalSize else {
                    throw ArchiveAnalysisError.totalSizeLimit(options.archiveMaximumTotalSize)
                }

                buffer.withUnsafeBytes { bytes in
                    let slice = UnsafeRawBufferPointer(start: bytes.baseAddress, count: readCount)
                    hasher.update(bufferPointer: slice)
                }
            }

            let digest = hasher.finalize().map { String(format: "%02x", $0) }.joined()
            results.append(ArchiveEntrySignature(
                path: entryPath,
                size: entrySize,
                contentHash: digest,
                ordinal: ordinal
            ))
            ordinal += 1
        }

        return results
    }

    private static func shouldUseArchiveCache(options: ScanOptions) -> Bool {
        // 如果用户关闭过滤，需要重新读取原始压缩包；旧缓存可能已经丢弃了被过滤条目。
        options.ignoreArchiveJunkEntries && options.ignoreArchiveWeakEvidenceEntries
    }

    private static func filterCachedEntries(
        _ entries: [ArchiveEntrySignature],
        options: ScanOptions
    ) -> [ArchiveEntrySignature] {
        entries.filter { entry in
            if options.ignoreArchiveJunkEntries, isJunkEntry(entry.path) { return false }
            if options.ignoreArchiveWeakEvidenceEntries, isWeakEvidenceEntry(entry.path) { return false }
            return true
        }
    }

    private static func errorMessage(_ reader: OpaquePointer) -> String {
        guard let raw = archive_error_string(reader) else {
            return "格式不受支持、文件损坏或压缩包已加密"
        }
        return String(cString: raw)
    }

    private static func isJunkEntry(_ path: String) -> Bool {
        let components = path
            .split(separator: "/", omittingEmptySubsequences: true)
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        guard let fileName = components.last, !fileName.isEmpty else { return true }
        if components.contains("__macosx") { return true }
        if fileName == ".ds_store" || fileName == "thumbs.db" || fileName == "desktop.ini" { return true }
        if fileName.hasPrefix("._") { return true }
        if fileName == "readme.txt" || fileName == "readme.md" || fileName == "说明.txt" { return true }
        return false
    }

    private static func isWeakEvidenceEntry(_ path: String) -> Bool {
        let fileName = (path as NSString).lastPathComponent
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard !fileName.isEmpty else { return true }
        let stem = (fileName as NSString).deletingPathExtension
        let normalizedStem = stem
            .replacingOccurrences(of: "_", with: "")
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: " ", with: "")
        let weakExactNames: Set<String> = [
            "cover", "folder", "front", "poster", "thumbnail", "thumb", "preview",
            "sample", "banner", "封面", "预览", "样张", "样本", "缩略图", "海报"
        ]
        if weakExactNames.contains(stem) || weakExactNames.contains(normalizedStem) {
            return true
        }
        return normalizedStem.contains("cover")
            || normalizedStem.contains("thumbnail")
            || normalizedStem.contains("preview")
            || normalizedStem.contains("sample")
            || normalizedStem.contains("封面")
            || normalizedStem.contains("预览")
            || normalizedStem.contains("样张")
            || normalizedStem.contains("缩略图")
    }
}

enum ArchiveAnalysisError: LocalizedError {
    case commandFailed(String)
    case tooManyEntries(Int)
    case entrySizeLimit(String, Int64)
    case totalSizeLimit(Int64)

    var errorDescription: String? {
        switch self {
        case .commandFailed(let detail): return detail
        case .tooManyEntries(let limit): return "条目数量超过安全上限 \(limit)"
        case .entrySizeLimit(let entry, let limit):
            return "条目 \(entry) 解压后超过安全上限 \(ByteCountFormatter.string(fromByteCount: limit, countStyle: .file))"
        case .totalSizeLimit(let limit):
            return "压缩包解压总量超过安全上限 \(ByteCountFormatter.string(fromByteCount: limit, countStyle: .file))"
        }
    }
}
