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

func appRoundedRectangle(_ radius: CGFloat = AppCornerRadius.surface) -> RoundedRectangle {
    RoundedRectangle(cornerRadius: radius, style: .continuous)
}

func appControlRoundedRectangle() -> RoundedRectangle {
    appRoundedRectangle(AppCornerRadius.control)
}

enum ResultExpansionMetrics {
    static let initialVisibleLimit = 12
    static let loadMoreStep = 24
}

struct LargeActionButtonStyle: ButtonStyle {
    enum Tone {
        case accent
        case neutral
        case destructive
        case quietDestructive
    }

    @Environment(\.isEnabled) private var isEnabled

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
            .scaleEffect(configuration.isPressed && isEnabled ? 0.985 : 1)
            .opacity(isEnabled ? 1 : 0.56)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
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
        }
        .padding(.horizontal, 14)
        .frame(minHeight: AppCornerRadius.minimumRoundedControlHeight)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.92), in: appControlRoundedRectangle())
        .overlay {
            appControlRoundedRectangle()
                .stroke(Color.primary.opacity(0.10), lineWidth: 1)
        }
        .clipShape(appControlRoundedRectangle())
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
            HStack(spacing: 8) {
                Text(title)
                    .foregroundStyle(.secondary)
                Text(selectedLabel)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
        }
        .menuStyle(.borderlessButton)
        .buttonStyle(LargeActionButtonStyle(tone: .neutral, minWidth: minWidth))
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
            withAnimation(.easeOut(duration: 0.16)) {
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

                    if isSelected {
                        Text("已选")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(tint)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(tint.opacity(0.13), in: appControlRoundedRectangle())
                            .transition(.opacity.combined(with: .scale(scale: 0.92)))
                    }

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
        .buttonStyle(.plain)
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
