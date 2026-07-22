import AppKit
import SameOrNotCore
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var model: AppViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var draft = ScanOptions()
    @State private var excludedExtensions = ""
    @State private var maximumSize = ""
    @State private var keepRule: KeepRule = .shortestPath

    var body: some View {
        NavigationStack {
            Form {
                Section("分析功能") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("相似度灵敏度")
                            .font(.headline)
                        SettingsChoicePicker(
                            selection: $draft.sensitivity,
                            choices: sensitivityChoices,
                            tint: .blue
                        )
                    }
                    .padding(.vertical, 2)

                    Toggle("分析相似图片", isOn: $draft.enableSimilarImages)
                    Toggle("分析相似视频", isOn: $draft.enableSimilarVideos)
                    Toggle("分析压缩包内部", isOn: $draft.enableArchiveAnalysis)
                    Toggle("忽略压缩包系统垃圾条目", isOn: $draft.ignoreArchiveJunkEntries)
                    Toggle("忽略压缩包封面/预览等弱证据", isOn: $draft.ignoreArchiveWeakEvidenceEntries)
                    Text("压缩包使用系统 libarchive 流式读取，支持 ZIP、TAR、TAR.GZ、RAR 和 7Z；不会解压到磁盘。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("开启弱证据过滤后，封面、预览图、缩略图、样张等条目不会单独触发压缩包重复结果。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(archiveRuleDescription(draft.sensitivity))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("性能与温度") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("性能模式")
                            .font(.headline)
                        SettingsChoicePicker(
                            selection: $draft.performanceMode,
                            choices: performanceChoices,
                            tint: .green
                        )
                    }
                    .padding(.vertical, 2)

                    LabeledContent("媒体硬件加速") {
                        Label(
                            AnalysisHardware.isMetalAvailable ? "Metal 已启用" : "CPU 回退",
                            systemImage: AnalysisHardware.isMetalAvailable ? "bolt.fill" : "cpu"
                        )
                        .foregroundStyle(AnalysisHardware.isMetalAvailable ? .green : .secondary)
                    }
                    Text(performanceModeDescription)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("图片缩放和特征预处理使用 Metal；视频解码由 AVFoundation 自动选择系统硬件解码器。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("文件范围") {
                    TextField("最小文件大小（字节）", value: $draft.minimumFileSize, format: .number)
                    TextField("最大文件大小（留空表示不限）", text: $maximumSize)
                    Toggle("包含隐藏文件", isOn: $draft.includeHiddenFiles)
                    TextField("排除扩展名，例如 tmp,log,bak", text: $excludedExtensions)
                }

                Section("排除文件夹") {
                    ForEach(draft.excludedPaths, id: \.self) { path in
                        HStack {
                            Text(path).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Button { draft.excludedPaths.removeAll { $0 == path } } label: {
                                Image(systemName: "minus.circle")
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    Button("添加排除文件夹…", action: addExcludedFolder)
                }

                Section("自动保留规则") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("保留")
                            .font(.headline)
                        SettingsChoicePicker(
                            selection: $keepRule,
                            choices: keepRuleChoices,
                            tint: .orange,
                            columns: 2
                        )
                    }
                    .padding(.vertical, 2)

                    if keepRule == .preferredFolder {
                        HStack {
                            Text(model.preferredFolder?.path ?? "尚未选择")
                                .foregroundStyle(model.preferredFolder == nil ? .secondary : .primary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            Button("选择…") { model.choosePreferredFolder() }
                        }
                    }
                }

                Section("本地数据") {
                    Button("清除扫描缓存", role: .destructive) { model.clearCache() }
                    LabeledContent("已忽略的相似匹配") {
                        Text("\(model.ignoredSimilarityMatchIdentifiers.count) 组")
                            .foregroundStyle(.secondary)
                    }
                    Button("恢复已忽略的相似匹配", role: .destructive) {
                        model.clearIgnoredSimilarityMatches()
                    }
                    .disabled(model.ignoredSimilarityMatchIdentifiers.isEmpty)
                    Button("导出诊断信息…") { model.exportDiagnostics() }
                    Text("扫描缓存、忽略记录、扫描历史和清理记录只保存在本机，不包含原始文件内容。恢复忽略记录后，需要重新扫描才能再次看到候选项。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("关于") {
                    LabeledContent("版本") {
                        Text(appVersionText)
                            .foregroundStyle(.secondary)
                    }
                    Text("当前版本已加入存储介质识别、按物理磁盘调度、温度降速、相似媒体证据对照、保护位置和本地误判记忆。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .navigationTitle("扫描设置")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .frame(width: 680, height: 760)
        .onAppear {
            draft = model.options
            excludedExtensions = draft.excludedExtensions.joined(separator: ",")
            maximumSize = draft.maximumFileSize.map(String.init) ?? ""
            keepRule = model.keepRule
        }
    }

    private func addExcludedFolder() {
        let panel = NSOpenPanel()
        panel.title = "选择要排除的文件夹"
        panel.prompt = "排除"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK {
            let existing = Set(draft.excludedPaths)
            draft.excludedPaths.append(contentsOf: panel.urls.map(\.standardizedFileURL.path).filter { !existing.contains($0) })
        }
    }

    private func save() {
        draft.excludedExtensions = excludedExtensions
            .components(separatedBy: CharacterSet(charactersIn: ",，;； "))
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased() }
            .filter { !$0.isEmpty }
        let trimmedMaximum = maximumSize.trimmingCharacters(in: .whitespacesAndNewlines)
        draft.maximumFileSize = trimmedMaximum.isEmpty ? nil : Int64(trimmedMaximum)
        model.updateOptions(draft)
        model.updateKeepRule(keepRule)
        dismiss()
    }

    private var sensitivityChoices: [SettingsChoice<SimilaritySensitivity>] {
        [
            SettingsChoice(value: .strict, title: "严格", subtitle: "误判更少，轻微处理过的内容可能漏掉", systemImage: "shield.checkered"),
            SettingsChoice(value: .standard, title: "标准", subtitle: "推荐，准确率和覆盖率比较平衡", systemImage: "scale.3d"),
            SettingsChoice(value: .loose, title: "宽松", subtitle: "找得更多，结果更需要人工确认", systemImage: "magnifyingglass.circle")
        ]
    }

    private var performanceChoices: [SettingsChoice<PerformanceMode>] {
        [
            SettingsChoice(value: .energySaver, title: "节能", subtitle: "降低负载，适合电池和散热压力大时", systemImage: "leaf"),
            SettingsChoice(value: .balanced, title: "平衡", subtitle: "推荐，兼顾扫描速度与温度", systemImage: "gauge.medium"),
            SettingsChoice(value: .maximum, title: "极速", subtitle: "优先速度，温度过高会自动节流", systemImage: "bolt.fill")
        ]
    }

    private var keepRuleChoices: [SettingsChoice<KeepRule>] {
        [
            SettingsChoice(value: .shortestPath, title: "路径最短", subtitle: "优先保留层级更浅、路径更短的文件", systemImage: "point.topleft.down.curvedto.point.bottomright.up"),
            SettingsChoice(value: .newest, title: "修改时间最新", subtitle: "优先保留最近修改过的文件", systemImage: "clock.badge.checkmark"),
            SettingsChoice(value: .oldest, title: "修改时间最早", subtitle: "优先保留较早存在的文件", systemImage: "clock.arrow.circlepath"),
            SettingsChoice(value: .preferredFolder, title: "优先指定文件夹", subtitle: "优先保留你指定位置中的文件", systemImage: "folder.badge.checkmark")
        ]
    }

    private var performanceModeDescription: String {
        switch draft.performanceMode {
        case .energySaver:
            return "所有磁盘保持单路重任务，并主动留出 CPU 时间，适合散热较弱或使用电池时。"
        case .balanced:
            return "按介质和整块物理磁盘分配任务：SSD 有限并行，机械硬盘与未知介质单路读取；温度升高时自动降低负载。"
        case .maximum:
            return "提高 SSD 与跨磁盘并行度；机械硬盘和单块盘内的压缩包仍保持单路，严重温度时降为全局单路。"
        }
    }

    private var appVersionText: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "未知"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "未知"
        return "\(version)（\(build)）"
    }
}

struct HistoryView: View {
    @EnvironmentObject private var model: AppViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if model.historyRecords.isEmpty && model.trashHistoryRecords.isEmpty {
                    ContentUnavailableView("还没有历史记录", systemImage: "clock.arrow.circlepath")
                } else {
                    List {
                        if !model.historyRecords.isEmpty {
                            Section("扫描历史") {
                                ForEach(model.historyRecords) { record in
                                    VStack(alignment: .leading, spacing: 6) {
                                        HStack {
                                            Text(record.date.formatted(date: .abbreviated, time: .shortened))
                                                .font(.headline)
                                            Spacer()
                                            Text("\(record.totalFiles) 个文件")
                                                .foregroundStyle(.secondary)
                                        }
                                        Text("完全相同 \(record.exactGroupCount) 组 · 相似媒体 \(record.similarGroupCount) 组 · 压缩包 \(record.archiveGroupCount) 组")
                                        Text(record.roots.joined(separator: "、"))
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(2)
                                        Text("可释放标称空间 \(formatBytes(record.nominalReclaimableSize))")
                                            .font(.caption.weight(.medium))
                                    }
                                    .padding(.vertical, 5)
                                }
                            }
                        }

                        if !model.trashHistoryRecords.isEmpty {
                            Section("清理记录") {
                                ForEach(model.trashHistoryRecords) { record in
                                    VStack(alignment: .leading, spacing: 6) {
                                        HStack {
                                            Text(record.date.formatted(date: .abbreviated, time: .shortened))
                                                .font(.headline)
                                            Spacer()
                                            Text(record.workMode)
                                                .foregroundStyle(.secondary)
                                        }
                                        Text("请求 \(record.requestedItemCount) 项 · 已移动 \(record.movedItemCount) 项 · 失败 \(record.failedItemCount) 项")
                                        Text("标称大小 \(formatBytes(record.nominalSize)) · 保留规则 \(record.keepRule)")
                                            .font(.caption.weight(.medium))
                                        Text(record.paths.prefix(6).joined(separator: "\n"))
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(6)
                                    }
                                    .padding(.vertical, 5)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("扫描历史")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .destructiveAction) {
                    Button("清除历史", role: .destructive) { model.clearHistory() }
                        .disabled(model.historyRecords.isEmpty)
                }
                ToolbarItem(placement: .destructiveAction) {
                    Button("清除清理记录", role: .destructive) { model.clearTrashHistory() }
                        .disabled(model.trashHistoryRecords.isEmpty)
                }
            }
        }
        .frame(width: 680, height: 520)
    }
}

struct IssueDetailsView: View {
    @Environment(\.dismiss) private var dismiss
    let issues: [ScanIssue]

    var body: some View {
        NavigationStack {
            Group {
                if issues.isEmpty {
                    ContentUnavailableView("没有读取问题", systemImage: "checkmark.circle")
                } else {
                    List(issues) { issue in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(issue.path)
                                .font(.headline)
                                .lineLimit(2)
                                .truncationMode(.middle)
                            Text(issue.message)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 5)
                    }
                }
            }
            .navigationTitle("读取问题详情")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .frame(width: 720, height: 520)
    }
}
