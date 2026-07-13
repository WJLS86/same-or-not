import CSQLite
import Foundation

final class ArchiveContentIndex {
    private struct ArchivePair: Hashable {
        let left: String
        let right: String

        init(_ first: String, _ second: String) {
            if first < second {
                left = first
                right = second
            } else {
                left = second
                right = first
            }
        }
    }

    private struct Fingerprint: Hashable {
        let size: Int64
        let hash: String
    }

    private struct LoadedContentItem {
        let item: ArchiveContentItem
        let archivePath: String?
    }

    private let database: SQLiteConnection
    private let fileURL: URL

    init() throws {
        fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("SameOrNot-ArchiveIndex-\(UUID().uuidString).sqlite")
        database = try SQLiteConnection(fileURL: fileURL)
        try database.execute("""
            CREATE TABLE content_items (
                id TEXT PRIMARY KEY,
                kind INTEGER NOT NULL,
                name TEXT NOT NULL,
                location TEXT NOT NULL,
                size INTEGER NOT NULL,
                content_hash TEXT NOT NULL,
                file_url TEXT,
                archive_path TEXT,
                entry_order INTEGER
            );
            CREATE INDEX idx_content_duplicate ON content_items(size, content_hash);
            CREATE INDEX idx_content_archive ON content_items(archive_path, entry_order);
        """)
    }

    deinit {
        let paths = [fileURL.path, fileURL.path + "-wal", fileURL.path + "-shm"]
        for path in paths { try? FileManager.default.removeItem(atPath: path) }
    }

    func insertRegularFile(_ file: ScannedFile, digest: String) throws {
        try database.withStatement("""
            INSERT OR REPLACE INTO content_items(
                id,kind,name,location,size,content_hash,file_url,archive_path,entry_order
            ) VALUES(?,?,?,?,?,?,?,NULL,NULL)
        """) { statement in
            bindText("file:\(file.id)", to: statement, at: 1)
            sqlite3_bind_int(statement, 2, 0)
            bindText(file.name, to: statement, at: 3)
            bindText(file.url.deletingLastPathComponent().path, to: statement, at: 4)
            sqlite3_bind_int64(statement, 5, file.size)
            bindText(digest, to: statement, at: 6)
            bindText(file.url.path, to: statement, at: 7)
            guard sqlite3_step(statement) == SQLITE_DONE else { throw SQLiteError.step(database.message) }
        }
    }

    func insertArchiveEntries(_ entries: [ArchiveEntrySignature], archive: ScannedFile) throws {
        try database.transaction {
            try database.withStatement("""
                INSERT OR REPLACE INTO content_items(
                    id,kind,name,location,size,content_hash,file_url,archive_path,entry_order
                ) VALUES(?,?,?,?,?,?,NULL,?,?)
            """) { statement in
                for entry in entries {
                    sqlite3_reset(statement)
                    sqlite3_clear_bindings(statement)
                    bindText("archive:\(archive.id)::\(entry.ordinal)", to: statement, at: 1)
                    sqlite3_bind_int(statement, 2, 1)
                    bindText((entry.path as NSString).lastPathComponent, to: statement, at: 3)
                    bindText("\(archive.url.path) ▸ \(entry.path)", to: statement, at: 4)
                    sqlite3_bind_int64(statement, 5, entry.size)
                    bindText(entry.contentHash, to: statement, at: 6)
                    bindText(archive.url.path, to: statement, at: 7)
                    sqlite3_bind_int64(statement, 8, Int64(entry.ordinal))
                    guard sqlite3_step(statement) == SQLITE_DONE else { throw SQLiteError.step(database.message) }
                }
            }
        }
    }

    func archiveEntrySizes() throws -> Set<Int64> {
        try database.withStatement("SELECT DISTINCT size FROM content_items WHERE kind=1") { statement in
            var sizes = Set<Int64>()
            while sqlite3_step(statement) == SQLITE_ROW {
                sizes.insert(sqlite3_column_int64(statement, 0))
            }
            return sizes
        }
    }

    func duplicateGroups(
        sensitivity: SimilaritySensitivity,
        maximumLoadedItems: Int = 50_000
    ) throws -> (groups: [ArchiveDuplicateGroup], truncated: Bool) {
        let acceptedPairs = try qualifyingArchivePairs(sensitivity: sensitivity)
        var groups: [ArchiveDuplicateGroup] = []
        var loadedItems = 0
        var truncated = false

        try database.withStatement("""
            SELECT size, content_hash
            FROM content_items
            GROUP BY size, content_hash
            HAVING COUNT(*) > 1 AND SUM(kind = 1) > 0
            ORDER BY size DESC
        """) { groupStatement in
            while sqlite3_step(groupStatement) == SQLITE_ROW {
                if loadedItems >= maximumLoadedItems {
                    truncated = true
                    break
                }
                let size = sqlite3_column_int64(groupStatement, 0)
                guard let hash = columnText(groupStatement, at: 1) else { continue }
                let loaded = try loadItems(size: size, hash: hash)
                let filtered = filterItems(loaded, acceptedPairs: acceptedPairs)
                guard filtered.count > 1 else { continue }

                let available = maximumLoadedItems - loadedItems
                if filtered.count > available {
                    truncated = true
                }
                let items = Array(filtered.prefix(available))
                guard items.count > 1 else { break }
                groups.append(ArchiveDuplicateGroup(
                    id: "archive-content-\(size):\(hash)",
                    files: items.map(\.item)
                ))
                loadedItems += items.count
            }
        }
        return (groups, truncated)
    }

    private func qualifyingArchivePairs(sensitivity: SimilaritySensitivity) throws -> Set<ArchivePair> {
        var uniqueCounts: [String: Int] = [:]
        try database.withStatement("""
            SELECT archive_path, COUNT(*)
            FROM (
                SELECT DISTINCT archive_path, size, content_hash
                FROM content_items WHERE kind=1
            )
            GROUP BY archive_path
        """) { statement in
            while sqlite3_step(statement) == SQLITE_ROW {
                guard let path = columnText(statement, at: 0) else { continue }
                uniqueCounts[path] = Int(sqlite3_column_int64(statement, 1))
            }
        }

        var accepted = Set<ArchivePair>()
        try database.withStatement("""
            WITH unique_entries AS (
                SELECT DISTINCT archive_path, size, content_hash
                FROM content_items WHERE kind=1
            )
            SELECT left_items.archive_path, right_items.archive_path, COUNT(*)
            FROM unique_entries AS left_items
            JOIN unique_entries AS right_items
              ON left_items.size = right_items.size
             AND left_items.content_hash = right_items.content_hash
             AND left_items.archive_path < right_items.archive_path
            GROUP BY left_items.archive_path, right_items.archive_path
        """) { statement in
            while sqlite3_step(statement) == SQLITE_ROW {
                guard let left = columnText(statement, at: 0),
                      let right = columnText(statement, at: 1),
                      let leftCount = uniqueCounts[left],
                      let rightCount = uniqueCounts[right] else { continue }
                let sharedCount = Int(sqlite3_column_int64(statement, 2))
                guard sharedCount >= sensitivity.archiveMinimumMatchCount else { continue }

                let denominator = max(leftCount, rightCount)
                guard denominator > 0 else { continue }
                let overlap = Double(sharedCount) / Double(denominator)
                guard overlap >= sensitivity.archiveOverlapThreshold else { continue }
                if sensitivity == .strict, sharedCount != leftCount || sharedCount != rightCount {
                    continue
                }
                guard try passesCoverSampling(left: left, right: right) else { continue }
                accepted.insert(ArchivePair(left, right))
            }
        }
        return accepted
    }

    /// 如果两个压缩包共享封面，再从条目较少的一侧按 1/3、2/3 位置抽取两个非封面文件，
    /// 两个指纹都必须存在于另一侧。最终仍需通过整体重合度阈值。
    private func passesCoverSampling(left: String, right: String) throws -> Bool {
        guard try hasSharedCover(left: left, right: right) else { return true }

        let leftEntries = try nonCoverFingerprints(in: left)
        let rightEntries = try nonCoverFingerprints(in: right)
        let source = leftEntries.count <= rightEntries.count ? leftEntries : rightEntries
        let destination = Set(leftEntries.count <= rightEntries.count ? rightEntries : leftEntries)
        guard source.count >= 2 else { return false }

        let firstIndex = min(source.count - 1, source.count / 3)
        var secondIndex = min(source.count - 1, (source.count * 2) / 3)
        if secondIndex == firstIndex { secondIndex = source.count - 1 }
        return destination.contains(source[firstIndex]) && destination.contains(source[secondIndex])
    }

    private func hasSharedCover(left: String, right: String) throws -> Bool {
        try database.withStatement("""
            SELECT left_items.name, right_items.name
            FROM content_items AS left_items
            JOIN content_items AS right_items
              ON left_items.size = right_items.size
             AND left_items.content_hash = right_items.content_hash
            WHERE left_items.kind=1 AND right_items.kind=1
              AND left_items.archive_path=? AND right_items.archive_path=?
        """) { statement in
            bindText(left, to: statement, at: 1)
            bindText(right, to: statement, at: 2)
            while sqlite3_step(statement) == SQLITE_ROW {
                let leftName = columnText(statement, at: 0) ?? ""
                let rightName = columnText(statement, at: 1) ?? ""
                if isCoverName(leftName) || isCoverName(rightName) { return true }
            }
            return false
        }
    }

    private func nonCoverFingerprints(in archivePath: String) throws -> [Fingerprint] {
        try database.withStatement("""
            SELECT name, size, content_hash
            FROM content_items
            WHERE kind=1 AND archive_path=?
            ORDER BY entry_order, name
        """) { statement in
            bindText(archivePath, to: statement, at: 1)
            var result: [Fingerprint] = []
            var seen = Set<Fingerprint>()
            while sqlite3_step(statement) == SQLITE_ROW {
                let name = columnText(statement, at: 0) ?? ""
                guard !isCoverName(name), let hash = columnText(statement, at: 2) else { continue }
                let fingerprint = Fingerprint(size: sqlite3_column_int64(statement, 1), hash: hash)
                if seen.insert(fingerprint).inserted { result.append(fingerprint) }
            }
            return result
        }
    }

    private func loadItems(size: Int64, hash: String) throws -> [LoadedContentItem] {
        try database.withStatement("""
            SELECT id, kind, name, location, size, content_hash, file_url, archive_path
            FROM content_items WHERE size=? AND content_hash=? ORDER BY location
        """) { statement in
            sqlite3_bind_int64(statement, 1, size)
            bindText(hash, to: statement, at: 2)
            var result: [LoadedContentItem] = []
            while sqlite3_step(statement) == SQLITE_ROW {
                guard let id = columnText(statement, at: 0),
                      let name = columnText(statement, at: 2),
                      let location = columnText(statement, at: 3),
                      let contentHash = columnText(statement, at: 5) else { continue }
                let filePath = columnText(statement, at: 6)
                let archivePath = columnText(statement, at: 7)
                result.append(LoadedContentItem(
                    item: ArchiveContentItem(
                        id: id,
                        kind: sqlite3_column_int(statement, 1) == 1 ? .archiveEntry : .regularFile,
                        name: name,
                        location: location,
                        size: sqlite3_column_int64(statement, 4),
                        contentHash: contentHash,
                        fileURL: filePath.map { URL(fileURLWithPath: $0) },
                        archiveURL: archivePath.map { URL(fileURLWithPath: $0) }
                    ),
                    archivePath: archivePath
                ))
            }
            return result
        }
    }

    private func filterItems(
        _ loaded: [LoadedContentItem],
        acceptedPairs: Set<ArchivePair>
    ) -> [LoadedContentItem] {
        let regularItems = loaded.filter { $0.item.kind == .regularFile }
        if !regularItems.isEmpty {
            // 压缩包条目与外部普通文件相同是确定的逐文件重复，不受压缩包整体相似度影响。
            return loaded
        }

        let archiveItems = Dictionary(grouping: loaded.compactMap { item -> LoadedContentItem? in
            item.archivePath == nil ? nil : item
        }, by: { $0.archivePath! })
        let archivePaths = Array(archiveItems.keys)
        var allowedPaths = Set<String>()

        for path in archivePaths where (archiveItems[path]?.count ?? 0) > 1 {
            allowedPaths.insert(path)
        }
        for leftIndex in archivePaths.indices {
            for rightIndex in archivePaths.indices where rightIndex > leftIndex {
                let pair = ArchivePair(archivePaths[leftIndex], archivePaths[rightIndex])
                if acceptedPairs.contains(pair) {
                    allowedPaths.insert(pair.left)
                    allowedPaths.insert(pair.right)
                }
            }
        }
        return loaded.filter { item in
            item.archivePath.map { allowedPaths.contains($0) } ?? false
        }
    }

    private func isCoverName(_ name: String) -> Bool {
        let stem = (name as NSString).deletingPathExtension
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        return stem == "cover" || stem == "folder" || stem == "front" ||
            stem == "封面" || stem.contains("cover") || stem.contains("封面")
    }
}
