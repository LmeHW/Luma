import SwiftUI

struct MiniCapsuleContainer<Leading: View>: View {
    let title: String
    let subtitle: String
    let onExpand: () -> Void
    let onClose: () -> Void
    @ViewBuilder let leading: Leading

    var body: some View {
        HStack(spacing: 9) {
            leading
                .frame(width: 24, height: 24)

            HStack(spacing: 6) {
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(MiniCapsulePalette.titleText)
                    .lineLimit(1)
                    .layoutPriority(1)
                Text(subtitle)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(MiniCapsulePalette.subtitleText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 2) {
                Button {
                    onExpand()
                } label: {
                    Image(systemName: "chevron.up")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(MiniCapsulePalette.actionText)
                        .frame(width: 22, height: 22)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)

                Button {
                    onClose()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(MiniCapsulePalette.actionText)
                        .frame(width: 22, height: 22)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .frame(width: 236, height: 42)
        .modifier(MiniCapsuleGlassModifier())
        .shadow(color: Color.black.opacity(0.18), radius: 10, x: 0, y: 4)
        .contentShape(Capsule())
        .onTapGesture {
            onExpand()
        }
        .simultaneousGesture(WindowDragGesture())
    }
}

private struct MiniCapsuleGlassModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(WidgetTheme.glassOpacityKey) private var glassOpacity: Double = WidgetTheme.defaultGlassOpacity
    @AppStorage(WidgetTheme.glassBlurKey) private var glassBlur: Double = WidgetTheme.defaultGlassBlur

    func body(content: Content) -> some View {
        let clampedTint = min(max(glassOpacity, 0.0), 0.85)
        let clampedBlur = min(max(glassBlur, 0.0), 1.0)
        let tint = colorScheme == .dark
            ? Color(red: 0.05, green: 0.04, blue: 0.04).opacity(clampedTint * 0.72)
            : Color(red: 0.96, green: 0.95, blue: 0.94).opacity(clampedTint * 0.72)
        content
            .background {
                ZStack {
                    if clampedBlur > 0.01 {
                        WidgetWindowMaterial(alpha: clampedBlur)
                    }
                    if clampedTint > 0.01 {
                        Capsule().fill(tint)
                    }
                    Capsule().strokeBorder(
                        Color.white.opacity(colorScheme == .dark ? 0.14 : 0.36),
                        lineWidth: 0.5
                    )
                }
            }
            .clipShape(Capsule())
    }
}

struct TodoMiniCapsuleView: View {
    let completedCount: Int
    let totalCount: Int
    let onExpand: () -> Void
    let onClose: () -> Void
    @EnvironmentObject private var languageStore: LanguageStore

    private var progress: Double {
        guard totalCount > 0 else { return 0 }
        return Double(completedCount) / Double(totalCount)
    }

    var body: some View {
        MiniCapsuleContainer(
            title: languageStore.text(.todayTasks),
            subtitle: languageStore.text(.completedTasksCount, completedCount, totalCount),
            onExpand: onExpand,
            onClose: onClose
        ) {
            MiniProgressRing(progress: progress)
        }
    }
}

struct JournalMiniCapsuleView: View {
    let wordCount: Int
    let statusMessage: String?
    let onExpand: () -> Void
    let onClose: () -> Void
    @EnvironmentObject private var languageStore: LanguageStore

    private var subtitle: String {
        let countText = languageStore.text(.wordCount, wordCount)
        if let statusMessage, !statusMessage.isEmpty {
            return "\(countText) · \(statusMessage)"
        }
        return countText
    }

    var body: some View {
        MiniCapsuleContainer(
            title: languageStore.text(.todayJournal),
            subtitle: subtitle,
            onExpand: onExpand,
            onClose: onClose
        ) {
            Image(systemName: "book")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(MiniCapsulePalette.accent)
        }
    }
}

struct MiniProgressRing: View {
    let progress: Double
    private let lineWidth: CGFloat = 3.2
    private let ringSize: CGFloat = 22

    var body: some View {
        ZStack {
            Circle()
                .stroke(MiniCapsulePalette.ringBackground, lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: CGFloat(min(max(progress, 0), 1)))
                .stroke(
                    MiniCapsulePalette.ringFill,
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .shadow(color: MiniCapsulePalette.ringFill.opacity(progress > 0 ? 0.45 : 0), radius: 4)
        }
        .frame(width: ringSize, height: ringSize)
    }
}

private enum MiniCapsulePalette {
    static let background = WidgetTheme.shell
    static let border = WidgetTheme.border
    static let titleText = WidgetTheme.text
    static let subtitleText = WidgetTheme.secondary
    static let actionText = WidgetTheme.secondary
    static let accent = WidgetTheme.accent
    static let ringBackground = WidgetTheme.control
    static let ringFill = WidgetTheme.accent
}
