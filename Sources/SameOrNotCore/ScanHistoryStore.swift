import Foundation

public actor ScanHistoryStore {
    private let fileURL: URL
    private var records: [ScanHistoryRecord]

    public init(fileURL: URL) {
        self.fileURL = fileURL
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([ScanHistoryRecord].self, from: data) {
            records = decoded
        } else {
            records = []
        }
    }

    public func all() -> [ScanHistoryRecord] {
        records.sorted { $0.date > $1.date }
    }

    public func append(_ record: ScanHistoryRecord) throws {
        records.insert(record, at: 0)
        if records.count > 50 { records = Array(records.prefix(50)) }
        try save()
    }

    public func clear() throws {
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
