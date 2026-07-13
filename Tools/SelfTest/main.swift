import Foundation
import SameOrNotCore

enum SelfTestError: Error, CustomStringConvertible {
    case failed(String)

    var description: String {
        switch self {
        case .failed(let message): return message
        }
    }
}

@main
struct SelfTest {
    static func main() async throws {
        try await exactDuplicateScenario()
        try await emptyFileScenario()
        try await hardLinkScenario()
        try await overlappingRootsScenario()
        try await sameSizeDifferentContentScenario()
        try await archiveWeakEvidenceScenario()
        try await folderComparisonScenario()
        print("自检通过：7/7")
    }

    private static func exactDuplicateScenario() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }

        try Data("相同内容".utf8).write(to: folder.appendingPathComponent("照片.jpg"))
        try Data("相同内容".utf8).write(to: folder.appendingPathComponent("归档.zip"))
        try Data("不同内容".utf8).write(to: folder.appendingPathComponent("视频.mp4"))

        let result = try await scan(folder)
        try require(result.totalFiles == 3, "精确重复场景：文件总数不正确")
        try require(result.groups.count == 1, "精确重复场景：重复组数量不正确")
        try require(Set(result.groups[0].files.map(\.name)) == ["照片.jpg", "归档.zip"], "精确重复场景：识别结果不正确")
        print("通过：只识别字节完全相同的文件")
    }

    private static func emptyFileScenario() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }

        _ = FileManager.default.createFile(atPath: folder.appendingPathComponent("空白一.txt").path, contents: Data())
        _ = FileManager.default.createFile(atPath: folder.appendingPathComponent("空白二.mov").path, contents: Data())

        let result = try await scan(folder)
        try require(result.groups.count == 1 && result.groups[0].files.count == 2, "空文件场景：未识别重复空文件")
        print("通过：重复空文件")
    }

    private static func hardLinkScenario() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }

        let original = folder.appendingPathComponent("原文件.dat")
        let hardLink = folder.appendingPathComponent("硬链接.dat")
        let actualCopy = folder.appendingPathComponent("真实副本.dat")
        let data = Data(repeating: 0xAB, count: 128 * 1024)

        try data.write(to: original)
        try FileManager.default.linkItem(at: original, to: hardLink)
        try data.write(to: actualCopy)

        let result = try await scan(folder)
        try require(result.totalFiles == 2, "硬链接场景：同一物理文件被重复计数")
        try require(result.groups.count == 1 && result.groups[0].files.count == 2, "硬链接场景：真实副本识别不正确")
        print("通过：硬链接不夸大可释放空间")
    }

    private static func overlappingRootsScenario() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }

        let nested = folder.appendingPathComponent("里面", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        try Data("重复".utf8).write(to: folder.appendingPathComponent("外面.txt"))
        try Data("重复".utf8).write(to: nested.appendingPathComponent("里面.txt"))

        let result = try await DuplicateScanner().scan(
            roots: [nested, folder],
            control: ScanControl(),
            options: ScanOptions(
                enableSimilarImages: false,
                enableSimilarVideos: false,
                enableArchiveAnalysis: false
            )
        )
        try require(result.totalFiles == 2 && result.groups.count == 1, "重叠目录场景：文件被重复枚举")
        print("通过：重叠扫描目录自动去重")
    }

    private static func sameSizeDifferentContentScenario() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }

        var left = Data(repeating: 0x01, count: 512 * 1024)
        var right = left
        left[250_000] = 0x02
        right[250_000] = 0x03
        try left.write(to: folder.appendingPathComponent("左.bin"))
        try right.write(to: folder.appendingPathComponent("右.bin"))

        let result = try await scan(folder)
        try require(result.groups.isEmpty, "同大小不同内容场景：出现误判")
        print("通过：同大小但内容不同的文件不会误判")
    }

    private static func archiveWeakEvidenceScenario() async throws {
        let parent = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: parent) }
        let scanRoot = parent.appendingPathComponent("scan-root", isDirectory: true)
        try FileManager.default.createDirectory(at: scanRoot, withIntermediateDirectories: true)

        let cover = Data("同一张封面".utf8)
        try makeZip(
            at: scanRoot.appendingPathComponent("第一包.zip"),
            sourceFolder: parent.appendingPathComponent("source-a", isDirectory: true),
            entries: [
                ("cover.jpg", cover),
                ("001.jpg", Data("第一包独有页面".utf8))
            ]
        )
        try makeZip(
            at: scanRoot.appendingPathComponent("第二包.zip"),
            sourceFolder: parent.appendingPathComponent("source-b", isDirectory: true),
            entries: [
                ("封面.jpg", cover),
                ("011.jpg", Data("第二包独有页面".utf8))
            ]
        )

        let result = try await DuplicateScanner().scan(
            roots: [scanRoot],
            control: ScanControl(),
            options: ScanOptions(
                enableSimilarImages: false,
                enableSimilarVideos: false,
                enableArchiveAnalysis: true
            )
        )
        try require(result.archiveGroups.isEmpty, "压缩包弱证据场景：共享封面被误判为重复内容")
        print("通过：压缩包共享封面不会单独触发重复")
    }

    private static func folderComparisonScenario() async throws {
        let parent = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: parent) }

        let left = parent.appendingPathComponent("位置A", isDirectory: true)
        let right = parent.appendingPathComponent("位置B", isDirectory: true)
        let leftFolder = left.appendingPathComponent("原始名称", isDirectory: true)
        let rightFolder = right.appendingPathComponent("另一个名称", isDirectory: true)
        try FileManager.default.createDirectory(at: leftFolder, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: rightFolder, withIntermediateDirectories: true)
        try Data("跨位置相同内容".utf8).write(to: leftFolder.appendingPathComponent("001.txt"))
        try Data("跨位置相同内容".utf8).write(to: rightFolder.appendingPathComponent("renamed.bin"))

        let result = try await FolderComparisonAnalyzer().compare(
            roots: [left, right],
            control: ScanControl(),
            options: ScanOptions(
                enableSimilarImages: false,
                enableSimilarVideos: false,
                enableArchiveAnalysis: false
            )
        )
        try require(result.fileGroups.count == 1, "文件夹对比场景：跨位置重复文件未识别")
        print("通过：文件夹对比识别跨位置重复文件")
    }

    private static func scan(_ folder: URL) async throws -> ScanResult {
        try await DuplicateScanner().scan(
            roots: [folder],
            control: ScanControl(),
            options: ScanOptions(
                enableSimilarImages: false,
                enableSimilarVideos: false,
                enableArchiveAnalysis: false
            )
        )
    }

    private static func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("SameOrNotSelfTest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private static func makeZip(
        at archive: URL,
        sourceFolder: URL,
        entries: [(String, Data)]
    ) throws {
        try FileManager.default.createDirectory(at: sourceFolder, withIntermediateDirectories: true)
        for (name, data) in entries {
            try data.write(to: sourceFolder.appendingPathComponent(name))
        }
        try runProcess(
            "/usr/bin/zip",
            arguments: ["-q", archive.path] + entries.map(\.0),
            currentDirectory: sourceFolder
        )
    }

    private static func runProcess(_ path: String, arguments: [String], currentDirectory: URL? = nil) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.currentDirectoryURL = currentDirectory
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        if process.terminationStatus != 0 { throw SelfTestError.failed("命令执行失败：\(path)") }
    }

    private static func require(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        if !condition() { throw SelfTestError.failed(message) }
    }
}
