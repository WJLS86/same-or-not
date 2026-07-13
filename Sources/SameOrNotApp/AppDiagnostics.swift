import Foundation

struct AppDiagnosticEvent: Identifiable, Hashable {
    let id: UUID
    let date: Date
    let area: String
    let message: String

    init(id: UUID = UUID(), date: Date = Date(), area: String, message: String) {
        self.id = id
        self.date = date
        self.area = area
        self.message = message
    }
}

struct AppDiagnosticsRecorder {
    private(set) var events: [AppDiagnosticEvent] = []
    private let limit: Int

    init(limit: Int = 80) {
        self.limit = limit
    }

    mutating func record(area: String, error: Error) {
        record(area: area, message: error.localizedDescription)
    }

    mutating func record(area: String, message: String) {
        events.insert(AppDiagnosticEvent(area: area, message: message), at: 0)
        if events.count > limit {
            events = Array(events.prefix(limit))
        }
    }

    mutating func clear() {
        events.removeAll()
    }
}
