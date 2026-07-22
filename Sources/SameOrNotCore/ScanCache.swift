import CSQLite
import Foundation

public actor ScanCache {
    private let database: SQLiteConnection?
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    public init(fileURL: URL) {
        let sqliteURL = fileURL.deletingPathExtension().appendingPathExtension("sqlite")
        database = try? SQLiteConnection(fileURL: sqliteURL)
        try? database?.execute("""
            CREATE TABLE IF NOT EXISTS file_cache (
                path TEXT PRIMARY KEY,
                size INTEGER NOT NULL,
                mtime REAL NOT NULL,
                fsid TEXT NOT NULL,
                sample_digest TEXT,
                full_digest TEXT,
                image_signature BLOB,
                video_signature BLOB,
                last_access REAL NOT NULL
            );
            CREATE INDEX IF NOT EXISTS idx_file_cache_access ON file_cache(last_access);
            CREATE INDEX IF NOT EXISTS idx_file_cache_identity ON file_cache(fsid, size, mtime);
            CREATE TABLE IF NOT EXISTS archive_entries (
                archive_path TEXT NOT NULL REFERENCES file_cache(path) ON DELETE CASCADE,
                entry_path TEXT NOT NULL,
                entry_size INTEGER NOT NULL,
                content_hash TEXT NOT NULL,
                PRIMARY KEY (archive_path, entry_path)
            );
            CREATE INDEX IF NOT EXISTS idx_archive_entry_hash ON archive_entries(entry_size, content_hash);
            CREATE TABLE IF NOT EXISTS archive_entries_v3 (
                archive_path TEXT NOT NULL REFERENCES file_cache(path) ON DELETE CASCADE,
                entry_order INTEGER NOT NULL,
                entry_path TEXT NOT NULL,
                entry_size INTEGER NOT NULL,
                content_hash TEXT NOT NULL,
                PRIMARY KEY (archive_path, entry_order)
            );
            CREATE INDEX IF NOT EXISTS idx_archive_entry_v3_hash ON archive_entries_v3(entry_size, content_hash);
        """)
    }

    public func sampleDigest(for file: ScannedFile) -> String? {
        textValue(column: "sample_digest", for: file)
    }

    public func fullDigest(for file: ScannedFile) -> String? {
        textValue(column: "full_digest", for: file)
    }

    public func imageSignature(for file: ScannedFile) -> ImageSignature? {
        guard let data = dataValue(column: "image_signature", for: file) else { return nil }
        return try? decoder.decode(ImageSignature.self, from: data)
    }

    public func videoSignature(for file: ScannedFile) -> VideoSignature? {
        guard let data = dataValue(column: "video_signature", for: file) else { return nil }
        return try? decoder.decode(VideoSignature.self, from: data)
    }

    public func archiveEntries(for file: ScannedFile) -> [ArchiveEntrySignature]? {
        guard prepareRecord(for: file), let database else { return nil }
        return try? database.withStatement(
            "SELECT entry_path, entry_size, content_hash, entry_order FROM archive_entries_v3 WHERE archive_path=? ORDER BY entry_order"
        ) { statement in
            bindText(file.url.path, to: statement, at: 1)
            var results: [ArchiveEntrySignature] = []
            while sqlite3_step(statement) == SQLITE_ROW {
                guard let path = columnText(statement, at: 0), let hash = columnText(statement, at: 2) else { continue }
                results.append(ArchiveEntrySignature(
                    path: path,
                    size: sqlite3_column_int64(statement, 1),
                    contentHash: hash,
                    ordinal: Int(sqlite3_column_int64(statement, 3))
                ))
            }
            return results.isEmpty ? nil : results
        }
    }

    public func storeSampleDigest(_ digest: String, for file: ScannedFile) {
        storeText(digest, column: "sample_digest", for: file)
    }

    public func storeFullDigest(_ digest: String, for file: ScannedFile) {
        storeText(digest, column: "full_digest", for: file)
    }

    public func storeImageSignature(_ signature: ImageSignature, for file: ScannedFile) {
        storeData(try? encoder.encode(signature), column: "image_signature", for: file)
    }

    public func storeVideoSignature(_ signature: VideoSignature, for file: ScannedFile) {
        storeData(try? encoder.encode(signature), column: "video_signature", for: file)
    }

    public func storeArchiveEntries(_ entries: [ArchiveEntrySignature], for file: ScannedFile) {
        guard let database else { return }
        ensureRecord(for: file)
        try? database.transaction {
            try database.withStatement("DELETE FROM archive_entries_v3 WHERE archive_path=?") { statement in
                bindText(file.url.path, to: statement, at: 1)
                guard sqlite3_step(statement) == SQLITE_DONE else { throw SQLiteError.step(database.message) }
            }
            try database.withStatement(
                "INSERT INTO archive_entries_v3(archive_path, entry_order, entry_path, entry_size, content_hash) VALUES(?,?,?,?,?)"
            ) { statement in
                for entry in entries {
                    sqlite3_reset(statement)
                    sqlite3_clear_bindings(statement)
                    bindText(file.url.path, to: statement, at: 1)
                    sqlite3_bind_int64(statement, 2, Int64(entry.ordinal))
                    bindText(entry.path, to: statement, at: 3)
                    sqlite3_bind_int64(statement, 4, entry.size)
                    bindText(entry.contentHash, to: statement, at: 5)
                    guard sqlite3_step(statement) == SQLITE_DONE else { throw SQLiteError.step(database.message) }
                }
            }
        }
    }

    public func save() throws {
        guard let database else { return }
        try database.execute("""
            DELETE FROM file_cache
            WHERE path IN (
                SELECT path FROM file_cache ORDER BY last_access DESC LIMIT -1 OFFSET 100000
            );
            PRAGMA wal_checkpoint(PASSIVE);
        """)
    }

    public func clear() throws {
        guard let database else { return }
        try database.execute("DELETE FROM archive_entries_v3; DELETE FROM archive_entries; DELETE FROM file_cache; PRAGMA wal_checkpoint(TRUNCATE);")
    }

    private func prepareRecord(for file: ScannedFile) -> Bool {
        guard let database else { return false }
        let exactMatch = (try? database.withStatement(
            "SELECT 1 FROM file_cache WHERE path=? AND size=? AND mtime=? AND fsid=?"
        ) { statement in
            bindIdentity(file, to: statement)
            return sqlite3_step(statement) == SQLITE_ROW
        }) ?? false
        if exactMatch {
            touch(file)
            return true
        }

        guard !file.fileSystemIdentifier.hasPrefix("path:"),
              let previousPath = identityMatchedPath(for: file),
              previousPath != file.url.path else {
            return false
        }

        do {
            try database.transaction {
                try database.withStatement("DELETE FROM file_cache WHERE path=?") { statement in
                    bindText(file.url.path, to: statement, at: 1)
                    guard sqlite3_step(statement) == SQLITE_DONE else { throw SQLiteError.step(database.message) }
                }
                try database.withStatement("""
                    INSERT INTO file_cache(
                        path,size,mtime,fsid,sample_digest,full_digest,image_signature,video_signature,last_access
                    )
                    SELECT ?,size,mtime,fsid,sample_digest,full_digest,image_signature,video_signature,?
                    FROM file_cache WHERE path=?
                    """) { statement in
                    bindText(file.url.path, to: statement, at: 1)
                    sqlite3_bind_double(statement, 2, Date().timeIntervalSince1970)
                    bindText(previousPath, to: statement, at: 3)
                    guard sqlite3_step(statement) == SQLITE_DONE else { throw SQLiteError.step(database.message) }
                }
                try copyArchiveEntries(
                    from: previousPath,
                    to: file.url.path,
                    table: "archive_entries",
                    columns: "entry_path,entry_size,content_hash",
                    database: database
                )
                try copyArchiveEntries(
                    from: previousPath,
                    to: file.url.path,
                    table: "archive_entries_v3",
                    columns: "entry_order,entry_path,entry_size,content_hash",
                    database: database
                )
            }
            return true
        } catch {
            return false
        }
    }

    private func textValue(column: String, for file: ScannedFile) -> String? {
        guard prepareRecord(for: file), let database else { return nil }
        return try? database.withStatement("SELECT \(column) FROM file_cache WHERE path=?") { statement in
            bindText(file.url.path, to: statement, at: 1)
            guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
            return columnText(statement, at: 0)
        }
    }

    private func dataValue(column: String, for file: ScannedFile) -> Data? {
        guard prepareRecord(for: file), let database else { return nil }
        return try? database.withStatement("SELECT \(column) FROM file_cache WHERE path=?") { statement in
            bindText(file.url.path, to: statement, at: 1)
            guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
            return columnData(statement, at: 0)
        }
    }

    private func ensureRecord(for file: ScannedFile) {
        guard let database else { return }
        try? database.transaction {
            try database.withStatement(
                "DELETE FROM file_cache WHERE path=? AND (size<>? OR mtime<>? OR fsid<>?)"
            ) { statement in
                bindIdentity(file, to: statement)
                _ = sqlite3_step(statement)
            }
            try database.withStatement(
                "INSERT OR IGNORE INTO file_cache(path,size,mtime,fsid,last_access) VALUES(?,?,?,?,?)"
            ) { statement in
                bindIdentity(file, to: statement)
                sqlite3_bind_double(statement, 5, Date().timeIntervalSince1970)
                _ = sqlite3_step(statement)
            }
        }
    }

    private func storeText(_ value: String, column: String, for file: ScannedFile) {
        guard let database else { return }
        ensureRecord(for: file)
        try? database.withStatement("UPDATE file_cache SET \(column)=?, last_access=? WHERE path=?") { statement in
            bindText(value, to: statement, at: 1)
            sqlite3_bind_double(statement, 2, Date().timeIntervalSince1970)
            bindText(file.url.path, to: statement, at: 3)
            _ = sqlite3_step(statement)
        }
    }

    private func storeData(_ value: Data?, column: String, for file: ScannedFile) {
        guard let database else { return }
        ensureRecord(for: file)
        try? database.withStatement("UPDATE file_cache SET \(column)=?, last_access=? WHERE path=?") { statement in
            bindData(value, to: statement, at: 1)
            sqlite3_bind_double(statement, 2, Date().timeIntervalSince1970)
            bindText(file.url.path, to: statement, at: 3)
            _ = sqlite3_step(statement)
        }
    }

    private func touch(_ file: ScannedFile) {
        guard let database else { return }
        try? database.withStatement("UPDATE file_cache SET last_access=? WHERE path=?") { statement in
            sqlite3_bind_double(statement, 1, Date().timeIntervalSince1970)
            bindText(file.url.path, to: statement, at: 2)
            _ = sqlite3_step(statement)
        }
    }

    private func identityMatchedPath(for file: ScannedFile) -> String? {
        guard let database else { return nil }
        return try? database.withStatement(
            "SELECT path FROM file_cache WHERE fsid=? AND size=? AND mtime=? ORDER BY last_access DESC LIMIT 1"
        ) { statement in
            bindText(file.fileSystemIdentifier, to: statement, at: 1)
            sqlite3_bind_int64(statement, 2, file.size)
            sqlite3_bind_double(statement, 3, file.modificationDate?.timeIntervalSince1970 ?? 0)
            guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
            return columnText(statement, at: 0)
        }
    }

    private func copyArchiveEntries(
        from sourcePath: String,
        to destinationPath: String,
        table: String,
        columns: String,
        database: SQLiteConnection
    ) throws {
        try database.withStatement(
            "INSERT OR REPLACE INTO \(table)(archive_path,\(columns)) SELECT ?,\(columns) FROM \(table) WHERE archive_path=?"
        ) { statement in
            bindText(destinationPath, to: statement, at: 1)
            bindText(sourcePath, to: statement, at: 2)
            guard sqlite3_step(statement) == SQLITE_DONE else { throw SQLiteError.step(database.message) }
        }
    }

    private func bindIdentity(_ file: ScannedFile, to statement: OpaquePointer) {
        bindText(file.url.path, to: statement, at: 1)
        sqlite3_bind_int64(statement, 2, file.size)
        sqlite3_bind_double(statement, 3, file.modificationDate?.timeIntervalSince1970 ?? 0)
        bindText(file.fileSystemIdentifier, to: statement, at: 4)
    }
}
