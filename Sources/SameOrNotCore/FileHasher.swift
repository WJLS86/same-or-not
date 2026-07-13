import CryptoKit
import Foundation

enum FileHasher {
    private static let sampleSize = 64 * 1024
    private static let streamChunkSize = 1024 * 1024

    static func sampleDigest(of file: ScannedFile, control: ScanControl) async throws -> String {
        try await control.checkpoint()

        let handle = try FileHandle(forReadingFrom: file.url)
        defer { try? handle.close() }

        var sample = Data(String(file.size).utf8)
        let maximumOffset = max(Int64(0), file.size - Int64(sampleSize))
        let offsets = Set<Int64>([
            0,
            maximumOffset / 2,
            maximumOffset
        ]).sorted()

        for offset in offsets {
            try await control.checkpoint()
            try handle.seek(toOffset: UInt64(offset))
            if let data = try handle.read(upToCount: sampleSize) {
                sample.append(data)
            }
        }

        return hex(SHA256.hash(data: sample))
    }

    static func fullDigest(of file: ScannedFile, control: ScanControl) async throws -> String {
        let handle = try FileHandle(forReadingFrom: file.url)
        defer { try? handle.close() }

        var hasher = SHA256()

        while true {
            try await control.checkpoint()
            guard let data = try handle.read(upToCount: streamChunkSize), !data.isEmpty else { break }
            hasher.update(data: data)
        }

        return hex(hasher.finalize())
    }

    static func contentsAreEqual(
        _ left: ScannedFile,
        _ right: ScannedFile,
        control: ScanControl
    ) async throws -> Bool {
        guard left.size == right.size else { return false }

        let leftHandle = try FileHandle(forReadingFrom: left.url)
        defer { try? leftHandle.close() }
        let rightHandle = try FileHandle(forReadingFrom: right.url)
        defer { try? rightHandle.close() }

        while true {
            try await control.checkpoint()
            let leftData = try leftHandle.read(upToCount: streamChunkSize)
            let rightData = try rightHandle.read(upToCount: streamChunkSize)

            if leftData != rightData { return false }
            if leftData == nil || leftData?.isEmpty == true { return true }
        }
    }

    private static func hex<D: Sequence>(_ digest: D) -> String where D.Element == UInt8 {
        digest.map { String(format: "%02x", $0) }.joined()
    }
}
