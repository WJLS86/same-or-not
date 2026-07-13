import Foundation
import SameOrNotCore

extension AppViewModel {
    var scanStageDescription: String {
        let phases = expectedPhases(for: workMode, options: options)
        guard let index = phases.firstIndex(of: progress.phase) else {
            return progress.phase.rawValue
        }
        var parts = ["阶段 \(index + 1) / \(phases.count)"]
        if let fraction = progress.fractionCompleted {
            parts.append("本阶段 \(Int((fraction * 100).rounded()))%")
        }
        return parts.joined(separator: " · ")
    }

    var scanTimingDescription: String {
        guard let scanStartedAt else { return "" }
        let elapsed = Date().timeIntervalSince(scanStartedAt)
        guard elapsed >= 1 else { return "刚刚开始" }
        if let fraction = progress.fractionCompleted, fraction > 0.02, fraction < 1 {
            let remaining = max(0, elapsed * (1 - fraction) / fraction)
            return "已用 \(formatDuration(elapsed)) · 本阶段预计剩余 \(formatDuration(remaining))"
        }
        return "已用 \(formatDuration(elapsed))"
    }

    private func expectedPhases(for mode: WorkMode, options: ScanOptions) -> [ScanProgress.Phase] {
        switch mode {
        case .duplicateScan:
            var phases: [ScanProgress.Phase] = [.enumerating, .sampling, .hashing, .verifying]
            if options.enableSimilarImages { phases.append(.imageSimilarity) }
            if options.enableSimilarVideos { phases.append(.videoSimilarity) }
            if options.enableArchiveAnalysis {
                phases.append(.archiveAnalysis)
                phases.append(.archiveContentMatching)
            }
            phases.append(.finished)
            return phases
        case .folderComparison:
            return [.folderComparisonEnumerating, .folderComparisonHashing, .folderComparisonMatching, .finished]
        }
    }

    private func formatDuration(_ interval: TimeInterval) -> String {
        let seconds = max(0, Int(interval.rounded()))
        if seconds < 60 { return "\(seconds) 秒" }
        let minutes = seconds / 60
        let remainder = seconds % 60
        if minutes < 60 {
            return remainder == 0 ? "\(minutes) 分钟" : "\(minutes) 分 \(remainder) 秒"
        }
        let hours = minutes / 60
        let minuteRemainder = minutes % 60
        return minuteRemainder == 0 ? "\(hours) 小时" : "\(hours) 小时 \(minuteRemainder) 分钟"
    }
}
