import Foundation

public struct TrashFailure: Identifiable, Hashable, Sendable {
    public let id = UUID()
    public let path: String
    public let message: String

    public init(path: String, message: String) {
        self.path = path
        self.message = message
    }
}

public struct TrashResult: Sendable {
    public let trashedPaths: Set<String>
    public let failures: [TrashFailure]

    public init(trashedPaths: Set<String>, failures: [TrashFailure]) {
        self.trashedPaths = trashedPaths
        self.failures = failures
    }
}

public struct TrashService: Sendable {
    public init() {}

    public func moveToTrash(urls: [URL]) async -> TrashResult {
        var trashedPaths = Set<String>()
        var failures: [TrashFailure] = []

        // 串行处理，避免同一磁盘上同时移动大量文件导致 Finder/磁盘压力。
        for url in urls {
            do {
                var resultingURL: NSURL?
                try FileManager.default.trashItem(at: url, resultingItemURL: &resultingURL)
                trashedPaths.insert(url.path)
            } catch {
                failures.append(TrashFailure(path: url.path, message: error.localizedDescription))
            }
        }

        return TrashResult(trashedPaths: trashedPaths, failures: failures)
    }
}
