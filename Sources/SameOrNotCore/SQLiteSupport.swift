import CSQLite
import Foundation

let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

final class SQLiteConnection {
    private var handle: OpaquePointer?

    init(fileURL: URL) throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let flags = SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(fileURL.path, &handle, flags, nil) == SQLITE_OK else {
            throw SQLiteError.open(message)
        }
        try execute("PRAGMA journal_mode=WAL")
        try execute("PRAGMA synchronous=NORMAL")
        try execute("PRAGMA foreign_keys=ON")
        try execute("PRAGMA temp_store=FILE")
        try execute("PRAGMA cache_size=-8192")
    }

    deinit { sqlite3_close(handle) }

    var message: String {
        handle.flatMap { sqlite3_errmsg($0) }.map(String.init(cString:)) ?? "SQLite 未知错误"
    }

    func execute(_ sql: String) throws {
        guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else {
            throw SQLiteError.execute(message)
        }
    }

    func prepare(_ sql: String) throws -> OpaquePointer {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw SQLiteError.prepare(message)
        }
        return statement
    }

    func withStatement<T>(_ sql: String, _ body: (OpaquePointer) throws -> T) throws -> T {
        let statement = try prepare(sql)
        defer { sqlite3_finalize(statement) }
        return try body(statement)
    }

    func transaction(_ body: () throws -> Void) throws {
        try execute("BEGIN IMMEDIATE")
        do {
            try body()
            try execute("COMMIT")
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }
}

enum SQLiteError: LocalizedError {
    case open(String)
    case execute(String)
    case prepare(String)
    case step(String)

    var errorDescription: String? {
        switch self {
        case .open(let message): return "无法打开本地索引：\(message)"
        case .execute(let message): return "本地索引执行失败：\(message)"
        case .prepare(let message): return "本地索引准备失败：\(message)"
        case .step(let message): return "本地索引写入失败：\(message)"
        }
    }
}

@inline(__always)
func bindText(_ value: String, to statement: OpaquePointer, at index: Int32) {
    sqlite3_bind_text(statement, index, value, -1, sqliteTransient)
}

@inline(__always)
func bindData(_ value: Data?, to statement: OpaquePointer, at index: Int32) {
    guard let value else {
        sqlite3_bind_null(statement, index)
        return
    }
    _ = value.withUnsafeBytes { bytes in
        sqlite3_bind_blob(statement, index, bytes.baseAddress, Int32(value.count), sqliteTransient)
    }
}

func columnText(_ statement: OpaquePointer, at index: Int32) -> String? {
    guard let text = sqlite3_column_text(statement, index) else { return nil }
    return String(cString: text)
}

func columnData(_ statement: OpaquePointer, at index: Int32) -> Data? {
    guard let bytes = sqlite3_column_blob(statement, index) else { return nil }
    let count = Int(sqlite3_column_bytes(statement, index))
    return Data(bytes: bytes, count: count)
}
