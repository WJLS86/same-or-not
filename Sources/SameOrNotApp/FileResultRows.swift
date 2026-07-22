import AppKit
import QuickLookThumbnailing
import SameOrNotCore
import SwiftUI

struct FolderComparisonMemberRow: View {
    @EnvironmentObject private var model: AppViewModel
    let member: FolderComparisonMember
    let group: FolderComparisonGroup

    private var selected: Bool { model.selectedFolderComparisonPaths.contains(member.id) }
    private var isProtected: Bool { !model.canSelectForTrash(member.url) }

    var body: some View {
        HStack(spacing: 12) {
            Button {
                model.toggleFolderComparisonSelection(for: member, in: group)
            } label: {
                Image(systemName: isProtected ? "shield.fill" : (selected ? "checkmark.square.fill" : "square"))
                    .font(.title3)
                    .foregroundStyle(isProtected ? Color.orange : (selected ? Color.accentColor : .secondary))
            }
            .buttonStyle(.plain)
            .disabled(isProtected)
            .help(isProtected ? "受保护位置中的项目不能移入废纸篓" : (selected ? "取消移入废纸篓" : "选择移入废纸篓"))

            itemIcon

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(member.name)
                        .font(.body.weight(.medium))
                        .lineLimit(1)
                    if selected {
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
                    Text(member.kind.rawValue)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(member.kind == .folder ? .blue : .secondary)
                }

                Text("\(rootDisplayName) / \(relativeDisplayPath)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                HStack(spacing: 12) {
                    Text(formatBytes(member.size))
                    if member.kind == .folder {
                        Text("\(member.fileCount) 个文件")
                        Text("\(member.folderCount) 个子文件夹")
                    }
                    if let date = member.modificationDate {
                        Text(date.formatted(date: .abbreviated, time: .shortened))
                    }
                }
                .font(.caption2)
                .foregroundStyle(.tertiary)
            }

            Spacer()

            if member.kind == .file {
                Button {
                    model.previewURL = member.url
                } label: {
                    Image(systemName: "eye")
                }
                .buttonStyle(.borderless)
                .help("快速查看")
            }

            Button {
                model.revealInFinder(member.url)
            } label: {
                Image(systemName: "finder")
            }
            .buttonStyle(.borderless)
            .help(member.kind == .folder ? "在 Finder 中显示文件夹" : "在 Finder 中显示文件")
        }
        .padding(.vertical, 9)
        .padding(.horizontal, 4)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var itemIcon: some View {
        if member.kind == .file {
            FileThumbnail(url: member.url)
        } else {
            Image(systemName: "folder.fill")
                .font(.title2)
                .foregroundStyle(.blue)
                .frame(width: 46, height: 46)
                .background(.quaternary.opacity(0.45), in: appControlRoundedRectangle())
        }
    }

    private var rootDisplayName: String {
        member.rootURL.lastPathComponent.isEmpty ? member.rootURL.path : member.rootURL.lastPathComponent
    }

    private var relativeDisplayPath: String {
        member.relativePath.isEmpty ? "所选位置本身" : member.relativePath
    }
}
struct FileResultRow: View {
    @EnvironmentObject private var model: AppViewModel
    let file: ScannedFile
    let group: DuplicateGroup

    private var selected: Bool { model.selectedForTrash.contains(file.id) }
    private var isProtected: Bool { !model.canSelectForTrash(file.url) }

    var body: some View {
        HStack(spacing: 12) {
            Button {
                model.toggleSelection(for: file, in: group)
            } label: {
                Image(systemName: isProtected ? "shield.fill" : (selected ? "checkmark.square.fill" : "square"))
                    .font(.title3)
                    .foregroundStyle(isProtected ? Color.orange : (selected ? Color.accentColor : .secondary))
            }
            .buttonStyle(.plain)
            .disabled(isProtected)
            .help(isProtected ? "受保护位置中的项目不能移入废纸篓" : (selected ? "取消移入废纸篓" : "选择移入废纸篓"))

            FileThumbnail(url: file.url)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(file.name)
                        .font(.body.weight(.medium))
                        .lineLimit(1)
                    if selected {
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
                    } else {
                        Text("保留")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.green)
                    }
                    IssueBadge(issues: model.issues(for: file))
                }

                Text(file.url.deletingLastPathComponent().path)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                HStack(spacing: 12) {
                    Text(formatBytes(file.size))
                    if let date = file.modificationDate {
                        Text(date.formatted(date: .abbreviated, time: .shortened))
                    }
                    Text(file.category.rawValue)
                }
                .font(.caption2)
                .foregroundStyle(.tertiary)
            }

            Spacer()

            Button {
                model.previewURL = file.url
            } label: {
                Image(systemName: "eye")
            }
            .buttonStyle(.borderless)
            .help("快速查看")

            Button {
                model.revealInFinder(file)
            } label: {
                Image(systemName: "finder")
            }
            .buttonStyle(.borderless)
            .help("在 Finder 中显示")
        }
        .padding(.vertical, 9)
        .padding(.horizontal, 4)
        .contentShape(Rectangle())
    }
}
final class ThumbnailCache {
    static let shared = ThumbnailCache()
    private let cache = NSCache<NSURL, NSImage>()

    private init() {
        cache.countLimit = 400
        cache.totalCostLimit = 96 * 1_024 * 1_024
    }

    func image(for url: URL) -> NSImage? {
        cache.object(forKey: url as NSURL)
    }

    func insert(_ image: NSImage, for url: URL) {
        let pixels = max(1, Int(image.size.width * image.size.height))
        cache.setObject(image, forKey: url as NSURL, cost: pixels * 4)
    }
}
struct FileThumbnail: View {
    let url: URL
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                    .resizable()
                    .scaledToFit()
            }
        }
        .frame(width: 46, height: 46)
        .padding(3)
        .background(.quaternary.opacity(0.45), in: appControlRoundedRectangle())
        .onAppear(perform: loadThumbnail)
        .onDisappear { image = nil }
    }

    private func loadThumbnail() {
        if let cached = ThumbnailCache.shared.image(for: url) {
            image = cached
            return
        }

        let request = QLThumbnailGenerator.Request(
            fileAt: url,
            size: CGSize(width: 92, height: 92),
            scale: NSScreen.main?.backingScaleFactor ?? 2,
            representationTypes: .all
        )

        QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { representation, _ in
            guard let thumbnail = representation?.nsImage else { return }
            ThumbnailCache.shared.insert(thumbnail, for: url)
            DispatchQueue.main.async {
                image = thumbnail
            }
        }
    }
}
