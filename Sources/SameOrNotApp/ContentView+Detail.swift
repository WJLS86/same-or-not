import SameOrNotCore
import SwiftUI

extension ContentView {
    private enum DetailPresentationState: Hashable {
        case ready
        case scanning
        case results
    }

    private var detailPresentationState: DetailPresentationState {
        if model.status == .scanning || model.status == .paused {
            return .scanning
        }
        return model.hasCurrentModeResult ? .results : .ready
    }

    @ViewBuilder
    var detail: some View {
        ZStack {
            switch detailPresentationState {
            case .scanning:
                scanningView
                    .transition(detailTransition)
            case .results:
                resultsView
                    .transition(detailTransition)
            case .ready:
                readyView
                    .transition(detailTransition)
            }
        }
        .animation(AppMotion.expansion(reduceMotion: reduceMotion), value: detailPresentationState)
    }

    private var detailTransition: AnyTransition {
        if reduceMotion {
            return .opacity
        }
        return .opacity.combined(with: .scale(scale: 0.985))
    }

    var readyView: some View {
        VStack {
            VStack(spacing: 22) {
                ZStack {
                    appRoundedRectangle()
                        .fill(Color.accentColor.opacity(0.12))
                    Image(systemName: readyIcon)
                        .font(.system(size: 42, weight: .medium))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(.tint)
                }
                .frame(width: 92, height: 92)

                VStack(spacing: 8) {
                    Text(readyTitle)
                        .font(.largeTitle.bold())
                    Text(readyDescription)
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .lineSpacing(2)
                }

                if model.roots.isEmpty {
                    Button(model.workMode == .folderComparison ? "选择要对比的位置" : "选择文件夹或移动硬盘") {
                        model.chooseFolders()
                    }
                    .buttonStyle(LargeActionButtonStyle(tone: .accent, minWidth: 190, minHeight: 48))
                } else {
                    Button(model.workMode == .folderComparison ? "开始对比" : "开始扫描") {
                        model.startScan()
                    }
                    .buttonStyle(LargeActionButtonStyle(tone: .accent, minWidth: 148, minHeight: 48))
                    .disabled(!model.canStartCurrentMode)
                }

                Label(readyFootnote, systemImage: "lock.shield.fill")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 42)
            .padding(.vertical, 36)
            .frame(maxWidth: 680)
            .appSurface(.prominent, tint: .accentColor)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(40)
    }

    var readyIcon: String {
        switch model.workMode {
        case .duplicateScan:
            return model.roots.isEmpty || model.currentModeSelectedRootCount == 0 ? "square.stack.3d.up.fill" : "square.stack.3d.up"
        case .folderComparison:
            return model.currentModeSelectedRootCount < 2 ? "folder.badge.plus" : "folder.badge.questionmark"
        }
    }

    var readyTitle: String {
        switch model.workMode {
        case .duplicateScan:
            if model.roots.isEmpty { return "找出重复与相似内容" }
            if model.currentModeSelectedRootCount == 0 { return "选择重复扫描位置" }
            return "准备扫描"
        case .folderComparison:
            if model.roots.isEmpty { return "对比多个文件夹" }
            if model.currentModeSelectedRootCount < 2 { return "至少勾选两个位置" }
            return "准备对比"
        }
    }

    var readyDescription: String {
        switch model.workMode {
        case .duplicateScan:
            if model.roots.isEmpty {
                return "精确比对、相似媒体和压缩包分析，全程在本机完成。"
            }
            return "位置库共 \(model.roots.count) 个位置，当前功能已勾选 \(model.currentModeSelectedRootCount) 个。扫描过程只读取文件，不会修改原文件。"
        case .folderComparison:
            if model.roots.isEmpty {
                return "找出不同选择位置之间的重复文件和重复文件夹；文件名不同也可以识别。"
            }
            return "位置库共 \(model.roots.count) 个位置，当前功能已勾选 \(model.currentModeSelectedRootCount) 个。只比较已勾选位置之间的重复内容。"
        }
    }

    var readyFootnote: String {
        switch model.workMode {
        case .duplicateScan:
            return "当前相似度：\(model.options.sensitivity.rawValue)；ZIP、TAR、RAR、7Z 均为离线分析"
        case .folderComparison:
            return "文件夹对比会忽略文件和文件夹命名差异，但保留目录层级结构"
        }
    }

    var scanningView: some View {
        VStack {
            VStack(spacing: 0) {

                ZStack {
                    Circle()
                        .stroke(Color.accentColor.opacity(0.14), lineWidth: 11)
                    if let fraction = model.progress.fractionCompleted {
                        Circle()
                            .trim(from: 0, to: fraction)
                            .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 11, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .animation(reduceMotion ? .linear(duration: 0.08) : .linear(duration: 0.16), value: fraction)
                    }

                    VStack(spacing: 7) {
                        Image(systemName: model.status == .paused ? "pause.fill" : "doc.on.doc")
                            .font(.title2)
                            .foregroundStyle(.tint)
                            .contentTransition(.opacity)
                            .animation(AppMotion.selection(reduceMotion: reduceMotion), value: model.status)

                        if let fraction = model.progress.fractionCompleted {
                            Text(formatProgress(fraction))
                                .font(.headline.monospacedDigit())
                                .foregroundStyle(.primary)
                                .contentTransition(reduceMotion ? .opacity : .numericText())
                        } else {
                            ProgressView()
                                .controlSize(.small)
                        }
                    }
                }
                .frame(width: 118, height: 118)
                .padding(.bottom, 26)

                VStack(spacing: 7) {
                    Text(model.status == .paused ? "扫描已暂停" : model.progress.phase.rawValue)
                        .font(.title.bold())
                        .contentTransition(.opacity)
                        .animation(AppMotion.selection(reduceMotion: reduceMotion), value: model.status)
                    Text("已找到 \(model.progress.discoveredFiles) 个文件")
                        .foregroundStyle(.secondary)
                    Text(model.scanStageDescription)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    if model.progress.totalCandidates > 0 {
                        Text("候选文件 \(model.progress.processedCandidates) / \(model.progress.totalCandidates)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if !model.scanTimingDescription.isEmpty {
                        Text(model.scanTimingDescription)
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.tertiary)
                    }
                }
                .frame(minHeight: 96, alignment: .top)
                .padding(.bottom, 26)

                Group {
                    if model.progress.currentPath.isEmpty {
                        Text("正在准备扫描…")
                            .foregroundStyle(.tertiary)
                    } else {
                        Text(model.progress.currentPath)
                            .foregroundStyle(.secondary)
                    }
                }
                .font(.caption.monospaced())
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 680, minHeight: 56, maxHeight: 56)
                .padding(.horizontal, 16)
                .background(Color.primary.opacity(0.05), in: appControlRoundedRectangle())
                .overlay { appControlRoundedRectangle().stroke(Color.primary.opacity(0.07)) }
                .clipped()
                .padding(.bottom, 34)

                HStack(spacing: 12) {
                    Button(model.status == .paused ? "继续" : "暂停") {
                        model.pauseOrResume()
                    }
                    .buttonStyle(LargeActionButtonStyle(tone: .accent, minWidth: 82))

                    Button("取消", role: .cancel) {
                        model.cancelScan()
                    }
                    .buttonStyle(LargeActionButtonStyle(tone: .neutral, minWidth: 82))
                }
                .frame(minHeight: AppCornerRadius.minimumRoundedControlHeight)
            }
            .padding(.horizontal, 42)
            .padding(.vertical, 36)
            .frame(maxWidth: 780)
            .appSurface(.prominent, tint: .accentColor)

        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 40)
        .padding(.vertical, 32)
    }
}
