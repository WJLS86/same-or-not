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

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var selectionAnimation: Animation {
        AppMotion.selection(reduceMotion: reduceMotion)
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
                    .contentTransition(.opacity)
                    .animation(selectionAnimation, value: isSelected)
            }
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: 66, alignment: .leading)
            .contentShape(appRoundedRectangle())
            .background(isSelected ? accentColor.opacity(0.09) : Color.clear, in: appRoundedRectangle())
            .appSurface(.raised, tint: accentColor, isSelected: isSelected)
            .animation(selectionAnimation, value: isSelected)
        }
        .buttonStyle(PressableCardButtonStyle())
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

    private var isProtected: Bool {
        model.isRootProtected(root)
    }

    private var storageProfile: StorageDeviceProfile {
        model.storageDeviceProfile(for: root)
    }

    private var detectedMedium: StorageMediumType {
        storageProfile.mediumType
    }

    private var manualMedium: StorageMediumType? {
        model.storageMediumOverride(for: root)
    }

    private var effectiveMedium: StorageMediumType {
        model.effectiveStorageMedium(for: root)
    }

    private var mediumTitle: String {
        if storageProfile.kind == .network { return "网络位置" }
        switch effectiveMedium {
        case .solidState:
            return storageProfile.kind == .internalDrive ? "内置 SSD" : "移动 SSD"
        case .rotational:
            return "机械硬盘"
        case .unknown:
            return "介质未识别"
        }
    }

    private var mediumSourceTitle: String {
        if storageProfile.kind == .network { return "保守" }
        return manualMedium == nil ? "自动" : "手动"
    }

    private var mediumIcon: String {
        if storageProfile.kind == .network { return "network" }
        switch effectiveMedium {
        case .solidState:
            return storageProfile.kind == .internalDrive ? "internaldrive.fill" : "externaldrive.fill"
        case .rotational: return "externaldrive.fill"
        case .unknown: return "questionmark.circle"
        }
    }

    private var mediumColor: Color {
        if storageProfile.kind == .network { return .secondary }
        switch effectiveMedium {
        case .solidState, .rotational: return .accentColor
        case .unknown: return .secondary
        }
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

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(root.lastPathComponent.isEmpty ? root.path : root.lastPathComponent)
                        .lineLimit(1)
                    Text(isEnabled ? "参与" : "不参与")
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

                HStack(spacing: 8) {
                    protectionButton
                    mediumSettingsButton
                }
                .padding(.top, 5)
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
        .accessibilityElement(children: .contain)
        .accessibilityLabel(root.lastPathComponent.isEmpty ? root.path : root.lastPathComponent)
        .accessibilityValue(
            isEnabled
                ? (isProtected
                    ? "保护位置，参与当前功能但禁止清理，\(mediumTitle)"
                    : "普通位置，参与当前功能，\(mediumTitle)")
                : (isProtected
                    ? "保护位置，不参与当前功能，\(mediumTitle)"
                    : "不参与当前功能，\(mediumTitle)")
        )
    }

    private var protectionButton: some View {
        Button {
            model.toggleRootProtection(root)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: isProtected ? "shield.fill" : "shield")
                    .foregroundStyle(isProtected ? Color.orange : Color.secondary)
                Text("清理保护")
                    .foregroundStyle(isProtected ? Color.orange : Color.primary)
            }
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 10)
            .frame(minWidth: 92, minHeight: 30)
            .background(
                isProtected
                    ? Color.orange.opacity(0.11)
                    : Color(nsColor: .controlBackgroundColor).opacity(0.78),
                in: appControlRoundedRectangle()
            )
            .overlay {
                appControlRoundedRectangle()
                    .stroke(
                        isProtected ? Color.orange.opacity(0.20) : Color.primary.opacity(0.08),
                        lineWidth: 1
                    )
            }
            .contentShape(appControlRoundedRectangle())
        }
        .buttonStyle(PressableCardButtonStyle())
        .disabled(isLocked)
        .help(isProtected ? "已禁止清理此位置中的内容；点击可取消保护" : "参与扫描，但禁止将此位置中的内容移入废纸篓")
        .accessibilityLabel("清理保护")
        .accessibilityValue(isProtected ? "已开启" : "未开启")
    }

    private var mediumSettingsButton: some View {
        ZStack {
            // Menu 会在 macOS 上统一渲染 label，导致品牌色和自定义箭头丢失。
            // 可见层独立绘制，原生 Menu 只作为覆盖全区域的交互层。
            HStack(spacing: 6) {
                Image(systemName: mediumIcon)
                    .foregroundStyle(mediumColor)
                Text(mediumTitle)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if manualMedium != nil {
                    Text("手动")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                }

                Spacer(minLength: 2)

                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 14, height: 14)
            }
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 30)
            .background(
                Color(nsColor: .controlBackgroundColor).opacity(0.78),
                in: appControlRoundedRectangle()
            )
            .overlay {
                appControlRoundedRectangle()
                    .stroke(
                        manualMedium == nil ? Color.primary.opacity(0.08) : Color.accentColor.opacity(0.22),
                        lineWidth: 1
                    )
            }
            .contentShape(appControlRoundedRectangle())

            Menu {
                mediumSettingsMenuContent
            } label: {
                appControlRoundedRectangle()
                    .fill(Color.primary.opacity(0.001))
                    .frame(maxWidth: .infinity, minHeight: 30)
                    .contentShape(appControlRoundedRectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
        }
        .frame(maxWidth: .infinity, minHeight: 30)
        .disabled(isLocked)
        .opacity(isLocked ? 0.56 : 1)
        .help("查看或修改存储介质类型")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("存储介质")
        .accessibilityValue("\(mediumTitle)，\(mediumSourceTitle)")
        .accessibilityHint("点击展开介质类型选项")
    }

    @ViewBuilder
    private var mediumSettingsMenuContent: some View {
        if storageProfile.kind == .network {
            Label("网络位置固定使用保守的单路调度", systemImage: "network")
        } else {
            mediumMenuButton(
                title: "自动识别",
                detail: "系统结果：\(detectedMedium.displayName)",
                systemImage: "wand.and.stars",
                isSelected: manualMedium == nil
            ) {
                model.updateStorageMediumOverride(nil, for: root)
            }

            mediumMenuButton(
                title: "SSD 固态硬盘",
                detail: "使用受控并行调度",
                systemImage: "internaldrive.fill",
                isSelected: manualMedium == .solidState
            ) {
                model.updateStorageMediumOverride(.solidState, for: root)
            }

            mediumMenuButton(
                title: "机械硬盘",
                detail: "保持单路重 I/O",
                systemImage: "externaldrive.fill",
                isSelected: manualMedium == .rotational
            ) {
                model.updateStorageMediumOverride(.rotational, for: root)
            }
        }
    }

    private func mediumMenuButton(
        title: String,
        detail: String,
        systemImage: String,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label {
                Text("\(title)  ·  \(detail)")
            } icon: {
                Image(systemName: isSelected ? "checkmark" : systemImage)
            }
        }
    }
}
