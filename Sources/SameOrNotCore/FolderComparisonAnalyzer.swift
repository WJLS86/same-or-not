import CryptoKit
import Foundation

public struct FolderComparisonAnalyzer: Sendable {
    public typealias ProgressHandler = @Sendable (ScanProgress) -> Void

    public init() {}

    public func compare(
        roots: [URL],
        control: ScanControl,
        options: ScanOptions = ScanOptions(),
        cache: ScanCache? = nil,
        onProgress: @escaping ProgressHandler = { _ in }
    ) async throws -> FolderComparisonResult {
        await control.reset()
        await control.configure(performanceMode: options.performanceMode)
        let diskScheduler = PhysicalDiskScheduler(
            performanceMode: options.performanceMode,
            storageMediumOverrides: options.storageMediumOverrides
        )

        var issues: [ScanIssue] = []
        let normalizedRoots = FileInventorySupport.normalizedRoots(roots)
        let comparedRoots = normalizedRoots.included
        issues.append(contentsOf: normalizedRoots.ignoredNested.map {
            ScanIssue(path: $0.path, message: "该位置位于另一个已选择位置内，文件夹对比时已忽略以避免重复计数。")
        })

        guard comparedRoots.count >= 2 else {
            issues.append(ScanIssue(path: "文件夹对比", message: "至少需要选择两个不重叠的文件夹或磁盘。"))
            return FolderComparisonResult(
                fileGroups: [],
                folderGroups: [],
                totalFiles: 0,
                totalFolders: 0,
                comparedRoots: comparedRoots,
                issues: issues
            )
        }

        let enumeration = try await enumerate(
            roots: comparedRoots,
            options: options,
            control: control,
            issues: &issues,
            onProgress: onProgress
        )

        var fileRecords = enumeration.files
        var cacheHits = 0

        let recordIndexByFileID = Dictionary(uniqueKeysWithValues: fileRecords.indices.map {
            (fileRecords[$0].file.id, $0)
        })
        try await DeviceAwareTaskRunner.forEachResult(
            files: fileRecords.map(\.file),
            scheduler: diskScheduler,
            workload: .hashing,
            schedulesOperation: false,
            operation: { file in
                try await Self.folderDigestOutcome(
                    for: file,
                    cache: cache,
                    control: control,
                    diskScheduler: diskScheduler
                )
            }
        ) { file, outcome, completed in
            guard let index = recordIndexByFileID[file.id] else { return }
            if let digest = outcome.digest {
                fileRecords[index].contentHash = digest
            } else {
                fileRecords[index].hashFailed = true
            }
            if outcome.cacheHit { cacheHits += 1 }
            if let errorMessage = outcome.errorMessage {
                issues.append(ScanIssue(path: file.url.path, message: errorMessage))
            }
            onProgress(ScanProgress(
                phase: .folderComparisonHashing,
                currentPath: file.url.path,
                discoveredFiles: fileRecords.count,
                processedCandidates: completed,
                totalCandidates: fileRecords.count
            ))
        }

        let folderRecords = finalizeFolders(
            roots: enumeration.rootNodes,
            fileRecords: fileRecords,
            control: control,
            onProgress: onProgress
        )
        let folderGroups = makeFolderGroups(
            from: folderRecords,
            roots: enumeration.rootNodes,
            fileRecords: fileRecords
        )

        try? await cache?.save()
        onProgress(ScanProgress(
            phase: .finished,
            discoveredFiles: fileRecords.count,
            processedCandidates: fileRecords.count,
            totalCandidates: fileRecords.count
        ))

        return FolderComparisonResult(
            fileGroups: makeFileGroups(from: fileRecords),
            folderGroups: folderGroups,
            totalFiles: fileRecords.count,
            totalFolders: folderRecords.count,
            comparedRoots: comparedRoots,
            cacheHits: cacheHits,
            issues: issues
        )
    }

    private struct FolderDigestOutcome: Sendable {
        let digest: String?
        let cacheHit: Bool
        let errorMessage: String?
    }

    private static func folderDigestOutcome(
        for file: ScannedFile,
        cache: ScanCache?,
        control: ScanControl,
        diskScheduler: PhysicalDiskScheduler
    ) async throws -> FolderDigestOutcome {
        try await control.checkpoint()
        do {
            if let cached = await cache?.fullDigest(for: file) {
                return FolderDigestOutcome(digest: cached, cacheHit: true, errorMessage: nil)
            }
            let digest = try await diskScheduler.perform(
                on: file.storageDevice,
                workload: .hashing
            ) {
                try await FileHasher.fullDigest(of: file, control: control)
            }
            await cache?.storeFullDigest(digest, for: file)
            return FolderDigestOutcome(digest: digest, cacheHit: false, errorMessage: nil)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            return FolderDigestOutcome(digest: nil, cacheHit: false, errorMessage: error.localizedDescription)
        }
    }

    private func enumerate(
        roots: [URL],
        options: ScanOptions,
        control: ScanControl,
        issues: inout [ScanIssue],
        onProgress: ProgressHandler
    ) async throws -> FolderEnumeration {
        let keys = FileInventorySupport.resourceKeys
        let excludedExtensions = FileInventorySupport.excludedExtensions(from: options)
        let excludedPaths = FileInventorySupport.excludedPaths(from: options)
        var enumerationOptions: FileManager.DirectoryEnumerationOptions = [.skipsPackageDescendants]
        if !options.includeHiddenFiles { enumerationOptions.insert(.skipsHiddenFiles) }

        var files: [FolderFileRecord] = []
        var rootNodes: [FolderNode] = []

        for (rootIndex, root) in roots.enumerated() {
            try await control.checkpoint()
            if FileInventorySupport.isExcluded(root.path, by: excludedPaths) { continue }

            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDirectory) else {
                issues.append(ScanIssue(path: root.path, message: "文件夹或磁盘不存在"))
                continue
            }
            guard isDirectory.boolValue else {
                issues.append(ScanIssue(path: root.path, message: "文件夹对比模式只接受文件夹或磁盘"))
                continue
            }

            let rootValues = try? root.resourceValues(forKeys: keys)
            let rootNode = FolderNode(
                url: root.standardizedFileURL,
                rootIndex: rootIndex,
                rootURL: root.standardizedFileURL,
                relativePath: "",
                modificationDate: rootValues?.contentModificationDate
            )
            rootNodes.append(rootNode)

            var nodesByPath = [rootNode.url.path: rootNode]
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
                let standardizedURL = url.standardizedFileURL
                if FileInventorySupport.isExcluded(standardizedURL.path, by: excludedPaths) {
                    enumerator.skipDescendants()
                    continue
                }

                do {
                    let values = try standardizedURL.resourceValues(forKeys: keys)
                    if values.isSymbolicLink == true { continue }

                    if values.isDirectory == true {
                        if FileInventorySupport.excludedDirectoryNames.contains(standardizedURL.lastPathComponent) {
                            enumerator.skipDescendants()
                            continue
                        }

                        let parentPath = standardizedURL.deletingLastPathComponent().path
                        guard let parent = nodesByPath[parentPath] else {
                            enumerator.skipDescendants()
                            continue
                        }
                        let node = FolderNode(
                            url: standardizedURL,
                            rootIndex: rootIndex,
                            rootURL: root.standardizedFileURL,
                            relativePath: relativePath(for: standardizedURL, root: root),
                            modificationDate: values.contentModificationDate
                        )
                        parent.children.append(node)
                        nodesByPath[standardizedURL.path] = node
                        continue
                    }

                    guard values.isRegularFile == true else { continue }
                    let file = try FileInventorySupport.scannedFile(at: standardizedURL, values: values)
                    guard FileInventorySupport.shouldInclude(
                        file,
                        options: options,
                        excludedExtensions: excludedExtensions
                    ) else { continue }
                    let parentPath = standardizedURL.deletingLastPathComponent().path
                    guard let parent = nodesByPath[parentPath] else { continue }
                    let record = FolderFileRecord(
                        file: file,
                        rootIndex: rootIndex,
                        rootURL: root.standardizedFileURL,
                        relativePath: relativePath(for: standardizedURL, root: root)
                    )
                    let fileIndex = files.count
                    files.append(record)
                    parent.fileIndices.append(fileIndex)
                } catch {
                    issues.append(ScanIssue(path: standardizedURL.path, message: error.localizedDescription))
                }

                if files.count > 0, files.count.isMultiple(of: 100) {
                    onProgress(ScanProgress(
                        phase: .folderComparisonEnumerating,
                        currentPath: standardizedURL.path,
                        discoveredFiles: files.count
                    ))
                }
            }

            issues.append(contentsOf: enumerationIssues)
        }

        onProgress(ScanProgress(phase: .folderComparisonEnumerating, discoveredFiles: files.count))
        return FolderEnumeration(files: files, rootNodes: rootNodes)
    }

    private func finalizeFolders(
        roots: [FolderNode],
        fileRecords: [FolderFileRecord],
        control: ScanControl,
        onProgress: ProgressHandler
    ) -> [FolderRecord] {
        var records: [FolderRecord] = []
        var processed = 0

        @discardableResult
        func finalize(_ node: FolderNode) -> FolderSummary {
            var tokens: [String] = []
            var size: Int64 = 0
            var fileCount = 0
            var folderCount = 0
            var isValid = true

            for fileIndex in node.fileIndices {
                let record = fileRecords[fileIndex]
                guard !record.hashFailed, let hash = record.contentHash else {
                    isValid = false
                    continue
                }
                tokens.append("F:\(record.file.size):\(hash)")
                size += record.file.size
                fileCount += 1
            }

            for child in node.children {
                let childSummary = finalize(child)
                folderCount += 1 + childSummary.folderCount
                size += childSummary.size
                fileCount += childSummary.fileCount
                if childSummary.isValid {
                    tokens.append("D:\(childSummary.signature)")
                } else if !childSummary.isValid {
                    isValid = false
                }
            }

            tokens.sort()
            let signature = digest(tokens: tokens)
            let summary = FolderSummary(
                signature: signature,
                size: size,
                fileCount: fileCount,
                folderCount: folderCount,
                isValid: isValid
            )

            if isValid {
                records.append(FolderRecord(
                    url: node.url,
                    rootIndex: node.rootIndex,
                    rootURL: node.rootURL,
                    relativePath: node.relativePath,
                    signature: signature,
                    size: size,
                    fileCount: fileCount,
                    folderCount: folderCount,
                    modificationDate: node.modificationDate
                ))
            }

            processed += 1
            if processed.isMultiple(of: 100) {
                onProgress(ScanProgress(
                    phase: .folderComparisonMatching,
                    currentPath: node.url.path,
                    discoveredFiles: fileRecords.count,
                    processedCandidates: processed,
                    totalCandidates: max(processed, roots.count)
                ))
            }

            return summary
        }

        for root in roots {
            _ = finalize(root)
        }

        onProgress(ScanProgress(
            phase: .folderComparisonMatching,
            discoveredFiles: fileRecords.count,
            processedCandidates: processed,
            totalCandidates: max(processed, 1)
        ))
        return records
    }

    private func makeFileGroups(from files: [FolderFileRecord]) -> [FolderComparisonGroup] {
        let grouped = Dictionary(grouping: files.filter { !$0.hashFailed && $0.contentHash != nil }) { record in
            "\(record.file.size):\(record.contentHash ?? "")"
        }

        return grouped.values
            .filter { Set($0.map(\.rootIndex)).count >= 2 }
            .map { records in
                let sortedRecords = records.sorted { $0.file.url.path.localizedStandardCompare($1.file.url.path) == .orderedAscending }
                let signature = "\(sortedRecords[0].file.size):\(sortedRecords[0].contentHash ?? "")"
                return FolderComparisonGroup(
                    id: "file-\(signature)",
                    kind: .file,
                    contentSignature: sortedRecords[0].contentHash ?? "",
                    members: sortedRecords.map { record in
                        FolderComparisonMember(
                            id: record.file.url.path,
                            kind: .file,
                            url: record.file.url,
                            rootURL: record.rootURL,
                            relativePath: record.relativePath,
                            size: record.file.size,
                            fileCount: 1,
                            folderCount: 0,
                            modificationDate: record.file.modificationDate
                        )
                    }
                )
            }
            .sorted(by: compareGroups)
    }

    private func makeFolderGroups(
        from folders: [FolderRecord],
        roots: [FolderNode],
        fileRecords: [FolderFileRecord]
    ) -> [FolderComparisonGroup] {
        let grouped = Dictionary(grouping: folders, by: \.signature)

        let contentGroups = grouped.values
            .filter { Set($0.map(\.rootIndex)).count >= 2 }
            .map { records in
                let sortedRecords = records.sorted { $0.url.path.localizedStandardCompare($1.url.path) == .orderedAscending }
                let signature = sortedRecords[0].signature
                return FolderComparisonGroup(
                    id: "folder-\(signature)",
                    kind: .folder,
                    contentSignature: signature,
                    members: sortedRecords.map { record in
                        FolderComparisonMember(
                            id: record.url.path,
                            kind: .folder,
                            url: record.url,
                            rootURL: record.rootURL,
                            relativePath: record.relativePath,
                            size: record.size,
                            fileCount: record.fileCount,
                            folderCount: record.folderCount,
                            modificationDate: record.modificationDate
                        )
                    }
                )
            }
        let rootNameGroups = makeRootNameSimilarityGroups(
            from: roots,
            fileRecords: fileRecords,
            existingGroups: contentGroups
        )
        return (contentGroups + rootNameGroups).sorted(by: compareGroups)
    }

    private func makeRootNameSimilarityGroups(
        from roots: [FolderNode],
        fileRecords: [FolderFileRecord],
        existingGroups: [FolderComparisonGroup]
    ) -> [FolderComparisonGroup] {
        var indexByKey: [String: Set<Int>] = [:]
        for index in roots.indices {
            for key in FolderNameSimilarity.keys(for: roots[index].url.lastPathComponent) where !key.isEmpty {
                indexByKey[key, default: []].insert(index)
            }
        }

        let existingPathSets = Set(existingGroups.map { pathSetIdentifier(for: $0.members.map(\.url)) })
        var selectedRootPaths: [String] = []
        var groups: [FolderComparisonGroup] = []
        let candidates = indexByKey
            .filter { $0.value.count > 1 }
            .sorted { $0.key < $1.key }

        for (key, indices) in candidates {
            let rootNodes = indices
                .map { roots[$0] }
                .reduce(into: [String: FolderNode]()) { result, node in
                    result[node.url.path] = node
                }
                .values
                .filter { !isPath($0.url.path, insideAnyDirectory: selectedRootPaths) }
                .sorted { $0.url.path.localizedStandardCompare($1.url.path) == .orderedAscending }
            guard rootNodes.count > 1 else { continue }

            let members = rootNodes.map { rootMember(from: $0, fileRecords: fileRecords) }
            let pathSet = pathSetIdentifier(for: members.map(\.url))
            guard !existingPathSets.contains(pathSet) else { continue }

            selectedRootPaths.append(contentsOf: members.map(\.url.path))
            groups.append(FolderComparisonGroup(
                id: "root-folder-name-\(key)-\(members.map(\.id).joined(separator: "|"))",
                kind: .folder,
                contentSignature: "folder-name:\(key)",
                members: members
            ))
        }

        return groups
    }

    private func rootMember(
        from node: FolderNode,
        fileRecords: [FolderFileRecord]
    ) -> FolderComparisonMember {
        let stats = nodeStats(from: node, fileRecords: fileRecords)
        return FolderComparisonMember(
            id: node.url.path,
            kind: .folder,
            url: node.url,
            rootURL: node.rootURL,
            relativePath: node.relativePath,
            size: stats.size,
            fileCount: stats.fileCount,
            folderCount: stats.folderCount,
            modificationDate: node.modificationDate
        )
    }

    private func nodeStats(
        from node: FolderNode,
        fileRecords: [FolderFileRecord]
    ) -> FolderSummary {
        var size: Int64 = 0
        var fileCount = 0
        var folderCount = 0

        for fileIndex in node.fileIndices {
            let file = fileRecords[fileIndex].file
            size += file.size
            fileCount += 1
        }

        for child in node.children {
            let childStats = nodeStats(from: child, fileRecords: fileRecords)
            size += childStats.size
            fileCount += childStats.fileCount
            folderCount += 1 + childStats.folderCount
        }

        return FolderSummary(
            signature: "",
            size: size,
            fileCount: fileCount,
            folderCount: folderCount,
            isValid: true
        )
    }

    private func pathSetIdentifier(for urls: [URL]) -> String {
        urls.map(\.standardizedFileURL.path).sorted().joined(separator: "\u{0}")
    }

    private func compareGroups(_ left: FolderComparisonGroup, _ right: FolderComparisonGroup) -> Bool {
        if left.nominalReclaimableSize == right.nominalReclaimableSize {
            return (left.members.first?.url.path ?? "") < (right.members.first?.url.path ?? "")
        }
        return left.nominalReclaimableSize > right.nominalReclaimableSize
    }

    private func relativePath(for url: URL, root: URL) -> String {
        let rootPath = root.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        guard path != rootPath else { return "" }
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        guard path.hasPrefix(prefix) else { return url.lastPathComponent }
        return String(path.dropFirst(prefix.count))
    }

    private func isPath(_ path: String, insideAnyDirectory directories: [String]) -> Bool {
        directories.contains { directory in
            path == directory || path.hasPrefix(directory.hasSuffix("/") ? directory : directory + "/")
        }
    }

    private func digest(tokens: [String]) -> String {
        var hasher = SHA256()
        hasher.update(data: Data("folder-v1\n".utf8))
        for token in tokens {
            hasher.update(data: Data(token.utf8))
            hasher.update(data: Data([0]))
        }
        return hex(hasher.finalize())
    }

    private func hex<D: Sequence>(_ digest: D) -> String where D.Element == UInt8 {
        digest.map { String(format: "%02x", $0) }.joined()
    }
}

private struct FolderEnumeration {
    var files: [FolderFileRecord]
    var rootNodes: [FolderNode]
}

private struct FolderFileRecord {
    let file: ScannedFile
    let rootIndex: Int
    let rootURL: URL
    let relativePath: String
    var contentHash: String?
    var hashFailed = false
}

private struct FolderRecord {
    let url: URL
    let rootIndex: Int
    let rootURL: URL
    let relativePath: String
    let signature: String
    let size: Int64
    let fileCount: Int
    let folderCount: Int
    let modificationDate: Date?
}

private struct FolderSummary {
    let signature: String
    let size: Int64
    let fileCount: Int
    let folderCount: Int
    let isValid: Bool
}

private final class FolderNode {
    let url: URL
    let rootIndex: Int
    let rootURL: URL
    let relativePath: String
    let modificationDate: Date?
    var fileIndices: [Int] = []
    var children: [FolderNode] = []

    init(url: URL, rootIndex: Int, rootURL: URL, relativePath: String, modificationDate: Date?) {
        self.url = url
        self.rootIndex = rootIndex
        self.rootURL = rootURL
        self.relativePath = relativePath
        self.modificationDate = modificationDate
    }
}
