import SwiftUI

struct ResultTabItem<Selection: Hashable>: Identifiable {
    let id: Selection
    let title: String
    let count: Int
    let systemImage: String
    let tint: Color
}
struct ResultSectionTabs<Selection: Hashable>: View {
    @Binding var selection: Selection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let items: [ResultTabItem<Selection>]

    var body: some View {
        HStack(spacing: 5) {
            ForEach(items) { item in
                tabButton(item)
            }
        }
        .padding(4)
        .frame(minHeight: AppCornerRadius.minimumRoundedControlHeight)
        .background(
            appControlRoundedRectangle()
                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.72))
        )
        .overlay {
            appControlRoundedRectangle()
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        }
        .clipShape(appControlRoundedRectangle())
    }

    private func tabButton(_ item: ResultTabItem<Selection>) -> some View {
        let isSelected = selection == item.id
        return Button {
            withAnimation(selectionAnimation) {
                selection = item.id
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: item.systemImage)
                    .font(.system(size: 13, weight: .semibold))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(isSelected ? item.tint : Color.secondary.opacity(0.78))
                    .frame(width: 15)

                Text(item.title)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.92)
                    .transaction { transaction in
                        transaction.animation = nil
                    }

                Text("\(item.count)")
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(isSelected ? item.tint : Color.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        (isSelected ? item.tint.opacity(0.14) : Color.primary.opacity(0.06)),
                        in: appControlRoundedRectangle()
                    )
                    .transaction { transaction in
                        transaction.animation = nil
                    }
            }
            .padding(.horizontal, 9)
            .frame(maxWidth: .infinity, minHeight: AppCornerRadius.minimumRoundedControlHeight)
            .contentShape(appControlRoundedRectangle())
            .background(
                appControlRoundedRectangle()
                    .fill(isSelected ? Color(nsColor: .windowBackgroundColor) : Color.clear)
                    .animation(selectionAnimation, value: isSelected)
            )
            .overlay {
                appControlRoundedRectangle()
                    .stroke(isSelected ? item.tint.opacity(0.45) : Color.clear, lineWidth: 1)
                    .animation(selectionAnimation, value: isSelected)
            }
            .clipShape(appControlRoundedRectangle())
            .shadow(color: isSelected ? item.tint.opacity(0.10) : .clear, radius: 5, y: 2)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(item.title)，\(item.count) 组")
        .accessibilityValue(isSelected ? "已选择" : "未选择")
    }

    private var selectionAnimation: Animation {
        reduceMotion ? .easeOut(duration: 0.08) : .easeOut(duration: 0.16)
    }
}
