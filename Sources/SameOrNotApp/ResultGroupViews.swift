import SameOrNotCore
import SwiftUI

struct DuplicateGroupView: View {
    @EnvironmentObject private var model: AppViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let group: DuplicateGroup
    @State private var isExpanded = false
    @State private var visibleLimit = ResultExpansionMetrics.initialVisibleLimit

    private var visibleFiles: ArraySlice<ScannedFile> {
        group.files.prefix(visibleLimit)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button {
                    isExpanded.toggle()
                } label: {
                    HStack {
                        Image(systemName: "chevron.right")
                            .foregroundStyle(.secondary)
                            .frame(width: 14)
                            .rotationEffect(.degrees(isExpanded ? 90 : 0))
                            .animation(expansionAnimation, value: isExpanded)
                        Image(systemName: categoryIcon(group.files.first?.category ?? .other))
                            .foregroundStyle(.tint)
                            .frame(width: 26)
                        Text("\(group.files.count) 个完全相同的文件")
                            .font(.headline)
                        ConfidenceBadge(text: "高可信", tint: .green)
                        ReasonBadge(text: "大小、哈希与逐字节复核均一致")
                        Spacer()
                        Text(formatBytes(group.fileSize) + " / 个")
                            .foregroundStyle(.secondary)
                        Text("可选清理 " + formatBytes(group.nominalReclaimableSize))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(.quaternary, in: appRoundedRectangle())
                    }
                    .frame(maxWidth: .infinity, minHeight: AppCornerRadius.minimumRoundedControlHeight)
                    .contentShape(appRoundedRectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(group.files.count) 个完全相同的文件")
                .accessibilityValue(isExpanded ? "已展开" : "已折叠")
                .accessibilityHint(isExpanded ? "折叠此分组" : "展开此分组")

            }

            AnimatedExpansionContent(isExpanded: isExpanded, animation: expansionAnimation) {
                VStack(spacing: 0) {
                    EvidencePanel(
                        title: "判定依据",
                        rows: [
                            ("匹配方式", "文件大小一致、完整哈希一致，并通过逐字节复核"),
                            ("内容哈希", group.contentHash),
                            ("单个大小", formatBytes(group.fileSize)),
                            ("可清理", formatBytes(group.nominalReclaimableSize)),
                            ("自动保留", model.keepRule.rawValue)
                        ],
                        warning: "APFS 克隆文件或硬链接的实际释放空间可能低于标称大小。"
                    )
                    .padding(.bottom, 8)

                    ForEach(visibleFiles) { file in
                        FileResultRow(file: file, group: group)
                        if file.id != visibleFiles.last?.id { Divider() }
                    }
                    if group.files.count > visibleLimit {
                        Button("再显示 \(min(ResultExpansionMetrics.loadMoreStep, group.files.count - visibleLimit)) 个") {
                            visibleLimit += ResultExpansionMetrics.loadMoreStep
                        }
                        .padding(.top, 10)
                    }
                }
                .padding(.top, 8)
            }
        }
        .padding(14)
        .appSurface(.raised)
    }

    private var expansionAnimation: Animation {
        AppMotion.expansion(reduceMotion: reduceMotion)
    }
}
struct FolderComparisonGroupView: View {
    @EnvironmentObject private var model: AppViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let group: FolderComparisonGroup
    @State private var isExpanded = false
    @State private var visibleLimit = ResultExpansionMetrics.initialVisibleLimit

    private var visibleMembers: ArraySlice<FolderComparisonMember> {
        group.members.prefix(visibleLimit)
    }

    var body: some View {
        VStack(spacing: 0) {
            Button {
                isExpanded.toggle()
            } label: {
                HStack {
                    Image(systemName: "chevron.right")
                        .foregroundStyle(.secondary)
                        .frame(width: 14)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .animation(expansionAnimation, value: isExpanded)
                    Image(systemName: group.kind == .folder ? "folder.fill" : "doc.fill")
                        .foregroundStyle(group.kind == .folder ? Color.blue : Color.accentColor)
                        .frame(width: 26)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(group.members.count) 个位置含相同\(group.kind.rawValue)")
                            .font(.headline)
                        ReasonBadge(text: group.kind == .folder ? "跨位置命中：文件夹内容结构与文件指纹一致" : "跨位置命中：文件内容指纹一致")
                        if let first = group.members.first, group.kind == .folder {
                            Text("\(first.fileCount) 个文件 · \(first.folderCount) 个子文件夹")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Text(formatBytes(group.itemSize) + " / 个")
                        .foregroundStyle(.secondary)
                    Text("可选清理 " + formatBytes(group.nominalReclaimableSize))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(.quaternary, in: appRoundedRectangle())
                }
                .frame(maxWidth: .infinity, minHeight: AppCornerRadius.minimumRoundedControlHeight)
                .contentShape(appRoundedRectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(group.members.count) 个位置含相同\(group.kind.rawValue)")
            .accessibilityValue(isExpanded ? "已展开" : "已折叠")
            .accessibilityHint(isExpanded ? "折叠此分组" : "展开此分组")

            AnimatedExpansionContent(isExpanded: isExpanded, animation: expansionAnimation) {
                VStack(spacing: 0) {
                    EvidencePanel(
                        title: "跨位置判定依据",
                        rows: [
                            ("匹配方式", group.kind == .folder ? "文件夹内部结构和文件内容指纹一致" : "文件内容指纹一致"),
                            ("位置数量", "\(Set(group.members.map { $0.rootURL.path }).count) 个扫描位置"),
                            ("相对路径", group.members.first?.relativePath.isEmpty == false ? group.members.first?.relativePath ?? "所选位置本身" : "所选位置本身"),
                            ("单个大小", formatBytes(group.itemSize)),
                            ("可清理", formatBytes(group.nominalReclaimableSize))
                        ],
                        warning: "只报告跨不同选择位置的重复内容，文件名可以不同。"
                    )
                    .padding(.bottom, 8)

                    ForEach(visibleMembers) { member in
                        FolderComparisonMemberRow(member: member, group: group)
                        if member.id != visibleMembers.last?.id { Divider() }
                    }
                    if group.members.count > visibleLimit {
                        Button("再显示 \(min(ResultExpansionMetrics.loadMoreStep, group.members.count - visibleLimit)) 个") {
                            visibleLimit += ResultExpansionMetrics.loadMoreStep
                        }
                        .padding(.top, 10)
                    }
                }
                .padding(.top, 8)
            }
        }
        .padding(14)
        .appSurface(.raised)
    }

    private var expansionAnimation: Animation {
        AppMotion.expansion(reduceMotion: reduceMotion)
    }
}
struct SimilarGroupView: View {
    @EnvironmentObject private var model: AppViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let group: SimilarFileGroup
    @State private var isExpanded = false
    @State private var visibleLimit = ResultExpansionMetrics.initialVisibleLimit
    @State private var showsEvidenceComparison = false

    private var visibleFiles: ArraySlice<ScannedFile> {
        group.files.prefix(visibleLimit)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button {
                    isExpanded.toggle()
                } label: {
                    HStack {
                        Image(systemName: "chevron.right")
                            .foregroundStyle(.secondary)
                            .frame(width: 14)
                            .rotationEffect(.degrees(isExpanded ? 90 : 0))
                            .animation(expansionAnimation, value: isExpanded)
                        Image(systemName: group.kind == .image ? "photo.on.rectangle.angled" : "film.stack")
                            .foregroundStyle(.purple)
                            .frame(width: 26)
                        Text("\(group.files.count) 个\(group.kind.rawValue)")
                            .font(.headline)
                        ConfidenceBadge(text: "需确认", tint: .purple)
                        ReasonBadge(text: group.kind == .image ? "图片感知哈希相似" : "视频关键帧与时长相似")
                        IssueBadge(issues: group.files.flatMap { model.issues(for: $0) })
                        Spacer()
                        Text("相似度约 \(group.similarityScore)%")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.purple)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(Color.purple.opacity(0.1), in: appRoundedRectangle())
                    }
                    .frame(maxWidth: .infinity, minHeight: AppCornerRadius.minimumRoundedControlHeight)
                    .contentShape(appRoundedRectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(group.files.count) 个\(group.kind.rawValue)")
                .accessibilityValue(isExpanded ? "已展开" : "已折叠")
                .accessibilityHint(isExpanded ? "折叠此分组" : "展开此分组")

                Button {
                    model.markAsNotDuplicate(group)
                } label: {
                    Label("不是重复项", systemImage: "eye.slash")
                }
                .buttonStyle(LargeActionButtonStyle(tone: .neutral, minWidth: 118))
                .help("记住这次判断，以后不再显示相同的内容特征组合")
            }

            AnimatedExpansionContent(isExpanded: isExpanded, animation: expansionAnimation) {
                VStack(spacing: 0) {
                    EvidencePanel(
                        title: "相似媒体判定依据",
                        rows: [
                            ("媒体类型", group.kind.rawValue),
                            ("相似度", "约 \(group.similarityScore)%"),
                            ("灵敏度", model.options.sensitivity.rawValue),
                            ("匹配方式", group.kind == .image ? "图片缩放后提取感知哈希并比较距离" : "视频抽取关键帧、比例和时长后比较"),
                            ("文件数量", "\(group.files.count) 个")
                        ],
                        warning: "相似媒体不是完全相同，建议预览确认后再清理。"
                    )
                    .padding(.bottom, 8)

                    Button {
                        showsEvidenceComparison = true
                    } label: {
                        Label(
                            group.kind == .image ? "查看图片对照证据" : "查看视频关键帧证据",
                            systemImage: group.kind == .image ? "rectangle.split.2x1" : "film.stack"
                        )
                    }
                    .buttonStyle(LargeActionButtonStyle(tone: .accent, minWidth: 190))
                    .disabled(group.evidence == nil || group.files.count < 2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, 8)

                    ForEach(visibleFiles) { file in
                        let isProtected = !model.canSelectForTrash(file.url)
                        HStack(spacing: 12) {
                            Button {
                                model.toggleSelection(for: file, in: group)
                            } label: {
                                Image(systemName: isProtected ? "shield.fill" : (model.selectedForTrash.contains(file.id) ? "checkmark.square.fill" : "square"))
                                    .font(.title3)
                                    .foregroundStyle(isProtected ? Color.orange : (model.selectedForTrash.contains(file.id) ? Color.accentColor : .secondary))
                            }
                            .buttonStyle(.plain)
                            .disabled(isProtected)
                            .help(isProtected ? "受保护位置中的项目不能移入废纸篓" : (model.selectedForTrash.contains(file.id) ? "取消移入废纸篓" : "选择移入废纸篓"))

                            FileThumbnail(url: file.url)
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Text(file.name).font(.body.weight(.medium)).lineLimit(1)
                                    if model.selectedForTrash.contains(file.id) {
                                        Text("将移入废纸篓")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(.red)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Color.red.opacity(0.1), in: appRoundedRectangle())
                                    } else if isProtected {
                                        Text("受保护")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(.orange)
                                    }
                                    IssueBadge(issues: model.issues(for: file))
                                }
                                Text(file.url.deletingLastPathComponent().path)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Text("\(formatBytes(file.size)) · \(file.category.rawValue)")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                            Spacer()
                            Button { model.previewURL = file.url } label: { Image(systemName: "eye") }
                                .buttonStyle(.borderless)
                                .help("快速查看")
                            Button { model.revealInFinder(file) } label: { Image(systemName: "finder") }
                                .buttonStyle(.borderless)
                                .help("在 Finder 中显示")
                        }
                        .padding(.vertical, 9)
                        if file.id != visibleFiles.last?.id { Divider() }
                    }
                    if group.files.count > visibleLimit {
                        Button("再显示 \(min(ResultExpansionMetrics.loadMoreStep, group.files.count - visibleLimit)) 个") {
                            visibleLimit += ResultExpansionMetrics.loadMoreStep
                        }
                        .padding(.top, 10)
                    }
                }
                .padding(.top, 8)
            }
        }
        .padding(14)
        .appSurface(.raised)
        .sheet(isPresented: $showsEvidenceComparison) {
            SimilarityEvidenceComparisonView(group: group)
        }
    }

    private var expansionAnimation: Animation {
        AppMotion.expansion(reduceMotion: reduceMotion)
    }
}
struct SimilarFolderGroupView: View {
    @EnvironmentObject private var model: AppViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let group: SimilarFolderGroup
    @State private var isExpanded = false
    @State private var visibleLimit = ResultExpansionMetrics.initialVisibleLimit

    private var visibleMembers: ArraySlice<SimilarFolderMember> {
        group.members.prefix(visibleLimit)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button {
                    isExpanded.toggle()
                } label: {
                    HStack {
                        Image(systemName: "chevron.right")
                            .foregroundStyle(.secondary)
                            .frame(width: 14)
                            .rotationEffect(.degrees(isExpanded ? 90 : 0))
                            .animation(expansionAnimation, value: isExpanded)
                        Image(systemName: "folder.badge.questionmark")
                            .foregroundStyle(.blue)
                            .frame(width: 26)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(group.members.count) 个第一级相似文件夹")
                                .font(.headline)
                            ConfidenceBadge(text: "名称命中", tint: .cyan)
                            Text("仅第一级命中；内部文件已跳过文件级重复对比")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            ReasonBadge(text: "名称标准化命中：\(group.normalizedName)")
                        }
                        Spacer()
                        Text("相似度约 \(group.similarityScore)%")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.blue)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(Color.blue.opacity(0.1), in: appRoundedRectangle())
                    }
                    .frame(maxWidth: .infinity, minHeight: AppCornerRadius.minimumRoundedControlHeight)
                    .contentShape(appRoundedRectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(group.members.count) 个第一级相似文件夹")
                .accessibilityValue(isExpanded ? "已展开" : "已折叠")
                .accessibilityHint(isExpanded ? "折叠此分组" : "展开此分组")

                Button {
                    model.markAsNotDuplicate(group)
                } label: {
                    Label("不是重复项", systemImage: "eye.slash")
                }
                .buttonStyle(LargeActionButtonStyle(tone: .neutral, minWidth: 118))
                .help("记住这次判断，以后不再显示相同的文件夹组合")
            }

            AnimatedExpansionContent(isExpanded: isExpanded, animation: expansionAnimation) {
                VStack(spacing: 0) {
                    EvidencePanel(
                        title: "相似文件夹判定依据",
                        rows: [
                            ("命中范围", "仅第一级文件夹名称"),
                            ("标准化名称", group.normalizedName),
                            ("相似度", "约 \(group.similarityScore)%"),
                            ("文件夹数", "\(group.members.count) 个"),
                            ("总大小", formatBytes(group.members.reduce(0) { $0 + $1.totalSize }))
                        ],
                        warning: "第一级相似文件夹命中后，其内部文件已跳过文件级重复对比，请人工确认。"
                    )
                    .padding(.bottom, 8)

                    ForEach(visibleMembers) { member in
                        let isProtected = !model.canSelectForTrash(member.url)
                        HStack(spacing: 12) {
                            Button {
                                model.toggleSelection(for: member, in: group)
                            } label: {
                                Image(systemName: isProtected ? "shield.fill" : (model.selectedForTrash.contains(member.id) ? "checkmark.square.fill" : "square"))
                                    .font(.title3)
                                    .foregroundStyle(isProtected ? Color.orange : (model.selectedForTrash.contains(member.id) ? Color.accentColor : .secondary))
                            }
                            .buttonStyle(.plain)
                            .disabled(isProtected)
                            .help(isProtected ? "受保护位置中的项目不能移入废纸篓" : (model.selectedForTrash.contains(member.id) ? "取消移入废纸篓" : "选择移入废纸篓"))

                            Image(systemName: "folder.fill")
                                .font(.title2)
                                .foregroundStyle(.blue)
                                .frame(width: 46, height: 46)
                                .background(.quaternary.opacity(0.45), in: appControlRoundedRectangle())

                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Text(member.name)
                                        .font(.body.weight(.medium))
                                        .lineLimit(1)
                                    if model.selectedForTrash.contains(member.id) {
                                        Text("将移入废纸篓")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(.red)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Color.red.opacity(0.1), in: appRoundedRectangle())
                                    } else if isProtected {
                                        Text("受保护")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(.orange)
                                    }
                                    IssueBadge(issues: model.issues(for: member))
                                }
                                Text(member.url.path)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Text("\(member.fileCount) 个文件 · \(formatBytes(member.totalSize))")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }

                            Spacer()

                            Button {
                                model.revealInFinder(member.url)
                            } label: {
                                Label("显示文件夹", systemImage: "folder")
                            }
                            .buttonStyle(LargeActionButtonStyle(tone: .neutral, minWidth: 112))
                            .help("在 Finder 中显示文件夹")
                        }
                        .padding(.vertical, 9)
                        if member.id != visibleMembers.last?.id { Divider() }
                    }
                    if group.members.count > visibleLimit {
                        Button("再显示 \(min(ResultExpansionMetrics.loadMoreStep, group.members.count - visibleLimit)) 个") {
                            visibleLimit += ResultExpansionMetrics.loadMoreStep
                        }
                        .padding(.top, 10)
                    }
                }
                .padding(.top, 8)
            }
        }
        .padding(14)
        .appSurface(.raised)
    }

    private var expansionAnimation: Animation {
        AppMotion.expansion(reduceMotion: reduceMotion)
    }
}
struct ArchiveGroupView: View {
    @EnvironmentObject private var model: AppViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let group: ArchiveDuplicateGroup
    @State private var isExpanded = false
    @State private var visibleLimit = ResultExpansionMetrics.initialVisibleLimit

    private var visibleFiles: ArraySlice<ArchiveContentItem> {
        group.files.prefix(visibleLimit)
    }

    private var archiveURLs: [URL] {
        Array(Set(group.files.compactMap(\.archiveURL)))
            .sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button {
                    isExpanded.toggle()
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "chevron.right")
                            .foregroundStyle(.secondary)
                            .frame(width: 14)
                            .rotationEffect(.degrees(isExpanded ? 90 : 0))
                            .animation(expansionAnimation, value: isExpanded)
                        Image(systemName: "archivebox.fill")
                            .foregroundStyle(.orange)
                            .frame(width: 26)
                        Text("\(group.files.count) 处相同内容")
                            .font(.headline)
                        ConfidenceBadge(text: model.options.ignoreArchiveWeakEvidenceEntries ? "已过滤弱证据" : "需确认", tint: .orange)
                        ReasonBadge(text: "条目内容哈希一致；压缩包按\(model.options.sensitivity.rawValue)阈值复核")
                        Spacer()
                        Text(formatBytes(group.fileSize) + " / 个")
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: AppCornerRadius.minimumRoundedControlHeight)
                    .contentShape(appRoundedRectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(group.files.count) 处相同内容")
                .accessibilityValue(isExpanded ? "已展开" : "已折叠")
                .accessibilityHint(isExpanded ? "折叠此分组" : "展开此分组")

                if !archiveURLs.isEmpty {
                    Menu {
                        ForEach(archiveURLs, id: \.path) { url in
                            Button {
                                model.revealInFinder(url)
                            } label: {
                                Label(url.lastPathComponent, systemImage: "archivebox")
                            }
                        }
                    } label: {
                        Label("显示压缩包", systemImage: "folder")
                    }
                    .buttonStyle(LargeActionButtonStyle(tone: .neutral, minWidth: 126))
                    .fixedSize()
                    .help("在 Finder 中显示对应压缩包")
                }
            }

            AnimatedExpansionContent(isExpanded: isExpanded, animation: expansionAnimation) {
                VStack(spacing: 0) {
                    EvidencePanel(
                        title: "压缩包内容判定依据",
                        rows: [
                            ("匹配方式", "压缩包内部条目按流式读取计算内容哈希"),
                            ("灵敏度", model.options.sensitivity.rawValue),
                            ("来源压缩包", "\(archiveURLs.count) 个"),
                            ("压缩包条目", "\(group.files.filter { $0.kind == .archiveEntry }.count) 项"),
                            ("外部文件", "\(group.files.filter { $0.kind == .regularFile }.count) 个"),
                            ("单项大小", formatBytes(group.fileSize))
                        ],
                        warning: "选择压缩包内条目时，会移动它所属的整个压缩包。"
                    )
                    .padding(.bottom, 8)

                    ForEach(visibleFiles) { item in
                        HStack(spacing: 12) {
                            Button {
                                model.toggleSelection(for: item, in: group)
                            } label: {
                                Image(systemName: model.selectedForTrash.contains(item.id) ? "checkmark.square.fill" : "square")
                                    .font(.title3)
                                    .foregroundStyle(
                                        !model.canSelectArchiveItem(item)
                                            ? Color.secondary.opacity(0.35)
                                            : (model.selectedForTrash.contains(item.id) ? Color.accentColor : .secondary)
                                    )
                            }
                            .buttonStyle(.plain)
                            .disabled(!model.canSelectArchiveItem(item))
                            .help(model.canSelectArchiveItem(item) ? (model.selectedForTrash.contains(item.id) ? "取消移入废纸篓" : "选择移入废纸篓") : "没有可移动到废纸篓的外部文件或压缩包")

                            Image(systemName: item.kind == .archiveEntry ? "doc.zipper" : "doc")
                                .font(.title2)
                                .foregroundStyle(item.kind == .archiveEntry ? .orange : .blue)
                                .frame(width: 46, height: 46)
                                .background(.quaternary.opacity(0.45), in: appControlRoundedRectangle())
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(item.name).font(.body.weight(.medium)).lineLimit(1)
                                    Text(item.kind == .archiveEntry ? "压缩包内" : "外部文件")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(item.kind == .archiveEntry ? .orange : .blue)
                                    if model.selectedForTrash.contains(item.id) {
                                        Text(item.kind == .archiveEntry ? "将移动压缩包" : "将移入废纸篓")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(.red)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Color.red.opacity(0.1), in: appRoundedRectangle())
                                    }
                                    IssueBadge(issues: model.issues(for: item))
                                }
                                Text(item.location)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                                    .truncationMode(.middle)
                                Text(formatBytes(item.size))
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                            Spacer()
                            if let url = item.fileURL {
                                Button { model.previewURL = url } label: {
                                    Label("预览", systemImage: "eye")
                                }
                                .buttonStyle(LargeActionButtonStyle(tone: .neutral, minWidth: 80))
                            }
                            Button { model.revealArchiveItem(item) } label: {
                                Label(
                                    item.kind == .archiveEntry ? "显示压缩包" : "显示文件",
                                    systemImage: "folder"
                                )
                            }
                            .buttonStyle(LargeActionButtonStyle(tone: .neutral, minWidth: 112))
                            .help(item.kind == .archiveEntry ? "在 Finder 中显示对应压缩包" : "在 Finder 中显示文件")
                        }
                        .padding(.vertical, 9)
                        if item.id != visibleFiles.last?.id { Divider() }
                    }
                    if group.files.count > visibleLimit {
                        Button("再显示 \(min(ResultExpansionMetrics.loadMoreStep, group.files.count - visibleLimit)) 个") {
                            visibleLimit += ResultExpansionMetrics.loadMoreStep
                        }
                        .padding(.top, 10)
                    }
                }
                .padding(.top, 8)
            }
        }
        .padding(14)
        .appSurface(.raised)
    }

    private var expansionAnimation: Animation {
        AppMotion.expansion(reduceMotion: reduceMotion)
    }

}
