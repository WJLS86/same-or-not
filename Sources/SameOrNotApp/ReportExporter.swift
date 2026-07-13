import Foundation
import SameOrNotCore

enum ReportExporter {
    static func scanCSV(_ result: ScanResult, sensitivity: SimilaritySensitivity) -> String {
        var rows = [["类型", "分组", "相似度", "判定原因", "名称", "位置", "大小（字节）"]]
        for group in result.groups {
            for file in group.files {
                rows.append(["完全相同", group.id, "100", "大小、哈希与逐字节复核均一致", file.name, file.url.path, "\(file.size)"])
            }
        }
        for group in result.similarGroups {
            for file in group.files {
                let reason = group.kind == .image ? "图片感知哈希相似" : "视频关键帧、比例和时长相似"
                rows.append([group.kind.rawValue, group.id, "\(group.similarityScore)", reason, file.name, file.url.path, "\(file.size)"])
            }
        }
        for group in result.similarFolderGroups {
            for member in group.members {
                rows.append(["相似文件夹", group.id, "\(group.similarityScore)", "第一级文件夹名称标准化命中：\(group.normalizedName)", member.name, member.url.path, "\(member.totalSize)"])
            }
        }
        for group in result.archiveGroups {
            for item in group.files {
                rows.append(["压缩包内容", group.id, "100", "条目内容哈希一致；压缩包整体按\(sensitivity.rawValue)阈值复核", item.name, item.location, "\(item.size)"])
            }
        }
        return csv(rows)
    }

    static func folderComparisonCSV(_ result: FolderComparisonResult) -> String {
        var rows = [["类型", "分组", "判定原因", "名称", "所在扫描位置", "相对路径", "完整路径", "大小（字节）", "文件数", "文件夹数"]]
        for group in result.fileGroups {
            appendFolderComparisonRows(
                group: group,
                reason: "跨不同选择位置，文件内容指纹一致",
                rows: &rows
            )
        }
        for group in result.folderGroups {
            appendFolderComparisonRows(
                group: group,
                reason: "跨不同选择位置，文件夹内容结构与文件指纹一致",
                rows: &rows
            )
        }
        return csv(rows)
    }

    static func selectedTrashCSV(urls: [URL], workMode: String, keepRule: String) -> String {
        var rows = [["功能", "自动保留规则", "名称", "路径", "大小（字节）", "类型", "导出时间"]]
        let exportDate = Date().formatted(date: .numeric, time: .standard)
        for url in urls {
            let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
            let size = (attributes?[.size] as? NSNumber)?.int64Value ?? 0
            let isDirectory = ((attributes?[.type] as? FileAttributeType) == .typeDirectory)
            rows.append([
                workMode,
                keepRule,
                url.lastPathComponent.isEmpty ? url.path : url.lastPathComponent,
                url.path,
                "\(size)",
                isDirectory ? "文件夹" : "文件",
                exportDate
            ])
        }
        return csv(rows)
    }

    static func diagnosticsText(
        version: String,
        build: String,
        workMode: String,
        status: String,
        rootCount: Int,
        currentModeSelectedRootCount: Int,
        options: ScanOptions,
        keepRule: KeepRule,
        cacheHits: Int,
        issues: [ScanIssue],
        historyCount: Int,
        trashHistoryCount: Int,
        roots: [URL],
        diagnosticEvents: [AppDiagnosticEvent]
    ) -> String {
        """
        是否一样 本地诊断信息
        版本：\(version) (\(build))
        当前功能：\(workMode)
        状态：\(status)
        位置库数量：\(rootCount)
        当前功能参与位置：\(currentModeSelectedRootCount)
        相似度灵敏度：\(options.sensitivity.rawValue)
        性能模式：\(options.performanceMode.rawValue)
        分析相似图片：\(options.enableSimilarImages ? "开启" : "关闭")
        分析相似视频：\(options.enableSimilarVideos ? "开启" : "关闭")
        分析压缩包内部：\(options.enableArchiveAnalysis ? "开启" : "关闭")
        忽略压缩包系统垃圾条目：\(options.ignoreArchiveJunkEntries ? "开启" : "关闭")
        忽略压缩包弱证据条目：\(options.ignoreArchiveWeakEvidenceEntries ? "开启" : "关闭")
        自动保留规则：\(keepRule.rawValue)
        扫描缓存：\(cacheHits) 项复用
        读取问题：\(issues.count) 个
        扫描历史：\(historyCount) 条
        清理记录：\(trashHistoryCount) 条
        本地诊断事件：\(diagnosticEvents.count) 条

        位置：
        \(roots.map { "- \($0.path)" }.joined(separator: "\n"))

        读取问题详情：
        \(issues.map { "- \($0.path)：\($0.message)" }.joined(separator: "\n"))

        本地诊断事件：
        \(diagnosticEvents.map { "- \($0.date.formatted(date: .numeric, time: .standard)) [\($0.area)] \($0.message)" }.joined(separator: "\n"))
        """
    }

    private static func appendFolderComparisonRows(
        group: FolderComparisonGroup,
        reason: String,
        rows: inout [[String]]
    ) {
        for member in group.members {
            rows.append([
                "文件夹对比-\(member.kind.rawValue)",
                group.id,
                reason,
                member.name,
                member.rootURL.path,
                member.relativePath.isEmpty ? "所选位置本身" : member.relativePath,
                member.url.path,
                "\(member.size)",
                "\(member.fileCount)",
                "\(member.folderCount)"
            ])
        }
    }

    private static func csv(_ rows: [[String]]) -> String {
        rows.map { $0.map(csvEscape).joined(separator: ",") }.joined(separator: "\n") + "\n"
    }

    private static func csvEscape(_ value: String) -> String {
        "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}
