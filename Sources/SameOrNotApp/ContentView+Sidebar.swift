import SameOrNotCore
import SwiftUI

extension ContentView {
    var sidebar: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Label("是否一样", systemImage: "square.on.square")
                    .font(.title2.bold())
                Text("重复与相似文件筛选")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(18)

            Divider()

            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text("选择功能")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if model.status == .scanning || model.status == .paused {
                        Text("运行中锁定")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                }

                VStack(spacing: 8) {
                    WorkModeCard(
                        mode: .duplicateScan,
                        isSelected: model.workMode == .duplicateScan,
                        isDisabled: model.status == .scanning || model.status == .paused || model.isMovingToTrash
                    ) {
                        model.updateWorkMode(.duplicateScan)
                    }

                    WorkModeCard(
                        mode: .folderComparison,
                        isSelected: model.workMode == .folderComparison,
                        isDisabled: model.status == .scanning || model.status == .paused || model.isMovingToTrash
                    ) {
                        model.updateWorkMode(.folderComparison)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 14)

            if model.roots.isEmpty {
                ContentUnavailableView(
                    "还没有扫描位置",
                    systemImage: "folder.badge.plus",
                    description: Text("添加一个或多个文件夹、移动硬盘。新增位置默认参与两个功能。")
                )
                .frame(maxHeight: .infinity)
            } else {
                VStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .firstTextBaseline) {
                            Text("位置库")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("本功能 \(model.currentModeSelectedRootCount) / \(model.roots.count)")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary)
                        }

                        HStack(spacing: 8) {
                            Button("全选") {
                                model.selectAllRootsForCurrentMode()
                            }
                            .buttonStyle(LargeActionButtonStyle(tone: .neutral, minWidth: 64))
                            .disabled(model.status == .scanning || model.status == .paused || model.isMovingToTrash || model.currentModeSelectedRootCount == model.roots.count)

                            Button("清空勾选") {
                                model.clearRootSelectionForCurrentMode()
                            }
                            .buttonStyle(LargeActionButtonStyle(tone: .neutral, minWidth: 96))
                            .disabled(model.status == .scanning || model.status == .paused || model.isMovingToTrash || model.currentModeSelectedRootCount == 0)

                            Spacer()
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 8)

                    List {
                        Section {
                            ForEach(model.roots, id: \.path) { root in
                                RootLocationRow(root: root)
                            }
                        } header: {
                            Text("清理保护可直接切换；介质类型可展开修改")
                        }
                    }
                    .listStyle(.sidebar)
                }
            }

            Divider()

            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    Button {
                        showHistory = true
                    } label: {
                        Label("历史", systemImage: "clock.arrow.circlepath")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(LargeActionButtonStyle(tone: .neutral))

                    Button {
                        showSettings = true
                    } label: {
                        Label("设置", systemImage: "gearshape")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(LargeActionButtonStyle(tone: .neutral))
                }

                Button {
                    model.chooseFolders()
                } label: {
                    Label("添加文件夹或磁盘", systemImage: "plus")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(LargeActionButtonStyle(tone: .neutral))
                .disabled(model.status == .scanning || model.status == .paused || model.isMovingToTrash)

                if !model.roots.isEmpty && model.status != .scanning && model.status != .paused && !model.isMovingToTrash {
                    Button(role: .destructive) {
                        model.removeAllRoots()
                    } label: {
                        Label("清空位置库", systemImage: "xmark.circle")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(LargeActionButtonStyle(tone: .quietDestructive))
                }
            }
            .padding(14)
        }
    }
}
