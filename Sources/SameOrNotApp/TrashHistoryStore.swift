import Foundation

struct TrashHistoryRecord: Identifiable, Codable, Hashable {
    let id: UUID
    let date: Date
    let workMode: String
    let requestedItemCount: Int
    let movedItemCount: Int
    let failedItemCount: Int
    let nominalSize: Int64
    let keepRule: String
    let paths: [String]

    init(
        id: UUID = UUID(),
        date: Date = Date(),
        workMode: String,
        requestedItemCount: Int,
        movedItemCount: Int,
        failedItemCount: Int,
        nominalSize: Int64,
        keepRule: String,
        paths: [String]
    ) {
        self.id = id
        self.date = date
        self.workMode = workMode
        self.requestedItemCount = requestedItemCount
        self.movedItemCount = movedItemCount
        self.failedItemCount = failedItemCount
        self.nominalSize = nominalSize
        self.keepRule = keepRule
        self.paths = paths
    }
}

actor TrashHistoryStore {
    private let fileURL: URL
    private var records: [TrashHistoryRecord]

    init(fileURL: URL) {
        self.fileURL = fileURL
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([TrashHistoryRecord].self, from: data) {
            records = decoded
        } else {
            records = []
        }
    }

    func all() -> [TrashHistoryRecord] {
        records.sorted { $0.date > $1.date }
    }

    func append(_ record: TrashHistoryRecord) throws {
        records.insert(record, at: 0)
        if records.count > 80 { records = Array(records.prefix(80)) }
        try save()
    }

    func clear() throws {
        records.removeAll()
        if FileManager.default.fileExists(atPath: fileURL.path) {
            try FileManager.default.removeItem(at: fileURL)
        }
    }

    private func save() throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(records)
        try data.write(to: fileURL, options: .atomic)
    }
}
