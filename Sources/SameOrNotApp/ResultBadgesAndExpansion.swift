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
    @State private var shouldRenderContent = false
    @State private var removalTask: Task<Void, Never>?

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
                    .opacity(isExpanded ? 1 : 0)
                    .scaleEffect(
                        x: 1,
                        y: reduceMotion ? 1 : (isExpanded ? 1 : 0.985),
                        anchor: .top
                    )
                    .compositingGroup()
            }
        }
        .frame(height: isExpanded ? measuredHeight : 0, alignment: .top)
        .animation(animation, value: isExpanded)
        .animation(animation, value: measuredHeight)
        .clipped()
        .onAppear {
            shouldRenderContent = isExpanded
        }
        .onChange(of: isExpanded) { _, newValue in
            removalTask?.cancel()
            removalTask = nil
            if newValue {
                shouldRenderContent = true
            } else {
                let delay: TimeInterval = reduceMotion ? 0.10 : 0.24
                removalTask = Task { @MainActor in
                    do {
                        try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                    } catch {
                        return
                    }
                    guard !Task.isCancelled else { return }
                    shouldRenderContent = false
                    measuredHeight = 0
                }
            }
        }
        .onPreferenceChange(ExpansionContentHeightKey.self) { height in
            measuredHeight = height
        }
        .onDisappear {
            removalTask?.cancel()
            removalTask = nil
        }
        .accessibilityHidden(!isExpanded)
    }
}
struct ExpansionContentHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}
