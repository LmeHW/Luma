import SwiftUI

enum ToastKind: Equatable {
    case success
    case taskCreateFailed
}

struct ToastItem: Equatable, Identifiable {
    let id = UUID()
    let kind: ToastKind
    let message: AppMessage
}

struct ToastHostView: View {
    let toast: ToastItem?
    @EnvironmentObject private var languageStore: LanguageStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if let toast {
                HStack(spacing: 5) {
                    Image(systemName: toast.kind == .success ? "checkmark" : "exclamationmark.circle")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(toast.kind == .success ? WidgetTheme.secondary : WidgetTheme.danger)
                    Text(languageStore.text(toast.message))
                        .font(.system(size: 11))
                        .foregroundStyle(toast.kind == .success ? WidgetTheme.secondary : WidgetTheme.danger)
                        .multilineTextAlignment(.leading)
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .fixedSize(horizontal: false, vertical: true)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(WidgetTheme.border.opacity(0.6), lineWidth: 0.5)
                }
                .padding(.horizontal, 16)
                .allowsHitTesting(false)
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 3)))
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: toast)
    }
}
