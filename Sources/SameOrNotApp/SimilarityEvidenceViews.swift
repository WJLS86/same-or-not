import AppKit
import AVFoundation
import CoreImage
import ImageIO
import SameOrNotCore
import SwiftUI

struct SimilarityEvidenceComparisonView: View {
    @Environment(\.dismiss) private var dismiss
    let group: SimilarFileGroup
    @State private var candidateID: String

    init(group: SimilarFileGroup) {
        self.group = group
        _candidateID = State(initialValue: group.files.dropFirst().first?.id ?? group.files.first?.id ?? "")
    }

    private var reference: ScannedFile? { group.files.first }
    private var candidate: ScannedFile? {
        group.files.first { $0.id == candidateID } ?? group.files.dropFirst().first
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(group.kind == .image ? "图片相似证据" : "视频关键帧证据")
                        .font(.title2.bold())
                    Text("以组内第一个文件为参照；证据用于人工确认，不会改变清理选择。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if group.files.count > 2 {
                    AppRoundedSelectionMenu(
                        title: "对比文件",
                        selection: $candidateID,
                        options: group.files.dropFirst().map { ($0.name, $0.id) },
                        minWidth: 220
                    )
                }
                Button("完成") { dismiss() }
                    .buttonStyle(LargeActionButtonStyle(tone: .neutral, minWidth: 88))
            }
            .padding(20)

            Divider()

            ScrollView {
                if let reference, let candidate {
                    switch group.kind {
                    case .image:
                        ImageSimilarityEvidenceView(
                            reference: reference,
                            candidate: candidate,
                            evidence: imageEvidence(for: candidate.id)
                        )
                    case .video:
                        VideoSimilarityEvidenceView(
                            reference: reference,
                            candidate: candidate,
                            evidence: videoEvidence(for: candidate.id)
                        )
                    }
                } else {
                    ContentUnavailableView(
                        "没有可对照的文件",
                        systemImage: "rectangle.split.2x1",
                        description: Text("这组结果至少需要两个仍可读取的文件。")
                    )
                    .frame(maxWidth: .infinity, minHeight: 420)
                }
            }
            .padding(20)
        }
        .frame(minWidth: 920, minHeight: 680)
    }

    private func imageEvidence(for candidateID: String) -> ImageSimilarityPairEvidence? {
        guard case .image(let pairs) = group.evidence else { return nil }
        return pairs.first { $0.candidateFileID == candidateID }
    }

    private func videoEvidence(for candidateID: String) -> VideoSimilarityPairEvidence? {
        guard case .video(let pairs) = group.evidence else { return nil }
        return pairs.first { $0.candidateFileID == candidateID }
    }
}

private enum ImageComparisonMode: String, CaseIterable {
    case sideBySide = "并排"
    case overlay = "叠加"
    case difference = "差异"

    var icon: String {
        switch self {
        case .sideBySide: return "rectangle.split.2x1"
        case .overlay: return "square.stack.3d.up"
        case .difference: return "circle.lefthalf.filled"
        }
    }
}

private struct ImageSimilarityEvidenceView: View {
    let reference: ScannedFile
    let candidate: ScannedFile
    let evidence: ImageSimilarityPairEvidence?
    @State private var mode: ImageComparisonMode = .sideBySide
    @State private var referenceAsset: EvidenceImageAsset?
    @State private var candidateAsset: EvidenceImageAsset?
    @State private var differenceAsset: EvidenceImageAsset?
    @State private var overlayOpacity = 0.5
    @State private var isLoading = true

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                ForEach(ImageComparisonMode.allCases, id: \.self) { item in
                    Button {
                        mode = item
                    } label: {
                        Label(item.rawValue, systemImage: item.icon)
                            .frame(minWidth: 88)
                    }
                    .buttonStyle(EvidenceModeButtonStyle(isSelected: mode == item))
                }
                Spacer()
                if mode == .overlay {
                    Text("上层透明度")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Slider(value: $overlayOpacity, in: 0...1)
                        .frame(width: 150)
                }
            }

            comparisonCanvas
                .frame(maxWidth: .infinity, minHeight: 390)
                .appSurface(.quiet)

            HStack(alignment: .top, spacing: 12) {
                EvidenceFileSummary(title: "参照文件", file: reference, asset: referenceAsset)
                EvidenceFileSummary(title: "对比文件", file: candidate, asset: candidateAsset)
            }

            if let evidence {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
                    EvidenceMetric(title: "综合相似度", value: "\(evidence.score)%", tint: .purple)
                    EvidenceMetric(title: "平均哈希距离", value: "\(evidence.averageHashDistance) / 64", tint: .blue)
                    EvidenceMetric(title: "差分哈希距离", value: "\(evidence.differenceHashDistance) / 64", tint: .blue)
                    EvidenceMetric(title: "感知哈希距离", value: "\(evidence.perceptualHashDistance) / 64", tint: .blue)
                    EvidenceMetric(title: "哈希证据", value: "\(evidence.hashEvidenceCount) / 3 项", tint: .green)
                    EvidenceMetric(title: "颜色差异", value: String(format: "%.1f%%", evidence.colorDistance * 100), tint: .orange)
                }
            }
        }
        .task(id: reference.id + "|" + candidate.id) {
            await loadAssets()
        }
    }

    @ViewBuilder
    private var comparisonCanvas: some View {
        if isLoading {
            ProgressView("正在生成本地对照预览…")
        } else if let referenceAsset, let candidateAsset {
            switch mode {
            case .sideBySide:
                HStack(spacing: 12) {
                    EvidenceImage(asset: referenceAsset)
                    Divider()
                    EvidenceImage(asset: candidateAsset)
                }
                .padding(14)
            case .overlay:
                ZStack {
                    EvidenceImage(asset: referenceAsset)
                    EvidenceImage(asset: candidateAsset)
                        .opacity(overlayOpacity)
                }
                .padding(14)
            case .difference:
                if let differenceAsset {
                    EvidenceImage(asset: differenceAsset)
                        .padding(14)
                } else {
                    Text("无法生成差异图")
                        .foregroundStyle(.secondary)
                }
            }
        } else {
            ContentUnavailableView(
                "无法读取图片",
                systemImage: "photo.badge.exclamationmark",
                description: Text("文件可能已移动、无权限或当前系统不支持该格式。")
            )
        }
    }

    @MainActor
    private func loadAssets() async {
        isLoading = true
        referenceAsset = nil
        candidateAsset = nil
        differenceAsset = nil
        async let left = EvidencePreviewGenerator.image(at: reference.url, maximumPixelSize: 960)
        async let right = EvidencePreviewGenerator.image(at: candidate.url, maximumPixelSize: 960)
        let loaded = await (left, right)
        guard !Task.isCancelled else { return }
        referenceAsset = loaded.0
        candidateAsset = loaded.1
        if let left = loaded.0, let right = loaded.1 {
            differenceAsset = await EvidencePreviewGenerator.difference(left: left, right: right)
        }
        guard !Task.isCancelled else { return }
        isLoading = false
    }
}

private struct VideoSimilarityEvidenceView: View {
    let reference: ScannedFile
    let candidate: ScannedFile
    let evidence: VideoSimilarityPairEvidence?
    @State private var referencePreview: EvidenceVideoPreview?
    @State private var candidatePreview: EvidenceVideoPreview?
    @State private var isLoading = true

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let evidence {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 10)], spacing: 10) {
                    EvidenceMetric(title: "关键帧命中", value: "\(evidence.matchedFrameCount) / \(evidence.comparedFrameCount)", tint: .green)
                    EvidenceMetric(title: "综合相似度", value: "\(evidence.score)%", tint: .purple)
                    EvidenceMetric(title: "参照时长", value: formatDuration(evidence.referenceDuration), tint: .blue)
                    EvidenceMetric(title: "对比时长", value: formatDuration(evidence.candidateDuration), tint: .blue)
                    EvidenceMetric(title: "时长差异", value: durationDifferenceText(evidence), tint: .orange)
                    EvidenceMetric(title: "画面比例", value: aspectDifferenceText(evidence), tint: .orange)
                }
            }

            if isLoading {
                ProgressView("正在按需抽取九组视频画面…")
                    .frame(maxWidth: .infinity, minHeight: 420)
                    .appSurface(.quiet)
            } else if let referencePreview, let candidatePreview {
                HStack(spacing: 12) {
                    EvidenceMetric(
                        title: "参照分辨率",
                        value: "\(referencePreview.width) × \(referencePreview.height)",
                        tint: .blue
                    )
                    EvidenceMetric(
                        title: "对比分辨率",
                        value: "\(candidatePreview.width) × \(candidatePreview.height)",
                        tint: .blue
                    )
                    Spacer()
                }

                VStack(spacing: 10) {
                    HStack {
                        Text("采样点").frame(width: 68, alignment: .leading)
                        Text(reference.name).lineLimit(1).frame(maxWidth: .infinity)
                        Text(candidate.name).lineLimit(1).frame(maxWidth: .infinity)
                        Text("判定").frame(width: 72)
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                    ForEach(EvidencePreviewGenerator.videoFractions.indices, id: \.self) { index in
                        VideoFrameComparisonRow(
                            index: index,
                            fraction: EvidencePreviewGenerator.videoFractions[index],
                            referenceImage: referencePreview.frames[index],
                            candidateImage: candidatePreview.frames[index],
                            wasCompared: evidence?.comparedSampleIndices.contains(index) == true,
                            isMatched: evidence?.matchedSampleIndices.contains(index) == true
                        )
                    }
                }
                .padding(14)
                .appSurface(.quiet)
            } else {
                ContentUnavailableView(
                    "无法读取视频画面",
                    systemImage: "film.badge.exclamationmark",
                    description: Text("文件可能已移动、无权限或当前系统不支持视频编码。")
                )
                .frame(maxWidth: .infinity, minHeight: 420)
            }
        }
        .task(id: reference.id + "|" + candidate.id) {
            await loadPreviews()
        }
    }

    @MainActor
    private func loadPreviews() async {
        isLoading = true
        referencePreview = nil
        candidatePreview = nil
        async let left = EvidencePreviewGenerator.video(at: reference.url)
        async let right = EvidencePreviewGenerator.video(at: candidate.url)
        let loaded = await (left, right)
        guard !Task.isCancelled else { return }
        referencePreview = loaded.0
        candidatePreview = loaded.1
        isLoading = false
    }

    private func durationDifferenceText(_ value: VideoSimilarityPairEvidence) -> String {
        let denominator = max(value.referenceDuration, value.candidateDuration)
        guard denominator > 0 else { return "未知" }
        return String(format: "%.2f%%", abs(value.referenceDuration - value.candidateDuration) / denominator * 100)
    }

    private func aspectDifferenceText(_ value: VideoSimilarityPairEvidence) -> String {
        String(format: "%.3f / %.3f", value.referenceAspectRatio, value.candidateAspectRatio)
    }
}

private struct EvidenceModeButtonStyle: ButtonStyle {
    let isSelected: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(.semibold))
            .padding(.horizontal, 14)
            .frame(minHeight: AppCornerRadius.minimumRoundedControlHeight)
            .foregroundStyle(isSelected ? Color.accentColor : .primary)
            .background(
                isSelected ? Color.accentColor.opacity(0.13) : Color.primary.opacity(configuration.isPressed ? 0.10 : 0.05),
                in: appControlRoundedRectangle()
            )
            .overlay {
                appControlRoundedRectangle()
                    .stroke(isSelected ? Color.accentColor.opacity(0.45) : Color.primary.opacity(0.08), lineWidth: 1)
            }
    }
}

private struct EvidenceMetric: View {
    let title: String
    let value: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.callout.weight(.semibold))
                .foregroundStyle(tint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(tint.opacity(0.07), in: appRoundedRectangle())
        .overlay { appRoundedRectangle().stroke(tint.opacity(0.12), lineWidth: 1) }
    }
}

private struct EvidenceFileSummary: View {
    let title: String
    let file: ScannedFile
    let asset: EvidenceImageAsset?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            Text(file.name).font(.callout.weight(.semibold)).lineLimit(1)
            Text(file.url.deletingLastPathComponent().path)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Text(asset.map { "\($0.pixelWidth) × \($0.pixelHeight) · \(formatBytes(file.size))" } ?? formatBytes(file.size))
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .appSurface(.quiet)
    }
}

private struct EvidenceImage: View {
    let asset: EvidenceImageAsset

    var body: some View {
        Image(nsImage: asset.nsImage)
            .resizable()
            .scaledToFit()
            .frame(maxWidth: .infinity, maxHeight: 360)
    }
}

private struct VideoFrameComparisonRow: View {
    let index: Int
    let fraction: Double
    let referenceImage: NSImage?
    let candidateImage: NSImage?
    let wasCompared: Bool
    let isMatched: Bool

    var body: some View {
        HStack(spacing: 12) {
            Text("\(Int(fraction * 100))%")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 68, alignment: .leading)
            VideoFrameImage(image: referenceImage)
            VideoFrameImage(image: candidateImage)
            Label(statusText, systemImage: statusIcon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(statusColor)
                .frame(width: 72)
        }
    }

    private var statusText: String {
        if !wasCompared { return "无有效帧" }
        return isMatched ? "命中" : "未命中"
    }

    private var statusIcon: String {
        if !wasCompared { return "minus.circle" }
        return isMatched ? "checkmark.circle.fill" : "exclamationmark.circle"
    }

    private var statusColor: Color {
        if !wasCompared { return .secondary }
        return isMatched ? .green : .orange
    }
}

private struct VideoFrameImage: View {
    let image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().scaledToFit()
            } else {
                Image(systemName: "film").font(.title2).foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 96, maxHeight: 120)
        .background(Color.black.opacity(0.82), in: appRoundedRectangle())
        .clipShape(appRoundedRectangle())
    }
}

private struct EvidenceImageAsset: @unchecked Sendable {
    let cgImage: CGImage
    let pixelWidth: Int
    let pixelHeight: Int

    var nsImage: NSImage {
        NSImage(cgImage: cgImage, size: NSSize(width: pixelWidth, height: pixelHeight))
    }
}

private struct EvidenceVideoPreview: @unchecked Sendable {
    let width: Int
    let height: Int
    let frames: [Int: NSImage]
}

private enum EvidencePreviewGenerator {
    static let videoFractions = [0.12, 0.20, 0.30, 0.40, 0.50, 0.60, 0.70, 0.80, 0.88]

    static func image(at url: URL, maximumPixelSize: Int) async -> EvidenceImageAsset? {
        guard !Task.isCancelled,
              let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let width = properties?[kCGImagePropertyPixelWidth] as? Int ?? 0
        let height = properties?[kCGImagePropertyPixelHeight] as? Int ?? 0
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maximumPixelSize,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard !Task.isCancelled,
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return EvidenceImageAsset(
            cgImage: image,
            pixelWidth: width > 0 ? width : image.width,
            pixelHeight: height > 0 ? height : image.height
        )
    }

    static func difference(left: EvidenceImageAsset, right: EvidenceImageAsset) async -> EvidenceImageAsset? {
        guard !Task.isCancelled else { return nil }
        let leftImage = CIImage(cgImage: left.cgImage)
        let rightImage = CIImage(cgImage: right.cgImage)
        let scaleX = leftImage.extent.width / max(1, rightImage.extent.width)
        let scaleY = leftImage.extent.height / max(1, rightImage.extent.height)
        let resizedRight = rightImage.transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))
        guard let filter = CIFilter(name: "CIDifferenceBlendMode") else { return nil }
        filter.setValue(resizedRight, forKey: kCIInputImageKey)
        filter.setValue(leftImage, forKey: kCIInputBackgroundImageKey)
        guard let output = filter.outputImage,
              let image = CIContext(options: [.cacheIntermediates: false]).createCGImage(
                output,
                from: leftImage.extent
              ) else { return nil }
        return EvidenceImageAsset(
            cgImage: image,
            pixelWidth: left.pixelWidth,
            pixelHeight: left.pixelHeight
        )
    }

    static func video(at url: URL) async -> EvidenceVideoPreview? {
        let asset = AVURLAsset(url: url)
        guard let duration = try? await asset.load(.duration).seconds,
              duration.isFinite,
              duration > 0,
              let tracks = try? await asset.loadTracks(withMediaType: .video),
              let track = tracks.first else { return nil }
        let naturalSize = (try? await track.load(.naturalSize)) ?? .zero
        let transform = (try? await track.load(.preferredTransform)) ?? .identity
        let transformed = naturalSize.applying(transform)
        let width = max(0, Int(abs(transformed.width).rounded()))
        let height = max(0, Int(abs(transformed.height).rounded()))
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 360, height: 220)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.2, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.2, preferredTimescale: 600)
        defer { generator.cancelAllCGImageGeneration() }

        var frames: [Int: NSImage] = [:]
        for (index, fraction) in videoFractions.enumerated() {
            guard !Task.isCancelled else { return nil }
            let time = CMTime(seconds: duration * fraction, preferredTimescale: 600)
            var actualTime = CMTime.zero
            if let cgImage = try? generator.copyCGImage(at: time, actualTime: &actualTime) {
                frames[index] = NSImage(
                    cgImage: cgImage,
                    size: NSSize(width: cgImage.width, height: cgImage.height)
                )
            }
        }
        guard !frames.isEmpty else { return nil }
        return EvidenceVideoPreview(width: width, height: height, frames: frames)
    }
}

private func formatDuration(_ duration: Double) -> String {
    guard duration.isFinite, duration >= 0 else { return "未知" }
    let totalSeconds = Int(duration.rounded())
    return String(format: "%02d:%02d:%02d", totalSeconds / 3600, (totalSeconds % 3600) / 60, totalSeconds % 60)
}
