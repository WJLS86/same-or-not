import Foundation
import SameOrNotCore

struct ScanCoordinator {
    private let scanner = DuplicateScanner()
    private let folderComparisonAnalyzer = FolderComparisonAnalyzer()

    func scanDuplicates(
        roots: [URL],
        control: ScanControl,
        options: ScanOptions,
        cache: ScanCache,
        onProgress: @escaping @Sendable (ScanProgress) -> Void
    ) async throws -> ScanResult {
        try await scanner.scan(
            roots: roots,
            control: control,
            options: options,
            cache: cache,
            onProgress: onProgress
        )
    }

    func compareFolders(
        roots: [URL],
        control: ScanControl,
        options: ScanOptions,
        cache: ScanCache,
        onProgress: @escaping @Sendable (ScanProgress) -> Void
    ) async throws -> FolderComparisonResult {
        try await folderComparisonAnalyzer.compare(
            roots: roots,
            control: control,
            options: options,
            cache: cache,
            onProgress: onProgress
        )
    }
}
