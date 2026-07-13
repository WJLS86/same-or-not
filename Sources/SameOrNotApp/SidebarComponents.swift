import SameOrNotCore
import SwiftUI

struct WorkModeCard: View {
    let mode: AppViewModel.WorkMode
    let isSelected: Bool
    let isDisabled: Bool
    let action: () -> Void

    private var accentColor: Color {
        switch mode {
        case .duplicateScan: return .blue
        case .folderComparison: return .orange
        }
    }

    private var iconName: String {
        switch mode {
        case .duplicateScan: return "square.stack.3d.up.fill"
        case .folderComparison: return "folder.badge.questionmark"
        }
    }

    private var title: String {
        switch mode {
        case .duplicateScan: return "重复扫描"
        case .folderComparison: return "文件夹对比"
        }
    }

    private var subtitle: String {
        switch mode {
        case .duplicateScan: return "找相同文件、相似媒体、压缩包内容"
        case .folderComparison: return "跨多个位置找重复文件和文件夹"
        }
    }

    private var badge: String {
        switch mode {
        case .duplicateScan: return "常规"
        case .folderComparison: return "跨位置"
        }
    }

    private var selectionAnimation: Animation {
        .easeOut(duration: 0.14)
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                ZStack {
                    appControlRoundedRectangle()
                        .fill(accentColor.opacity(isSelected ? 0.18 : 0.11))
                    Image(systemName: iconName)
                        .font(.system(size: 18, weight: .semibold))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(accentColor)
                }
                .frame(width: 38, height: 38)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(title)
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text(badge)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(isSelected ? accentColor : .secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(
                                (isSelected ? accentColor.opacity(0.12) : Color.primary.opacity(0.06)),
                                in: appControlRoundedRectangle()
                            )
                            .transaction { transaction in
                                transaction.animation = nil
                            }
                    }
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .transaction { transaction in
                    transaction.animation = nil
                }

                Spacer(minLength: 4)

                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(isSelected ? accentColor : Color.secondary.opacity(0.45))
            }
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: 66, alignment: .leading)
            .contentShape(appRoundedRectangle())
            .background(
                appRoundedRectangle()
                    .fill(isSelected ? accentColor.opacity(0.10) : Color(nsColor: .controlBackgroundColor).opacity(0.82))
                    .animation(selectionAnimation, value: isSelected)
            )
            .overlay {
                appRoundedRectangle()
                    .stroke(isSelected ? accentColor.opacity(0.70) : Color.primary.opacity(0.08), lineWidth: isSelected ? 1.5 : 1)
                    .animation(selectionAnimation, value: isSelected)
            }
            .clipShape(appRoundedRectangle())
            .shadow(color: isSelected ? accentColor.opacity(0.12) : .clear, radius: 8, y: 3)
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.56 : 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(isSelected ? "已选择" : "未选择")
        .accessibilityHint(subtitle)
    }
}
struct RootLocationRow: View {
    @EnvironmentObject private var model: AppViewModel
    let root: URL

    private var isEnabled: Bool {
        model.isRootEnabledForCurrentMode(root)
    }

    private var isLocked: Bool {
        model.status == .scanning || model.status == .paused || model.isMovingToTrash
    }

    var body: some View {
        HStack(spacing: 8) {
            Button {
                model.toggleRootParticipationForCurrentMode(root)
            } label: {
                Image(systemName: isEnabled ? "checkmark.square.fill" : "square")
                    .font(.title3)
                    .foregroundStyle(isEnabled ? Color.accentColor : .secondary)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .disabled(isLocked)
            .help(isEnabled ? "取消参与当前功能" : "参与当前功能")

            Image(systemName: root.path.hasPrefix("/Volumes/") ? "externaldrive" : "folder")
                .foregroundStyle(isEnabled ? Color.accentColor : .secondary)
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(root.lastPathComponent.isEmpty ? root.path : root.lastPathComponent)
                        .lineLimit(1)
                    Text(isEnabled ? "参与" : "保留")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(isEnabled ? Color.accentColor : .secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(
                            (isEnabled ? Color.accentColor.opacity(0.10) : Color.primary.opacity(0.06)),
                            in: appRoundedRectangle()
                        )
                }

                Text(root.path)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 4)

            if !isLocked {
                Button {
                    model.removeRoot(root)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .help("从位置库删除")
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(root.lastPathComponent.isEmpty ? root.path : root.lastPathComponent)
        .accessibilityValue(isEnabled ? "参与当前功能" : "保留但不参与当前功能")
    }
}
