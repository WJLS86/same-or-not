import AppKit
import SameOrNotCore
import SwiftUI

enum AppCornerRadius {
    /// 以左侧“选择功能”卡片为基准的大卡片/显示区圆角。
    static let surface: CGFloat = 23
    /// 所有按钮、搜索框、分段 Tab 和信息区统一使用同一个圆角半径。
    static let control: CGFloat = 23
    static let minimumRoundedControlHeight: CGFloat = 46
}

enum AppSpacing {
    static let compact: CGFloat = 6
    static let standard: CGFloat = 10
    static let section: CGFloat = 14
    static let page: CGFloat = 18
    static let spacious: CGFloat = 24
}

enum AppMotion {
    static func feedback(reduceMotion: Bool) -> Animation {
        reduceMotion ? .linear(duration: 0.08) : .easeOut(duration: 0.12)
    }

    static func selection(reduceMotion: Bool) -> Animation {
        reduceMotion ? .linear(duration: 0.08) : .easeOut(duration: 0.18)
    }

    static func expansion(reduceMotion: Bool) -> Animation {
        reduceMotion ? .linear(duration: 0.10) : .smooth(duration: 0.24)
    }
}

func appRoundedRectangle(_ radius: CGFloat = AppCornerRadius.surface) -> RoundedRectangle {
    RoundedRectangle(cornerRadius: radius, style: .continuous)
}

func appControlRoundedRectangle() -> RoundedRectangle {
    appRoundedRectangle(AppCornerRadius.control)
}

enum AppSurfaceLevel {
    case quiet
    case raised
    case prominent
}

private struct AppSurfaceModifier: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    let level: AppSurfaceLevel
    let tint: Color?
    let isSelected: Bool

    private var fillStyle: AnyShapeStyle {
        if reduceTransparency {
            return AnyShapeStyle(Color(nsColor: .controlBackgroundColor))
        }
        switch level {
        case .quiet:
            return AnyShapeStyle(Color(nsColor: .controlBackgroundColor).opacity(0.72))
        case .raised:
            return AnyShapeStyle(.thinMaterial)
        case .prominent:
            return AnyShapeStyle(.regularMaterial)
        }
    }

    private var borderColor: Color {
        if let tint, isSelected {
            return tint.opacity(0.62)
        }
        if let tint, case .prominent = level {
            return tint.opacity(0.20)
        }
        return Color.primary.opacity(level == .quiet ? 0.07 : 0.10)
    }

    private var shadowColor: Color {
        switch level {
        case .quiet:
            return .clear
        case .raised:
            return Color.black.opacity(0.05)
        case .prominent:
            return (tint ?? .black).opacity(isSelected ? 0.12 : 0.08)
        }
    }

    func body(content: Content) -> some View {
        content
            .background(fillStyle, in: appRoundedRectangle())
            .overlay {
                appRoundedRectangle()
                    .stroke(borderColor, lineWidth: isSelected ? 1.5 : 1)
            }
            .clipShape(appRoundedRectangle())
            .shadow(color: shadowColor, radius: level == .prominent ? 14 : 8, y: level == .prominent ? 6 : 3)
    }
}

extension View {
    func appSurface(
        _ level: AppSurfaceLevel = .raised,
        tint: Color? = nil,
        isSelected: Bool = false
    ) -> some View {
        modifier(AppSurfaceModifier(level: level, tint: tint, isSelected: isSelected))
    }
}

struct PressableCardButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && isEnabled && !reduceMotion ? 0.975 : 1)
            .opacity(configuration.isPressed && isEnabled ? 0.92 : (isEnabled ? 1 : 0.56))
            .animation(AppMotion.feedback(reduceMotion: reduceMotion), value: configuration.isPressed)
    }
}

enum ResultExpansionMetrics {
    static let initialVisibleLimit = 12
    static let loadMoreStep = 24
    /// 大内容不做逐帧高度布局，只保留轻量透明度与缩放反馈。
    static let maximumAnimatedHeight: CGFloat = 720
}

struct LargeActionButtonStyle: ButtonStyle {
    enum Tone {
        case accent
        case neutral
        case destructive
        case quietDestructive
    }

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let tone: Tone
    var minWidth: CGFloat?
    var minHeight: CGFloat = AppCornerRadius.minimumRoundedControlHeight

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(.semibold))
            .imageScale(.medium)
            .lineLimit(1)
            .padding(.horizontal, 14)
            .frame(minWidth: minWidth, minHeight: minHeight)
            .foregroundStyle(foregroundColor)
            .background(backgroundColor(isPressed: configuration.isPressed), in: appControlRoundedRectangle())
            .overlay {
                appControlRoundedRectangle()
                    .stroke(borderColor, lineWidth: 1)
            }
            .clipShape(appControlRoundedRectangle())
            .contentShape(appControlRoundedRectangle())
            .scaleEffect(configuration.isPressed && isEnabled && !reduceMotion ? 0.975 : 1)
            .opacity(isEnabled ? 1 : 0.56)
            .animation(AppMotion.feedback(reduceMotion: reduceMotion), value: configuration.isPressed)
    }

    private var foregroundColor: Color {
        guard isEnabled else { return .secondary }
        switch tone {
        case .accent:
            return .accentColor
        case .neutral:
            return .primary
        case .destructive, .quietDestructive:
            return .red
        }
    }

    private func backgroundColor(isPressed: Bool) -> Color {
        guard isEnabled else { return Color.primary.opacity(0.05) }
        switch tone {
        case .accent:
            return Color.accentColor.opacity(isPressed ? 0.20 : 0.12)
        case .neutral:
            return isPressed ? Color.primary.opacity(0.12) : Color(nsColor: .controlBackgroundColor).opacity(0.92)
        case .destructive:
            return Color.red.opacity(isPressed ? 0.24 : 0.16)
        case .quietDestructive:
            return Color.red.opacity(isPressed ? 0.12 : 0.07)
        }
    }

    private var borderColor: Color {
        guard isEnabled else { return Color.primary.opacity(0.06) }
        switch tone {
        case .accent:
            return Color.accentColor.opacity(0.22)
        case .neutral:
            return Color.primary.opacity(0.10)
        case .destructive:
            return Color.red.opacity(0.20)
        case .quietDestructive:
            return Color.red.opacity(0.14)
        }
    }
}

struct AppRoundedSearchField: View {
    let placeholder: String
    @Binding var text: String
    @FocusState private var isFocused: Bool

    init(_ placeholder: String, text: Binding<String>) {
        self.placeholder = placeholder
        _text = text
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(.callout.weight(.medium))
                .focused($isFocused)
        }
        .padding(.horizontal, 14)
        .frame(minHeight: AppCornerRadius.minimumRoundedControlHeight)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.92), in: appControlRoundedRectangle())
        .overlay {
            appControlRoundedRectangle()
                .stroke(isFocused ? Color.accentColor.opacity(0.62) : Color.primary.opacity(0.10), lineWidth: isFocused ? 1.5 : 1)
        }
        .clipShape(appControlRoundedRectangle())
        .animation(.easeOut(duration: 0.14), value: isFocused)
    }
}

struct AppRoundedSelectionMenu<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [(label: String, value: Value)]
    var minWidth: CGFloat = 160

    private var selectedLabel: String {
        options.first { $0.value == selection }?.label ?? "未选择"
    }

    var body: some View {
        Menu {
            ForEach(options, id: \.value) { option in
                Button {
                    selection = option.value
                } label: {
                    if option.value == selection {
                        Label(option.label, systemImage: "checkmark")
                    } else {
                        Text(option.label)
                    }
                }
            }
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                    Text(selectedLabel)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 14)
            }
            .frame(width: max(120, minWidth - 28))
            .frame(minHeight: AppCornerRadius.minimumRoundedControlHeight)
        }
        .menuStyle(.borderlessButton)
        .buttonStyle(LargeActionButtonStyle(tone: .neutral, minWidth: minWidth))
        .fixedSize(horizontal: true, vertical: false)
    }
}

struct ResultFooterLayout<Summary: View, Actions: View>: View {
    let summary: Summary
    let actions: Actions

    init(
        @ViewBuilder summary: () -> Summary,
        @ViewBuilder actions: () -> Actions
    ) {
        self.summary = summary()
        self.actions = actions()
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) {
                summary
                    .layoutPriority(1)
                Spacer(minLength: 12)
                actions
                    .fixedSize(horizontal: true, vertical: false)
            }

            VStack(alignment: .leading, spacing: 12) {
                summary
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        Spacer(minLength: 0)
                        actions
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
        }
        .padding(16)
        .background(.bar)
    }
}

struct SettingsChoice<Value: Hashable>: Identifiable {
    let value: Value
    let title: String
    let subtitle: String
    let systemImage: String

    var id: Value { value }
}

struct SettingsChoicePicker<Value: Hashable>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var selection: Value
    let choices: [SettingsChoice<Value>]
    var tint: Color = .accentColor
    var columns: Int?

    @ViewBuilder
    var body: some View {
        Group {
            if let columns {
                LazyVGrid(
                    columns: Array(
                        repeating: GridItem(.flexible(), spacing: 10),
                        count: max(columns, 1)
                    ),
                    spacing: 10
                ) {
                    ForEach(choices) { choice in
                        choiceButton(choice)
                    }
                }
            } else {
                HStack(spacing: 10) {
                    ForEach(choices) { choice in
                        choiceButton(choice)
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func choiceButton(_ choice: SettingsChoice<Value>) -> some View {
        let isSelected = selection == choice.value
        return Button {
            withAnimation(AppMotion.selection(reduceMotion: reduceMotion)) {
                selection = choice.value
            }
        } label: {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    Image(systemName: choice.systemImage)
                        .font(.system(size: 15, weight: .semibold))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(isSelected ? tint : Color.secondary.opacity(0.82))

                    Text(choice.title)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(isSelected ? .primary : .secondary)
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    Text("已选")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(tint)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(tint.opacity(0.13), in: appControlRoundedRectangle())
                        .opacity(isSelected ? 1 : 0)
                        .accessibilityHidden(true)

                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(isSelected ? tint : Color.secondary.opacity(0.45))
                }

                Text(choice.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 82, alignment: .leading)
            .background(
                (isSelected ? tint.opacity(0.10) : Color(nsColor: .controlBackgroundColor).opacity(0.74)),
                in: appControlRoundedRectangle()
            )
            .overlay {
                appControlRoundedRectangle()
                    .stroke(isSelected ? tint.opacity(0.62) : Color.primary.opacity(0.08), lineWidth: isSelected ? 1.5 : 1)
            }
            .clipShape(appControlRoundedRectangle())
            .contentShape(appControlRoundedRectangle())
            .shadow(color: isSelected ? tint.opacity(0.08) : .clear, radius: 6, y: 2)
        }
        .buttonStyle(PressableCardButtonStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(choice.title)
        .accessibilityValue(isSelected ? "已选择" : "未选择")
    }
}

func categoryIcon(_ category: FileCategory) -> String {
    switch category {
    case .image: return "photo.on.rectangle"
    case .video: return "film"
    case .audio: return "waveform"
    case .archive: return "archivebox"
    case .document: return "doc.text"
    case .other: return "doc"
    }
}

func formatBytes(_ value: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
}

func formatProgress(_ fraction: Double) -> String {
    let percentage = max(0, min(100, fraction * 100))
    if percentage > 0, percentage < 10 {
        return String(format: "%.1f%%", percentage)
    }
    return String(format: "%.0f%%", percentage)
}

func archiveRuleDescription(_ sensitivity: SimilaritySensitivity) -> String {
    switch sensitivity {
    case .strict:
        return "压缩包需 100% 内容相同；封面、预览等弱证据可默认过滤。"
    case .standard:
        return "压缩包需至少 80% 内容相同且匹配不少于 2 项；封面、预览等弱证据可默认过滤。"
    case .loose:
        return "压缩包需至少 50% 内容相同；封面、预览等弱证据可默认过滤。"
    }
}
