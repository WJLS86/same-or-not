import Foundation

public struct DuplicateScanner: Sendable {
    public typealias ProgressHandler = @Sendable (ScanProgress) -> Void

    public init() {}

    public func scan(
        roots: [URL],
        control: ScanControl,
        options: ScanOptions = ScanOptions(),
        cache: ScanCache? = nil,
        onProgress: @escaping ProgressHandler = { _ in }
    ) async throws -> ScanResult {
        await control.reset()
        await control.configure(performanceMode: options.performanceMode)
        let diskScheduler = PhysicalDiskScheduler(
            performanceMode: options.performanceMode,
            storageMediumOverrides: options.storageMediumOverrides
        )

        var issues: [ScanIssue] = []
        var cacheHits = 0
        let enumeration = try await enumerateFiles(
            roots: roots,
            options: options,
            control: control,
            issues: &issues,
            onProgress: onProgress
        )
        let files = enumeration.files
        let similarFolderGroups = enumeration.similarFolderGroups

        let groupsBySize = Dictionary(grouping: files, by: \.size)
        let sizeCandidates = groupsBySize.values
            .filter { $0.count > 1 }
            .flatMap { $0 }
            .sorted { $0.url.path < $1.url.path }

        var sampleGroups: [String: [ScannedFile]] = [:]
        try await DeviceAwareTaskRunner.forEachResult(
            files: sizeCandidates,
            scheduler: diskScheduler,
            workload: .hashing,
            schedulesOperation: false,
            operation: { file in
                try await Self.digestOutcome(
                    for: file,
                    kind: .sample,
                    cache: cache,
                    control: control,
                    diskScheduler: diskScheduler
                )
            }
        ) { file, outcome, completed in
            if let digest = outcome.digest {
                sampleGroups["\(file.size):\(digest)", default: []].append(file)
            }
            if outcome.cacheHit { cacheHits += 1 }
            if let errorMessage = outcome.errorMessage {
                issues.append(ScanIssue(path: file.url.path, message: errorMessage))
            }
            onProgress(ScanProgress(
                phase: .sampling,
                currentPath: file.url.path,
                discoveredFiles: files.count,
                processedCandidates: completed,
                totalCandidates: sizeCandidates.count
            ))
        }

        let fullHashCandidates = sampleGroups.values
            .filter { $0.count > 1 }
            .flatMap { $0 }
            .sorted { $0.url.path < $1.url.path }
        var fullDigestsByPath: [String: String] = [:]
        var fullHashGroups: [String: [ScannedFile]] = [:]

        try await DeviceAwareTaskRunner.forEachResult(
            files: fullHashCandidates,
            scheduler: diskScheduler,
            workload: .hashing,
            schedulesOperation: false,
            operation: { file in
                try await Self.digestOutcome(
                    for: file,
                    kind: .full,
                    cache: cache,
                    control: control,
                    diskScheduler: diskScheduler
                )
            }
        ) { file, outcome, completed in
            if let digest = outcome.digest {
                fullDigestsByPath[file.id] = digest
                fullHashGroups["\(file.size):\(digest)", default: []].append(file)
            }
            if outcome.cacheHit { cacheHits += 1 }
            if let errorMessage = outcome.errorMessage {
                issues.append(ScanIssue(path: file.url.path, message: errorMessage))
            }
            onProgress(ScanProgress(
                phase: .hashing,
                currentPath: file.url.path,
                discoveredFiles: files.count,
                processedCandidates: completed,
                totalCandidates: fullHashCandidates.count
            ))
        }

        let duplicateGroups = try await verifyExactGroups(
            fullHashGroups,
            discoveredFileCount: files.count,
            totalCandidates: fullHashCandidates.count,
            control: control,
            onProgress: onProgress
        )
        let exactGroupByPath = Dictionary(uniqueKeysWithValues: duplicateGroups.flatMap { group in
            group.files.map { ($0.id, group.id) }
        })

        var similarGroups: [SimilarFileGroup] = []
        if options.enableSimilarImages {
            let outcome = try await ImageSimilarityAnalyzer.analyze(
                files: files.filter { $0.category == .image && $0.size > 0 },
                sensitivity: options.sensitivity,
                diskScheduler: diskScheduler,
                exactGroupByPath: exactGroupByPath,
                cache: cache,
                control: control,
                onProgress: onProgress
            )
            similarGroups.append(contentsOf: outcome.groups)
            issues.append(contentsOf: outcome.issues)
            cacheHits += outcome.cacheHits
        }

        if options.enableSimilarVideos {
            let outcome = try await VideoSimilarityAnalyzer.analyze(
                files: files.filter { $0.category == .video && $0.size > 0 },
                sensitivity: options.sensitivity,
                diskScheduler: diskScheduler,
                exactGroupByPath: exactGroupByPath,
                cache: cache,
                control: control,
                onProgress: onProgress
            )
            similarGroups.append(contentsOf: outcome.groups)
            issues.append(contentsOf: outcome.issues)
            cacheHits += outcome.cacheHits
        }

        var archiveGroups: [ArchiveDuplicateGroup] = []
        var analyzedArchiveCount = 0
        let archiveFiles = files.filter { $0.category == .archive }
        if options.enableArchiveAnalysis, !archiveFiles.isEmpty {
            let contentIndex = try ArchiveContentIndex()
            let outcome = try await ArchiveAnalyzer.analyze(
                archives: archiveFiles,
                contentIndex: contentIndex,
                options: options,
                diskScheduler: diskScheduler,
                cache: cache,
                control: control,
                onProgress: onProgress
            )
            analyzedArchiveCount = outcome.analyzedArchiveCount
            issues.append(contentsOf: outcome.issues)
            cacheHits += outcome.cacheHits

            // 只有大小与某个压缩包条目相同的外部文件才可能匹配，避免无谓地完整哈希所有文件。
            let archiveEntrySizes = try contentIndex.archiveEntrySizes()
            let externalCandidates = files.filter { archiveEntrySizes.contains($0.size) }
            let knownFullDigests = fullDigestsByPath
            try await DeviceAwareTaskRunner.forEachResult(
                files: externalCandidates,
                scheduler: diskScheduler,
                workload: .hashing,
                schedulesOperation: false,
                operation: { file in
                    if let existing = knownFullDigests[file.id] {
                        return DigestOutcome(digest: existing, cacheHit: false, errorMessage: nil)
                    }
                    return try await Self.digestOutcome(
                        for: file,
                        kind: .full,
                        cache: cache,
                        control: control,
                        diskScheduler: diskScheduler
                    )
                }
            ) { file, outcome, completed in
                if let digest = outcome.digest {
                    do {
                        try contentIndex.insertRegularFile(file, digest: digest)
                    } catch {
                        issues.append(ScanIssue(
                            path: file.url.path,
                            message: "外部文件索引：\(error.localizedDescription)"
                        ))
                    }
                }
                if outcome.cacheHit { cacheHits += 1 }
                if let errorMessage = outcome.errorMessage {
                    issues.append(ScanIssue(path: file.url.path, message: "外部文件索引：\(errorMessage)"))
                }
                onProgress(ScanProgress(
                    phase: .archiveContentMatching,
                    currentPath: file.url.path,
                    discoveredFiles: files.count,
                    processedCandidates: completed,
                    totalCandidates: externalCandidates.count
                ))
            }

            let indexedResult = try contentIndex.duplicateGroups(sensitivity: options.sensitivity)
            archiveGroups = indexedResult.groups
            if indexedResult.truncated {
                issues.append(ScanIssue(path: "压缩包结果", message: "结果数量过多，为控制内存仅载入前 50000 项"))
            }
        }

        try? await cache?.save()
        onProgress(ScanProgress(
            phase: .finished,
            discoveredFiles: files.count,
            processedCandidates: files.count,
            totalCandidates: files.count
        ))

        return ScanResult(
            groups: duplicateGroups,
            similarGroups: similarGroups,
            similarFolderGroups: similarFolderGroups,
            archiveGroups: archiveGroups,
            totalFiles: files.count,
            candidateFiles: sizeCandidates.count,
            analyzedArchiveCount: analyzedArchiveCount,
            cacheHits: cacheHits,
            issues: issues
        )
    }

    private enum DigestKind: Sendable {
        case sample
        case full
    }

    private struct DigestOutcome: Sendable {
        let digest: String?
        let cacheHit: Bool
        let errorMessage: String?
    }

    private static func digestOutcome(
        for file: ScannedFile,
        kind: DigestKind,
        cache: ScanCache?,
        control: ScanControl,
        diskScheduler: PhysicalDiskScheduler
    ) async throws -> DigestOutcome {
        try await control.checkpoint()
        do {
            switch kind {
            case .sample:
                if let cached = await cache?.sampleDigest(for: file) {
                    return DigestOutcome(digest: cached, cacheHit: true, errorMessage: nil)
                }
                let digest = try await diskScheduler.perform(
                    on: file.storageDevice,
                    workload: .hashing
                ) {
                    try await FileHasher.sampleDigest(of: file, control: control)
                }
                await cache?.storeSampleDigest(digest, for: file)
                return DigestOutcome(digest: digest, cacheHit: false, errorMessage: nil)
            case .full:
                if let cached = await cache?.fullDigest(for: file) {
                    return DigestOutcome(digest: cached, cacheHit: true, errorMessage: nil)
                }
                let digest = try await diskScheduler.perform(
                    on: file.storageDevice,
                    workload: .hashing
                ) {
                    try await FileHasher.fullDigest(of: file, control: control)
                }
                await cache?.storeFullDigest(digest, for: file)
                return DigestOutcome(digest: digest, cacheHit: false, errorMessage: nil)
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            return DigestOutcome(digest: nil, cacheHit: false, errorMessage: error.localizedDescription)
        }
    }

    private func verifyExactGroups(
        _ fullHashGroups: [String: [ScannedFile]],
        discoveredFileCount: Int,
        totalCandidates: Int,
        control: ScanControl,
        onProgress: ProgressHandler
    ) async throws -> [DuplicateGroup] {
        var duplicateGroups: [DuplicateGroup] = []
        let hashCandidates = fullHashGroups
            .filter { $0.value.count > 1 }
            .sorted { $0.key < $1.key }
        var verifiedCount = 0

        for (hashKey, hashGroup) in hashCandidates {
            var verifiedSubgroups: [[ScannedFile]] = []

            for file in hashGroup.sorted(by: { $0.url.path < $1.url.path }) {
                try await control.checkpoint()
                var matchIndex: Int?

                for index in verifiedSubgroups.indices {
                    if try await FileHasher.contentsAreEqual(file, verifiedSubgroups[index][0], control: control) {
                        matchIndex = index
                        break
                    }
                }

                if let matchIndex {
                    verifiedSubgroups[matchIndex].append(file)
                } else {
                    verifiedSubgroups.append([file])
                }

                verifiedCount += 1
                onProgress(ScanProgress(
                    phase: .verifying,
                    currentPath: file.url.path,
                    discoveredFiles: discoveredFileCount,
                    processedCandidates: verifiedCount,
                    totalCandidates: max(totalCandidates, 1)
                ))
            }

            for (index, subgroup) in verifiedSubgroups.enumerated() where subgroup.count > 1 {
                let digest = hashKey.split(separator: ":", maxSplits: 1).last.map(String.init) ?? hashKey
                duplicateGroups.append(DuplicateGroup(
                    id: "\(subgroup[0].size)-\(digest)-\(index)",
                    contentHash: digest,
                    files: subgroup
                ))
            }
        }

        return duplicateGroups.sorted {
            if $0.nominalReclaimableSize == $1.nominalReclaimableSize {
                return ($0.files.first?.url.path ?? "") < ($1.files.first?.url.path ?? "")
            }
            return $0.nominalReclaimableSize > $1.nominalReclaimableSize
        }
    }

    private func enumerateFiles(
        roots: [URL],
        options: ScanOptions,
        control: ScanControl,
        issues: inout [ScanIssue],
        onProgress: ProgressHandler
    ) async throws -> FileEnumerationResult {
        let keys = FileInventorySupport.resourceKeys
        let excludedExtensions = FileInventorySupport.excludedExtensions(from: options)
        let excludedPaths = FileInventorySupport.excludedPaths(from: options)
        var enumerationOptions: FileManager.DirectoryEnumerationOptions = [.skipsPackageDescendants]
        if !options.includeHiddenFiles { enumerationOptions.insert(.skipsHiddenFiles) }

        var files: [ScannedFile] = []
        var directoryRecords: [DirectoryRecord] = []
        var seenPaths = Set<String>()
        var seenPhysicalFiles = Set<String>()
        let scanRoots = FileInventorySupport.normalizedRoots(roots).included
        let scanRootPaths = scanRoots.map(\.path)

        for root in scanRoots {
            try await control.checkpoint()
            if FileInventorySupport.isExcluded(root.path, by: excludedPaths) { continue }

            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDirectory) else {
                issues.append(ScanIssue(path: root.path, message: "文件夹或磁盘不存在"))
                continue
            }

            if !isDirectory.boolValue {
                do {
                    let values = try root.resourceValues(forKeys: keys)
                    guard values.isRegularFile == true, values.isSymbolicLink != true else { continue }
                    let file = try FileInventorySupport.scannedFile(at: root, values: values)
                    guard FileInventorySupport.shouldInclude(
                        file,
                        options: options,
                        excludedExtensions: excludedExtensions
                    ) else { continue }
                    appendIfUnique(file, files: &files, seenPaths: &seenPaths, seenPhysicalFiles: &seenPhysicalFiles)
                } catch {
                    issues.append(ScanIssue(path: root.path, message: error.localizedDescription))
                }
                continue
            }

            var enumerationIssues: [ScanIssue] = []
            guard let enumerator = FileManager.default.enumerator(
                at: root,
                includingPropertiesForKeys: Array(keys),
                options: enumerationOptions,
                errorHandler: { url, error in
                    enumerationIssues.append(ScanIssue(path: url.path, message: error.localizedDescription))
                    return true
                }
            ) else {
                issues.append(ScanIssue(path: root.path, message: "无法读取该位置"))
                continue
            }

            while let url = enumerator.nextObject() as? URL {
                try await control.checkpoint()

                do {
                    let values = try url.resourceValues(forKeys: keys)
                    if values.isDirectory == true {
                        if FileInventorySupport.excludedDirectoryNames.contains(url.lastPathComponent)
                            || FileInventorySupport.isExcluded(url.path, by: excludedPaths) {
                            enumerator.skipDescendants()
                        } else if values.isSymbolicLink != true {
                            let standardizedURL = url.standardizedFileURL
                            if isFirstLevelDirectory(standardizedURL.path, underAnyRoot: scanRootPaths) {
                                directoryRecords.append(DirectoryRecord(
                                    url: standardizedURL,
                                    fileSystemIdentifier: FileInventorySupport.fileSystemIdentifier(at: standardizedURL)
                                ))
                            }
                        }
                        continue
                    }
                    if values.isSymbolicLink == true || values.isRegularFile != true { continue }
                    if FileInventorySupport.isExcluded(url.path, by: excludedPaths) { continue }

                    let file = try FileInventorySupport.scannedFile(at: url, values: values)
                    if FileInventorySupport.shouldInclude(
                        file,
                        options: options,
                        excludedExtensions: excludedExtensions
                    ) {
                        appendIfUnique(file, files: &files, seenPaths: &seenPaths, seenPhysicalFiles: &seenPhysicalFiles)
                    }
                } catch {
                    issues.append(ScanIssue(path: url.path, message: error.localizedDescription))
                }

                if files.count > 0, files.count.isMultiple(of: 100) {
                    onProgress(ScanProgress(
                        phase: .enumerating,
                        currentPath: url.path,
                        discoveredFiles: files.count
                    ))
                }
            }

            issues.append(contentsOf: enumerationIssues)
        }

        let similarFolderGroups = makeSimilarFolderGroups(from: directoryRecords, files: files)
        let skippedFolderPaths = similarFolderGroups.flatMap { $0.members.map(\.url.path) }
        let filteredFiles = files.filter { !isPath($0.url.path, insideAnyDirectory: skippedFolderPaths) }

        onProgress(ScanProgress(phase: .enumerating, discoveredFiles: filteredFiles.count))
        return FileEnumerationResult(files: filteredFiles, similarFolderGroups: similarFolderGroups)
    }

    private func makeSimilarFolderGroups(
        from directoryRecords: [DirectoryRecord],
        files: [ScannedFile]
    ) -> [SimilarFolderGroup] {
        let statsByPath = directoryStats(from: directoryRecords, files: files)
        var indexByKey: [String: Set<Int>] = [:]
        for index in directoryRecords.indices {
            for key in FolderNameSimilarity.keys(for: directoryRecords[index].url.lastPathComponent) where !key.isEmpty {
                indexByKey[key, default: []].insert(index)
            }
        }

        var selectedFolderPaths: [String] = []
        var groups: [SimilarFolderGroup] = []
        let candidates = indexByKey
            .filter { $0.value.count > 1 }
            .sorted {
                let leftDepth = $0.value.map { directoryRecords[$0].url.pathComponents.count }.min() ?? Int.max
                let rightDepth = $1.value.map { directoryRecords[$0].url.pathComponents.count }.min() ?? Int.max
                if leftDepth == rightDepth { return $0.key < $1.key }
                return leftDepth < rightDepth
            }

        for (key, indices) in candidates {
            let uniqueRecords = indices
                .map { directoryRecords[$0] }
                .reduce(into: [String: DirectoryRecord]()) { result, record in
                    result[record.url.path] = record
                }
                .values
                .filter { !isPath($0.url.path, insideAnyDirectory: selectedFolderPaths) }
                .sorted { $0.url.path.localizedStandardCompare($1.url.path) == .orderedAscending }
            guard uniqueRecords.count > 1 else { continue }

            let members = uniqueRecords.map { record in
                let stats = statsByPath[record.url.path] ?? DirectoryStats()
                return SimilarFolderMember(
                    url: record.url,
                    fileCount: stats.fileCount,
                    totalSize: stats.totalSize,
                    fileSystemIdentifier: record.fileSystemIdentifier
                )
            }

            selectedFolderPaths.append(contentsOf: members.map(\.url.path))
            groups.append(SimilarFolderGroup(
                id: StableIdentifier.make(prefix: "folder-name-\(key)", components: members.map(\.id)),
                matchIdentifier: SimilarityMatchIdentifier.folder(
                    normalizedName: key,
                    members: members
                ),
                normalizedName: key,
                members: members,
                similarityScore: FolderNameSimilarity.score(for: members.map(\.name), key: key)
            ))
        }

        return groups.sorted {
            if $0.similarityScore == $1.similarityScore { return $0.members.count > $1.members.count }
            return $0.similarityScore > $1.similarityScore
        }
    }

    private func directoryStats(
        from directoryRecords: [DirectoryRecord],
        files: [ScannedFile]
    ) -> [String: DirectoryStats] {
        let directoryPaths = Set(directoryRecords.map(\.url.path))
        guard !directoryPaths.isEmpty else { return [:] }

        var statsByPath = Dictionary(
            uniqueKeysWithValues: directoryPaths.map { ($0, DirectoryStats()) }
        )
        for file in files {
            var directory = file.url.deletingLastPathComponent().standardizedFileURL
            while true {
                if statsByPath[directory.path] != nil {
                    statsByPath[directory.path]?.fileCount += 1
                    statsByPath[directory.path]?.totalSize += file.size
                }

                let parent = directory.deletingLastPathComponent().standardizedFileURL
                guard parent.path != directory.path else { break }
                directory = parent
            }
        }
        return statsByPath
    }

    private func isPath(_ path: String, insideAnyDirectory directories: [String]) -> Bool {
        directories.contains { isPath(path, insideDirectory: $0) }
    }

    private func isPath(_ path: String, insideDirectory directory: String) -> Bool {
        path == directory || path.hasPrefix(directory.hasSuffix("/") ? directory : directory + "/")
    }

    private func isFirstLevelDirectory(_ path: String, underAnyRoot roots: [String]) -> Bool {
        let parentPath = URL(fileURLWithPath: path).deletingLastPathComponent().standardizedFileURL.path
        return roots.contains(parentPath)
    }

    private func appendIfUnique(
        _ file: ScannedFile,
        files: inout [ScannedFile],
        seenPaths: inout Set<String>,
        seenPhysicalFiles: inout Set<String>
    ) {
        guard seenPaths.insert(file.url.path).inserted else { return }
        guard seenPhysicalFiles.insert(file.fileSystemIdentifier).inserted else { return }
        files.append(file)
    }
}

private struct FileEnumerationResult {
    let files: [ScannedFile]
    let similarFolderGroups: [SimilarFolderGroup]
}

private struct DirectoryRecord {
    let url: URL
    let fileSystemIdentifier: String
}

private struct DirectoryStats {
    var fileCount = 0
    var totalSize: Int64 = 0
}
