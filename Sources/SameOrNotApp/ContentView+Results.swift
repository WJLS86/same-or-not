import SameOrNotCore
import SwiftUI

extension ContentView {
    var resultsView: some View {
        VStack(spacing: 0) {
            resultsHeader
            Divider()
            resultContent
            Divider()
            resultFooter
        }
    }

    @ViewBuilder
    var resultContent: some View {
        if model.workMode == .folderComparison {
            folderComparisonContent
        } else {
            duplicateResultContent
        }
    }

    @ViewBuilder
    var duplicateResultContent: some View {
        switch model.resultSection {
        case .exact:
            if model.displayedGroups.isEmpty {
                resultEmptyView(
                    title: model.result?.groups.isEmpty == true ? "没有发现完全相同的文件" : "没有符合筛选条件的结果",
                    icon: "checkmark.seal",
                    description: "所选位置中没有字节内容完全一致的文件。"
                )
            } else {
                resultScroll {
                    ForEach(model.displayedGroups) { DuplicateGroupView(group: $0) }
                }
            }
        case .similarFolders:
            if model.displayedSimilarFolderGroups.isEmpty {
                resultEmptyView(
                    title: model.result?.similarFolderGroups.isEmpty == true ? "没有发现同名或相似名称文件夹" : "没有符合筛选条件的结果",
                    icon: "folder.badge.questionmark",
                    description: "只检查所选位置下第一级同名或高相似文件夹；它们内部的文件不会再进入文件级重复对比。"
                )
            } else {
                resultScroll {
                    ForEach(model.displayedSimilarFolderGroups) { SimilarFolderGroupView(group: $0) }
                }
            }
        case .similar:
            if model.displayedSimilarGroups.isEmpty {
                resultEmptyView(
                    title: "没有发现相似图片或视频",
                    icon: "photo.on.rectangle.angled",
                    description: "可在设置中调整严格、标准或宽松灵敏度。"
                )
            } else {
                resultScroll {
                    ForEach(model.displayedSimilarGroups) { SimilarGroupView(group: $0) }
                }
            }
        case .archive:
            if model.displayedArchiveGroups.isEmpty {
                resultEmptyView(
                    title: "压缩包中没有发现重复内容",
                    icon: "archivebox",
                    description: "支持 ZIP、TAR、TAR.GZ、RAR 和 7Z；加密或损坏文件会显示为问题。"
                )
            } else {
                resultScroll {
                    ForEach(model.displayedArchiveGroups) { ArchiveGroupView(group: $0) }
                }
            }
        }
    }

    @ViewBuilder
    var folderComparisonContent: some View {
        switch model.folderComparisonSection {
        case .files:
            if model.displayedFolderComparisonFileGroups.isEmpty {
                resultEmptyView(
                    title: model.folderComparisonResult?.fileGroups.isEmpty == true ? "没有发现跨位置重复文件" : "没有符合筛选条件的结果",
                    icon: "doc.on.doc",
                    description: "只会显示出现在不同选择位置中的相同内容文件。"
                )
            } else {
                resultScroll {
                    ForEach(model.displayedFolderComparisonFileGroups) { FolderComparisonGroupView(group: $0) }
                }
            }
        case .folders:
            if model.displayedFolderComparisonFolderGroups.isEmpty {
                resultEmptyView(
                    title: model.folderComparisonResult?.folderGroups.isEmpty == true ? "没有发现跨位置重复文件夹" : "没有符合筛选条件的结果",
                    icon: "folder",
                    description: "文件夹名称、文件名称可以不同；内容和目录层级必须一致。"
                )
            } else {
                resultScroll {
                    ForEach(model.displayedFolderComparisonFolderGroups) { FolderComparisonGroupView(group: $0) }
                }
            }
        }
    }

    func resultScroll<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        ScrollView {
            LazyVStack(spacing: 12) { content() }
                .padding(18)
        }
    }

    func resultEmptyView(title: String, icon: String, description: String) -> some View {
        ContentUnavailableView(
            title,
            systemImage: icon,
            description: Text(model.searchText.isEmpty ? description : "试试清除搜索词。")
        )
        .frame(maxHeight: .infinity)
    }

    @ViewBuilder
    var resultsHeader: some View {
        if model.workMode == .folderComparison {
            folderComparisonHeader
        } else {
            duplicateResultsHeader
        }
    }

    var duplicateResultsHeader: some View {
        VStack(spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("扫描结果")
                        .font(.title.bold())
                    if let result = model.result {
                        Text("\(result.groups.count) 组完全相同 · \(result.similarFolderGroups.count) 组相似文件夹 · \(result.similarGroups.count) 组相似媒体 · \(result.archiveGroups.count) 组压缩包内容 · 分析压缩包 \(result.analyzedArchiveCount) 个 · 复用缓存 \(result.cacheHits) 项")
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button {
                    model.exportReport()
                } label: {
                    Label("导出报告", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(LargeActionButtonStyle(tone: .neutral, minWidth: 108))

                Button("重新扫描") {
                    model.startScan()
                }
                .buttonStyle(LargeActionButtonStyle(tone: .neutral, minWidth: 96))
            }

            HStack(spacing: 10) {
                ResultSectionTabs(
                    selection: $model.resultSection,
                    items: [
                        ResultTabItem(
                            id: .exact,
                            title: "完全相同",
                            count: model.result?.groups.count ?? 0,
                            systemImage: "doc.on.doc.fill",
                            tint: .blue
                        ),
                        ResultTabItem(
                            id: .similarFolders,
                            title: "相似文件夹",
                            count: model.result?.similarFolderGroups.count ?? 0,
                            systemImage: "folder.fill.badge.questionmark",
                            tint: .cyan
                        ),
                        ResultTabItem(
                            id: .similar,
                            title: "相似媒体",
                            count: model.result?.similarGroups.count ?? 0,
                            systemImage: "photo.on.rectangle.angled",
                            tint: .purple
                        ),
                        ResultTabItem(
                            id: .archive,
                            title: "压缩包",
                            count: model.result?.archiveGroups.count ?? 0,
                            systemImage: "archivebox.fill",
                            tint: .orange
                        )
                    ]
                )
                .frame(minWidth: 580, maxWidth: 680)

                AppRoundedSearchField("搜索文件名或路径", text: $model.searchText)
                    .frame(maxWidth: 280)

                if model.resultSection == .exact {
                    AppRoundedSelectionMenu(
                        title: "类型",
                        selection: $model.selectedCategory,
                        options: [(label: "全部类型", value: FileCategory?.none)]
                            + FileCategory.allCases.map { (label: $0.rawValue, value: FileCategory?.some($0)) },
                        minWidth: 156
                    )
                }

                Spacer()

                if let issues = model.result?.issues, !issues.isEmpty {
                    Button {
                        showIssueDetails = true
                    } label: {
                        Label("\(issues.count) 个位置未能读取", systemImage: "exclamationmark.triangle")
                    }
                    .buttonStyle(.plain)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.orange)
                    .help("查看读取问题详情")
                }
            }
        }
        .padding(18)
    }

    var folderComparisonHeader: some View {
        VStack(spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("文件夹对比结果")
                        .font(.title.bold())
                    if let result = model.folderComparisonResult {
                        Text("\(result.fileGroups.count) 组重复文件 · \(result.folderGroups.count) 组重复文件夹 · 对比 \(result.comparedRoots.count) 个位置 · 复用缓存 \(result.cacheHits) 项")
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button {
                    model.exportReport()
                } label: {
                    Label("导出报告", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(LargeActionButtonStyle(tone: .neutral, minWidth: 108))

                Button("重新对比") {
                    model.startScan()
                }
                .buttonStyle(LargeActionButtonStyle(tone: .neutral, minWidth: 96))
            }

            HStack(spacing: 10) {
                ResultSectionTabs(
                    selection: $model.folderComparisonSection,
                    items: [
                        ResultTabItem(
                            id: .files,
                            title: "重复文件",
                            count: model.folderComparisonResult?.fileGroups.count ?? 0,
                            systemImage: "doc.on.doc.fill",
                            tint: .blue
                        ),
                        ResultTabItem(
                            id: .folders,
                            title: "重复文件夹",
                            count: model.folderComparisonResult?.folderGroups.count ?? 0,
                            systemImage: "folder.fill",
                            tint: .orange
                        )
                    ]
                )
                .frame(width: 340)

                AppRoundedSearchField("搜索名称或路径", text: $model.searchText)
                    .frame(maxWidth: 300)

                Spacer()

                if let issues = model.folderComparisonResult?.issues, !issues.isEmpty {
                    Button {
                        showIssueDetails = true
                    } label: {
                        Label("\(issues.count) 个位置未能读取", systemImage: "exclamationmark.triangle")
                    }
                    .buttonStyle(.plain)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.orange)
                    .help("查看读取问题详情")
                }
            }
        }
        .padding(18)
    }

    @ViewBuilder
    var resultFooter: some View {
        if model.workMode == .folderComparison {
            folderComparisonFooter
        } else {
            resultsFooter
        }
    }

    func informationalFooter(icon: String, text: String) -> some View {
        HStack {
            Label(text, systemImage: icon)
                .foregroundStyle(.secondary)
            Spacer()
            if let result = model.result, result.cacheHits > 0 {
                Text("本次复用缓存 \(result.cacheHits) 项")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .background(.bar)
    }

    var resultsFooter: some View {
        ResultFooterLayout {
            VStack(alignment: .leading, spacing: 2) {
                Text("已选择 \(model.selectedCount) 个项目")
                    .font(.headline)
                Text(duplicateFooterDescription)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } actions: {
            HStack(spacing: 10) {
                AppRoundedSelectionMenu(
                    title: "自动保留",
                    selection: Binding(
                        get: { model.keepRule },
                        set: { model.updateKeepRule($0) }
                    ),
                    options: KeepRule.allCases.map { (label: $0.rawValue, value: $0) },
                    minWidth: 188
                )

                Button("导出清单") {
                    model.exportSelectedTrashList()
                }
                .buttonStyle(LargeActionButtonStyle(tone: .neutral, minWidth: 104))
                .disabled(model.selectedCount == 0 || model.isMovingToTrash)

                Button("取消选择") {
                    model.clearSelection()
                }
                .buttonStyle(LargeActionButtonStyle(tone: .neutral, minWidth: 104))
                .disabled(model.selectedCount == 0 || model.isMovingToTrash)

                Button("自动选择副本") {
                    model.selectDefaultCopies()
                }
                .buttonStyle(LargeActionButtonStyle(tone: .neutral, minWidth: 128))
                .disabled(!model.hasDuplicateScanSelectableResults || model.isMovingToTrash)

                Button {
                    if model.validateSelectionForTrash() {
                        showTrashConfirmation = true
                    }
                } label: {
                    trashActionLabel
                }
                .buttonStyle(LargeActionButtonStyle(tone: .destructive, minWidth: 132))
                .disabled(model.selectedCount == 0 || model.isMovingToTrash)
            }
        }
    }

    var duplicateFooterDescription: String {
        let size = "标称大小 \(formatBytes(model.selectedBytes))"
        switch model.resultSection {
        case .exact:
            return "\(size)；APFS 克隆文件的实际释放空间可能更少"
        case .similarFolders:
            return "\(size)；相似文件夹仅按名称命中，请确认后再移入废纸篓"
        case .similar:
            return "\(size)；相似媒体仅供人工确认，当前灵敏度：\(model.options.sensitivity.rawValue)"
        case .archive:
            return "\(size)；压缩包内条目会移动其所属压缩包本身"
        }
    }

    var folderComparisonFooter: some View {
        ResultFooterLayout {
            VStack(alignment: .leading, spacing: 2) {
                Text("已选择 \(model.selectedCount) 个项目")
                    .font(.headline)
                Text("标称大小 \(formatBytes(model.selectedBytes))；只显示跨不同扫描位置的重复内容")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } actions: {
            HStack(spacing: 10) {
                AppRoundedSelectionMenu(
                    title: "自动保留",
                    selection: Binding(
                        get: { model.keepRule },
                        set: { model.updateKeepRule($0) }
                    ),
                    options: KeepRule.allCases.map { (label: $0.rawValue, value: $0) },
                    minWidth: 188
                )

                Button("导出清单") {
                    model.exportSelectedTrashList()
                }
                .buttonStyle(LargeActionButtonStyle(tone: .neutral, minWidth: 104))
                .disabled(model.selectedCount == 0 || model.isMovingToTrash)

                Button("取消选择") {
                    model.clearSelection()
                }
                .buttonStyle(LargeActionButtonStyle(tone: .neutral, minWidth: 104))
                .disabled(model.selectedCount == 0 || model.isMovingToTrash)

                Button("自动选择副本") {
                    model.selectDefaultFolderComparisonCopies()
                }
                .buttonStyle(LargeActionButtonStyle(tone: .neutral, minWidth: 128))
                .disabled(!model.hasFolderComparisonSelectableResults || model.isMovingToTrash)

                Button {
                    if model.validateSelectionForTrash() {
                        showTrashConfirmation = true
                    }
                } label: {
                    trashActionLabel
                }
                .buttonStyle(LargeActionButtonStyle(tone: .destructive, minWidth: 132))
                .disabled(model.selectedCount == 0 || model.isMovingToTrash)
            }
        }
    }

    var trashActionLabel: some View {
        ZStack {
            if model.isMovingToTrash {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("移动中")
                }
                .transition(.opacity)
            } else {
                Label("移入废纸篓", systemImage: "trash")
                    .transition(.opacity)
            }
        }
        .animation(AppMotion.feedback(reduceMotion: reduceMotion), value: model.isMovingToTrash)
    }
}
