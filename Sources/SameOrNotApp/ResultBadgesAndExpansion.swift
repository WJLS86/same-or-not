import SameOrNotCore
import SwiftUI

struct IssueBadge: View {
    let issues: [ScanIssue]

    var body: some View {
        Group {
            if !issues.isEmpty {
                Label(issues.count == 1 ? "位置未读取" : "\(issues.count) 个读取问题", systemImage: "exclamationmark.triangle.fill")
                    .labelStyle(.titleAndIcon)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.orange.opacity(0.12), in: appRoundedRectangle())
                    .help(issues.prefix(8).map { "\($0.path)：\($0.message)" }.joined(separator: "\n"))
            }
        }
    }
}
struct ReasonBadge: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "info.circle.fill")
            .labelStyle(.titleAndIcon)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Color.primary.opacity(0.06), in: appControlRoundedRectangle())
            .help(text)
    }
}
struct ConfidenceBadge: View {
    let text: String
    let tint: Color

    var body: some View {
        Label(text, systemImage: "checkmark.shield.fill")
            .labelStyle(.titleAndIcon)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(tint)
            .lineLimit(1)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(tint.opacity(0.11), in: appControlRoundedRectangle())
            .help(text)
    }
}
struct EvidencePanel: View {
    let title: String
    let rows: [(String, String)]
    var warning: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: "checkmark.seal.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            LazyVGrid(
                columns: [
                    GridItem(.fixed(96), alignment: .leading),
                    GridItem(.flexible(), alignment: .leading)
                ],
                alignment: .leading,
                spacing: 6
            ) {
                ForEach(rows, id: \.0) { row in
                    Text(row.0)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                    Text(row.1)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                }
            }

            if let warning {
                Label(warning, systemImage: "exclamationmark.triangle")
                    .font(.caption2)
                    .foregroundStyle(.orange)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.045), in: appControlRoundedRectangle())
    }
}
struct AnimatedExpansionContent<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let isExpanded: Bool
    let animation: Animation
    @ViewBuilder let content: () -> Content
    @State private var measuredHeight: CGFloat = 0
    @State private var containerHeight: CGFloat = 0
    @State private var shouldRenderContent = false
    @State private var contentVisible = false
    @State private var animatesContainerHeight = false
    @State private var removalTask: Task<Void, Never>?
    @State private var visibilityTask: Task<Void, Never>?

    var body: some View {
        ZStack(alignment: .top) {
            if shouldRenderContent {
                content()
                    .fixedSize(horizontal: false, vertical: true)
                    .background(
                        GeometryReader { proxy in
                            Color.clear.preference(
                                key: ExpansionContentHeightKey.self,
                                value: proxy.size.height
                            )
                        }
                    )
                    .opacity(contentVisible ? 1 : 0)
                    .scaleEffect(
                        x: 1,
                        y: reduceMotion ? 1 : (contentVisible ? 1 : 0.992),
                        anchor: .top
                    )
            }
        }
        .frame(height: containerHeight, alignment: .top)
        .clipped()
        .onAppear {
            if isExpanded {
                shouldRenderContent = true
            }
        }
        .onChange(of: isExpanded) { _, newValue in
            removalTask?.cancel()
            removalTask = nil
            visibilityTask?.cancel()
            visibilityTask = nil
            if newValue {
                shouldRenderContent = true
                if measuredHeight > 0 {
                    animateOpen(to: measuredHeight)
                }
            } else {
                withAnimation(AppMotion.selection(reduceMotion: reduceMotion)) {
                    contentVisible = false
                }
                if animatesContainerHeight {
                    withAnimation(animation) {
                        containerHeight = 0
                    }
                } else {
                    containerHeight = 0
                }
                let delay: TimeInterval = reduceMotion ? 0.12 : 0.26
                removalTask = Task { @MainActor in
                    do {
                        try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                    } catch {
                        return
                    }
                    guard !Task.isCancelled else { return }
                    shouldRenderContent = false
                    measuredHeight = 0
                    containerHeight = 0
                }
            }
        }
        .onPreferenceChange(ExpansionContentHeightKey.self) { height in
            guard height > 0 else { return }
            let wasUnmeasured = measuredHeight == 0
            measuredHeight = height
            guard isExpanded else { return }
            if wasUnmeasured || containerHeight == 0 {
                animateOpen(to: height)
            } else {
                // “再显示”属于直接的数据操作，不让大列表再次参与高度动画。
                containerHeight = height
            }
        }
        .onDisappear {
            removalTask?.cancel()
            removalTask = nil
            visibilityTask?.cancel()
            visibilityTask = nil
        }
        .accessibilityHidden(!isExpanded)
    }

    private func animateOpen(to height: CGFloat) {
        animatesContainerHeight = !reduceMotion && height <= ResultExpansionMetrics.maximumAnimatedHeight
        if animatesContainerHeight {
            withAnimation(animation) {
                containerHeight = height
            }
        } else {
            containerHeight = height
        }
        scheduleContentReveal()
    }

    private func scheduleContentReveal() {
        visibilityTask?.cancel()
        let delay: TimeInterval = animatesContainerHeight ? 0.035 : 0
        visibilityTask = Task { @MainActor in
            if delay > 0 {
                do {
                    try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                } catch {
                    return
                }
            }
            guard !Task.isCancelled, isExpanded else { return }
            withAnimation(AppMotion.selection(reduceMotion: reduceMotion)) {
                contentVisible = true
            }
        }
    }
}
struct ExpansionContentHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}
