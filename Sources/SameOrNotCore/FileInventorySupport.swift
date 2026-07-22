import Foundation

enum FileInventorySupport {
    static let resourceKeys: Set<URLResourceKey> = [
        .isRegularFileKey,
        .isDirectoryKey,
        .isSymbolicLinkKey,
        .fileSizeKey,
        .totalFileAllocatedSizeKey,
        .contentModificationDateKey,
        .volumeIsInternalKey,
        .volumeIsLocalKey,
        .volumeIsRemovableKey,
        .volumeNameKey
    ]

    static let excludedDirectoryNames: Set<String> = [
        ".Trash", ".Trashes", ".Spotlight-V100", ".fseventsd", ".DocumentRevisions-V100"
    ]

    static func excludedExtensions(from options: ScanOptions) -> Set<String> {
        Set(options.excludedExtensions.map {
            $0.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
        })
    }

    static func excludedPaths(from options: ScanOptions) -> [String] {
        options.excludedPaths.map { URL(fileURLWithPath: $0).standardizedFileURL.path }
    }

    static func shouldInclude(
        _ file: ScannedFile,
        options: ScanOptions,
        excludedExtensions: Set<String>
    ) -> Bool {
        guard file.size >= options.minimumFileSize else { return false }
        if let maximum = options.maximumFileSize, file.size > maximum { return false }
        return !excludedExtensions.contains(file.url.pathExtension.lowercased())
    }

    static func isExcluded(_ path: String, by excludedPaths: [String]) -> Bool {
        let standardized = URL(fileURLWithPath: path).standardizedFileURL.path
        return excludedPaths.contains { excluded in
            standardized == excluded || standardized.hasPrefix(excluded.hasSuffix("/") ? excluded : excluded + "/")
        }
    }

    static func normalizedRoots(_ roots: [URL]) -> (included: [URL], ignoredNested: [URL]) {
        let unique = Dictionary(grouping: roots.map(\.standardizedFileURL), by: \.path)
            .compactMap { $0.value.first }
            .sorted { $0.path.count < $1.path.count }

        var included: [URL] = []
        var ignoredNested: [URL] = []
        for candidate in unique {
            let candidatePath = candidate.path.hasSuffix("/") ? candidate.path : candidate.path + "/"
            let isNested = included.contains { root in
                let rootPath = root.path.hasSuffix("/") ? root.path : root.path + "/"
                return candidatePath.hasPrefix(rootPath)
            }
            if isNested {
                ignoredNested.append(candidate)
            } else {
                included.append(candidate)
            }
        }
        return (included, ignoredNested)
    }

    static func scannedFile(at url: URL, values: URLResourceValues) throws -> ScannedFile {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        let standardizedURL = url.standardizedFileURL
        let size = Int64(values.fileSize ?? (attributes[.size] as? NSNumber)?.intValue ?? 0)

        let fileSystemIdentifier = fileSystemIdentifier(
            at: standardizedURL,
            attributes: attributes
        )
        return ScannedFile(
            url: standardizedURL,
            size: size,
            allocatedSize: values.totalFileAllocatedSize.map(Int64.init),
            modificationDate: values.contentModificationDate,
            category: FileCategory.infer(from: standardizedURL),
            fileSystemIdentifier: fileSystemIdentifier,
            storageDevice: StorageDeviceResolver.profile(
                at: standardizedURL,
                values: values,
                fileSystemIdentifier: fileSystemIdentifier
            )
        )
    }

    static func fileSystemIdentifier(at url: URL) -> String {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        return fileSystemIdentifier(at: url.standardizedFileURL, attributes: attributes)
    }

    private static func fileSystemIdentifier(
        at url: URL,
        attributes: [FileAttributeKey: Any]?
    ) -> String {
        let device = (attributes?[.systemNumber] as? NSNumber)?.uint64Value ?? 0
        let inode = (attributes?[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0
        return (device == 0 && inode == 0)
            ? "path:\(url.standardizedFileURL.path)"
            : "\(device):\(inode)"
    }

}
