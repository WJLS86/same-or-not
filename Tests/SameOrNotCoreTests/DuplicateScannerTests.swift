import Foundation
import Testing
@testable import SameOrNotCore

@Suite("重复文件扫描")
struct DuplicateScannerTests {
    @Test("只识别字节完全相同的文件")
    func findsOnlyByteForByteDuplicates() async throws {
        let folder = try makeTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }

        try Data("相同内容".utf8).write(to: folder.appendingPathComponent("照片.jpg"))
        try Data("相同内容".utf8).write(to: folder.appendingPathComponent("归档.zip"))
        try Data("不同内容".utf8).write(to: folder.appendingPathComponent("视频.mp4"))

        let result = try await DuplicateScanner().scan(
            roots: [folder],
            control: ScanControl(),
            options: exactOnlyOptions
        )

        #expect(result.totalFiles == 3)
        #expect(result.groups.count == 1)
        #expect(Set(result.groups[0].files.map(\.name)) == Set(["照片.jpg", "归档.zip"]))
        #expect(result.duplicateFileCount == 1)
    }

    @Test("识别重复空文件")
    func findsDuplicateEmptyFiles() async throws {
        let folder = try makeTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }

        _ = FileManager.default.createFile(atPath: folder.appendingPathComponent("空白一.txt").path, contents: Data())
        _ = FileManager.default.createFile(atPath: folder.appendingPathComponent("空白二.mov").path, contents: Data())

        let result = try await DuplicateScanner().scan(
            roots: [folder],
            control: ScanControl(),
            options: exactOnlyOptions
        )

        #expect(result.groups.count == 1)
        #expect(result.groups[0].fileSize == 0)
        #expect(result.groups[0].files.count == 2)
    }

    @Test("0KB 媒体不参与相似媒体判断")
    func zeroByteMediaFilesAreExcludedFromSimilarMedia() async throws {
        let folder = try makeTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }

        _ = FileManager.default.createFile(atPath: folder.appendingPathComponent("空视频一.mp4").path, contents: Data())
        _ = FileManager.default.createFile(atPath: folder.appendingPathComponent("空视频二.mp4").path, contents: Data())
        _ = FileManager.default.createFile(atPath: folder.appendingPathComponent("空图片一.jpg").path, contents: Data())
        _ = FileManager.default.createFile(atPath: folder.appendingPathComponent("空图片二.jpg").path, contents: Data())

        let result = try await DuplicateScanner().scan(
            roots: [folder],
            control: ScanControl(),
            options: ScanOptions(
                enableSimilarImages: true,
                enableSimilarVideos: true,
                enableArchiveAnalysis: false
            )
        )

        #expect(result.similarGroups.isEmpty)
    }

    @Test("同名或相似名称文件夹会先标出并跳过内部文件级对比")
    func similarFolderNamesSkipDescendantFileComparison() async throws {
        let folder = try makeTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }

        let first = folder.appendingPathComponent("SSIS-111", isDirectory: true)
        let second = folder.appendingPathComponent("ssis-111-ch", isDirectory: true)
        try FileManager.default.createDirectory(at: first, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: second, withIntermediateDirectories: true)
        try Data("同一份内容".utf8).write(to: first.appendingPathComponent("001.jpg"))
        try Data("同一份内容".utf8).write(to: second.appendingPathComponent("完全不同文件名.bin"))

        let result = try await DuplicateScanner().scan(
            roots: [folder],
            control: ScanControl(),
            options: exactOnlyOptions
        )

        #expect(result.groups.isEmpty)
        #expect(result.totalFiles == 0)
        #expect(result.similarFolderGroups.count == 1)
        #expect(Set(result.similarFolderGroups[0].members.map(\.name)) == Set(["SSIS-111", "ssis-111-ch"]))
        #expect(result.similarFolderGroups[0].similarityScore >= 90)
    }

    @Test("AI 后缀的第一级文件夹识别为相似文件夹")
    func aiSuffixFirstLevelFoldersAreSimilar() async throws {
        let folder = try makeTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }

        let first = folder.appendingPathComponent("ssis-112", isDirectory: true)
        let second = folder.appendingPathComponent("ssis-112-AI", isDirectory: true)
        try FileManager.default.createDirectory(at: first, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: second, withIntermediateDirectories: true)

        let result = try await DuplicateScanner().scan(
            roots: [folder],
            control: ScanControl(),
            options: exactOnlyOptions
        )

        #expect(result.similarFolderGroups.count == 1)
        #expect(Set(result.similarFolderGroups[0].members.map(\.name)) == Set(["ssis-112", "ssis-112-AI"]))
        #expect(result.similarFolderGroups[0].similarityScore >= 90)
    }

    @Test("未知后缀的编号前缀文件夹识别为相似文件夹")
    func numberedPrefixFoldersWithUnknownSuffixAreSimilar() async throws {
        let folder = try makeTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }

        let first = folder.appendingPathComponent("ssis-113", isDirectory: true)
        let second = folder.appendingPathComponent("ssis-113-uncensored-v2", isDirectory: true)
        try FileManager.default.createDirectory(at: first, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: second, withIntermediateDirectories: true)

        let result = try await DuplicateScanner().scan(
            roots: [folder],
            control: ScanControl(),
            options: exactOnlyOptions
        )

        #expect(result.similarFolderGroups.count == 1)
        #expect(Set(result.similarFolderGroups[0].members.map(\.name)) == Set(["ssis-113", "ssis-113-uncensored-v2"]))
        #expect(result.similarFolderGroups[0].similarityScore >= 90)
    }

    @Test("字母数字连写和分段编号文件夹识别为相似文件夹")
    func compactAndSeparatedNumberedFoldersAreSimilar() async throws {
        let folder = try makeTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }

        let first = folder.appendingPathComponent("ssis112", isDirectory: true)
        let second = folder.appendingPathComponent("ssis-112", isDirectory: true)
        try FileManager.default.createDirectory(at: first, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: second, withIntermediateDirectories: true)

        let result = try await DuplicateScanner().scan(
            roots: [folder],
            control: ScanControl(),
            options: exactOnlyOptions
        )

        #expect(result.similarFolderGroups.count == 1)
        #expect(Set(result.similarFolderGroups[0].members.map(\.name)) == Set(["ssis112", "ssis-112"]))
        #expect(result.similarFolderGroups[0].similarityScore >= 90)
    }

    @Test("纯数字文件夹和副本后缀识别为相似文件夹")
    func numericFolderAndCopySuffixAreSimilar() async throws {
        let folder = try makeTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }

        try FileManager.default.createDirectory(
            at: folder.appendingPathComponent("1122", isDirectory: true),
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: folder.appendingPathComponent("1122-副本", isDirectory: true),
            withIntermediateDirectories: true
        )

        let result = try await DuplicateScanner().scan(
            roots: [folder],
            control: ScanControl(),
            options: exactOnlyOptions
        )

        #expect(result.similarFolderGroups.count == 1)
        #expect(Set(result.similarFolderGroups[0].members.map(\.name)) == Set(["1122", "1122-副本"]))
        #expect(result.similarFolderGroups[0].similarityScore >= 90)
    }

    @Test("编号主体、括号序号和副本后缀识别为相似文件夹")
    func compactNumberedFolderWithParenthesizedCounterAndCopySuffixAreSimilar() async throws {
        let folder = try makeTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }

        for name in ["ssis112", "ssis112（100）", "ssis112-副本"] {
            try FileManager.default.createDirectory(
                at: folder.appendingPathComponent(name, isDirectory: true),
                withIntermediateDirectories: true
            )
        }

        let result = try await DuplicateScanner().scan(
            roots: [folder],
            control: ScanControl(),
            options: exactOnlyOptions
        )

        #expect(result.similarFolderGroups.count == 1)
        #expect(Set(result.similarFolderGroups[0].members.map(\.name)) == Set(["ssis112", "ssis112（100）", "ssis112-副本"]))
        #expect(result.similarFolderGroups[0].similarityScore >= 90)
    }

    @Test("非完整分段前缀不会误判为相似文件夹")
    func partialPrefixFoldersAreNotSimilar() async throws {
        let folder = try makeTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }

        try FileManager.default.createDirectory(
            at: folder.appendingPathComponent("ssis-11", isDirectory: true),
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: folder.appendingPathComponent("ssis-112-AI", isDirectory: true),
            withIntermediateDirectories: true
        )

        let result = try await DuplicateScanner().scan(
            roots: [folder],
            control: ScanControl(),
            options: exactOnlyOptions
        )

        #expect(result.similarFolderGroups.isEmpty)
    }

    @Test("字母数字连写的较短编号不会误判为相似文件夹")
    func compactShorterNumberFoldersAreNotSimilar() async throws {
        let folder = try makeTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }

        try FileManager.default.createDirectory(
            at: folder.appendingPathComponent("ssis11", isDirectory: true),
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: folder.appendingPathComponent("ssis-112", isDirectory: true),
            withIntermediateDirectories: true
        )

        let result = try await DuplicateScanner().scan(
            roots: [folder],
            control: ScanControl(),
            options: exactOnlyOptions
        )

        #expect(result.similarFolderGroups.isEmpty)
    }

    @Test("只共享普通第一段名称不会误判为相似文件夹")
    func sharedPlainFirstTokenFoldersAreNotSimilar() async throws {
        let folder = try makeTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }

        try FileManager.default.createDirectory(
            at: folder.appendingPathComponent("project-alpha", isDirectory: true),
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: folder.appendingPathComponent("project-beta", isDirectory: true),
            withIntermediateDirectories: true
        )

        let result = try await DuplicateScanner().scan(
            roots: [folder],
            control: ScanControl(),
            options: exactOnlyOptions
        )

        #expect(result.similarFolderGroups.isEmpty)
    }

    @Test("只共享年份不会误判为相似文件夹")
    func sharedYearPrefixFoldersAreNotSimilar() async throws {
        let folder = try makeTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }

        try FileManager.default.createDirectory(
            at: folder.appendingPathComponent("2024-来了哥哥", isDirectory: true),
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: folder.appendingPathComponent("2024-来了妹妹", isDirectory: true),
            withIntermediateDirectories: true
        )

        let result = try await DuplicateScanner().scan(
            roots: [folder],
            control: ScanControl(),
            options: exactOnlyOptions
        )

        #expect(result.similarFolderGroups.isEmpty)
    }

    @Test("只共享短代码加单数字不会误判为相似文件夹")
    func sharedShortCodeWithSingleDigitFoldersAreNotSimilar() async throws {
        let folder = try makeTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }

        try FileManager.default.createDirectory(
            at: folder.appendingPathComponent("FC2-丽丽", isDirectory: true),
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: folder.appendingPathComponent("FC2-达达", isDirectory: true),
            withIntermediateDirectories: true
        )

        let result = try await DuplicateScanner().scan(
            roots: [folder],
            control: ScanControl(),
            options: exactOnlyOptions
        )

        #expect(result.similarFolderGroups.isEmpty)
    }

    @Test("共享资源站和系列前缀但编号不同的文件夹不会误判为相似")
    func sharedSitePrefixWithDifferentNumbersAreNotSimilarFolders() async throws {
        let folder = try makeTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }

        for name in [
            "hhd800.com@FC2-PPV-3818246.mp4",
            "hhd800.com@FC2-PPV-4384181.mp4",
            "hhd800.com@FC2-PPV-4416730.mp4",
            "hhd800.com@FC2-PPV-4476343.mp4",
            "hhd800.com@FC2-PPV-4482295.mp4"
        ] {
            try FileManager.default.createDirectory(
                at: folder.appendingPathComponent(name, isDirectory: true),
                withIntermediateDirectories: true
            )
        }

        let result = try await DuplicateScanner().scan(
            roots: [folder],
            control: ScanControl(),
            options: exactOnlyOptions
        )

        #expect(result.similarFolderGroups.isEmpty)
    }

    @Test("深层相似文件夹名称不触发跳过内部文件")
    func nestedSimilarFolderNamesDoNotSkipFileComparison() async throws {
        let folder = try makeTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }

        let first = folder
            .appendingPathComponent("外层甲", isDirectory: true)
            .appendingPathComponent("SSIS-111", isDirectory: true)
        let second = folder
            .appendingPathComponent("外层乙", isDirectory: true)
            .appendingPathComponent("ssis-111-ch", isDirectory: true)
        try FileManager.default.createDirectory(at: first, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: second, withIntermediateDirectories: true)
        try Data("同一份内容".utf8).write(to: first.appendingPathComponent("001.jpg"))
        try Data("同一份内容".utf8).write(to: second.appendingPathComponent("完全不同文件名.bin"))

        let result = try await DuplicateScanner().scan(
            roots: [folder],
            control: ScanControl(),
            options: exactOnlyOptions
        )

        #expect(result.similarFolderGroups.isEmpty)
        #expect(result.groups.count == 1)
        #expect(result.groups[0].files.count == 2)
    }

    @Test("硬链接不作为多个物理副本")
    func hardLinksAreNotCountedAsSeparatePhysicalCopies() async throws {
        let folder = try makeTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }

        let original = folder.appendingPathComponent("原文件.dat")
        let hardLink = folder.appendingPathComponent("硬链接.dat")
        let actualCopy = folder.appendingPathComponent("真实副本.dat")
        let data = Data(repeating: 0xAB, count: 128 * 1024)

        try data.write(to: original)
        try FileManager.default.linkItem(at: original, to: hardLink)
        try data.write(to: actualCopy)

        let result = try await DuplicateScanner().scan(
            roots: [folder],
            control: ScanControl(),
            options: exactOnlyOptions
        )

        #expect(result.totalFiles == 2)
        #expect(result.groups.count == 1)
        #expect(result.groups[0].files.count == 2)
    }

    @Test("重叠扫描目录不重复计数")
    func overlappingRootsDoNotDoubleCountFiles() async throws {
        let folder = try makeTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }

        let nested = folder.appendingPathComponent("里面", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        try Data("重复".utf8).write(to: folder.appendingPathComponent("外面.txt"))
        try Data("重复".utf8).write(to: nested.appendingPathComponent("里面.txt"))

        let result = try await DuplicateScanner().scan(
            roots: [nested, folder],
            control: ScanControl(),
            options: exactOnlyOptions
        )

        #expect(result.totalFiles == 2)
        #expect(result.groups.count == 1)
    }

    @Test("同大小不同内容不会误判")
    func sameSizeDifferentLargeFilesAreRejected() async throws {
        let folder = try makeTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }

        var left = Data(repeating: 0x01, count: 512 * 1024)
        var right = left
        left[250_000] = 0x02
        right[250_000] = 0x03

        try left.write(to: folder.appendingPathComponent("左.bin"))
        try right.write(to: folder.appendingPathComponent("右.bin"))

        let result = try await DuplicateScanner().scan(
            roots: [folder],
            control: ScanControl(),
            options: exactOnlyOptions
        )

        #expect(result.groups.isEmpty)
    }

    @Test("文件夹对比只报告跨选择位置的重复文件")
    func folderComparisonOnlyReportsDuplicatesAcrossRoots() async throws {
        let parent = try makeTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: parent) }
        let first = parent.appendingPathComponent("第一组", isDirectory: true)
        let second = parent.appendingPathComponent("第二组", isDirectory: true)
        try FileManager.default.createDirectory(at: first, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: second, withIntermediateDirectories: true)

        try Data("只在第一组内部重复".utf8).write(to: first.appendingPathComponent("内部一.txt"))
        try Data("只在第一组内部重复".utf8).write(to: first.appendingPathComponent("内部二.txt"))
        try Data("跨文件夹重复".utf8).write(to: first.appendingPathComponent("原名.jpg"))
        try Data("跨文件夹重复".utf8).write(to: second.appendingPathComponent("改名.bin"))

        let result = try await FolderComparisonAnalyzer().compare(
            roots: [first, second],
            control: ScanControl(),
            options: exactOnlyOptions
        )

        #expect(result.fileGroups.count == 1)
        #expect(Set(result.fileGroups[0].members.map(\.name)) == Set(["原名.jpg", "改名.bin"]))
    }

    @Test("文件夹对比忽略顶层和内部命名但保留目录层级")
    func folderComparisonIgnoresNamesButKeepsHierarchy() async throws {
        let parent = try makeTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: parent) }
        let first = parent.appendingPathComponent("扫描位置甲", isDirectory: true)
        let second = parent.appendingPathComponent("扫描位置乙", isDirectory: true)
        let albumA = first.appendingPathComponent("相册A", isDirectory: true)
        let albumB = second.appendingPathComponent("完全不同的名字", isDirectory: true)
        let childA = albumA.appendingPathComponent("子目录A", isDirectory: true)
        let childB = albumB.appendingPathComponent("另一个子目录名", isDirectory: true)
        try FileManager.default.createDirectory(at: childA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: childB, withIntermediateDirectories: true)

        try Data("第一页".utf8).write(to: albumA.appendingPathComponent("001.jpg"))
        try Data("第一页".utf8).write(to: albumB.appendingPathComponent("cover.bin"))
        try Data("第二页".utf8).write(to: childA.appendingPathComponent("002.jpg"))
        try Data("第二页".utf8).write(to: childB.appendingPathComponent("renamed.dat"))

        let result = try await FolderComparisonAnalyzer().compare(
            roots: [first, second],
            control: ScanControl(),
            options: exactOnlyOptions
        )

        #expect(result.folderGroups.contains { group in
            Set(group.members.map(\.url)) == Set([albumA.standardizedFileURL, albumB.standardizedFileURL])
        })

        let flat = first.appendingPathComponent("平铺", isDirectory: true)
        let nested = second.appendingPathComponent("层级不同", isDirectory: true)
        try FileManager.default.createDirectory(at: flat, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: nested.appendingPathComponent("子层", isDirectory: true), withIntermediateDirectories: true)
        try Data("A".utf8).write(to: flat.appendingPathComponent("a.txt"))
        try Data("B".utf8).write(to: flat.appendingPathComponent("b.txt"))
        try Data("A".utf8).write(to: nested.appendingPathComponent("x.txt"))
        try Data("B".utf8).write(to: nested.appendingPathComponent("子层", isDirectory: true).appendingPathComponent("y.txt"))

        let hierarchyResult = try await FolderComparisonAnalyzer().compare(
            roots: [first, second],
            control: ScanControl(),
            options: exactOnlyOptions
        )

        #expect(!hierarchyResult.folderGroups.contains { group in
            Set(group.members.map(\.url)) == Set([flat.standardizedFileURL, nested.standardizedFileURL])
        })
    }

    @Test("文件夹对比会保留空子目录结构")
    func folderComparisonKeepsEmptyDirectoryHierarchy() async throws {
        let parent = try makeTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: parent) }
        let firstRoot = parent.appendingPathComponent("位置甲", isDirectory: true)
        let secondRoot = parent.appendingPathComponent("位置乙", isDirectory: true)
        let first = firstRoot.appendingPathComponent("文件夹一", isDirectory: true)
        let second = secondRoot.appendingPathComponent("文件夹二", isDirectory: true)
        try FileManager.default.createDirectory(
            at: first.appendingPathComponent("空子目录", isDirectory: true),
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(at: second, withIntermediateDirectories: true)
        try Data("相同内容".utf8).write(to: first.appendingPathComponent("a.dat"))
        try Data("相同内容".utf8).write(to: second.appendingPathComponent("b.dat"))

        let result = try await FolderComparisonAnalyzer().compare(
            roots: [firstRoot, secondRoot],
            control: ScanControl(),
            options: exactOnlyOptions
        )

        #expect(!result.folderGroups.contains { group in
            Set(group.members.map(\.url)) == Set([first.standardizedFileURL, second.standardizedFileURL])
        })
    }

    @Test("文件夹对比会应用文件大小筛选")
    func folderComparisonAppliesSizeFilters() async throws {
        let parent = try makeTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: parent) }
        let first = parent.appendingPathComponent("筛选位置甲", isDirectory: true)
        let second = parent.appendingPathComponent("筛选位置乙", isDirectory: true)
        try FileManager.default.createDirectory(at: first, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: second, withIntermediateDirectories: true)
        try Data([1]).write(to: first.appendingPathComponent("small-a.dat"))
        try Data([1]).write(to: second.appendingPathComponent("small-b.dat"))
        try Data([1, 2, 3, 4]).write(to: first.appendingPathComponent("large-a.dat"))
        try Data([1, 2, 3, 4]).write(to: second.appendingPathComponent("large-b.dat"))

        let result = try await FolderComparisonAnalyzer().compare(
            roots: [first, second],
            control: ScanControl(),
            options: ScanOptions(
                enableSimilarImages: false,
                enableSimilarVideos: false,
                enableArchiveAnalysis: false,
                minimumFileSize: 2
            )
        )

        #expect(result.totalFiles == 2)
        #expect(result.fileGroups.count == 1)
        #expect(result.fileGroups[0].itemSize == 4)
    }

    @Test("文件夹对比识别所选根文件夹的相似名称")
    func folderComparisonDetectsSimilarSelectedRootFolders() async throws {
        let parent = try makeTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: parent) }
        let first = parent.appendingPathComponent("A 测试", isDirectory: true)
        let second = parent.appendingPathComponent("A 测试_副本", isDirectory: true)
        try FileManager.default.createDirectory(at: first, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: second, withIntermediateDirectories: true)

        let result = try await FolderComparisonAnalyzer().compare(
            roots: [first, second],
            control: ScanControl(),
            options: exactOnlyOptions
        )

        #expect(result.folderGroups.count == 1)
        #expect(Set(result.folderGroups[0].members.map(\.url)) == Set([first.standardizedFileURL, second.standardizedFileURL]))
    }

    private func makeTemporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("SameOrNotTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private var exactOnlyOptions: ScanOptions {
        ScanOptions(
            enableSimilarImages: false,
            enableSimilarVideos: false,
            enableArchiveAnalysis: false
        )
    }
}
